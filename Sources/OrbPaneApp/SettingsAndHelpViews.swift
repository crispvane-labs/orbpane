import SwiftUI
import OrbPaneCore

public struct SettingsWindowView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject public var settingsStore: AppSettingsStore
    public let onAppearanceChanged: (AppearanceMode) -> Void

    public init(
        settingsStore: AppSettingsStore,
        onAppearanceChanged: @escaping (AppearanceMode) -> Void
    ) {
        self.settingsStore = settingsStore
        self.onAppearanceChanged = onAppearanceChanged
    }

    public var body: some View {
        let palette = MonochromePalette.forColorScheme(colorScheme)

        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("OrbPane Settings")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(palette.primaryText)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Switch Light/Dark modes")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(palette.primaryText)
                    HStack(spacing: 10) {
                        ForEach(AppearanceMode.allCases) { mode in
                            MonochromeButton(
                                mode.displayTitle,
                                isActive: settingsStore.settings.appearanceMode == mode
                            ) {
                                settingsStore.settings.appearanceMode = mode
                                onAppearanceChanged(mode)
                            }
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("AI Captions (BYOK — Off by Default)")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(palette.primaryText)
                    MonochromeButton(
                        settingsStore.settings.captionsEnabled ? "Captions Enabled" : "Captions Disabled",
                        isActive: settingsStore.settings.captionsEnabled
                    ) {
                        settingsStore.settings.captionsEnabled.toggle()
                    }
                    Text("BYOK API key fallback list (+ button) and Apple 5.1.2(i) opt-in consent will be wired in Feature 6.")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.secondaryText)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("PiP Webcam Bubble Defaults")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(palette.primaryText)
                    HStack(spacing: 10) {
                        ForEach(PiPShape.allCases) { shape in
                            MonochromeButton(
                                shape.displayTitle,
                                isActive: settingsStore.settings.pipShape == shape
                            ) {
                                settingsStore.settings.pipShape = shape
                            }
                        }
                    }
                    HStack(spacing: 10) {
                        ForEach(PiPBackgroundMode.allCases) { bg in
                            MonochromeButton(
                                bg.displayTitle,
                                isActive: settingsStore.settings.pipBackgroundMode == bg
                            ) {
                                settingsStore.settings.pipBackgroundMode = bg
                            }
                        }
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(palette.windowBackground)
        .foregroundStyle(palette.primaryText)
        .frame(minWidth: 520, minHeight: 380)
    }
}

public struct HelpTopicWindowView: View {
    @Environment(\.colorScheme) private var colorScheme
    public let topic: HelpTopic

    public init(topic: HelpTopic) {
        self.topic = topic
    }

    public var body: some View {
        let palette = MonochromePalette.forColorScheme(colorScheme)

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(topic.menuTitle)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(palette.primaryText)
                Text(topic.bodyText)
                    .font(.system(size: 13))
                    .foregroundStyle(palette.primaryText)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(24)
        }
        .background(palette.windowBackground)
        .foregroundStyle(palette.primaryText)
        .frame(minWidth: 500, minHeight: 340)
    }
}

public struct AboutOrbPaneWindowView: View {
    @Environment(\.colorScheme) private var colorScheme

    public init() {}

    public var body: some View {
        let palette = MonochromePalette.forColorScheme(colorScheme)

        VStack(alignment: .leading, spacing: 12) {
            Text("OrbPane")
                .font(.system(size: 24, weight: .bold))
                .foregroundStyle(palette.primaryText)
            Text("Version 0.1.0 (Feature 1)")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(palette.secondaryText)
            Text("Local-first, zero-PII macOS screen recorder by CrispVane Labs.")
                .font(.system(size: 13))
                .foregroundStyle(palette.primaryText)
            Text("https://crispvanelabs.com/orbpane")
                .font(.system(size: 12))
                .foregroundStyle(palette.secondaryText)
                .textSelection(.enabled)
        }
        .padding(24)
        .frame(minWidth: 380, minHeight: 180, alignment: .topLeading)
        .background(palette.windowBackground)
        .foregroundStyle(palette.primaryText)
    }
}
