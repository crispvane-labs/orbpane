import Foundation
import AppKit
import CoreGraphics
import Carbon.HIToolbox
import OrbPaneCore

@MainActor
public protocol KeystrokeMonitorProtocol: AnyObject {
    var hasGlobalAccess: Bool { get }
    func start(onTokens: @escaping @MainActor ([String]) -> Void)
    func stop()
}

/// Dual-channel safe keystroke monitor:
/// - Always captures local OrbPane keydowns.
/// - Also attaches a global NSEvent monitor when Input Monitoring permission is granted
///   (Direct Notarized channel or approved MAS Input Monitoring).
/// - Never forwards plain typing or secure-field input (see `KeystrokePrivacyFilter`).
/// - Strictly ephemeral in-memory; never writes or logs keystrokes to disk.
@MainActor
public final class DualChannelKeystrokeMonitor: KeystrokeMonitorProtocol {
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var callback: (@MainActor ([String]) -> Void)?

    public init() {}

    public var hasGlobalAccess: Bool {
        CGPreflightListenEventAccess()
    }

    public func requestGlobalAccessIfNeeded() -> Bool {
        if CGPreflightListenEventAccess() {
            return true
        }
        return CGRequestListenEventAccess()
    }

    public func openInputMonitoringSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
            NSWorkspace.shared.open(url)
        }
    }

    public func start(onTokens: @escaping @MainActor ([String]) -> Void) {
        stop()
        self.callback = onTokens

        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handleEvent(event)
            return event
        }

        if CGPreflightListenEventAccess() {
            globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
                Task { @MainActor [weak self] in
                    self?.handleEvent(event)
                }
            }
        }
    }

    public func stop() {
        if let g = globalMonitor {
            NSEvent.removeMonitor(g)
            globalMonitor = nil
        }
        if let l = localMonitor {
            NSEvent.removeMonitor(l)
            localMonitor = nil
        }
        callback = nil
    }

    private func handleEvent(_ event: NSEvent) {
        var mods: KeystrokeModifiers = []
        if event.modifierFlags.contains(.control) { mods.insert(.control) }
        if event.modifierFlags.contains(.option)  { mods.insert(.option) }
        if event.modifierFlags.contains(.shift)   { mods.insert(.shift) }
        if event.modifierFlags.contains(.command) { mods.insert(.command) }

        guard KeystrokePrivacyFilter.mayDisplay(
            keyCode: event.keyCode,
            modifiers: mods,
            isSecureInputActive: IsSecureEventInputEnabled()
        ) else { return }

        let tokens = KeystrokeFormatter.formatTokens(
            keyCode: event.keyCode,
            charactersIgnoringModifiers: event.charactersIgnoringModifiers,
            modifiers: mods
        )
        guard !tokens.isEmpty else { return }
        callback?(tokens)
    }
}
