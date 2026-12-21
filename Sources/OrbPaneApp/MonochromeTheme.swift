import SwiftUI
import OrbPaneCore

public struct MonochromePalette: Sendable {
    public let windowBackground: Color
    public let primaryText: Color
    public let secondaryText: Color
    public let borderColor: Color
    public let buttonBackground: Color
    public let buttonForeground: Color

    public static func forColorScheme(_ scheme: ColorScheme) -> MonochromePalette {
        switch scheme {
        case .dark:
            return MonochromePalette(
                windowBackground: Color(red: 0, green: 0, blue: 0),
                primaryText: Color(red: 1, green: 1, blue: 1),
                secondaryText: Color(red: 1, green: 1, blue: 1),
                borderColor: Color(red: 1, green: 1, blue: 1),
                buttonBackground: Color(red: 1, green: 1, blue: 1),
                buttonForeground: Color(red: 0, green: 0, blue: 0)
            )
        case .light:
            return MonochromePalette(
                windowBackground: Color(red: 1, green: 1, blue: 1),
                primaryText: Color(red: 0, green: 0, blue: 0),
                secondaryText: Color(red: 0, green: 0, blue: 0),
                borderColor: Color(red: 0, green: 0, blue: 0),
                buttonBackground: Color(red: 0, green: 0, blue: 0),
                buttonForeground: Color(red: 1, green: 1, blue: 1)
            )
        @unknown default:
            return MonochromePalette(
                windowBackground: Color(red: 1, green: 1, blue: 1),
                primaryText: Color(red: 0, green: 0, blue: 0),
                secondaryText: Color(red: 0, green: 0, blue: 0),
                borderColor: Color(red: 0, green: 0, blue: 0),
                buttonBackground: Color(red: 0, green: 0, blue: 0),
                buttonForeground: Color(red: 1, green: 1, blue: 1)
            )
        }
    }
}

public struct MonochromeTickButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var colorScheme
    public let title: String
    public let isActive: Bool

    public init(title: String, isActive: Bool = false) {
        self.title = title
        self.isActive = isActive
    }

    public func makeBody(configuration: Configuration) -> some View {
        let palette = MonochromePalette.forColorScheme(colorScheme)
        let displayTitle = ButtonTitleFormatter.format(
            title,
            isActiveOrPressed: isActive || configuration.isPressed
        )
        Text(displayTitle)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(palette.buttonForeground)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(minHeight: 30)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(palette.buttonBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(palette.borderColor, lineWidth: 1)
            )
            .opacity(configuration.isPressed ? 0.85 : 1.0)
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

public struct MonochromeButton: View {
    public let title: String
    public let isActive: Bool
    public let action: () -> Void

    public init(_ title: String, isActive: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.isActive = isActive
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            EmptyView()
        }
        .buttonStyle(MonochromeTickButtonStyle(title: title, isActive: isActive))
        .accessibilityLabel(ButtonTitleFormatter.format(title, isActiveOrPressed: isActive))
    }
}
