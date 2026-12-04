import AppKit
import CapsomniaControl
import Foundation

final class Capsomnia: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var isAwakeEnabled = Preferences.awakeEnabled
    private var lastAppliedState: Bool?
    private var isApplyingAwakeState = false
    private var lastConfirmedSleepState: Bool?
    private var awakeControlState = AwakeControlState()
    private var settingsHeaderStatus = SettingsHeaderStatus.error
    private var failedSleepState: Bool?
    private var nextSleepStateRetryAt = Date.distantPast
    private var nextSleepStateVerificationAt = Date.distantPast
    private var nextDisplaySleepRetryAt = Date.distantPast
    private var nextDisplayAwakeRetryAt = Date.distantPast
    private var nextClosedLidDimmingRetryAt = Date.distantPast
    private let displayAwakeAssertion = DisplayAwakeAssertion()
    private let closedLidDimmingController = ClosedLidDisplayDimmingController()
    private lazy var hotspotKeepAlive = MobileHotspotKeepAlive(log: { [weak self] message in
        self?.log(message)
    })
    private lazy var lidOpenLockController: LidOpenLockController = {
        let controller = LidOpenLockController(
            record: Preferences.lastLidOpenLock,
            requestLock: ScreenLock.request,
            save: { Preferences.lastLidOpenLock = $0 }
        )
        controller.onChange = { [weak self] event in
            self?.log(
                "lid_open_lock outcome=\(event.outcome.rawValue)"
                    + " opened_at=\(event.openedAt.timeIntervalSince1970)"
                    + " requested_at=\(event.requestedAt?.timeIntervalSince1970 ?? 0)"
                    + " confirmed_at=\(event.confirmedAt?.timeIntervalSince1970 ?? 0)"
            )
        }
        return controller
    }()
    private var sessionTimer = SessionAutoOffTimer()
    private var controlServer: ControlServer?
    private var didRequestDisplaySleepForClosedLid = false
    private var hasLoggedMissingClamshellState = false
    private var hasLoggedMissingDimmingClamshellState = false
    private var hasLoggedMissingDisplayState = false
    private var hasLoggedMissingSleepState = false
    private var shouldRestoreSleepOnTerminate = true
    private var pollingTimer: Timer?
    private var pendingAutoOffPreferenceApplyWorkItem: DispatchWorkItem?
    private var signalSources: [DispatchSourceSignal] = []
    private var statusItem: NSStatusItem?
    private var lastRenderedStatusButton: (
        style: MenuBarIconStyle,
        state: MenuBarIcon.State,
        accessibilityLabel: String
    )?
    private weak var toggleAwakeMenuItem: NSMenuItem?
    private weak var autoOffStatusMenuItem: NSMenuItem?
    private var autoOffPresetMenuItems: [NSMenuItem] = []
    private weak var autoOffCustomMenuItem: NSMenuItem?
    private weak var iconStyleMenuItem: NSMenuItem?
    private var iconStyleSubmenuItems: [NSMenuItem] = []
    private weak var lidLockMenuItem: NSMenuItem?
    private weak var keepDisplayAwakeStatusMenuItem: NSMenuItem?
    private var settingsWindowController: SettingsWindowController?
    private let autoOffSleepCoordinator = AutoOffSleepCoordinator()
    private let helperRetryInterval: TimeInterval = 5
    private let sleepStateVerificationInterval: TimeInterval = 10

    func applicationDidFinishLaunching(_ notification: Notification) {
        if terminateIfNewerInteractiveDuplicate() {
            return
        }

        restoreSavedDisplayBrightnessIfNeeded(reason: "startup")
        Preferences.registerDefaults()
        Preferences.showMenuBarIcon = true
        isAwakeEnabled = Preferences.awakeEnabled

        let shouldShowInitialSetup = Preferences.consumeForceWelcomeOnNextLaunch()
            || !Preferences.didCompleteInitialSetup

        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(handleOpenSettingsNotification),
            name: openSettingsNotificationName,
            object: appLabel
        )

        NSApp.setActivationPolicy(.accessory)
        syncStatusItemVisibility()
        installSignalHandlers()
        installPollingMonitor()
        log("start awake=\(isAwakeEnabled ? "on" : "off")")
        applyCurrentAwakeState(reason: "startup")
        startControlServer()

        if shouldShowInitialSetup {
            showSettingsWindow(page: .initialPreferences)
        } else if ProcessInfo.processInfo.arguments.contains("--show-settings") {
            showSettingsWindow(page: .settings)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettingsWindow(page: currentSettingsPage())
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        controlServer?.stop()
        pendingAutoOffPreferenceApplyWorkItem?.cancel()
        pendingAutoOffPreferenceApplyWorkItem = nil
        DistributedNotificationCenter.default().removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        if closedLidDimmingController.isDimmed {
            let restored = closedLidDimmingController.setDimmed(false)
            log("terminate built_in_display_restore succeeded=\(restored ? "true" : "false")")
        }
        displayAwakeAssertion.setActive(false)
        hotspotKeepAlive.setActive(false)
        guard shouldRestoreSleepOnTerminate else { return }

        isAwakeEnabled = false
        Preferences.awakeEnabled = false
        let result = runHelper("off")
        log("terminate restore_off helper_status=\(result.status) stdout=\(result.stdout) stderr=\(result.stderr)")
    }

    private func terminateIfNewerInteractiveDuplicate() -> Bool {
        guard ProcessInfo.processInfo.environment["XPC_SERVICE_NAME"] != appLabel else {
            return false
        }

        let currentPID = getpid()
        let olderInstances = NSRunningApplication
            .runningApplications(withBundleIdentifier: appLabel)
            .filter { !$0.isTerminated && $0.processIdentifier > 0 && $0.processIdentifier < currentPID }

        guard let existing = olderInstances.min(by: { $0.processIdentifier < $1.processIdentifier }) else {
            return false
        }

        shouldRestoreSleepOnTerminate = false
        DistributedNotificationCenter.default().post(
            name: openSettingsNotificationName,
            object: appLabel,
            userInfo: nil
        )
        existing.activate(options: [])
        log("duplicate_instance existing_pid=\(existing.processIdentifier) terminate_without_restore")
        NSApp.terminate(nil)
        return true
    }

    @objc private func handleOpenSettingsNotification(_ notification: Notification) {
        showSettingsWindow(page: currentSettingsPage())
    }

    private var currentAwakeState: Bool {
        isAwakeEnabled
    }

    private func syncStatusItemVisibility() {
        if statusItem == nil {
            installStatusItem()
        }
        refreshStatus(awakeOn: currentAwakeState)
    }

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem = item

        if let button = item.button {
            button.title = ""
            button.imagePosition = .imageOnly
            button.toolTip = nil
        }
        lastRenderedStatusButton = nil

        log("status_item installed visible=\(item.isVisible) button=\(item.button != nil)")

        rebuildStatusMenu()
        updateStatus(awakeOn: currentAwakeState)
    }

    private func rebuildStatusMenu() {
        guard let item = statusItem else { return }

        let strings = AppStrings.current()
        let menu = NSMenu()
        menu.delegate = self

        let toggleItem = NSMenuItem(
            title: currentAwakeState ? strings.menuAwakeOnTitle : strings.menuAwakeOffTitle,
            action: #selector(toggleAwakeFromMenu),
            keyEquivalent: ""
        )
        toggleItem.target = self
        toggleItem.state = currentAwakeState ? .on : .off
        menu.addItem(toggleItem)
        toggleAwakeMenuItem = toggleItem
        menu.addItem(NSMenuItem.separator())

        let autoOffItem = NSMenuItem(title: strings.autoOffTimer, action: nil, keyEquivalent: "")
        let autoOffMenu = NSMenu(title: strings.autoOffTimer)
        autoOffMenu.delegate = self
        autoOffPresetMenuItems = []

        for minutes in [0] + AutoOffPreset.minuteOptions {
            let presetItem = NSMenuItem(
                title: minutes == 0
                    ? strings.autoOffOff
                    : AutoOffFormatter.durationLabel(minutes: minutes),
                action: #selector(selectAutoOffPreset),
                keyEquivalent: ""
            )
            presetItem.target = self
            presetItem.representedObject = minutes
            autoOffMenu.addItem(presetItem)
            autoOffPresetMenuItems.append(presetItem)
        }

        autoOffMenu.addItem(NSMenuItem.separator())
        let customItem = NSMenuItem(
            title: "\(strings.autoOffCustom)…",
            action: #selector(openAutoOffSettings),
            keyEquivalent: ""
        )
        customItem.target = self
        autoOffMenu.addItem(customItem)
        autoOffCustomMenuItem = customItem
        menu.setSubmenu(autoOffMenu, for: autoOffItem)
        menu.addItem(autoOffItem)
        autoOffStatusMenuItem = autoOffItem

        let keepDisplayAwakeItem = NSMenuItem(
            title: strings.keepDisplayAwake,
            action: #selector(toggleKeepDisplayAwakeFromMenu),
            keyEquivalent: ""
        )
        keepDisplayAwakeItem.target = self
        menu.addItem(keepDisplayAwakeItem)
        keepDisplayAwakeStatusMenuItem = keepDisplayAwakeItem

        let lockItem = NSMenuItem(
            title: LidOpenLockText.current.title,
            action: #selector(toggleLidLockFromMenu),
            keyEquivalent: ""
        )
        lockItem.target = self
        lockItem.indentationLevel = 1
        menu.addItem(lockItem)
        lidLockMenuItem = lockItem

        menu.addItem(NSMenuItem.separator())

        let iconStyleParentItem = NSMenuItem(
            title: strings.menuBarIconStyleTitle,
            action: nil,
            keyEquivalent: ""
        )
        let iconStyleSubmenu = NSMenu(title: strings.menuBarIconStyleTitle)
        iconStyleSubmenuItems = []
        for style in MenuBarIconStyle.allCases {
            let styleItem = NSMenuItem(
                title: style.displayName(for: Preferences.language),
                action: #selector(selectMenuBarIconStyleFromMenu),
                keyEquivalent: ""
            )
            styleItem.target = self
            styleItem.representedObject = style.rawValue
            styleItem.state = (style == Preferences.menuBarIconStyle) ? .on : .off
            iconStyleSubmenu.addItem(styleItem)
            iconStyleSubmenuItems.append(styleItem)
        }
        menu.setSubmenu(iconStyleSubmenu, for: iconStyleParentItem)
        menu.addItem(iconStyleParentItem)
        iconStyleMenuItem = iconStyleParentItem

        let openItem = NSMenuItem(title: strings.openCapsomnia, action: #selector(openCapsomnia), keyEquivalent: "o")
        openItem.target = self
        menu.addItem(openItem)

        menu.addItem(NSMenuItem.separator())

        let quitItem = NSMenuItem(title: strings.quit, action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        item.menu = menu
        updateStatusMenuControls()
    }

    func menuWillOpen(_ menu: NSMenu) {
        updateStatusMenuControls()
    }

    @objc private func toggleAwakeFromMenu() {
        setAwakeEnabled(!currentAwakeState, source: "menu")
    }

    @objc private func selectMenuBarIconStyleFromMenu(_ sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String,
              let style = MenuBarIconStyle(rawValue: rawValue) else { return }
        setMenuBarIconStyle(style)
    }

    private func setAwakeEnabled(_ target: Bool, source: String) {
        isAwakeEnabled = target
        Preferences.awakeEnabled = target
        if !target {
            sessionTimer.reset()
        }
        log("\(source)_set_awake target=\(target ? "on" : "off")")
        applyCurrentAwakeState(reason: source)
        refreshStatus(awakeOn: currentAwakeState)
        updateStatusMenuControls()
        settingsWindowController?.reloadText()
    }

    private func setMenuBarIconStyle(_ style: MenuBarIconStyle) {
        guard Preferences.menuBarIconStyle != style else { return }
        Preferences.menuBarIconStyle = style
        refreshStatus(awakeOn: currentAwakeState)
        updateStatusMenuControls()
        settingsWindowController?.reloadText()
        log("preference menu_bar_icon_style=\(style.rawValue)")
    }

    @objc private func selectAutoOffPreset(_ sender: NSMenuItem) {
        guard let minutes = sender.representedObject as? Int else { return }
        guard AutoOffMenuSelectionPolicy.shouldApply(
            currentMinutes: Preferences.autoOffMinutes,
            selectedMinutes: minutes
        ) else { return }
        setAutoOffMinutes(minutes)
    }

    @objc private func openAutoOffSettings() {
        showSettingsWindow(page: currentSettingsPage())
    }

    @objc private func toggleLidLockFromMenu() {
        setLidLockEnabled(!Preferences.lockOnLidOpen)
    }

    private func setLidLockEnabled(_ enabled: Bool) {
        Preferences.lockOnLidOpen = enabled
        settingsWindowController?.reloadText()
        updateStatusMenuControls()
        log("preference lock_on_lid_open=\(enabled ? "on" : "off")")
    }

    @objc private func toggleKeepDisplayAwakeFromMenu() {
        setKeepDisplayAwake(!Preferences.keepDisplayAwake)
    }

    @objc private func openCapsomnia() {
        showSettingsWindow(page: currentSettingsPage())
    }

    @objc private func quit() {
        log("menu_quit")
        NSApp.terminate(nil)
    }

    private func showSettingsWindow(page: SettingsPage) {
        if settingsWindowController == nil {
            settingsWindowController = SettingsWindowController(
                onAwakeEnabledChange: { [weak self] enabled in
                    self?.setAwakeEnabled(enabled, source: "settings_window")
                },
                awakeEnabledProvider: { [weak self] in
                    self?.currentAwakeState ?? false
                },
                onMenuBarIconStyleChange: { [weak self] style in
                    self?.setMenuBarIconStyle(style)
                },
                onLanguageChange: { [weak self] language in
                    self?.setLanguage(language)
                },
                onLaunchAtLoginChange: { [weak self] enabled in
                    do {
                        try self?.setLaunchAtLogin(enabled)
                    } catch {
                        self?.rebuildStatusMenu()
                        self?.log("preference launch_at_login_error=\(error.localizedDescription)")
                    }
                },
                onKeepDisplayAwakeChange: { [weak self] enabled in
                    self?.setKeepDisplayAwake(enabled)
                },
                onKeepHotspotAliveChange: { [weak self] enabled in
                    self?.setKeepHotspotAlive(enabled)
                },
                onAutoOffMinutesChange: { [weak self] minutes in
                    self?.setAutoOffMinutes(minutes)
                },
                onAutoOffRestart: { [weak self] in
                    self?.restartAutoOff()
                },
                autoOffDisplayProvider: { [weak self] in
                    self?.autoOffDisplayState() ?? .idle(minutes: 0)
                },
                onFinishInitialSetup: { [weak self] in
                    Preferences.didCompleteInitialSetup = true
                    self?.log("initial_setup_complete")
                },
                autoOffDescriptionProvider: { [weak self] in self?.sessionTimerDescription() },
                onLidOpenLockChange: { [weak self] enabled in self?.setLidLockEnabled(enabled) }
            )
        }

        refreshSettingsHeaderStatus()
        settingsWindowController?.updateHeaderStatus(settingsHeaderStatus)
        settingsWindowController?.show(page: page)
    }

    private func currentSettingsPage() -> SettingsPage {
        Preferences.didCompleteInitialSetup ? .settings : .initialPreferences
    }

    private func setLanguage(_ language: AppLanguage) {
        guard Preferences.language != language else { return }
        Preferences.language = language
        rebuildStatusMenu()
        refreshStatus(awakeOn: currentAwakeState)
        settingsWindowController?.reloadText()
        log("preference language=\(language.rawValue)")
    }

    private func setLaunchAtLogin(_ enabled: Bool) throws {
        try LaunchAgentManager.setEnabled(enabled)
        Preferences.launchAtLogin = enabled
        rebuildStatusMenu()
        log("preference launch_at_login=\(enabled ? "on" : "off")")
    }

    private func setKeepDisplayAwake(_ enabled: Bool) {
        Preferences.keepDisplayAwake = enabled
        let awakeOn = currentAwakeState
        if enabled {
            didRequestDisplaySleepForClosedLid = false
            nextDisplaySleepRetryAt = .distantPast
        }
        syncDisplayAwakeAssertion(
            awakeOn: awakeOn,
            sleepPreventionConfirmed: failedSleepState == nil && lastAppliedState == awakeOn,
            reason: "preference"
        )
        if !enabled {
            evaluateDisplaySleepForClosedLid(awakeOn: awakeOn, reason: "preference")
        }
        updateStatusMenuControls()
        settingsWindowController?.reloadText()
        log("preference keep_display_awake=\(enabled ? "on" : "off")")
    }

    private func setKeepHotspotAlive(_ enabled: Bool) {
        Preferences.keepHotspotAlive = enabled
        syncHotspotKeepAlive(awakeOn: currentAwakeState, reason: "preference")
        settingsWindowController?.reloadText()
        log("preference keep_hotspot_alive=\(enabled ? "on" : "off")")
    }

    /// Advance the auto-off timer and, if it has elapsed, turn awake mode off.
    /// Returns `true` when an auto-off was triggered this call.
    @discardableResult
    private func evaluateAutoOff(awakeOn: Bool, reason: String) -> Bool {
        let previousSource = sessionTimer.source
        let didFire = sessionTimer.evaluate(
            capsLockOn: awakeOn,
            defaultMinutes: Preferences.autoOffMinutes,
            now: Date()
        )
        if previousSource != sessionTimer.source { settingsWindowController?.reloadText() }
        if didFire {
            fireAutoOff(reason: reason)
        }
        return didFire
    }

    private func fireAutoOff(reason: String) {
        log("auto_off elapsed reason=\(reason)")
        isAwakeEnabled = false
        Preferences.awakeEnabled = false
        autoOffSleepCoordinator.recordCapsLockResult(.changed(to: false))
        apply(awakeOn: false, reason: "auto_off")
        updateStatusMenuControls()
        settingsWindowController?.reloadText()
    }

    private func setAutoOffMinutes(_ minutes: Int, preserveSessionOverride: Bool = false) {
        Preferences.autoOffMinutes = minutes
        if !preserveSessionOverride || sessionTimer.overrideSeconds == nil {
            sessionTimer.reset()
        }
        updateStatusMenuControls()
        settingsWindowController?.reloadText()
        log("preference auto_off_minutes=\(minutes)")

        pendingAutoOffPreferenceApplyWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingAutoOffPreferenceApplyWorkItem = nil
            self.applyCurrentAwakeState(reason: "preference")
        }
        pendingAutoOffPreferenceApplyWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: workItem)
    }

    private func restartAutoOff() {
        sessionTimer.restart(
            capsLockOn: currentAwakeState,
            defaultMinutes: Preferences.autoOffMinutes,
            now: Date()
        )
        log("auto_off restart")
        applyCurrentAwakeState(reason: "restart")
    }

    private func autoOffDisplayState() -> AutoOffDisplayState {
        let minutes = Preferences.autoOffMinutes
        guard currentAwakeState else {
            return .idle(minutes: minutes)
        }
        let seconds = sessionTimer.duration(defaultMinutes: minutes)
        guard seconds > 0 else { return .infinite }
        if let deadline = sessionTimer.deadline {
            return .counting(remaining: max(0, deadline.timeIntervalSinceNow))
        }
        return .counting(remaining: seconds)
    }

    private func updateStatusMenuControls() {
        let strings = AppStrings.current()
        let selectedMinutes = Preferences.autoOffMinutes
        let awakeOn = currentAwakeState

        toggleAwakeMenuItem?.title = awakeOn ? strings.menuAwakeOnTitle : strings.menuAwakeOffTitle
        toggleAwakeMenuItem?.state = awakeOn ? .on : .off

        autoOffStatusMenuItem?.title = AutoOffMenuFormatter.title(
            base: strings.autoOffTimer,
            turnsOffIn: strings.autoOffTurnsOffIn,
            state: autoOffDisplayState()
        )
        for item in autoOffPresetMenuItems {
            guard let minutes = item.representedObject as? Int else { continue }
            item.state = minutes == selectedMinutes ? .on : .off
        }
        autoOffCustomMenuItem?.title = AutoOffMenuFormatter.customTitle(
            base: strings.autoOffCustom,
            selectedMinutes: selectedMinutes
        ) + "…"
        autoOffCustomMenuItem?.state = selectedMinutes > 0
            && !AutoOffPreset.isQuickPick(selectedMinutes) ? .on : .off
        keepDisplayAwakeStatusMenuItem?.state = Preferences.keepDisplayAwake ? .on : .off
        lidLockMenuItem?.title = LidOpenLockText.current.title
        lidLockMenuItem?.state = Preferences.lockOnLidOpen ? .on : .off
        lidLockMenuItem?.isHidden = !Preferences.keepDisplayAwake

        iconStyleMenuItem?.title = strings.menuBarIconStyleTitle
        for styleItem in iconStyleSubmenuItems {
            guard let rawValue = styleItem.representedObject as? String,
                  let style = MenuBarIconStyle(rawValue: rawValue) else { continue }
            styleItem.title = style.displayName(for: Preferences.language)
            styleItem.state = (style == Preferences.menuBarIconStyle) ? .on : .off
        }
    }

    private func pollLidOpenLock() {
        let awake = currentAwakeState && lastAppliedState == true && failedSleepState == nil
        let eligible = Preferences.lockOnLidOpen && Preferences.keepDisplayAwake && awake
        lidOpenLockController.poll(
            closed: ClamshellStateReader.isClosed(),
            eligible: eligible,
            locked: ScreenLock.isLocked(),
            now: Date()
        )
    }

    private func installPollingMonitor() {
        pollingTimer?.invalidate()
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            self?.applyCurrentAwakeState(reason: "poll")
            self?.refreshSettingsHeaderStatus()
            self?.pollLidOpenLock()
        }
        timer.tolerance = 0.05
        pollingTimer = timer
        RunLoop.main.add(timer, forMode: .common)
        log("polling_ready interval_ms=250 tolerance_ms=50")
    }

    private func applyCurrentAwakeState(reason: String) {
        guard !isApplyingAwakeState else {
            return
        }
        isApplyingAwakeState = true
        defer { isApplyingAwakeState = false }

        if awakeControlState.isChanging {
            return
        }

        let awakeOn = currentAwakeState
        if evaluateAutoOff(awakeOn: awakeOn, reason: reason) {
            return
        }
        apply(awakeOn: awakeOn, reason: reason)
    }

    private func syncDisplayAwakeAssertion(
        awakeOn: Bool,
        sleepPreventionConfirmed: Bool,
        reason: String
    ) {
        let shouldHold = KeepDisplayAwakePolicy.shouldHoldAssertion(
            preferenceEnabled: Preferences.keepDisplayAwake,
            capsLockOn: awakeOn,
            sleepPreventionConfirmed: sleepPreventionConfirmed
        )
        if !shouldHold {
            syncClosedLidDisplayDimming(
                awakeOn: awakeOn,
                sleepPreventionConfirmed: sleepPreventionConfirmed,
                reason: reason
            )
        }

        let now = Date()
        if shouldHold != displayAwakeAssertion.isActive,
           now >= nextDisplayAwakeRetryAt {
            let succeeded = displayAwakeAssertion.setActive(shouldHold)
            nextDisplayAwakeRetryAt = succeeded
                ? .distantPast
                : now.addingTimeInterval(helperRetryInterval)
            log(
                "\(reason) display_awake_assertion=\(shouldHold ? "on" : "off")"
                    + " succeeded=\(succeeded ? "true" : "false")"
            )
        }

        if shouldHold {
            syncClosedLidDisplayDimming(
                awakeOn: awakeOn,
                sleepPreventionConfirmed: sleepPreventionConfirmed,
                reason: reason
            )
        }
    }

    private func syncHotspotKeepAlive(awakeOn: Bool, reason: String) {
        let shouldRun = MobileHotspotKeepAlivePolicy.shouldRun(
            preferenceEnabled: Preferences.keepHotspotAlive,
            capsLockOn: awakeOn
        )
        guard shouldRun != hotspotKeepAlive.isActive else { return }
        let succeeded = hotspotKeepAlive.setActive(shouldRun)
        log(
            "\(reason) hotspot_keepalive=\(shouldRun ? "on" : "off")"
                + " succeeded=\(succeeded ? "true" : "false")"
        )
    }

    private func restoreSavedDisplayBrightnessIfNeeded(reason: String) {
        guard closedLidDimmingController.isDimmed else { return }
        let restored = closedLidDimmingController.setDimmed(false)
        log("\(reason) built_in_display_crash_restore succeeded=\(restored ? "true" : "false")")
    }

    private func syncClosedLidDisplayDimming(
        awakeOn: Bool,
        sleepPreventionConfirmed: Bool,
        reason: String
    ) {
        let modeCanDim = Preferences.keepDisplayAwake
            && awakeOn
            && sleepPreventionConfirmed
            && displayAwakeAssertion.isActive
        let clamshellClosed = modeCanDim ? ClamshellStateReader.isClosed() : nil

        if modeCanDim, clamshellClosed == nil {
            if !hasLoggedMissingDimmingClamshellState {
                log("\(reason) clamshell_state_unavailable")
                hasLoggedMissingDimmingClamshellState = true
            }
        } else if clamshellClosed != nil {
            hasLoggedMissingDimmingClamshellState = false
        }

        let shouldDim = ClosedLidDisplayDimmingPolicy.shouldDim(
            keepDisplayAwake: Preferences.keepDisplayAwake,
            capsLockOn: awakeOn,
            sleepPreventionConfirmed: sleepPreventionConfirmed,
            displayAwakeAssertionActive: displayAwakeAssertion.isActive,
            clamshellClosed: clamshellClosed
        )
        guard shouldDim != closedLidDimmingController.isDimmed else { return }

        let now = Date()
        guard now >= nextClosedLidDimmingRetryAt else { return }
        let succeeded = closedLidDimmingController.setDimmed(shouldDim)
        nextClosedLidDimmingRetryAt = succeeded
            ? .distantPast
            : now.addingTimeInterval(helperRetryInterval)
        log(
            "\(reason) built_in_display=\(shouldDim ? "dimmed" : "restored")"
                + " succeeded=\(succeeded ? "true" : "false")"
        )
    }

    private func apply(awakeOn: Bool, reason: String) {
        if !awakeOn, closedLidDimmingController.isDimmed {
            syncClosedLidDisplayDimming(
                awakeOn: false,
                sleepPreventionConfirmed: false,
                reason: reason
            )
        }

        let now = Date()
        if failedSleepState == awakeOn, now < nextSleepStateRetryAt {
            return
        }

        if lastAppliedState == awakeOn {
            if failedSleepState == nil, now < nextSleepStateVerificationAt {
                syncDisplayAwakeAssertion(
                    awakeOn: awakeOn,
                    sleepPreventionConfirmed: true,
                    reason: reason
                )
                syncHotspotKeepAlive(awakeOn: awakeOn, reason: reason)
                evaluateDisplaySleepForClosedLid(awakeOn: awakeOn, reason: reason)
                return
            }

            guard let actualState = SleepStateReader.isDisabled() else {
                if !hasLoggedMissingSleepState {
                    log("\(reason) sleep_state_unavailable")
                    hasLoggedMissingSleepState = true
                }
                markSleepStateFailed(awakeOn, at: now)
                return
            }

            hasLoggedMissingSleepState = false
            if actualState == awakeOn {
                markSleepStateConfirmed(awakeOn, at: now, reason: reason)
                return
            }

            log("\(reason) sleep_state_drift expected=\(awakeOn ? "on" : "off") actual=\(actualState ? "on" : "off")")
        }

        let mode = awakeOn ? "on" : "off"
        let result = runHelper(mode)
        log("\(reason) awake=\(mode) helper_status=\(result.status) stdout=\(result.stdout) stderr=\(result.stderr)")

        guard result.status == 0 else {
            markSleepStateFailed(awakeOn, at: now, resetVerification: false)
            return
        }

        lastAppliedState = awakeOn
        let confirmedState = SleepStateReader.isDisabled()
        guard confirmedState == Optional(awakeOn) else {
            hasLoggedMissingSleepState = confirmedState == nil
            log("\(reason) sleep_state_confirmation_failed expected=\(mode) actual=\(confirmedState.map { $0 ? "on" : "off" } ?? "unknown")")
            markSleepStateFailed(awakeOn, at: now)
            return
        }

        markSleepStateConfirmed(awakeOn, at: now, reason: reason)
    }

    private func markSleepStateFailed(_ awakeOn: Bool, at now: Date, resetVerification: Bool = true) {
        failedSleepState = awakeOn
        nextSleepStateRetryAt = now.addingTimeInterval(helperRetryInterval)
        if resetVerification {
            nextSleepStateVerificationAt = nextSleepStateRetryAt
        }
        syncDisplayAwakeAssertion(
            awakeOn: awakeOn,
            sleepPreventionConfirmed: false,
            reason: "sleep_state_failed"
        )
        syncHotspotKeepAlive(awakeOn: awakeOn, reason: "sleep_state_failed")
        updateStatusError()
    }

    private func markSleepStateConfirmed(_ awakeOn: Bool, at now: Date, reason: String) {
        lastConfirmedSleepState = awakeOn
        hasLoggedMissingSleepState = false
        failedSleepState = nil
        nextSleepStateRetryAt = .distantPast
        nextSleepStateVerificationAt = now.addingTimeInterval(sleepStateVerificationInterval)
        syncStatusItemVisibility()
        syncDisplayAwakeAssertion(
            awakeOn: awakeOn,
            sleepPreventionConfirmed: true,
            reason: reason
        )
        syncHotspotKeepAlive(awakeOn: awakeOn, reason: reason)
        evaluateDisplaySleepForClosedLid(awakeOn: awakeOn, reason: reason)
        requestSystemSleepAfterAutoOffIfReady(awakeOn: awakeOn, reason: reason)
    }

    private func requestSystemSleepAfterAutoOffIfReady(awakeOn: Bool, reason: String) {
        let wasPending = autoOffSleepCoordinator.isPending
        let clamshellClosed = ClamshellStateReader.isClosed()
        if wasPending, awakeOn {
            log("\(reason) auto_off_sleep canceled=awake_on")
        } else if wasPending, clamshellClosed != true {
            log("\(reason) auto_off_sleep canceled=lid_not_closed")
        } else if wasPending {
            log("\(reason) auto_off_sleep requested")
        }

        guard let result = autoOffSleepCoordinator.requestSleepIfReady(
            capsLockOn: awakeOn, clamshellClosed: clamshellClosed
        ) else {
            return
        }

        log(
            "\(reason) auto_off_sleep status=\(result.status)"
                + " stdout=\(result.stdout) stderr=\(result.stderr)"
        )
    }

    private func evaluateDisplaySleepForClosedLid(awakeOn: Bool, reason: String) {
        guard !Preferences.keepDisplayAwake else {
            didRequestDisplaySleepForClosedLid = false
            nextDisplaySleepRetryAt = .distantPast
            return
        }

        guard awakeOn else {
            didRequestDisplaySleepForClosedLid = false
            nextDisplaySleepRetryAt = .distantPast
            return
        }

        guard let clamshellClosed = ClamshellStateReader.isClosed() else {
            didRequestDisplaySleepForClosedLid = false
            if !hasLoggedMissingClamshellState {
                log("\(reason) clamshell_state_unavailable")
                hasLoggedMissingClamshellState = true
            }
            return
        }
        hasLoggedMissingClamshellState = false

        guard clamshellClosed else {
            didRequestDisplaySleepForClosedLid = false
            nextDisplaySleepRetryAt = .distantPast
            return
        }

        let externalDisplayConnected = ExternalDisplayReader.isConnected()
        if externalDisplayConnected != nil {
            hasLoggedMissingDisplayState = false
        }
        guard DisplaySleepPolicy.shouldRequestDisplaySleep(
            keepDisplayAwake: Preferences.keepDisplayAwake,
            externalDisplayConnected: externalDisplayConnected
        ) else {
            didRequestDisplaySleepForClosedLid = false
            nextDisplaySleepRetryAt = .distantPast
            if externalDisplayConnected == nil, !hasLoggedMissingDisplayState {
                log("\(reason) external_display_state_unavailable")
                hasLoggedMissingDisplayState = true
            }
            return
        }

        guard !didRequestDisplaySleepForClosedLid else { return }
        let now = Date()
        guard now >= nextDisplaySleepRetryAt else { return }

        let result = runHelper(displaySleepHelperMode)
        log("\(reason) clamshell=closed display_sleep_status=\(result.status) stdout=\(result.stdout) stderr=\(result.stderr)")
        if result.status == 0 {
            didRequestDisplaySleepForClosedLid = true
            nextDisplaySleepRetryAt = .distantPast
        } else {
            nextDisplaySleepRetryAt = now.addingTimeInterval(helperRetryInterval)
        }
    }

    private func refreshSettingsHeaderStatus() {
        settingsHeaderStatus = SettingsHeaderStatus.resolve(
            confirmed: lastConfirmedSleepState,
            hasError: failedSleepState != nil,
            changing: awakeControlState.isChanging,
            previous: settingsHeaderStatus
        )
        settingsWindowController?.updateHeaderStatus(settingsHeaderStatus)
    }

    private func updateStatus(awakeOn: Bool) {
        refreshSettingsHeaderStatus()
        let strings = AppStrings.current()
        renderStatusButton(
            state: awakeOn ? .on : .off,
            accessibilityLabel: awakeOn ? strings.tooltipOn : strings.tooltipOff
        )
    }

    private func refreshStatus(awakeOn: Bool) {
        if failedSleepState == nil {
            updateStatus(awakeOn: awakeOn)
        } else {
            updateStatusError()
        }
    }

    private func updateStatusError() {
        refreshSettingsHeaderStatus()
        if statusItem == nil {
            installStatusItem()
        }
        renderStatusButton(
            state: .error,
            accessibilityLabel: AppStrings.current().tooltipError
        )
    }

    /// Updates the menu bar button only when the visual state, style, or
    /// accessibility label actually changes, and keeps `toolTip` nil so macOS
    /// never pops up stray gray tooltip bubbles over the desktop during remote
    /// desktop sessions or display reconfigurations.
    private func renderStatusButton(
        state: MenuBarIcon.State,
        accessibilityLabel: String
    ) {
        guard let button = statusItem?.button else { return }
        if button.toolTip != nil {
            button.toolTip = nil
        }
        let style = Preferences.menuBarIconStyle
        if let last = lastRenderedStatusButton,
           last.style == style,
           last.state == state,
           last.accessibilityLabel == accessibilityLabel {
            return
        }
        button.image = MenuBarIcon.make(style: style, state: state)
        button.setAccessibilityLabel(accessibilityLabel)
        lastRenderedStatusButton = (style, state, accessibilityLabel)
    }

    private func runHelper(_ mode: String) -> (status: Int32, stdout: String, stderr: String) {
        CommandRunner.run("/usr/bin/sudo", ["-n", helperPath, mode], timeout: 10)
    }

    private func installSignalHandlers() {
        signal(SIGINT, SIG_IGN)
        signal(SIGTERM, SIG_IGN)

        for signalNumber in [SIGINT, SIGTERM] {
            let source = DispatchSource.makeSignalSource(signal: signalNumber, queue: .main)
            source.setEventHandler { [weak self] in
                self?.isAwakeEnabled = false
                Preferences.awakeEnabled = false
                let result = self?.runHelper("off")
                self?.log(
                    "signal=\(signalNumber) restore_off helper_status=\(result?.status ?? -1) "
                        + "stdout=\(result?.stdout ?? "") stderr=\(result?.stderr ?? "")"
                )
                exit(0)
            }
            source.resume()
            signalSources.append(source)
        }
    }

    private func log(_ message: String) {
        let timestamp = ISO8601DateFormatter().string(from: Date())
        let line = "\(timestamp) \(message)\n"
        let url = URL(fileURLWithPath: logPath)
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        guard let data = line.data(using: .utf8) else { return }

        if FileManager.default.fileExists(atPath: logPath),
           let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            _ = try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: url)
        }
    }
}

// MARK: - Local CLI control
extension Capsomnia {
    private func startControlServer() {
        do {
            let server = try ControlServer(bundleIdentifier: appLabel) { [weak self] request, reply in
                guard let self else {
                    reply(ControlResponse(ok: false, error: "Capsomnia is shutting down."))
                    return
                }
                self.handleControl(request, reply: reply)
            }
            try server.start()
            controlServer = server
        } catch {
            log("cli_server failed=\(error.localizedDescription)")
        }
    }

    private func handleControl(_ request: ControlRequest, reply: @escaping (ControlResponse) -> Void) {
        guard request.version == 1 else {
            reply(ControlResponse(ok: false, error: "CLI/app protocol mismatch. Update both together."))
            return
        }
        let args = request.arguments
        func fail(_ message: String) { reply(ControlResponse(ok: false, error: message)) }
        func succeed(_ value: JSONValue) { reply(ControlResponse(ok: true, result: value)) }
        if args == ["status"] { succeed(controlStatus()); return }
        if args == ["doctor"] { succeed(controlDoctor()); return }
        if args == ["timer", "status"] { succeed(controlTimerStatus()); return }
        if args.count >= 2 && args[0...1] == ["settings", "get"] {
            let settings = controlSettings()
            if args.count == 2 { succeed(.object(settings)); return }
            if args.count == 3, let value = settings[args[2]] { succeed(.object([args[2]: value])); return }
            fail("Unknown setting. Run cpsm settings get."); return
        }
        guard !awakeControlState.isInFlight(.cli) && !awakeControlState.isInFlight(.autoOff) && !autoOffSleepCoordinator.isPending else {
            fail("A power operation is already in progress. Check status before trying again."); return
        }
        if args == ["on"] || args == ["off"] || args == ["toggle"] {
            let target = args[0] == "toggle" ? !currentAwakeState : args[0] == "on"
            requestControlState(target, reply: reply)
            return
        }
        if args.count == 3 && args[0...1] == ["timer", "set"] {
            guard let seconds = ControlInput.duration(args[2]) else {
                fail("Use a duration from 1s to 24h, for example 90m or 2h."); return
            }
            requestControlState(true, timerSeconds: seconds, reply: reply)
            return
        }
        if args == ["timer", "cancel"] {
            if currentAwakeState { sessionTimer.cancel() } else { sessionTimer.reset() }
            updateStatusMenuControls()
            settingsWindowController?.reloadText()
            succeed(controlTimerStatus()); return
        }
        if args == ["timer", "restart"] {
            guard currentAwakeState, sessionTimer.deadline != nil else {
                fail("There is no running timer. Use cpsm timer set <duration>."); return
            }
            restartAutoOff()
            settingsWindowController?.reloadText()
            succeed(controlTimerStatus()); return
        }
        if args.count == 4 && args[0...1] == ["settings", "set"] {
            do {
                try setControlSetting(args[2], value: args[3])
                settingsWindowController?.reloadText()
                succeed(.object([args[2]: controlSettings()[args[2]] ?? .null]))
            } catch { fail(error.localizedDescription) }
            return
        }
        fail("Unknown command. Run cpsm --help.")
    }

    private func requestControlState(
        _ target: Bool,
        timerSeconds: TimeInterval? = nil,
        reply: @escaping (ControlResponse) -> Void
    ) {
        guard awakeControlState.begin(.cli, target: target) else {
            reply(ControlResponse(ok: false, error: "A power operation is already in progress. Check status before trying again."))
            return
        }
        ExplicitAwakeCommand.run(
            target: target,
            setCapsLock: { [weak self] value, completion in
                self?.isAwakeEnabled = value
                Preferences.awakeEnabled = value
                completion(.changed(to: value))
            },
            synchronize: { value in
                if let timerSeconds {
                    self.sessionTimer.set(seconds: timerSeconds, now: Date())
                }
                _ = self.sessionTimer.evaluate(
                    capsLockOn: value, defaultMinutes: Preferences.autoOffMinutes, now: Date()
                )
                self.nextSleepStateRetryAt = .distantPast
                self.nextSleepStateVerificationAt = .distantPast
                self.apply(awakeOn: value, reason: "cli")
                return self.failedSleepState == nil && SleepStateReader.isDisabled() == value
            },
            readCapsLock: { self.currentAwakeState },
            sleep: { SystemSleepRequester.request() },
            completion: { result in
                self.awakeControlState.finish(.cli, failureState: (try? result.get()) == nil ? self.currentAwakeState : nil)
                self.refreshSettingsHeaderStatus()
                self.updateStatusMenuControls()
                self.settingsWindowController?.reloadText()
                switch result {
                case .success(let sleepRequested):
                    reply(ControlResponse(ok: true, result: self.controlStatus(sleepRequested: sleepRequested)))
                case .failure(let error):
                    reply(ControlResponse(ok: false, error: error.localizedDescription))
                }
            }
        )
    }

    private func controlStatus(sleepRequested: Bool = false) -> JSONValue {
        .object([
            "app_running": .bool(true),
            "app_version": .string(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "development"),
            "app_path": .string(Bundle.main.bundlePath),
            "awake_enabled": .bool(currentAwakeState),
            "caps_lock": .bool(currentAwakeState),
            "sleep_disabled": SleepStateReader.isDisabled().map(JSONValue.bool) ?? .null,
            "sleep_requested": .bool(sleepRequested),
            "timer": controlTimerStatus()
        ])
    }

    private func sessionTimerDescription() -> String? {
        guard sessionTimer.overrideSeconds != nil else { return nil }
        let cancelled = sessionTimer.overrideSeconds == 0
        switch Preferences.language {
        case .japanese:
            return cancelled
                ? "今回のタイマーは解除済みです。下の設定は次回オン時に適用されます。"
                : "CLIで設定した今回限りのタイマーです。下の保存済み設定は変更されません。"
        case .english:
            return cancelled
                ? "Timer cancelled for this session. Saved settings below apply next time."
                : "One-shot CLI timer. Your saved settings below are unchanged."
        case .french:
            return cancelled
                ? "Minuterie annulée pour cette session. Les réglages enregistrés ci-dessous s’appliqueront à la prochaine activation."
                : "Minuterie définie en ligne de commande pour cette session uniquement. Les réglages ci-dessous restent enregistrés."
        case .korean:
            return cancelled
                ? "이번 타이머는 취소되었습니다. 아래 저장된 설정은 다음에 적용됩니다."
                : "CLI로 설정한 일회성 타이머입니다. 아래 저장된 설정은 유지됩니다."
        case .simplifiedChinese:
            return cancelled
                ? "本次定时器已取消。下方保存的设置将在下次开启时应用。"
                : "CLI 设置的一次性定时器。下方保存的设置保持不变。"
        }
    }

    private func controlTimerStatus() -> JSONValue {
        let deadline = sessionTimer.deadline
        return .object([
            "active": .bool(deadline != nil),
            "source": .string(sessionTimer.source),
            "duration_seconds": .number(sessionTimer.duration(defaultMinutes: Preferences.autoOffMinutes)),
            "remaining_seconds": deadline.map { .number(max(0, $0.timeIntervalSinceNow)) } ?? .null,
            "deadline": deadline.map { .string(ISO8601DateFormatter().string(from: $0)) } ?? .null,
            "saved_minutes": .number(Double(Preferences.autoOffMinutes))
        ])
    }

    private func controlSettings() -> [String: JSONValue] {
        [
            "menu-bar-icon-style": .string(Preferences.menuBarIconStyle.rawValue),
            "language": .string(Preferences.language.rawValue),
            "launch-at-login": .bool(Preferences.launchAtLogin),
            "keep-display-awake": .bool(Preferences.keepDisplayAwake),
            "keep-hotspot-alive": .bool(Preferences.keepHotspotAlive),
            "auto-off-minutes": .number(Double(Preferences.autoOffMinutes))
        ]
    }

    private func setControlSetting(_ key: String, value: String) throws {
        if key == "language" {
            guard let language = AppLanguage(rawValue: value) else {
                throw ExplicitAwakeCommand.Failure("Language must be en, fr, ja, ko or zh-Hans.")
            }
            setLanguage(language)
            return
        }
        if key == "menu-bar-icon-style" {
            guard let style = MenuBarIconStyle(rawValue: value) else {
                throw ExplicitAwakeCommand.Failure("Icon style must be bolt, cup, sunMoon, eye or circle.")
            }
            setMenuBarIconStyle(style)
            return
        }
        if key == "auto-off-minutes" {
            guard let minutes = Int(value), (0...AutoOffPreset.maxCustomMinutes).contains(minutes) else {
                throw ExplicitAwakeCommand.Failure("auto-off-minutes must be 0...1440.")
            }
            setAutoOffMinutes(minutes, preserveSessionOverride: true)
            return
        }
        guard let enabled = ControlInput.boolean(value) else {
            throw ExplicitAwakeCommand.Failure("Use on/off or true/false for a boolean setting.")
        }
        switch key {
        case "launch-at-login": try setLaunchAtLogin(enabled)
        case "keep-display-awake": setKeepDisplayAwake(enabled)
        case "keep-hotspot-alive": setKeepHotspotAlive(enabled)
        default: throw ExplicitAwakeCommand.Failure("Unknown setting. Run cpsm settings get.")
        }
    }

    private func controlDoctor() -> JSONValue {
        let helperExists = FileManager.default.isExecutableFile(atPath: helperPath)
        let sleepDisabled = SleepStateReader.isDisabled()
        var issues: [JSONValue] = []
        if !helperExists { issues.append(.string("Privileged helper missing. Install the Capsomnia app package.")) }
        if sleepDisabled == nil { issues.append(.string("Sleep prevention state is unavailable.")) }
        if let sleepDisabled, currentAwakeState != sleepDisabled {
            issues.append(.string("Awake mode and sleep prevention are not synchronized."))
        }
        return .object([
            "healthy": .bool(issues.isEmpty), "issues": .array(issues),
            "helper_available": .bool(helperExists), "status": controlStatus(),
            "launch_agent_installed": .bool(FileManager.default.fileExists(atPath: "/Library/LaunchAgents/\(appLabel).plist") || FileManager.default.fileExists(atPath:
                FileManager.default.homeDirectoryForCurrentUser
                    .appendingPathComponent("Library/LaunchAgents/\(appLabel).plist").path))
        ])
    }
}
