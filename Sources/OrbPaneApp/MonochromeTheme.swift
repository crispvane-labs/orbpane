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
    public let minWidth: CGFloat?
    public let maxWidth: CGFloat?
    public let alignment: Alignment

    public init(
        title: String,
        isActive: Bool = false,
        minWidth: CGFloat? = nil,
        maxWidth: CGFloat? = nil,
        alignment: Alignment = .center
    ) {
        self.title = title
        self.isActive = isActive
        self.minWidth = minWidth
        self.maxWidth = maxWidth
        self.alignment = alignment
    }

    public func makeBody(configuration: Configuration) -> some View {
        let palette = MonochromePalette.forColorScheme(colorScheme)
        let isSelected = isActive || configuration.isPressed
        let displayTitle = ButtonTitleFormatter.format(
            title,
            isActiveOrPressed: isSelected
        )
        // Active/Selected state:
        // - Dark Mode: black background, white text + white tick, white outline
        // - Light Mode: white background, black text + black tick, black outline
        let bgColor = isSelected ? palette.windowBackground : palette.buttonBackground
        let fgColor = isSelected ? palette.primaryText : palette.buttonForeground

        Group {
            if let maxWidth {
                Text(displayTitle)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .foregroundStyle(fgColor)
                    .padding(.horizontal, 12)
                    .frame(minWidth: minWidth, maxWidth: maxWidth, minHeight: 34, maxHeight: 34, alignment: alignment)
            } else {
                Text(displayTitle)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundStyle(fgColor)
                    .padding(.horizontal, 12)
                    .frame(minWidth: minWidth, minHeight: 34, maxHeight: 34, alignment: alignment)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(bgColor)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(palette.borderColor, lineWidth: isSelected ? 1.75 : 1.0)
        )
        .opacity(configuration.isPressed ? 0.85 : 1.0)
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

public struct MonochromeButton: View {
    public let title: String
    public let isActive: Bool
    public let minWidth: CGFloat?
    public let maxWidth: CGFloat?
    public let alignment: Alignment
    public let action: () -> Void

    public init(
        _ title: String,
        isActive: Bool = false,
        minWidth: CGFloat? = nil,
        maxWidth: CGFloat? = nil,
        alignment: Alignment = .center,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.isActive = isActive
        self.minWidth = minWidth
        self.maxWidth = maxWidth
        self.alignment = alignment
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            EmptyView()
        }
        .buttonStyle(
            MonochromeTickButtonStyle(
                title: title,
                isActive: isActive,
                minWidth: minWidth,
                maxWidth: maxWidth,
                alignment: alignment
            )
        )
        .accessibilityLabel(ButtonTitleFormatter.format(title, isActiveOrPressed: isActive))
    }
}
