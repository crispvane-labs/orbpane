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
/// - When Input Monitoring permission is granted, attaches a passive `.listenOnly` CGEventTap
///   (catching system shortcuts like ⌘⇧4, ⌘Space, ⌘C, ⌘V across all apps) with automatic fallback
///   to `NSEvent.addGlobalMonitorForEvents(matching: .keyDown)`.
/// - Never forwards plain typing or secure-field input (see `KeystrokePrivacyFilter`).
/// - Strictly ephemeral in-memory; never writes or logs keystrokes to disk.
@MainActor
public final class DualChannelKeystrokeMonitor: KeystrokeMonitorProtocol {
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var eventTap: CFMachPort?
    private var eventTapSource: CFRunLoopSource?
    private var callback: (@MainActor ([String]) -> Void)?
    private var lastEmittedTokens: [String] = []
    private var lastEmittedTime: TimeInterval = 0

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
            if !installPassiveEventTap() {
                globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
                    Task { @MainActor [weak self] in
                        self?.handleEvent(event)
                    }
                }
            }
        }
    }

    public func stop() {
        if let source = eventTapSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            eventTapSource = nil
        }
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
            eventTap = nil
        }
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

    private func installPassiveEventTap() -> Bool {
        let mask: CGEventMask = (1 << CGEventType.keyDown.rawValue)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let tapCallback: CGEventTapCallBack = { _, type, cgEvent, userInfo in
            guard let userInfo else { return Unmanaged.passUnretained(cgEvent) }
            let monitor = Unmanaged<DualChannelKeystrokeMonitor>.fromOpaque(userInfo).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                Task { @MainActor in
                    if let tap = monitor.eventTap {
                        CGEvent.tapEnable(tap: tap, enable: true)
                    }
                }
                return Unmanaged.passUnretained(cgEvent)
            }
            if type == .keyDown, let nsEvent = NSEvent(cgEvent: cgEvent) {
                let keyCode = nsEvent.keyCode
                let chars = nsEvent.charactersIgnoringModifiers
                let flags = nsEvent.modifierFlags
                Task { @MainActor in
                    monitor.handleKeyDown(keyCode: keyCode, charactersIgnoringModifiers: chars, modifierFlags: flags)
                }
            }
            return Unmanaged.passUnretained(cgEvent)
        }

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: tapCallback,
            userInfo: refcon
        ) else {
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.eventTap = tap
        self.eventTapSource = source
        return true
    }

    private func handleEvent(_ event: NSEvent) {
        handleKeyDown(
            keyCode: event.keyCode,
            charactersIgnoringModifiers: event.charactersIgnoringModifiers,
            modifierFlags: event.modifierFlags
        )
    }

    private func handleKeyDown(
        keyCode: UInt16,
        charactersIgnoringModifiers: String?,
        modifierFlags: NSEvent.ModifierFlags
    ) {
        var mods: KeystrokeModifiers = []
        if modifierFlags.contains(.control) { mods.insert(.control) }
        if modifierFlags.contains(.option)  { mods.insert(.option) }
        if modifierFlags.contains(.shift)   { mods.insert(.shift) }
        if modifierFlags.contains(.command) { mods.insert(.command) }

        guard KeystrokePrivacyFilter.mayDisplay(
            keyCode: keyCode,
            modifiers: mods,
            isSecureInputActive: IsSecureEventInputEnabled()
        ) else { return }

        let tokens = KeystrokeFormatter.formatTokens(
            keyCode: keyCode,
            charactersIgnoringModifiers: charactersIgnoringModifiers,
            modifiers: mods
        )
        guard !tokens.isEmpty else { return }

        let now = Date().timeIntervalSinceReferenceDate
        if tokens == lastEmittedTokens && (now - lastEmittedTime) < 0.03 {
            return
        }
        lastEmittedTokens = tokens
        lastEmittedTime = now
        callback?(tokens)
    }
}
