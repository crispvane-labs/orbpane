import Foundation

public enum OrbPaneShortcutAction: String, Codable, CaseIterable, Identifiable, Sendable {
    case startStopRecording
    case selectCustomRegion
    case togglePiPBubble
    case toggleVirtualPointer
    case toggleKeystrokeHUD
    case openStudioCanvas

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .startStopRecording: return "Start / Stop Recording"
        case .selectCustomRegion: return "Select Custom Region"
        case .togglePiPBubble: return "Toggle PiP Webcam Bubble"
        case .toggleVirtualPointer: return "Toggle Virtual Mouse Pointer"
        case .toggleKeystrokeHUD: return "Toggle 2s Keystroke HUD"
        case .openStudioCanvas: return "Open Studio Canvas"
        }
    }
}

public struct ShortcutBinding: Codable, Equatable, Hashable, Sendable {
    public let keyCode: UInt16
    public let keyLabel: String
    public let modifierRawValue: UInt

    public init(keyCode: UInt16, keyLabel: String, modifiers: KeystrokeModifiers) {
        self.keyCode = keyCode
        self.keyLabel = keyLabel.uppercased()
        self.modifierRawValue = modifiers.rawValue
    }

    public var modifiers: KeystrokeModifiers {
        KeystrokeModifiers(rawValue: modifierRawValue)
    }

    public var formattedDisplay: String {
        var parts: [String] = []
        if modifiers.contains(.control) { parts.append("⌃") }
        if modifiers.contains(.option)  { parts.append("⌥") }
        if modifiers.contains(.shift)   { parts.append("⇧") }
        if modifiers.contains(.command) { parts.append("⌘") }
        parts.append(keyLabel)
        return parts.joined(separator: " ")
    }

    public func matches(keyCode: UInt16, modifiers: KeystrokeModifiers) -> Bool {
        self.keyCode == keyCode && self.modifierRawValue == modifiers.rawValue
    }
}

public struct ShortcutMappingTable: Codable, Equatable, Sendable {
    public var bindings: [String: ShortcutBinding]

    public init(bindings: [String: ShortcutBinding] = ShortcutMappingTable.defaultBindings) {
        self.bindings = bindings
    }

    public static var defaultBindings: [String: ShortcutBinding] {
        let cmdShift: KeystrokeModifiers = [.command, .shift]
        return [
            OrbPaneShortcutAction.startStopRecording.rawValue: ShortcutBinding(keyCode: 15, keyLabel: "R", modifiers: cmdShift),
            OrbPaneShortcutAction.selectCustomRegion.rawValue: ShortcutBinding(keyCode: 21, keyLabel: "4", modifiers: cmdShift),
            OrbPaneShortcutAction.togglePiPBubble.rawValue: ShortcutBinding(keyCode: 35, keyLabel: "P", modifiers: cmdShift),
            OrbPaneShortcutAction.toggleVirtualPointer.rawValue: ShortcutBinding(keyCode: 46, keyLabel: "M", modifiers: cmdShift),
            OrbPaneShortcutAction.toggleKeystrokeHUD.rawValue: ShortcutBinding(keyCode: 40, keyLabel: "K", modifiers: cmdShift),
            OrbPaneShortcutAction.openStudioCanvas.rawValue: ShortcutBinding(keyCode: 8, keyLabel: "C", modifiers: cmdShift)
        ]
    }

    public func binding(for action: OrbPaneShortcutAction) -> ShortcutBinding? {
        bindings[action.rawValue]
    }

    /// Assigns `binding` to `action`, automatically clearing any conflicting assignment
    /// on another action so every shortcut maps unambiguously to at most one action.
    @discardableResult
    public mutating func assign(_ binding: ShortcutBinding, to action: OrbPaneShortcutAction) -> OrbPaneShortcutAction? {
        var displaced: OrbPaneShortcutAction?
        for (rawKey, existing) in bindings where rawKey != action.rawValue && existing == binding {
            bindings.removeValue(forKey: rawKey)
            displaced = OrbPaneShortcutAction(rawValue: rawKey)
        }
        bindings[action.rawValue] = binding
        return displaced
    }

    public mutating func clear(action: OrbPaneShortcutAction) {
        bindings.removeValue(forKey: action.rawValue)
    }

    public mutating func resetToDefaults() {
        bindings = Self.defaultBindings
    }

    public func actionMatching(keyCode: UInt16, modifiers: KeystrokeModifiers) -> OrbPaneShortcutAction? {
        guard !modifiers.isEmpty else { return nil }
        for action in OrbPaneShortcutAction.allCases {
            if let b = bindings[action.rawValue], b.matches(keyCode: keyCode, modifiers: modifiers) {
                return action
            }
        }
        return nil
    }
}
