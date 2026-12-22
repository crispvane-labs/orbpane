import Foundation

public struct KeystrokeModifiers: OptionSet, Hashable, Sendable {
    public let rawValue: UInt

    public init(rawValue: UInt) {
        self.rawValue = rawValue
    }

    public static let control = KeystrokeModifiers(rawValue: 1 << 0)
    public static let option  = KeystrokeModifiers(rawValue: 1 << 1)
    public static let shift   = KeystrokeModifiers(rawValue: 1 << 2)
    public static let command = KeystrokeModifiers(rawValue: 1 << 3)
}

public enum KeystrokeFormatter {
    /// Formats pressed modifier flags + key code/characters into clean, contrasting
    /// macOS keycap tokens in canonical Apple order: ⌃ ⌥ ⇧ ⌘ + Key.
    public static func formatTokens(
        keyCode: UInt16,
        charactersIgnoringModifiers: String?,
        modifiers: KeystrokeModifiers
    ) -> [String] {
        var tokens: [String] = []
        if modifiers.contains(.control) { tokens.append("⌃") }
        if modifiers.contains(.option)  { tokens.append("⌥") }
        if modifiers.contains(.shift)   { tokens.append("⇧") }
        if modifiers.contains(.command) { tokens.append("⌘") }

        if let keyLabel = keyName(for: keyCode, characters: charactersIgnoringModifiers) {
            tokens.append(keyLabel)
        }
        return tokens
    }

    private static func keyName(for keyCode: UInt16, characters: String?) -> String? {
        // Map physical macOS virtual keyCodes directly to unshifted keycap labels first.
        // On macOS, `NSEvent.charactersIgnoringModifiers` still applies Shift to number/punctuation
        // keys (e.g. ⌘⇧4 -> "$", ⌘⇧7 -> "&"), so physical keyCode lookup ensures exact labels.
        switch keyCode {
        // Special keys
        case 36, 76: return "↵"
        case 48: return "⇥"
        case 49: return "Space"
        case 51: return "⌫"
        case 53: return "Esc"
        case 115: return "Home"
        case 116: return "PgUp"
        case 117: return "⌦"
        case 119: return "End"
        case 121: return "PgDn"
        case 123: return "←"
        case 124: return "→"
        case 125: return "↓"
        case 126: return "↑"
        // Function keys
        case 122: return "F1"
        case 120: return "F2"
        case 99: return "F3"
        case 118: return "F4"
        case 96: return "F5"
        case 97: return "F6"
        case 98: return "F7"
        case 100: return "F8"
        case 101: return "F9"
        case 109: return "F10"
        case 103: return "F11"
        case 111: return "F12"
        // Number row (unshifted digits — prevents ⌘⇧4 showing "$" or ⌘⇧7 showing "&")
        case 18: return "1"
        case 19: return "2"
        case 20: return "3"
        case 21: return "4"
        case 23: return "5"
        case 22: return "6"
        case 26: return "7"
        case 28: return "8"
        case 25: return "9"
        case 29: return "0"
        // Numpad digits
        case 82: return "0"
        case 83: return "1"
        case 84: return "2"
        case 85: return "3"
        case 86: return "4"
        case 87: return "5"
        case 88: return "6"
        case 89: return "7"
        case 91: return "8"
        case 92: return "9"
        // Standard ANSI punctuation (unshifted)
        case 27: return "-"
        case 24: return "="
        case 33: return "["
        case 30: return "]"
        case 42: return "\\"
        case 41: return ";"
        case 39: return "'"
        case 43: return ","
        case 47: return "."
        case 44: return "/"
        case 50: return "`"
        // Standard ANSI letters A–Z
        case 0: return "A"
        case 11: return "B"
        case 8: return "C"
        case 2: return "D"
        case 14: return "E"
        case 3: return "F"
        case 5: return "G"
        case 4: return "H"
        case 34: return "I"
        case 38: return "J"
        case 40: return "K"
        case 37: return "L"
        case 46: return "M"
        case 45: return "N"
        case 31: return "O"
        case 35: return "P"
        case 12: return "Q"
        case 15: return "R"
        case 1: return "S"
        case 17: return "T"
        case 32: return "U"
        case 9: return "V"
        case 13: return "W"
        case 7: return "X"
        case 16: return "Y"
        case 6: return "Z"
        default:
            guard let chars = characters?.trimmingCharacters(in: .controlCharacters),
                  !chars.isEmpty else {
                return nil
            }
            if chars == " " {
                return "Space"
            }
            return chars.uppercased()
        }
    }
}

/// Decides which key presses may be shown, and therefore burned into the recording.
/// Plain typing (letters, digits, symbols, also with ⇧ or ⌥) is never shown: it can be a password,
/// an API key or a private message. Shortcuts with ⌘ or ⌃ and non-text keys are shown.
public enum KeystrokePrivacyFilter {
    private static let nonTextKeyCodes: Set<UInt16> = [
        36, 76, 48, 51, 53, 117,            // Return, Enter, Tab, Delete, Esc, Forward Delete
        123, 124, 125, 126,                 // Arrows
        115, 116, 119, 121,                 // Home, Page Up, End, Page Down
        122, 120, 99, 118, 96, 97, 98, 100, // F1–F8
        101, 109, 103, 111                  // F9–F12
    ]

    public static func mayDisplay(
        keyCode: UInt16,
        modifiers: KeystrokeModifiers,
        isSecureInputActive: Bool
    ) -> Bool {
        guard !isSecureInputActive else { return false }
        if modifiers.contains(.command) || modifiers.contains(.control) { return true }
        return nonTextKeyCodes.contains(keyCode)
    }
}

public struct KeystrokeBadge: Equatable, Sendable {
    public let tokens: [String]
    public let appearedAt: TimeInterval
    public let duration: TimeInterval

    public init(tokens: [String], appearedAt: TimeInterval, duration: TimeInterval = 2.0) {
        self.tokens = tokens
        self.appearedAt = appearedAt
        self.duration = max(duration, 0.5)
    }

    /// Returns crisp 1.0 opacity for the first 75% of the duration (e.g. 0.0s–1.5s),
    /// then smoothly fades to 0.0 over the final 25% (e.g. 1.5s–2.0s), reaching 0.0 at >= 2.0s.
    public func opacity(at now: TimeInterval) -> Double {
        let elapsed = now - appearedAt
        if elapsed < 0 || elapsed >= duration {
            return 0.0
        }
        let fadeStart = duration * 0.75
        if elapsed <= fadeStart {
            return 1.0
        }
        let fadeDuration = max(duration - fadeStart, 0.001)
        let progress = (elapsed - fadeStart) / fadeDuration
        return max(0.0, min(1.0, 1.0 - progress))
    }

    public func isExpired(at now: TimeInterval) -> Bool {
        (now - appearedAt) >= duration
    }
}

public struct KeystrokeHUDState: Equatable, Sendable {
    public private(set) var activeBadge: KeystrokeBadge?

    public init(activeBadge: KeystrokeBadge? = nil) {
        self.activeBadge = activeBadge
    }

    public mutating func record(tokens: [String], at now: TimeInterval, duration: TimeInterval = 2.0) {
        guard !tokens.isEmpty else { return }
        activeBadge = KeystrokeBadge(tokens: tokens, appearedAt: now, duration: duration)
    }

    public mutating func pruneIfExpired(at now: TimeInterval) {
        if let badge = activeBadge, badge.isExpired(at: now) {
            activeBadge = nil
        }
    }

    public func renderSnapshot(at now: TimeInterval) -> (tokens: [String], opacity: Double)? {
        guard let badge = activeBadge else { return nil }
        let alpha = badge.opacity(at: now)
        guard alpha > 0.001 else { return nil }
        return (badge.tokens, alpha)
    }
}
