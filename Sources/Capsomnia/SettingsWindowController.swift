import AppKit

enum SettingsPage {
    case initialPreferences
    case settings
    case advancedSettings
}

enum SettingsHeaderStatus {
    case on, off, error

    static func resolve(confirmed: Bool?, hasError: Bool, changing: Bool, previous: Self) -> Self {
        if changing { return previous }
        guard !hasError, let confirmed else { return .error }
        return confirmed ? .on : .off
    }
}

final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    private static let settingsContentWidth: CGFloat = 400
    private static let advancedContentWidth: CGFloat = 420

    private let headerIcon = NSImageView()
    private var headerStatus = SettingsHeaderStatus.error
    private let titleLabel = brandLabel(size: 21, weight: .bold, color: Brand.text)
    private let appHeader = NSStackView()
    private let advancedHeader = NSView()
    private let advancedTitleLabel = brandLabel(size: 20, weight: .bold, color: Brand.text)
    private let backButton = NSButton()

    private var explainerCard = NSView()
    private let explainerOnTitle = brandLabel(size: 13, weight: .semibold, color: Brand.text)
    private let explainerOnDesc = brandLabel(size: 12, color: Brand.textDim, wraps: true)
    private let explainerOffTitle = brandLabel(size: 13, weight: .semibold, color: Brand.text)
    private let explainerOffDesc = brandLabel(size: 12, color: Brand.textDim, wraps: true)

    private let preferencesHeading = brandLabel(size: 11, weight: .semibold, color: Brand.textFaint)

    private let awakeSwitchTitle = brandLabel(size: 14, weight: .semibold, color: Brand.text)
    private let awakeSwitchDesc = brandLabel(size: 12, color: Brand.textDim, wraps: true)
    private let awakeSwitchToggle = LEDToggle(isOn: Preferences.awakeEnabled)

    private let iconStyleTitle = brandLabel(size: 13, weight: .medium, color: Brand.text)
    private let iconStyleDesc = brandLabel(size: 12, color: Brand.textDim, wraps: true)
    private let iconStylePopUp = LanguagePopUpButton(
        items: MenuBarIconStyle.allCases.map { (title: $0.displayName(), value: $0.rawValue) },
        selected: Preferences.menuBarIconStyle.rawValue
    )

    private let languageTitle = brandLabel(size: 13, weight: .medium, color: Brand.text)
    private let languagePopUp = LanguagePopUpButton(
        items: AppLanguage.allCases.map { (title: $0.displayName, value: $0.rawValue) },
        selected: Preferences.language.rawValue
    )
    private let advancedSettingsButton = DisclosureButton()

    private let autoOffControl = AutoOffTimerControl(minutes: Preferences.autoOffMinutes)

    private let systemBehaviorHeading = brandLabel(
        size: 11,
        weight: .semibold,
        color: Brand.textFaint
    )
    private let openAtLoginTitle = brandLabel(size: 13, weight: .medium, color: Brand.text)
    private let openAtLoginDesc = brandLabel(size: 12, color: Brand.textDim, wraps: true)
    private let openAtLoginToggle = LEDToggle(isOn: Preferences.launchAtLogin)
    private let keepDisplayAwakeTitle = brandLabel(
        size: 13,
        weight: .medium,
        color: Brand.text
    )
    private let keepDisplayAwakeDesc = brandLabel(
        size: 12,
        color: Brand.textDim,
        wraps: true
    )
    private let keepDisplayAwakeToggle = LEDToggle(
        isOn: Preferences.keepDisplayAwake
    )
    private var lockSection = NSView()
    private let lidLockCheckbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let onLidOpenLockChange: (Bool) -> Void
    private let keepHotspotAliveTitle = brandLabel(
        size: 13,
        weight: .medium,
        color: Brand.text
    )
    private let keepHotspotAliveDesc = brandLabel(
        size: 12,
        color: Brand.textDim,
        wraps: true
    )
    private let keepHotspotAliveToggle = LEDToggle(
        isOn: Preferences.keepHotspotAlive
    )

    private let autoOffDescriptionProvider: () -> String?
    private let doneButton = LEDButton()

    private let rootStack = NSStackView()
    private let bodyStack = NSStackView()
    private var awakeCard = NSView()
    private var preferencesCard = NSView()
    private var keepDisplayAwakeCard = NSView()
    private var systemCard = NSView()
    private var autoOffCard = NSView()
    private var initialPreferencesLayoutConstraints: [NSLayoutConstraint] = []
    private var settingsLayoutConstraints: [NSLayoutConstraint] = []
    private var advancedSettingsLayoutConstraints: [NSLayoutConstraint] = []

    private let onAwakeEnabledChange: (Bool) -> Void
    private let awakeEnabledProvider: () -> Bool
    private let onMenuBarIconStyleChange: (MenuBarIconStyle) -> Void
    private let onLanguageChange: (AppLanguage) -> Void
    private let onLaunchAtLoginChange: (Bool) -> Void
    private let onKeepDisplayAwakeChange: (Bool) -> Void
    private let onKeepHotspotAliveChange: (Bool) -> Void
    private let onAutoOffMinutesChange: (Int) -> Void
    private let onAutoOffRestart: () -> Void
    private let autoOffDisplayProvider: () -> AutoOffDisplayState
    private let onFinishInitialSetup: () -> Void
    private var page: SettingsPage = .settings

    init(
        onAwakeEnabledChange: @escaping (Bool) -> Void = { _ in },
        awakeEnabledProvider: @escaping () -> Bool = { Preferences.awakeEnabled },
        onMenuBarIconStyleChange: @escaping (MenuBarIconStyle) -> Void = { _ in },
        onDedicatedCapsLockModeChange: @escaping (Bool) -> Void = { _ in },
        onShowMenuBarIconChange: @escaping (Bool) -> Void = { _ in },
        onLanguageChange: @escaping (AppLanguage) -> Void,
        onLaunchAtLoginChange: @escaping (Bool) -> Void,
        onKeepDisplayAwakeChange: @escaping (Bool) -> Void,
        onKeepHotspotAliveChange: @escaping (Bool) -> Void,
        onIgnoreExternalCapsLockOffWhileLidClosedChange: @escaping (Bool) -> Void = { _ in },
        onHideCapsLockIndicatorChange: @escaping (Bool) -> Void = { _ in },
        capsLockIndicatorStateProvider: @escaping () -> CapsLockIndicatorDisplayState = {
            CapsLockIndicatorDisplayState(hidden: false, restartPending: false)
        },
        onAutoOffMinutesChange: @escaping (Int) -> Void,
        onAutoOffRestart: @escaping () -> Void,
        autoOffDisplayProvider: @escaping () -> AutoOffDisplayState,
        onKeyboardShortcutChange: @escaping (KeyboardShortcut?) -> Bool = { _ in true },
        onKeyboardShortcutRecordingChange: @escaping (Bool) -> Void = { _ in },
        onAutomaticUpdateChecksChange: @escaping (Bool) -> Void = { _ in },
        onFinishInitialSetup: @escaping () -> Void,
        currentVersion: String = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0",
        onUpdate: @escaping (String) -> Void = { _ in },
        onReleaseNotes: @escaping (String) -> Void = { _ in },
        onToolsDownload: @escaping () -> Void = {},
        onSupport: @escaping () -> Void = {},
        autoOffDescriptionProvider: @escaping () -> String? = { nil },
        onLidOpenLockChange: @escaping (Bool) -> Void = { _ in }
    ) {
        self.onAwakeEnabledChange = onAwakeEnabledChange
        self.awakeEnabledProvider = awakeEnabledProvider
        self.onMenuBarIconStyleChange = onMenuBarIconStyleChange
        self.onLanguageChange = onLanguageChange
        self.onLaunchAtLoginChange = onLaunchAtLoginChange
        self.onKeepDisplayAwakeChange = onKeepDisplayAwakeChange
        self.onKeepHotspotAliveChange = onKeepHotspotAliveChange
        self.onAutoOffMinutesChange = onAutoOffMinutesChange
        self.onAutoOffRestart = onAutoOffRestart
        self.autoOffDisplayProvider = autoOffDisplayProvider
        self.onFinishInitialSetup = onFinishInitialSetup
        self.onLidOpenLockChange = onLidOpenLockChange
        self.autoOffDescriptionProvider = autoOffDescriptionProvider

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: Self.settingsContentWidth, height: 480),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.backgroundColor = Brand.bg
        window.appearance = NSAppearance(named: .darkAqua)
        window.standardWindowButton(.zoomButton)?.isHidden = true
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.center()

        super.init(window: window)

        window.delegate = self
        buildContent()
    }

    required init?(coder: NSCoder) {
        nil
    }

    func reloadText() {
        let strings = AppStrings.current()
        let isAwake = awakeEnabledProvider()

        let isInitialSetup = page == .initialPreferences
        let isAdvancedSettings = page == .advancedSettings
        if isInitialSetup {
            window?.title = strings.welcomeTitle
        } else if isAdvancedSettings {
            window?.title = strings.advancedSettings
        } else {
            window?.title = strings.settingsTitle
        }
        titleLabel.stringValue = isInitialSetup ? strings.welcomeTitle : "Capsomnia"
        advancedTitleLabel.stringValue = strings.advancedSettings
        updateBackButtonText(strings)

        explainerOnTitle.stringValue = strings.explainerOnTitle
        explainerOnDesc.stringValue = strings.explainerOnDesc
        explainerOffTitle.stringValue = strings.explainerOffTitle
        explainerOffDesc.stringValue = strings.explainerOffDesc

        awakeSwitchTitle.stringValue = strings.awakeSwitchTitle
        awakeSwitchDesc.stringValue = isAwake ? strings.awakeSwitchOnDesc : strings.awakeSwitchOffDesc
        awakeSwitchToggle.setAccessibilityLabel(strings.awakeSwitchTitle)

        let preferencesHeadingText = isInitialSetup
            ? strings.initialPreferencesHeading
            : strings.preferencesHeading
        preferencesHeading.stringValue = preferencesHeadingText.uppercased()

        iconStyleTitle.stringValue = strings.menuBarIconStyleTitle
        iconStyleDesc.stringValue = strings.menuBarIconStyleDesc
        iconStylePopUp.updateItems(
            MenuBarIconStyle.allCases.map {
                (title: $0.displayName(for: Preferences.language), value: $0.rawValue)
            },
            selected: Preferences.menuBarIconStyle.rawValue
        )
        iconStylePopUp.setAccessibilityLabel(strings.menuBarIconStyleTitle)

        languageTitle.stringValue = strings.language
        languagePopUp.setAccessibilityLabel(strings.language)
        updateAdvancedSettingsButtonText(strings)

        systemBehaviorHeading.stringValue = strings.systemBehavior.uppercased()
        let lockText = LidOpenLockText.current
        lidLockCheckbox.title = lockText.title
        lidLockCheckbox.setAccessibilityLabel(lockText.title)
        lidLockCheckbox.toolTip = lockText.description
        keepDisplayAwakeTitle.stringValue = strings.keepDisplayAwake
        keepDisplayAwakeDesc.stringValue = strings.keepDisplayAwakeDesc
        keepDisplayAwakeToggle.setAccessibilityLabel(strings.keepDisplayAwake)
        keepHotspotAliveTitle.stringValue = strings.keepHotspotAlive
        keepHotspotAliveDesc.stringValue = strings.keepHotspotAliveDesc
        keepHotspotAliveToggle.setAccessibilityLabel(strings.keepHotspotAlive)
        openAtLoginTitle.stringValue = strings.openAtLogin
        openAtLoginDesc.stringValue = strings.openAtLoginDesc
        openAtLoginToggle.setAccessibilityLabel(strings.openAtLogin)

        autoOffControl.setStrings(
            desc: autoOffDescriptionProvider() ?? strings.autoOffTimerDesc,
            off: strings.autoOffOff,
            custom: strings.autoOffCustom,
            turnsOffIn: strings.autoOffTurnsOffIn,
            hours: strings.autoOffHours,
            minutesUnit: strings.autoOffMinutesUnit,
            restart: strings.autoOffRestart
        )

        doneButton.title = isInitialSetup ? strings.getStarted : strings.done
        appHeader.isHidden = isAdvancedSettings

        updateValues()
        refreshHeaderIcon()
    }

    func updateHeaderStatus(_ status: SettingsHeaderStatus) {
        guard status != headerStatus else { return }
        headerStatus = status
        refreshHeaderIcon()
    }

    private func refreshHeaderIcon() {
        let strings = AppStrings.current()
        let description: String
        switch headerStatus {
        case .on:
            headerIcon.image = BrandIcon.make(diameter: 60)
            description = strings.tooltipOn
        case .off:
            headerIcon.image = BrandIcon.make(diameter: 60, color: NSColor(calibratedWhite: 0.58, alpha: 1), glow: false)
            description = strings.tooltipOff
        case .error:
            headerIcon.image = BrandIcon.make(diameter: 60, color: .systemRed, glow: false)
            description = strings.tooltipError
        }
        headerIcon.toolTip = description
        headerIcon.setAccessibilityLabel(description)
    }

    func updateAvailableVersion(_ version: String?) {}
    func updateToolsDownloading(_ downloading: Bool) {}
    func updateToolsMessage(_ message: String?) {}

    func show(page: SettingsPage) {
        let wasVisible = window?.isVisible == true
        self.page = page
        applyLayout()
        reloadText()
        resizeToFit()
        if !wasVisible {
            window?.center()
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        if page == .settings {
            autoOffControl.startDisplayUpdates()
        } else {
            autoOffControl.dismissCustomEditor()
            autoOffControl.stopDisplayUpdates()
        }
    }

    func windowWillClose(_ notification: Notification) {
        autoOffControl.dismissCustomEditor()
        autoOffControl.stopDisplayUpdates()
        guard page == .initialPreferences else { return }
        finishInitialSetup()
    }

    private func resizeToFit() {
        guard let window, let contentView = window.contentView else { return }
        let previousCenter = NSPoint(x: window.frame.midX, y: window.frame.midY)
        let width = page == .advancedSettings
            ? Self.advancedContentWidth
            : Self.settingsContentWidth
        let currentHeight = max(contentView.bounds.height, 1)
        window.setContentSize(NSSize(width: width, height: currentHeight))
        contentView.layoutSubtreeIfNeeded()
        let height = contentView.fittingSize.height
        window.setContentSize(NSSize(width: width, height: height))
        if window.isVisible {
            window.setFrameOrigin(NSPoint(
                x: previousCenter.x - window.frame.width / 2,
                y: previousCenter.y - window.frame.height / 2
            ))
        }
    }

    private func buildContent() {
        let contentView = NSView()
        contentView.wantsLayer = true
        contentView.layer?.backgroundColor = Brand.bg.cgColor

        headerIcon.image = BrandIcon.make(diameter: 60)
        headerIcon.translatesAutoresizingMaskIntoConstraints = false
        headerIcon.setContentHuggingPriority(.required, for: .horizontal)

        titleLabel.alignment = .center

        appHeader.addArrangedSubview(headerIcon)
        appHeader.addArrangedSubview(titleLabel)
        appHeader.orientation = .vertical
        appHeader.alignment = .centerX
        appHeader.spacing = 10
        appHeader.setCustomSpacing(14, after: headerIcon)
        appHeader.translatesAutoresizingMaskIntoConstraints = false

        explainerCard = buildExplainerCard()
        awakeCard = buildAwakeCard()
        preferencesCard = buildPreferencesCard()
        keepDisplayAwakeCard = buildKeepDisplayAwakeCard()
        systemCard = buildSystemCard()
        autoOffCard = buildAutoOffCard()
        configureAdvancedHeader()
        configureAdvancedSettingsButton()

        doneButton.onClick = { [weak self] in self?.done() }

        configureColumn(rootStack)
        configureColumn(bodyStack)
        bodyStack.distribution = .fill
        rootStack.detachesHiddenViews = true
        rootStack.addArrangedSubview(appHeader)
        rootStack.addArrangedSubview(bodyStack)
        rootStack.setCustomSpacing(20, after: appHeader)

        contentView.addSubview(rootStack)
        window?.contentView = contentView

        initialPreferencesLayoutConstraints = [
            explainerCard.widthAnchor.constraint(equalTo: bodyStack.widthAnchor),
            preferencesCard.widthAnchor.constraint(equalTo: bodyStack.widthAnchor),
            doneButton.widthAnchor.constraint(equalTo: bodyStack.widthAnchor)
        ]
        settingsLayoutConstraints = [
            awakeCard.widthAnchor.constraint(equalTo: bodyStack.widthAnchor),
            keepDisplayAwakeCard.widthAnchor.constraint(equalTo: bodyStack.widthAnchor),
            autoOffCard.widthAnchor.constraint(equalTo: bodyStack.widthAnchor),
            advancedSettingsButton.widthAnchor.constraint(equalTo: bodyStack.widthAnchor),
            doneButton.widthAnchor.constraint(equalTo: bodyStack.widthAnchor)
        ]
        advancedSettingsLayoutConstraints = [
            advancedHeader.widthAnchor.constraint(equalTo: bodyStack.widthAnchor),
            preferencesCard.widthAnchor.constraint(equalTo: bodyStack.widthAnchor),
            systemCard.widthAnchor.constraint(equalTo: bodyStack.widthAnchor)
        ]

        NSLayoutConstraint.activate([
            rootStack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 28),
            rootStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -28),
            rootStack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 28),
            rootStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -24),
            appHeader.widthAnchor.constraint(equalTo: rootStack.widthAnchor),
            bodyStack.widthAnchor.constraint(equalTo: rootStack.widthAnchor)
        ])

        applyLayout()
        reloadText()
    }

    private func applyLayout() {
        NSLayoutConstraint.deactivate(
            initialPreferencesLayoutConstraints
                + settingsLayoutConstraints
                + advancedSettingsLayoutConstraints
        )
        clearArrangedSubviews(bodyStack)

        switch page {
        case .initialPreferences:
            bodyStack.addArrangedSubview(explainerCard)
            bodyStack.addArrangedSubview(preferencesHeading)
            bodyStack.addArrangedSubview(preferencesCard)
            bodyStack.addArrangedSubview(doneButton)
            bodyStack.setCustomSpacing(8, after: preferencesHeading)
            NSLayoutConstraint.activate(initialPreferencesLayoutConstraints)

        case .settings:
            bodyStack.addArrangedSubview(awakeCard)
            bodyStack.addArrangedSubview(autoOffCard)
            bodyStack.addArrangedSubview(keepDisplayAwakeCard)
            bodyStack.addArrangedSubview(advancedSettingsButton)
            bodyStack.addArrangedSubview(doneButton)
            bodyStack.setCustomSpacing(16, after: awakeCard)
            bodyStack.setCustomSpacing(16, after: autoOffCard)
            bodyStack.setCustomSpacing(16, after: keepDisplayAwakeCard)
            bodyStack.setCustomSpacing(16, after: advancedSettingsButton)
            NSLayoutConstraint.activate(settingsLayoutConstraints)

        case .advancedSettings:
            bodyStack.addArrangedSubview(advancedHeader)
            bodyStack.addArrangedSubview(preferencesHeading)
            bodyStack.addArrangedSubview(preferencesCard)
            bodyStack.addArrangedSubview(systemBehaviorHeading)
            bodyStack.addArrangedSubview(systemCard)
            bodyStack.setCustomSpacing(20, after: advancedHeader)
            bodyStack.setCustomSpacing(8, after: preferencesHeading)
            bodyStack.setCustomSpacing(20, after: preferencesCard)
            bodyStack.setCustomSpacing(8, after: systemBehaviorHeading)
            NSLayoutConstraint.activate(advancedSettingsLayoutConstraints)
        }
    }

    private func configureColumn(_ stack: NSStackView) {
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
    }

    private func clearArrangedSubviews(_ stack: NSStackView) {
        for view in stack.arrangedSubviews {
            stack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
    }

    private func cardRows(_ rows: [NSView], spacing: CGFloat = 14) -> NSStackView {
        let stack = NSStackView(views: rows)
        configureColumn(stack)
        stack.spacing = spacing
        stack.detachesHiddenViews = true
        NSLayoutConstraint.activate(rows.map {
            $0.widthAnchor.constraint(equalTo: stack.widthAnchor)
        })
        return stack
    }

    private func settingsCard(
        _ content: NSView,
        insets: NSEdgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
    ) -> NSView {
        let card = brandCard()
        content.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: insets.left),
            content.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -insets.right),
            content.topAnchor.constraint(equalTo: card.topAnchor, constant: insets.top),
            content.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -insets.bottom)
        ])
        return card
    }

    private func buildExplainerCard() -> NSView {
        let onRow = explainerRow(dot: brandStatusDot(on: true), title: explainerOnTitle, desc: explainerOnDesc)
        let offRow = explainerRow(dot: brandStatusDot(on: false), title: explainerOffTitle, desc: explainerOffDesc)
        return settingsCard(cardRows([onRow, offRow]))
    }

    private func buildAwakeCard() -> NSView {
        awakeSwitchToggle.onToggle = { [weak self] enabled in
            self?.onAwakeEnabledChange(enabled)
            self?.reloadText()
        }
        let row = settingRow(
            title: awakeSwitchTitle,
            desc: awakeSwitchDesc,
            accessory: awakeSwitchToggle
        )
        return settingsCard(row, insets: NSEdgeInsets(top: 16, left: 18, bottom: 16, right: 18))
    }

    private func buildPreferencesCard() -> NSView {
        iconStylePopUp.onSelect = { [weak self] rawValue in
            guard let style = MenuBarIconStyle(rawValue: rawValue) else { return }
            self?.onMenuBarIconStyleChange(style)
        }
        languagePopUp.onSelect = { [weak self] rawValue in
            guard let language = AppLanguage(rawValue: rawValue) else { return }
            self?.onLanguageChange(language)
        }

        let iconStyleRow = settingRow(
            title: iconStyleTitle,
            desc: iconStyleDesc,
            accessory: iconStylePopUp
        )
        let languageRow = settingRow(title: languageTitle, desc: nil, accessory: languagePopUp)

        return settingsCard(cardRows([
            iconStyleRow,
            brandDivider(),
            languageRow
        ]))
    }

    /// A "title + optional description / accessory on the right" row.
    private func settingRow(title: NSTextField, desc: NSTextField?, accessory: NSView) -> NSView {
        let texts: NSView
        if let desc {
            let column = NSStackView(views: [title, desc])
            column.orientation = .vertical
            column.alignment = .leading
            column.spacing = 2
            texts = column
        } else {
            texts = title
        }
        texts.translatesAutoresizingMaskIntoConstraints = false
        texts.setContentHuggingPriority(.defaultLow, for: .horizontal)

        accessory.setContentHuggingPriority(.required, for: .horizontal)
        accessory.setContentCompressionResistancePriority(.required, for: .horizontal)

        let row = NSStackView(views: [texts, accessory])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.distribution = .fill
        row.spacing = 12
        row.translatesAutoresizingMaskIntoConstraints = false
        return row
    }

    private func explainerRow(dot: NSView, title: NSTextField, desc: NSTextField) -> NSView {
        let column = NSStackView(views: [title, desc])
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 2
        column.translatesAutoresizingMaskIntoConstraints = false

        let dotHolder = NSView()
        dotHolder.translatesAutoresizingMaskIntoConstraints = false
        dotHolder.addSubview(dot)
        NSLayoutConstraint.activate([
            dotHolder.widthAnchor.constraint(equalToConstant: 12),
            dot.topAnchor.constraint(equalTo: dotHolder.topAnchor, constant: 4),
            dot.leadingAnchor.constraint(equalTo: dotHolder.leadingAnchor),
            dot.bottomAnchor.constraint(lessThanOrEqualTo: dotHolder.bottomAnchor)
        ])

        let row = NSStackView(views: [dotHolder, column])
        row.orientation = .horizontal
        row.alignment = .top
        row.spacing = 12
        row.translatesAutoresizingMaskIntoConstraints = false
        return row
    }

    private func buildKeepDisplayAwakeCard() -> NSView {
        keepDisplayAwakeToggle.onToggle = { [weak self] enabled in
            self?.onKeepDisplayAwakeChange(enabled)
            self?.updateValues()
        }
        let displayRow = settingRow(
            title: keepDisplayAwakeTitle,
            desc: keepDisplayAwakeDesc,
            accessory: keepDisplayAwakeToggle
        )
        lidLockCheckbox.target = self
        lidLockCheckbox.action = #selector(changeLidOpenLock)
        lidLockCheckbox.font = .systemFont(ofSize: 12)
        lidLockCheckbox.contentTintColor = Brand.text
        lidLockCheckbox.translatesAutoresizingMaskIntoConstraints = false
        lockSection = NSView()
        lockSection.translatesAutoresizingMaskIntoConstraints = false
        lockSection.addSubview(lidLockCheckbox)
        NSLayoutConstraint.activate([
            lidLockCheckbox.leadingAnchor.constraint(equalTo: lockSection.leadingAnchor, constant: 12),
            lidLockCheckbox.trailingAnchor.constraint(lessThanOrEqualTo: lockSection.trailingAnchor),
            lidLockCheckbox.topAnchor.constraint(equalTo: lockSection.topAnchor),
            lidLockCheckbox.bottomAnchor.constraint(equalTo: lockSection.bottomAnchor)
        ])
        let stack = cardRows([displayRow, lockSection])
        lockSection.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        return settingsCard(stack, insets: NSEdgeInsets(top: 16, left: 18, bottom: 16, right: 18))
    }

    @objc private func changeLidOpenLock() {
        onLidOpenLockChange(lidLockCheckbox.state == .on)
        updateValues()
    }

    private func buildSystemCard() -> NSView {
        keepHotspotAliveToggle.onToggle = { [weak self] enabled in
            self?.onKeepHotspotAliveChange(enabled)
            self?.updateValues()
        }
        openAtLoginToggle.onToggle = { [weak self] enabled in
            self?.onLaunchAtLoginChange(enabled)
            self?.updateValues()
        }
        let hotspotRow = settingRow(
            title: keepHotspotAliveTitle,
            desc: keepHotspotAliveDesc,
            accessory: keepHotspotAliveToggle
        )
        let openAtLoginRow = settingRow(
            title: openAtLoginTitle,
            desc: openAtLoginDesc,
            accessory: openAtLoginToggle
        )
        let stack = cardRows([
            hotspotRow,
            brandDivider(),
            openAtLoginRow
        ])
        return settingsCard(stack, insets: NSEdgeInsets(top: 16, left: 18, bottom: 16, right: 18))
    }

    private func buildAutoOffCard() -> NSView {
        autoOffControl.onMinutesChange = { [weak self] minutes in
            self?.onAutoOffMinutesChange(minutes)
        }
        autoOffControl.displayProvider = autoOffDisplayProvider
        autoOffControl.onRestart = { [weak self] in
            self?.onAutoOffRestart()
        }

        return settingsCard(autoOffControl, insets: NSEdgeInsets(top: 14, left: 16, bottom: 14, right: 16))
    }

    private func updateValues() {
        let isAwake = awakeEnabledProvider()
        awakeSwitchToggle.setOn(isAwake)
        iconStylePopUp.setSelected(Preferences.menuBarIconStyle.rawValue)
        languagePopUp.setSelected(Preferences.language.rawValue)
        keepDisplayAwakeToggle.setOn(Preferences.keepDisplayAwake)
        lidLockCheckbox.state = Preferences.lockOnLidOpen ? .on : .off
        lidLockCheckbox.isEnabled = Preferences.keepDisplayAwake
        let wasHidden = lockSection.isHidden
        lockSection.isHidden = !Preferences.keepDisplayAwake
        if wasHidden != lockSection.isHidden, page == .settings, window?.isVisible == true { resizeToFit() }
        keepHotspotAliveToggle.setOn(Preferences.keepHotspotAlive)
        openAtLoginToggle.setOn(Preferences.launchAtLogin)
        autoOffControl.setMinutes(Preferences.autoOffMinutes)
    }

    private func configureAdvancedHeader() {
        advancedHeader.translatesAutoresizingMaskIntoConstraints = false

        backButton.translatesAutoresizingMaskIntoConstraints = false
        backButton.isBordered = false
        backButton.image = NSImage(
            systemSymbolName: "chevron.backward",
            accessibilityDescription: nil
        )
        backButton.imagePosition = .imageLeading
        backButton.contentTintColor = Brand.textDim
        backButton.font = .systemFont(ofSize: 13, weight: .medium)
        backButton.target = self
        backButton.action = #selector(showBasicSettings)
        backButton.focusRingType = .exterior

        advancedTitleLabel.alignment = .center
        advancedTitleLabel.translatesAutoresizingMaskIntoConstraints = false

        advancedHeader.addSubview(backButton)
        advancedHeader.addSubview(advancedTitleLabel)
        NSLayoutConstraint.activate([
            advancedHeader.heightAnchor.constraint(equalToConstant: 32),
            backButton.leadingAnchor.constraint(equalTo: advancedHeader.leadingAnchor),
            backButton.centerYAnchor.constraint(equalTo: advancedHeader.centerYAnchor),
            advancedTitleLabel.centerXAnchor.constraint(equalTo: advancedHeader.centerXAnchor),
            advancedTitleLabel.centerYAnchor.constraint(equalTo: advancedHeader.centerYAnchor),
            advancedTitleLabel.leadingAnchor.constraint(
                greaterThanOrEqualTo: backButton.trailingAnchor,
                constant: 16
            )
        ])
    }

    private func updateBackButtonText(_ strings: AppStrings) {
        backButton.attributedTitle = NSAttributedString(
            string: strings.settingsTitle,
            attributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: .medium),
                .foregroundColor: Brand.textDim
            ]
        )
        backButton.setAccessibilityLabel(strings.settingsTitle)
    }

    private func configureAdvancedSettingsButton() {
        advancedSettingsButton.onClick = { [weak self] in
            self?.showAdvancedSettings()
        }
    }

    private func updateAdvancedSettingsButtonText(_ strings: AppStrings) {
        advancedSettingsButton.setTitle(strings.advancedSettings)
    }

    func showAdvancedSettings() {
        show(page: .advancedSettings)
    }

    @objc private func showBasicSettings() {
        show(page: .settings)
    }

    private func finishInitialSetup() {
        page = .settings
        if let style = MenuBarIconStyle(rawValue: iconStylePopUp.selectedValue) {
            onMenuBarIconStyleChange(style)
        }
        if let language = AppLanguage(rawValue: languagePopUp.selectedValue) {
            onLanguageChange(language)
        }
        onFinishInitialSetup()
    }

    private func done() {
        if page == .initialPreferences {
            finishInitialSetup()
        }
        close()
    }
}
