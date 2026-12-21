import AppKit
import SwiftUI
import OrbPaneCore

@MainActor
public enum AppRelauncher {
    /// Cleanly relaunches the current OrbPane.app bundle (e.g. after updating macOS Privacy / Input Monitoring permissions).
    public static func relaunchCurrentApp() {
        let bundlePath = Bundle.main.bundleURL.path
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/sh")
        proc.arguments = ["-c", "sleep 0.6; /usr/bin/open -n \"\(bundlePath)\""]
        try? proc.run()
        NSApp.terminate(nil)
    }
}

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
    private var localShortcutMonitor: Any?
    private var globalShortcutMonitor: Any?

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        applyAppearance(settingsStore.settings.appearanceMode)
        buildAlphabetizedMenuBar()
        installShortcutDispatchMonitors()
        showMainWindow()
        NSApp.activate(ignoringOtherApps: true)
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
            captureEngine.syncPiPConfig(from: settingsStore.settings)
            if settingsStore.settings.pipEnabled && !captureEngine.pipEngine.isRunning {
                Task { await captureEngine.pipEngine.start() }
            }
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

    public func applicationWillTerminate(_ notification: Notification) {
        if let local = localShortcutMonitor {
            NSEvent.removeMonitor(local)
            localShortcutMonitor = nil
        }
        if let global = globalShortcutMonitor {
            NSEvent.removeMonitor(global)
            globalShortcutMonitor = nil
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

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 820, height: 620),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "OrbPane"
        window.isReleasedWhenClosed = false
        window.center()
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

    @objc private func resetAppearanceModeMenuItem(_ sender: NSMenuItem) {
        settingsStore.settings.appearanceMode = .auto
        applyAppearance(.auto)
    }

    @objc private func resetAllDefaultsMenuItem(_ sender: NSMenuItem) {
        settingsStore.resetToDefaults()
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
        appearanceSubmenu.addItem(.separator())
        let resetAppearanceItem = NSMenuItem(
            title: "Reset",
            action: #selector(resetAppearanceModeMenuItem(_:)),
            keyEquivalent: ""
        )
        resetAppearanceItem.target = self
        appearanceSubmenu.addItem(resetAppearanceItem)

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
