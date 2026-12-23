import AppKit
import Combine
import SwiftUI
import OrbPaneCore

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settingsStore = AppSettingsStore()
    private let captureEngine = ScreenCaptureEngine()
    private let studioCanvasController = StudioCanvasWindowController()
    private var mainWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var aboutWindow: NSWindow?
    private var helpWindows: [HelpTopic: NSWindow] = [:]
    private var appearanceMenuItems: [AppearanceMode: NSMenuItem] = [:]
    private var statusItem: NSStatusItem?
    private var statusMenuHeaderItem: NSMenuItem?
    private var statusMenuPrimaryActionItem: NSMenuItem?
    private var menuBarTimerPillPanel: NSPanel?
    private var menuBarTimerPillHost: NSHostingView<MenuBarLiveTimerPillView>?
    private var statusCancellables = Set<AnyCancellable>()
    private var localShortcutMonitor: Any?
    private var globalShortcutMonitor: Any?

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        captureEngine.settingsStore = settingsStore
        applyAppearance(settingsStore.settings.appearanceMode)
        buildAlphabetizedMenuBar()
        setupMenuBarStatusWidget()
        installShortcutDispatchMonitors()
        showMainWindow()
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - macOS Menu Bar Status Widget (Displays Live Recording Duration)

    private func setupMenuBarStatusWidget() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = "com.crispvanelabs.orbpane.statusitem"
        item.isVisible = true

        let menu = NSMenu(title: "OrbPane")
        let header = NSMenuItem(title: "OrbPane — Ready", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        let primaryAction = NSMenuItem(title: "Start Recording", action: #selector(menuBarPrimaryAction), keyEquivalent: "")
        primaryAction.target = self
        menu.addItem(primaryAction)
        menu.addItem(.separator())

        let openMain = NSMenuItem(title: "Open OrbPane", action: #selector(showMainWindow), keyEquivalent: "")
        openMain.target = self
        menu.addItem(openMain)

        let openCanvas = NSMenuItem(title: "Open Studio Canvas", action: #selector(showStudioCanvasWindow), keyEquivalent: "")
        openCanvas.target = self
        menu.addItem(openCanvas)

        let openSettings = NSMenuItem(title: "Settings…", action: #selector(showSettingsWindow), keyEquivalent: "")
        openSettings.target = self
        menu.addItem(openSettings)

        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: "Quit OrbPane", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quitItem)

        item.menu = menu
        self.statusItem = item
        self.statusMenuHeaderItem = header
        self.statusMenuPrimaryActionItem = primaryAction

        captureEngine.extraExcludedWindowIDsProvider = { [weak self] in
            guard let num = self?.menuBarTimerPillPanel?.windowNumber, num > 0 else { return [] }
            return [CGWindowID(num)]
        }

        updateMenuBarStatusWidget()

        Publishers.CombineLatest3(
            captureEngine.$isRecording,
            captureEngine.$elapsedSeconds,
            captureEngine.$countdownSecondsRemaining
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] _, _, _ in
            self?.updateMenuBarStatusWidget()
        }
        .store(in: &statusCancellables)
    }

    private func updateMenuBarStatusWidget() {
        guard let item = statusItem, let button = item.button else { return }
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        button.font = font

        if let remaining = captureEngine.countdownSecondsRemaining {
            let img = NSImage(systemSymbolName: "timer", accessibilityDescription: "OrbPane Countdown")
            img?.isTemplate = true
            button.image = img
            button.imagePosition = .imageLeading
            button.title = " \(remaining)s"
            button.sizeToFit()
            button.toolTip = "OrbPane — Recording starts in \(remaining)s"
            statusMenuHeaderItem?.title = "Starting in \(remaining)s…"
            statusMenuPrimaryActionItem?.title = "Cancel Timer (\(remaining)s)"
            showMenuBarAlwaysOnWidget(timerLabel: "\(remaining)s", actionLabel: "Cancel Timer", state: .countdown)
        } else if captureEngine.isRecording {
            let duration = captureEngine.formattedElapsedTime
            if let base = NSImage(systemSymbolName: "record.circle.fill", accessibilityDescription: "OrbPane Recording") {
                let colored = base.withSymbolConfiguration(.init(paletteColors: [.systemRed])) ?? base
                colored.isTemplate = false
                button.image = colored
            }
            button.imagePosition = .imageLeading
            button.title = " \(duration)"
            button.sizeToFit()
            button.toolTip = "OrbPane — Recording (\(duration))"
            statusMenuHeaderItem?.title = "Recording — \(duration)"
            statusMenuPrimaryActionItem?.title = "Stop Recording (\(duration))"
            showMenuBarAlwaysOnWidget(timerLabel: duration, actionLabel: "Stop Recording", state: .recording)
        } else {
            let img = NSImage(systemSymbolName: "record.circle", accessibilityDescription: "OrbPane")
            img?.isTemplate = true
            button.image = img
            button.imagePosition = .imageOnly
            button.title = ""
            button.sizeToFit()
            button.toolTip = "OrbPane — Ready to Record"
            statusMenuHeaderItem?.title = "OrbPane — Ready"
            statusMenuPrimaryActionItem?.title = "Start Recording"
            showMenuBarAlwaysOnWidget(timerLabel: "00:00", actionLabel: "Start Recording", state: .idle)
        }
    }

    /// Always-on, uncaptured (`sharingType = .none`) macOS menu bar widget positioned cleanly in the
    /// top menu bar strip (clear of the MacBook Pro notch) displaying the live dynamic moving timer on
    /// the left and the single Start Recording / Stop Recording button immediately to its right.
    private func showMenuBarAlwaysOnWidget(
        timerLabel: String,
        actionLabel: String,
        state: MenuBarWidgetRecordingState
    ) {
        let view = MenuBarLiveTimerPillView(
            timerLabel: timerLabel,
            actionLabel: actionLabel,
            state: state,
            onAction: { [weak self] in
                self?.menuBarPrimaryAction()
            }
        )
        let host: NSHostingView<MenuBarLiveTimerPillView>
        if let existingHost = menuBarTimerPillHost {
            existingHost.rootView = view
            host = existingHost
        } else {
            host = NSHostingView(rootView: view)
        }
        let fitting = host.fittingSize
        let size = NSSize(width: max(188, ceil(fitting.width)), height: 24)
        let screen = NSScreen.main ?? NSScreen.screens.first
        let origin = Self.menuBarPillOrigin(for: size, on: screen)

        if let existing = menuBarTimerPillPanel {
            existing.setFrame(NSRect(origin: origin, size: size), display: true)
            if !existing.isVisible {
                existing.orderFrontRegardless()
            }
            return
        }

        let panel = NSPanel(
            contentRect: NSRect(origin: origin, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.sharingType = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.contentView = host
        panel.orderFrontRegardless()
        self.menuBarTimerPillHost = host
        self.menuBarTimerPillPanel = panel
    }

    private func hideMenuBarLiveTimerPill() {
        menuBarTimerPillPanel?.orderOut(nil)
        menuBarTimerPillPanel = nil
        menuBarTimerPillHost = nil
    }

    private static func menuBarPillOrigin(for size: NSSize, on screen: NSScreen?) -> CGPoint {
        guard let screen else { return CGPoint(x: 240, y: 874) }
        let menuBarHeight = max(24, screen.frame.maxY - screen.visibleFrame.maxY)
        let y = screen.frame.maxY - menuBarHeight + max(0, (menuBarHeight - size.height) / 2.0)
        // On notched MacBook Pros, place cleanly inside the right edge of auxiliaryTopLeftArea
        // (immediately left of the camera notch, completely unobstructed by right-side icons).
        if let leftSafe = screen.auxiliaryTopLeftArea, leftSafe.width > size.width + 60 {
            let x = leftSafe.maxX - size.width - 8
            return CGPoint(x: x, y: y)
        }
        // On non-notched displays, center cleanly in the top menu bar strip.
        return CGPoint(x: screen.frame.midX - size.width / 2.0, y: y)
    }

    @objc private func menuBarPrimaryAction() {
        if captureEngine.countdownSecondsRemaining != nil {
            captureEngine.cancelCountdown()
        } else if captureEngine.isRecording {
            Task { @MainActor in
                await captureEngine.stopRecording()
            }
        } else if captureEngine.startActiveCustomRegionIfPresented() {
            // Started Custom Region recording directly from the open Custom Region selector
            return
        } else if studioCanvasController.isVisible, let canvasWinID = studioCanvasController.windowID {
            Task { @MainActor in
                await captureEngine.startRecordingStudioCanvas(
                    windowID: canvasWinID,
                    settings: settingsStore.settings
                )
            }
        } else {
            Task { @MainActor in
                await captureEngine.startRecording(settings: settingsStore.settings)
            }
        }
    }

    private func installShortcutDispatchMonitors() {
        localShortcutMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if self?.handleMappedShortcut(event) == true {
                return nil
            }
            return event
        }
        if CGPreflightListenEventAccess() {
            globalShortcutMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
                Task { @MainActor [weak self] in
                    _ = self?.handleMappedShortcut(event)
                }
            }
        }
    }

    private func handleMappedShortcut(_ event: NSEvent) -> Bool {
        guard !ShortcutRecorderState.shared.isCapturing else { return false }
        var mods: KeystrokeModifiers = []
        if event.modifierFlags.contains(.control) { mods.insert(.control) }
        if event.modifierFlags.contains(.option)  { mods.insert(.option) }
        if event.modifierFlags.contains(.shift)   { mods.insert(.shift) }
        if event.modifierFlags.contains(.command) { mods.insert(.command) }

        guard let action = settingsStore.settings.shortcutMappings.actionMatching(
            keyCode: event.keyCode,
            modifiers: mods
        ) else {
            return false
        }

        switch action {
        case .startStopRecording:
            Task { @MainActor in
                if captureEngine.isRecording {
                    await captureEngine.stopRecording()
                } else {
                    await captureEngine.startRecording(settings: settingsStore.settings)
                }
            }
        case .selectCustomRegion:
            captureEngine.openRegionSelector(settingsStore: settingsStore)
        case .togglePiPBubble:
            settingsStore.settings.pipEnabled.toggle()
            Task { await captureEngine.syncPiPVisibility(settingsStore: settingsStore) }
            studioCanvasController.noteController.refreshExclusionAndFont?()
        case .toggleVirtualPointer:
            settingsStore.settings.virtualPointerEnabled.toggle()
            captureEngine.syncVirtualPointerStyle(from: settingsStore.settings)
        case .toggleKeystrokeHUD:
            settingsStore.settings.keystrokeHUDEnabled.toggle()
            captureEngine.syncKeystrokeHUDEnabled(
                settingsStore.settings.keystrokeHUDEnabled,
                fadeSeconds: settingsStore.settings.keystrokeHUDFadeSeconds
            )
        case .openStudioCanvas:
            showStudioCanvasWindow()
        case .notePagePrevious:
            studioCanvasController.noteController.pageUp()
        case .notePageNext:
            studioCanvasController.noteController.pageDown()
        }
        return true
    }

    /// Passes the macOS "Invisible Window" reopen test when clicking the Dock icon
    /// after closing the main window via the red X button.
    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            showMainWindow()
        } else if let mainWindow, !mainWindow.isVisible {
            showMainWindow()
        }
        return true
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    public func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }

    /// Quitting (⌘Q, Dock, log out, restart) during a recording must save it first: an MP4 without its
    /// final index cannot be played.
    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if captureEngine.countdownSecondsRemaining != nil {
            captureEngine.cancelCountdown()
        }
        guard captureEngine.needsFinalizationBeforeQuit else { return .terminateNow }
        Task { @MainActor in
            await captureEngine.finalizeForTermination()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    public func applicationWillTerminate(_ notification: Notification) {
        if let local = localShortcutMonitor {
            NSEvent.removeMonitor(local)
            localShortcutMonitor = nil
        }
        if let global = globalShortcutMonitor {
            NSEvent.removeMonitor(global)
            globalShortcutMonitor = nil
        }
        statusCancellables.removeAll()
        hideMenuBarLiveTimerPill()
        if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
        captureEngine.hidePiPBubble()
    }

    // MARK: - Window Management (Strictly Isolated — Help Never Spawns Duplicate Main Window)

    @objc public func showMainWindow() {
        if let existing = mainWindow {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let contentView = MainRecorderView(
            settingsStore: settingsStore,
            captureEngine: captureEngine,
            onOpenSettings: { [weak self] in self?.showSettingsWindow() },
            onOpenStudioCanvas: { [weak self] in self?.showStudioCanvasWindow() },
            onAppearanceChanged: { [weak self] mode in self?.applyAppearance(mode) }
        )

        let visibleFrame = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let targetWidth = min(1420, max(1080, visibleFrame.width - 32))
        let targetHeight = min(860, max(680, visibleFrame.height - 32))
        let originX = visibleFrame.origin.x + max(0, (visibleFrame.width - targetWidth) / 2.0)
        let originY = visibleFrame.origin.y + max(0, (visibleFrame.height - targetHeight) / 2.0)

        let window = NSWindow(
            contentRect: NSRect(x: originX, y: originY, width: targetWidth, height: targetHeight),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "OrbPane"
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: contentView)
        window.makeKeyAndOrderFront(nil)
        self.mainWindow = window
    }

    @objc public func showStudioCanvasWindow() {
        studioCanvasController.open(
            settingsStore: settingsStore,
            captureEngine: captureEngine,
            onOpenSettings: { [weak self] in self?.showSettingsWindow() }
        )
    }

    @objc public func showSettingsWindow() {
        if let existing = settingsWindow {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let contentView = SettingsWindowView(
            settingsStore: settingsStore,
            onAppearanceChanged: { [weak self] mode in self?.applyAppearance(mode) }
        )

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 420),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "OrbPane Settings"
        window.isReleasedWhenClosed = false
        window.center()
        window.contentView = NSHostingView(rootView: contentView)
        window.makeKeyAndOrderFront(nil)
        self.settingsWindow = window
    }

    @objc public func showAboutWindow() {
        if let existing = aboutWindow {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 200),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "About OrbPane"
        window.isReleasedWhenClosed = false
        window.center()
        window.contentView = NSHostingView(rootView: AboutOrbPaneWindowView())
        window.makeKeyAndOrderFront(nil)
        self.aboutWindow = window
    }

    @objc private func openHelpTopicMenuItem(_ sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String,
              let topic = HelpTopic(rawValue: rawValue) else {
            return
        }
        showHelpWindow(for: topic)
    }

    private func showHelpWindow(for topic: HelpTopic) {
        if let existing = helpWindows[topic] {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 380),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = topic.menuTitle
        window.isReleasedWhenClosed = false
        window.center()
        window.contentView = NSHostingView(rootView: HelpTopicWindowView(topic: topic))
        window.makeKeyAndOrderFront(nil)
        helpWindows[topic] = window
    }

    // MARK: - Appearance Switching

    @objc private func selectAppearanceModeMenuItem(_ sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String,
              let mode = AppearanceMode(rawValue: rawValue) else {
            return
        }
        settingsStore.settings.appearanceMode = mode
        applyAppearance(mode)
    }

    @objc private func resetAllDefaultsMenuItem(_ sender: NSMenuItem) {
        let previousSlotIDs = settingsStore.settings.captionKeySlots.map(\.id)
        settingsStore.resetToDefaults()
        // Delete Keychain items whose slot no longer exists, or they stay behind with no way to remove them.
        let remainingSlotIDs = Set(settingsStore.settings.captionKeySlots.map(\.id))
        for slotID in previousSlotIDs where !remainingSlotIDs.contains(slotID) {
            KeychainKeyStore.shared.deleteKey(for: slotID)
        }
        applyAppearance(settingsStore.settings.appearanceMode)
    }

    public func applyAppearance(_ mode: AppearanceMode) {
        switch mode {
        case .auto:
            NSApp.appearance = nil
        case .light:
            NSApp.appearance = NSAppearance(named: .aqua)
        case .dark:
            NSApp.appearance = NSAppearance(named: .darkAqua)
        }
        refreshAppearanceMenuTitles(activeMode: mode)
    }

    private func refreshAppearanceMenuTitles(activeMode: AppearanceMode) {
        for (mode, item) in appearanceMenuItems {
            let isActive = (mode == activeMode)
            item.title = ButtonTitleFormatter.format(mode.displayTitle, isActiveOrPressed: isActive)
            item.state = .off
        }
    }

    // MARK: - Alphabetized Menu Bar (OrbPane | Edit | File | Help | Settings | View | Window)

    private func buildAlphabetizedMenuBar() {
        let mainMenu = NSMenu()

        // 1. Mandatory OS App Menu: OrbPane (contains About OrbPane)
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu(title: "OrbPane")
        let aboutItem = NSMenuItem(title: "About OrbPane", action: #selector(showAboutWindow), keyEquivalent: "")
        aboutItem.target = self
        appMenu.addItem(aboutItem)
        appMenu.addItem(.separator())

        let appSettingsShortcut = NSMenuItem(title: "Settings…", action: #selector(showSettingsWindow), keyEquivalent: ",")
        appSettingsShortcut.target = self
        appMenu.addItem(appSettingsShortcut)
        appMenu.addItem(.separator())

        appMenu.addItem(NSMenuItem(title: "Hide OrbPane", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"))
        let hideOthers = NSMenuItem(title: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(hideOthers)
        appMenu.addItem(NSMenuItem(title: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: ""))
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: "Quit OrbPane", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // 2. Edit
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z"))
        editMenu.addItem(NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "Z"))
        editMenu.addItem(.separator())
        editMenu.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        editMenu.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        editMenu.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        editMenu.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        // 3. File
        let fileMenuItem = NSMenuItem()
        let fileMenu = NSMenu(title: "File")
        let showMainFileItem = NSMenuItem(title: "Show Main Window", action: #selector(showMainWindow), keyEquivalent: "0")
        showMainFileItem.target = self
        fileMenu.addItem(showMainFileItem)
        fileMenu.addItem(.separator())
        fileMenu.addItem(NSMenuItem(title: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        fileMenuItem.submenu = fileMenu
        mainMenu.addItem(fileMenuItem)

        // 4. Help (macOS attaches "Search Help" box fixed at top; topics sorted alphabetically below)
        let helpMenuItem = NSMenuItem()
        let helpMenu = NSMenu(title: "Help")
        for topic in HelpTopic.sortedMenuTopics {
            let item = NSMenuItem(
                title: topic.menuTitle,
                action: #selector(openHelpTopicMenuItem(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = topic.rawValue
            helpMenu.addItem(item)
        }
        helpMenuItem.submenu = helpMenu
        mainMenu.addItem(helpMenuItem)
        NSApp.helpMenu = helpMenu

        // 5. Settings (single top-level instance on same menu bar row as Help)
        let settingsMenuItem = NSMenuItem()
        let settingsMenu = NSMenu(title: "Settings")
        let appearanceSubmenuItem = NSMenuItem(title: "Switch Light/Dark modes", action: nil, keyEquivalent: "")
        let appearanceSubmenu = NSMenu(title: "Switch Light/Dark modes")
        appearanceMenuItems.removeAll()
        for mode in AppearanceMode.allCases {
            let modeItem = NSMenuItem(
                title: mode.displayTitle,
                action: #selector(selectAppearanceModeMenuItem(_:)),
                keyEquivalent: ""
            )
            modeItem.target = self
            modeItem.representedObject = mode.rawValue
            appearanceSubmenu.addItem(modeItem)
            appearanceMenuItems[mode] = modeItem
        }

        appearanceSubmenuItem.submenu = appearanceSubmenu
        settingsMenu.addItem(appearanceSubmenuItem)
        settingsMenu.addItem(.separator())

        let openSettingsItem = NSMenuItem(title: "Open Settings Window…", action: #selector(showSettingsWindow), keyEquivalent: "")
        openSettingsItem.target = self
        settingsMenu.addItem(openSettingsItem)

        let resetDefaultsItem = NSMenuItem(title: "Reset All Defaults", action: #selector(resetAllDefaultsMenuItem(_:)), keyEquivalent: "")
        resetDefaultsItem.target = self
        settingsMenu.addItem(resetDefaultsItem)
        settingsMenuItem.submenu = settingsMenu
        mainMenu.addItem(settingsMenuItem)

        // 6. View
        let viewMenuItem = NSMenuItem()
        let viewMenu = NSMenu(title: "View")
        viewMenu.addItem(NSMenuItem(title: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f"))
        viewMenuItem.submenu = viewMenu
        mainMenu.addItem(viewMenuItem)

        // 7. Window
        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(NSMenuItem(title: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"))
        windowMenu.addItem(NSMenuItem(title: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: ""))
        windowMenu.addItem(.separator())
        let showMainWindowItem = NSMenuItem(title: "Show Main Window", action: #selector(showMainWindow), keyEquivalent: "")
        showMainWindowItem.target = self
        windowMenu.addItem(showMainWindowItem)
        windowMenu.addItem(.separator())
        windowMenu.addItem(NSMenuItem(title: "Bring All to Front", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: ""))
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)
        NSApp.windowsMenu = windowMenu

        NSApp.mainMenu = mainMenu
        refreshAppearanceMenuTitles(activeMode: settingsStore.settings.appearanceMode)
    }
}

private enum MenuBarWidgetRecordingState {
    case idle
    case countdown
    case recording
}

private struct MenuBarLiveTimerPillView: View {
    let timerLabel: String
    let actionLabel: String
    let state: MenuBarWidgetRecordingState
    let onAction: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            HStack(spacing: 4) {
                Circle()
                    .fill(state == .recording ? Color.red : Color.white)
                    .frame(width: 7, height: 7)
                Text(timerLabel)
                    .font(.system(size: 11.5, weight: .bold).monospacedDigit())
                    .foregroundStyle(Color.white)
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.leading, 8)

            Button(action: onAction) {
                Text(actionLabel)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Color.black)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2.5)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.white)
                    )
            }
            .buttonStyle(.plain)
            .padding(.trailing, 3)
            .padding(.vertical, 2)
        }
        .background(
            Capsule(style: .continuous)
                .fill(Color.black.opacity(0.94))
                .overlay(
                    Capsule(style: .continuous)
                        .stroke(Color.white.opacity(0.85), lineWidth: 1)
                )
        )
        .help("OrbPane Menu Bar Widget — \(actionLabel)")
    }
}
