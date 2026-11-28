import AppKit
import XCTest
@testable import Capsomnia

@MainActor
final class SettingsWindowControllerTests: XCTestCase {
    func testHeaderRetainsPreviousStatusUntilAChangeFinishes() {
        XCTAssertEqual(SettingsHeaderStatus.resolve(confirmed: false, hasError: false, changing: true, previous: .on), .on)
        XCTAssertEqual(SettingsHeaderStatus.resolve(confirmed: true, hasError: false, changing: true, previous: .off), .off)
        XCTAssertEqual(SettingsHeaderStatus.resolve(confirmed: nil, hasError: true, changing: true, previous: .on), .on)
        XCTAssertEqual(SettingsHeaderStatus.resolve(confirmed: true, hasError: false, changing: false, previous: .off), .on)
        XCTAssertEqual(SettingsHeaderStatus.resolve(confirmed: false, hasError: false, changing: false, previous: .on), .off)
        XCTAssertEqual(SettingsHeaderStatus.resolve(confirmed: true, hasError: true, changing: false, previous: .on), .error)
        XCTAssertEqual(SettingsHeaderStatus.resolve(confirmed: nil, hasError: false, changing: false, previous: .off), .error)
    }

    func testHeaderChangesColorWithoutChangingLayoutAndOnlyOnGlows() throws {
        _ = NSApplication.shared
        let controller = makeController()
        defer { controller.close() }
        controller.show(page: .settings)
        let content = try XCTUnwrap(controller.window?.contentView)
        let header = try XCTUnwrap((descendants(of: content) as [NSImageView]).first {
            $0.image?.size == NSSize(width: 60, height: 60)
        })
        let originalSize = content.bounds.size
        for status in [SettingsHeaderStatus.on, .off, .error] {
            controller.updateHeaderStatus(status)
            content.layoutSubtreeIfNeeded()
            XCTAssertEqual(content.bounds.size, originalSize)
            let image = try XCTUnwrap(header.image)
            let pixels = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation)))
            let center = try XCTUnwrap(pixels.colorAt(x: pixels.pixelsWide / 2, y: pixels.pixelsHigh / 2)?.usingColorSpace(.deviceRGB))
            let halo = try XCTUnwrap(pixels.colorAt(x: pixels.pixelsWide / 2, y: pixels.pixelsHigh / 6))
            switch status {
            case .on:
                XCTAssertGreaterThan(center.greenComponent, center.redComponent)
                XCTAssertGreaterThan(halo.alphaComponent, 0)
                XCTAssertEqual(header.toolTip, AppStrings.current().tooltipOn)
            case .off:
                XCTAssertEqual(center.redComponent, center.greenComponent, accuracy: 0.01)
                XCTAssertEqual(halo.alphaComponent, 0, accuracy: 0.01)
                XCTAssertEqual(header.toolTip, AppStrings.current().tooltipOff)
            case .error:
                XCTAssertGreaterThan(center.redComponent, center.greenComponent)
                XCTAssertEqual(halo.alphaComponent, 0, accuracy: 0.01)
                XCTAssertEqual(header.toolTip, AppStrings.current().tooltipError)
            }
            controller.updateHeaderStatus(status)
            XCTAssertTrue(header.image === image, "Polling the same state must not redraw the icon")
        }
    }

    func testMainWindowAwakeToggleReportsChangeAndUpdatesDescription() throws {
        let previousLanguage = Preferences.language
        Preferences.language = .simplifiedChinese
        defer { Preferences.language = previousLanguage }
        let strings = AppStrings.current()

        _ = NSApplication.shared
        var isAwake = false
        var toggledStates: [Bool] = []
        let controller = makeController(
            onAwakeEnabledChange: { enabled in
                isAwake = enabled
                toggledStates.append(enabled)
            },
            awakeEnabledProvider: { isAwake }
        )
        defer { controller.close() }

        controller.show(page: .settings)
        let contentView = try XCTUnwrap(controller.window?.contentView)
        contentView.layoutSubtreeIfNeeded()

        let awakeToggle = try XCTUnwrap(
            view(in: contentView, accessibilityLabel: strings.awakeSwitchTitle) as? LEDToggle
        )
        XCTAssertFalse(awakeToggle.isOn)

        XCTAssertTrue(awakeToggle.accessibilityPerformPress())
        XCTAssertEqual(toggledStates, [true])
        XCTAssertTrue(awakeToggle.isOn)

        let renderedText = Set(
            (visibleDescendants(of: contentView) as [NSTextField]).map(\.stringValue)
        )
        XCTAssertTrue(renderedText.contains(strings.awakeSwitchTitle))
        XCTAssertTrue(renderedText.contains(strings.awakeSwitchOnDesc))
    }

    func testMenuBarIconStylesProduceUniformSizeImages() {
        for style in MenuBarIconStyle.allCases {
            let onImage = MenuBarIcon.make(style: style, state: .on)
            let offImage = MenuBarIcon.make(style: style, state: .off)
            let errorImage = MenuBarIcon.make(style: style, state: .error)
            XCTAssertEqual(onImage.size, NSSize(width: 18, height: 18))
            XCTAssertEqual(offImage.size, NSSize(width: 18, height: 18))
            XCTAssertEqual(errorImage.size, NSSize(width: 18, height: 18))
        }
    }

    func testJapaneseInitialSetupAndAdvancedSettings() throws {
        let previousLanguage = Preferences.language
        Preferences.language = .japanese
        defer { Preferences.language = previousLanguage }
        let strings = AppStrings.localized(for: .japanese)

        _ = NSApplication.shared
        let controller = makeController()
        defer { controller.close() }

        controller.show(page: .initialPreferences)
        let contentView = try XCTUnwrap(controller.window?.contentView)
        contentView.layoutSubtreeIfNeeded()

        var renderedText = Set(
            (visibleDescendants(of: contentView) as [NSTextField]).map(\.stringValue)
        )
        XCTAssertTrue(renderedText.contains(strings.initialPreferencesHeading.uppercased()))
        XCTAssertTrue(renderedText.contains(strings.menuBarIconStyleTitle))
        XCTAssertTrue(renderedText.contains(strings.language))
        XCTAssertFalse(renderedText.contains(strings.openAtLogin))

        controller.show(page: .settings)
        contentView.layoutSubtreeIfNeeded()

        renderedText = Set(
            (visibleDescendants(of: contentView) as [NSTextField]).map(\.stringValue)
        )
        XCTAssertTrue(renderedText.contains(strings.keepDisplayAwake))
        XCTAssertFalse(renderedText.contains(strings.openAtLogin))
        let visibleButtons: [DisclosureButton] = visibleDescendants(of: contentView)
        XCTAssertTrue(
            visibleButtons.contains {
                $0.accessibilityLabel() == strings.advancedSettings
            }
        )
        let advancedSettingsButton = try XCTUnwrap(visibleButtons.first)
        XCTAssertTrue(advancedSettingsButton.accessibilityPerformPress())
        XCTAssertEqual(controller.window?.title, strings.advancedSettings)

        renderedText = Set(
            (visibleDescendants(of: contentView) as [NSTextField]).map(\.stringValue)
        )
        XCTAssertTrue(renderedText.contains(strings.menuBarIconStyleTitle))
        XCTAssertTrue(renderedText.contains(strings.keepHotspotAlive))
        XCTAssertTrue(renderedText.contains(strings.openAtLogin))
    }

    func testKoreanSettingsRenderWithinTheWindow() throws {
        let previousLanguage = Preferences.language
        Preferences.language = .korean
        defer { Preferences.language = previousLanguage }
        let strings = AppStrings.localized(for: .korean)

        _ = NSApplication.shared
        let controller = makeController()
        let contentView = try XCTUnwrap(controller.window?.contentView)
        contentView.layoutSubtreeIfNeeded()

        let labels: [NSTextField] = descendants(of: contentView)
        let renderedText = Set(labels.map(\.stringValue))

        for expected in [
            strings.keepDisplayAwake,
            strings.advancedSettings,
            strings.done
        ] {
            XCTAssertTrue(renderedText.contains(expected), "Missing rendered text: \(expected)")
        }

        for label in labels where !label.stringValue.isEmpty {
            let frame = label.convert(label.bounds, to: contentView)
            XCTAssertGreaterThanOrEqual(frame.minX, -1, "\(label.stringValue) starts outside the window")
            XCTAssertLessThanOrEqual(
                frame.maxX,
                contentView.bounds.maxX + 1,
                "\(label.stringValue) extends outside the window"
            )
        }
    }

    func testLanguagePopUpReflectsSavedLanguageAndTracksSelection() throws {
        let previousLanguage = Preferences.language
        defer { Preferences.language = previousLanguage }

        _ = NSApplication.shared
        for initialLanguage in [AppLanguage.english, .japanese, .french] {
            Preferences.language = initialLanguage
            let controller = makeController()
            defer { controller.close() }
            controller.show(page: .initialPreferences)
            let contentView = try XCTUnwrap(controller.window?.contentView)
            let popUps: [LanguagePopUpButton] = descendants(of: contentView)
            let languagePopUp = try XCTUnwrap(popUps.first { $0.itemTitles.contains("English") })

            XCTAssertEqual(languagePopUp.itemTitles, ["English", "日本語", "简体中文", "한국어", "Français"])
            XCTAssertEqual(languagePopUp.selectedValue, initialLanguage.rawValue)

            languagePopUp.setSelected(AppLanguage.french.rawValue)

            XCTAssertEqual(languagePopUp.selectedValue, AppLanguage.french.rawValue)
            XCTAssertEqual(languagePopUp.titleOfSelectedItem, AppLanguage.french.displayName)
        }
    }

    func testAutoOffCustomEditorDoesNotResizeOrShiftTheSettingsWindow() throws {
        let previousLanguage = Preferences.language
        let previousMinutes = Preferences.autoOffMinutes
        Preferences.language = .english
        Preferences.autoOffMinutes = 60
        defer {
            Preferences.language = previousLanguage
            Preferences.autoOffMinutes = previousMinutes
        }
        let strings = AppStrings.localized(for: .english)

        _ = NSApplication.shared
        let controller = makeController(
            autoOffDisplayProvider: { .counting(remaining: 45 * 60) }
        )
        defer { controller.close() }

        controller.show(page: .settings)
        let contentView = try XCTUnwrap(controller.window?.contentView)
        contentView.layoutSubtreeIfNeeded()

        let timerControl: AutoOffTimerControl = try XCTUnwrap(descendants(of: contentView).first)
        let customChip = try XCTUnwrap(
            view(in: contentView, accessibilityLabel: strings.autoOffCustom)
        )
        let displaySettingTitle = try XCTUnwrap(
            visibleDescendants(of: contentView).first {
                $0.stringValue == strings.keepDisplayAwake
            } as NSTextField?
        )
        let originalContentSize = contentView.bounds.size
        let originalDisplaySettingFrame = displaySettingTitle.convert(
            displaySettingTitle.bounds,
            to: contentView
        )

        XCTAssertTrue(customChip.accessibilityPerformPress())
        contentView.layoutSubtreeIfNeeded()

        XCTAssertTrue(timerControl.isCustomEditorVisible)
        XCTAssertEqual(contentView.bounds.size, originalContentSize)
        XCTAssertEqual(
            displaySettingTitle.convert(displaySettingTitle.bounds, to: contentView),
            originalDisplaySettingFrame
        )
    }

    func testReselectingCurrentAutoOffDurationDoesNotReportAChange() throws {
        let previousLanguage = Preferences.language
        let previousMinutes = Preferences.autoOffMinutes
        Preferences.language = .english
        Preferences.autoOffMinutes = 60
        defer {
            Preferences.language = previousLanguage
            Preferences.autoOffMinutes = previousMinutes
        }

        var reportedMinutes: [Int] = []
        _ = NSApplication.shared
        let controller = makeController(
            onAutoOffMinutesChange: { reportedMinutes.append($0) }
        )
        defer { controller.close() }

        controller.show(page: .settings)
        let contentView = try XCTUnwrap(controller.window?.contentView)
        contentView.layoutSubtreeIfNeeded()
        let selectedPreset = try XCTUnwrap(
            view(
                in: contentView,
                accessibilityLabel: AutoOffFormatter.durationLabel(minutes: 60)
            )
        )

        XCTAssertTrue(selectedPreset.accessibilityPerformPress())
        XCTAssertTrue(reportedMinutes.isEmpty)
    }

    func testTogglingCurrentCustomAutoOffEditorDoesNotReportAChange() throws {
        let previousLanguage = Preferences.language
        let previousMinutes = Preferences.autoOffMinutes
        Preferences.language = .english
        Preferences.autoOffMinutes = 45
        defer {
            Preferences.language = previousLanguage
            Preferences.autoOffMinutes = previousMinutes
        }

        var reportedMinutes: [Int] = []
        _ = NSApplication.shared
        let controller = makeController(
            onAutoOffMinutesChange: { reportedMinutes.append($0) }
        )
        defer { controller.close() }

        controller.show(page: .settings)
        let contentView = try XCTUnwrap(controller.window?.contentView)
        contentView.layoutSubtreeIfNeeded()
        let customChip = try XCTUnwrap(
            view(
                in: contentView,
                accessibilityLabel: AppStrings.localized(for: .english).autoOffCustom
            )
        )

        XCTAssertTrue(customChip.accessibilityPerformPress())
        XCTAssertTrue(customChip.accessibilityPerformPress())
        XCTAssertTrue(reportedMinutes.isEmpty)
    }

    func testRestartButtonShownWhenTimerIsSetAndHiddenWhenOff() throws {
        let previousLanguage = Preferences.language
        let previousMinutes = Preferences.autoOffMinutes
        Preferences.language = .english
        defer {
            Preferences.language = previousLanguage
            Preferences.autoOffMinutes = previousMinutes
        }
        let restartLabel = AppStrings.localized(for: .english).autoOffRestart
        _ = NSApplication.shared

        Preferences.autoOffMinutes = 45
        let onController = makeController()
        defer { onController.close() }
        onController.show(page: .settings)
        let onContent = try XCTUnwrap(onController.window?.contentView)
        onContent.layoutSubtreeIfNeeded()
        let shown = try XCTUnwrap(view(in: onContent, accessibilityLabel: restartLabel))
        XCTAssertFalse(shown.isHidden, "Restart icon should be available when a timer is set")

        Preferences.autoOffMinutes = 0
        let offController = makeController()
        defer { offController.close() }
        offController.show(page: .settings)
        let offContent = try XCTUnwrap(offController.window?.contentView)
        offContent.layoutSubtreeIfNeeded()
        let hidden = try XCTUnwrap(view(in: offContent, accessibilityLabel: restartLabel))
        XCTAssertTrue(hidden.isHidden, "Restart icon should be hidden when the timer is Off")
    }

    private func view(in view: NSView, accessibilityLabel: String) -> NSView? {
        let all: [NSView] = descendants(of: view)
        return all.first { $0.accessibilityLabel() == accessibilityLabel }
    }

    private func makeController(
        onAwakeEnabledChange: @escaping (Bool) -> Void = { _ in },
        awakeEnabledProvider: @escaping () -> Bool = { false },
        onMenuBarIconStyleChange: @escaping (MenuBarIconStyle) -> Void = { _ in },
        onAutoOffMinutesChange: @escaping (Int) -> Void = { _ in },
        autoOffDisplayProvider: @escaping () -> AutoOffDisplayState = { .idle(minutes: 0) }
    ) -> SettingsWindowController {
        SettingsWindowController(
            onAwakeEnabledChange: onAwakeEnabledChange,
            awakeEnabledProvider: awakeEnabledProvider,
            onMenuBarIconStyleChange: onMenuBarIconStyleChange,
            onLanguageChange: { _ in },
            onLaunchAtLoginChange: { _ in },
            onKeepDisplayAwakeChange: { _ in },
            onKeepHotspotAliveChange: { _ in },
            onAutoOffMinutesChange: onAutoOffMinutesChange,
            onAutoOffRestart: {},
            autoOffDisplayProvider: autoOffDisplayProvider,
            onFinishInitialSetup: {},
            currentVersion: "4.0.0"
        )
    }

    private func descendants<T: NSView>(of view: NSView) -> [T] {
        view.subviews.flatMap { child -> [T] in
            let current = (child as? T).map { [$0] } ?? []
            return current + descendants(of: child)
        }
    }

    private func visibleDescendants<T: NSView>(of view: NSView) -> [T] {
        view.subviews.flatMap { child -> [T] in
            guard !child.isHidden else { return [] }
            let current = (child as? T).map { [$0] } ?? []
            return current + visibleDescendants(of: child)
        }
    }
}
