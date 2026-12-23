import SwiftUI
import AppKit
import OrbPaneCore

@MainActor
public final class ShortcutRecorderState: ObservableObject {
    public static let shared = ShortcutRecorderState()
    @Published public var capturingAction: OrbPaneShortcutAction?
    @Published public var statusMessage: String?
    private var monitor: Any?

    public var isCapturing: Bool { capturingAction != nil }

    public func beginCapture(for action: OrbPaneShortcutAction, settingsStore: AppSettingsStore) {
        stopCapture()
        capturingAction = action
        statusMessage = "Press a key combination with ⌘, ⌥, or ⌃ (press Esc to cancel)…"

        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let targetAction = self.capturingAction else { return event }

            // Esc cancels recording
            if event.keyCode == 53 {
                self.stopCapture()
                self.statusMessage = "Shortcut capture cancelled."
                return nil
            }

            var mods: KeystrokeModifiers = []
            if event.modifierFlags.contains(.control) { mods.insert(.control) }
            if event.modifierFlags.contains(.option)  { mods.insert(.option) }
            if event.modifierFlags.contains(.shift)   { mods.insert(.shift) }
            if event.modifierFlags.contains(.command) { mods.insert(.command) }

            // ⇧ alone is ordinary typing: a global "⇧A" would start a recording whenever a capital A is typed.
            guard !mods.subtracting(.shift).isEmpty else {
                self.statusMessage = "Include at least one of ⌘, ⌥, or ⌃ (⇧ alone is not enough)."
                return nil
            }

            let tokens = KeystrokeFormatter.formatTokens(
                keyCode: event.keyCode,
                charactersIgnoringModifiers: event.charactersIgnoringModifiers,
                modifiers: []
            )
            guard let keyLabel = tokens.last, !keyLabel.isEmpty else {
                return nil
            }

            let binding = ShortcutBinding(keyCode: event.keyCode, keyLabel: keyLabel, modifiers: mods)
            let displaced = settingsStore.settings.shortcutMappings.assign(binding, to: targetAction)
            self.stopCapture()
            if let displaced {
                self.statusMessage = "Assigned \(binding.formattedDisplay) to \(targetAction.displayTitle) (unassigned from \(displaced.displayTitle))."
            } else {
                self.statusMessage = "Assigned \(binding.formattedDisplay) to \(targetAction.displayTitle)."
            }
            return nil
        }
    }

    public func stopCapture() {
        if let m = monitor {
            NSEvent.removeMonitor(m)
            monitor = nil
        }
        capturingAction = nil
    }
}

public struct SettingsWindowView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject public var settingsStore: AppSettingsStore
    @ObservedObject private var shortcutRecorder = ShortcutRecorderState.shared
    public let onAppearanceChanged: (AppearanceMode) -> Void
    @State private var pendingConsentPrompt: Bool = false
    @State private var draftKeys: [UUID: String] = [:]
    @State private var maxSlidesText: String = ""
    @State private var maxFileSizeText: String = ""
    @State private var maxDurationText: String = ""
    @State private var keychainError: String?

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
                VStack(alignment: .leading, spacing: 4) {
                    Text("OrbPane Settings")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(palette.primaryText)
                    Text("All settings auto-save immediately.")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.secondaryText)
                }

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
                    Text("Start Screen Recording Countdown")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(palette.primaryText)
                    HStack(spacing: 10) {
                        MonochromeButton(
                            "10 Seconds",
                            isActive: settingsStore.settings.useTenSecondTimer
                        ) {
                            settingsStore.settings.useTenSecondTimer.toggle()
                        }
                    }
                    Text("Default countdown is fixed at 3 seconds to prevent audio/hardware startup delay. Enable 10 Seconds for a longer countdown.")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.secondaryText)
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text("Recording Limits (Auto-Stop)")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(palette.primaryText)

                    HStack(spacing: 10) {
                        Text("Max File Size:")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(palette.primaryText)
                            .frame(width: 150, alignment: .leading)

                        TextField("0", text: $maxFileSizeText)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 110)
                            .onAppear {
                                let v = settingsStore.settings.maxRecordingFileSizeValue
                                maxFileSizeText = v > 0 ? String(v) : ""
                            }
                            .onChange(of: maxFileSizeText) { _, newValue in
                                let digitsOnly = newValue.filter(\.isNumber)
                                if digitsOnly != newValue {
                                    maxFileSizeText = digitsOnly
                                }
                                if digitsOnly.isEmpty {
                                    settingsStore.settings.maxRecordingFileSizeValue = 0
                                } else if let parsed = Int(digitsOnly) {
                                    let clamped = min(max(0, parsed), 999_999)
                                    settingsStore.settings.maxRecordingFileSizeValue = clamped
                                    if String(clamped) != digitsOnly {
                                        maxFileSizeText = String(clamped)
                                    }
                                }
                            }

                        Picker("", selection: Binding(
                            get: { settingsStore.settings.maxRecordingFileSizeUnit },
                            set: { settingsStore.settings.maxRecordingFileSizeUnit = $0 }
                        )) {
                            ForEach(RecordingFileSizeUnit.allCases) { unit in
                                Text(unit.displayTitle).tag(unit)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(width: 80)

                        Text("(numbers only; 0 or blank = unlimited)")
                            .font(.system(size: 12))
                            .foregroundStyle(palette.secondaryText)
                    }

                    HStack(spacing: 10) {
                        Text("Max Duration (min):")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(palette.primaryText)
                            .frame(width: 150, alignment: .leading)

                        TextField("0", text: $maxDurationText)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 110)
                            .onAppear {
                                let v = settingsStore.settings.maxRecordingDurationMinutes
                                maxDurationText = v > 0 ? String(v) : ""
                            }
                            .onChange(of: maxDurationText) { _, newValue in
                                let digitsOnly = newValue.filter(\.isNumber)
                                if digitsOnly != newValue {
                                    maxDurationText = digitsOnly
                                }
                                if digitsOnly.isEmpty {
                                    settingsStore.settings.maxRecordingDurationMinutes = 0
                                } else if let parsed = Int(digitsOnly) {
                                    let clamped = min(max(0, parsed), 1_440)
                                    settingsStore.settings.maxRecordingDurationMinutes = clamped
                                    if String(clamped) != digitsOnly {
                                        maxDurationText = String(clamped)
                                    }
                                }
                            }

                        Text("minutes (numbers only; 0 or blank = unlimited)")
                            .font(.system(size: 12))
                            .foregroundStyle(palette.secondaryText)
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("Slides — Max Slides Limit")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(palette.primaryText)
                    HStack(spacing: 10) {
                        TextField("888", text: $maxSlidesText)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 120)
                            .onAppear {
                                maxSlidesText = String(settingsStore.settings.maxSlidesLimit)
                            }
                            .onChange(of: maxSlidesText) { _, newValue in
                                let digitsOnly = newValue.filter(\.isNumber)
                                if digitsOnly != newValue {
                                    maxSlidesText = digitsOnly
                                }
                                if let parsed = Int(digitsOnly), parsed >= 1 {
                                    let clamped = min(parsed, 99_999)
                                    settingsStore.settings.maxSlidesLimit = clamped
                                    if String(clamped) != digitsOnly {
                                        maxSlidesText = String(clamped)
                                    }
                                }
                            }
                        Text("Default: \(CanvasSecurityLimits.defaultMaxSlidesLimit) slides (numbers only)")
                            .font(.system(size: 12))
                            .foregroundStyle(palette.secondaryText)
                    }
                }

                VStack(alignment: .leading, spacing: 12) {
                    Text("AI Captions (BYOK — Top-to-Bottom Fallback Priority)")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(palette.primaryText)

                    HStack(spacing: 10) {
                        MonochromeButton(
                            settingsStore.settings.captionsEnabled ? "Captions On" : "Captions Off",
                            isActive: settingsStore.settings.captionsEnabled
                        ) {
                            if settingsStore.settings.captionsEnabled {
                                settingsStore.settings.captionsEnabled = false
                                pendingConsentPrompt = false
                            } else if settingsStore.settings.captionsConsentGranted {
                                settingsStore.settings.captionsEnabled = true
                            } else {
                                pendingConsentPrompt = true
                            }
                        }

                        if settingsStore.settings.captionsConsentGranted {
                            MonochromeButton("Revoke AI Data Consent", isActive: false) {
                                settingsStore.settings.captionsConsentGranted = false
                                settingsStore.settings.captionsEnabled = false
                            }
                        }
                    }

                    if pendingConsentPrompt && !settingsStore.settings.captionsConsentGranted {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Send recorded audio to a third-party AI service?")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(palette.primaryText)
                            Text(CaptionConsentDisclosure.text(for: settingsStore.settings.captionKeySlots) + " Your API keys are stored only in macOS Keychain.")
                                .font(.system(size: 12))
                                .foregroundStyle(palette.primaryText)
                            HStack(spacing: 10) {
                                MonochromeButton("I Consent — Enable AI Captions", isActive: false) {
                                    settingsStore.settings.captionsConsentGranted = true
                                    settingsStore.settings.captionsEnabled = true
                                    pendingConsentPrompt = false
                                }
                                MonochromeButton("Cancel", isActive: false) {
                                    pendingConsentPrompt = false
                                }
                            }
                        }
                        .padding(12)
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(palette.borderColor, lineWidth: 1.5)
                        )
                    }

                    Text("Priority order is top to bottom: if Key #1 hits a rate limit, quota, or network error, OrbPane automatically falls back to Key #2, then Key #3, and so on.")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.secondaryText)

                    ForEach(Array(settingsStore.settings.captionKeySlots.enumerated()), id: \.element.id) { idx, slot in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(idx == 0 ? "Priority #1 (Primary)" : "Priority #\(idx + 1) (Fallback \(idx))")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(palette.primaryText)
                                Spacer()
                                if idx > 0 {
                                    MonochromeButton("↑", isActive: false) {
                                        settingsStore.settings.captionKeySlots.swapAt(idx, idx - 1)
                                    }
                                }
                                if idx < settingsStore.settings.captionKeySlots.count - 1 {
                                    MonochromeButton("↓", isActive: false) {
                                        settingsStore.settings.captionKeySlots.swapAt(idx, idx + 1)
                                    }
                                }
                                if settingsStore.settings.captionKeySlots.count > 1 {
                                    MonochromeButton("−", isActive: false) {
                                        KeychainKeyStore.shared.deleteKey(for: slot.id)
                                        draftKeys.removeValue(forKey: slot.id)
                                        settingsStore.settings.captionKeySlots.remove(at: idx)
                                    }
                                }
                            }

                            HStack(spacing: 8) {
                                TextField("API key label (e.g. Gemini Free)", text: Binding(
                                    get: { settingsStore.settings.captionKeySlots[idx].label },
                                    set: { newLabel in
                                        settingsStore.settings.captionKeySlots[idx].label = newLabel
                                        let currentKey = draftKeys[slot.id] ?? KeychainKeyStore.shared.readKey(for: slot.id) ?? ""
                                        let inferred = CaptionProviderKind.infer(
                                            fromAPIKey: currentKey,
                                            label: newLabel,
                                            fallback: settingsStore.settings.captionKeySlots[idx].provider
                                        )
                                        if settingsStore.settings.captionKeySlots[idx].provider != inferred {
                                            settingsStore.settings.captionKeySlots[idx].provider = inferred
                                            settingsStore.settings.captionKeySlots[idx].modelName = inferred.defaultModel
                                        }
                                    }
                                ))
                                .textFieldStyle(.roundedBorder)
                                .frame(minWidth: 150, maxWidth: 220)

                                SecureField("Paste API key (stored in macOS Keychain)", text: Binding(
                                    // A saved key is never loaded back into the field; the masked preview shows that it exists.
                                    get: { draftKeys[slot.id] ?? "" },
                                    set: { newVal in
                                        draftKeys[slot.id] = newVal
                                        keychainError = KeychainKeyStore.shared.saveKey(newVal, for: slot.id)
                                            ? nil
                                            : "macOS Keychain did not accept this key, so it is not saved."
                                        let currentLabel = settingsStore.settings.captionKeySlots[idx].label
                                        let inferred = CaptionProviderKind.infer(
                                            fromAPIKey: newVal,
                                            label: currentLabel,
                                            fallback: settingsStore.settings.captionKeySlots[idx].provider
                                        )
                                        if settingsStore.settings.captionKeySlots[idx].provider != inferred {
                                            settingsStore.settings.captionKeySlots[idx].provider = inferred
                                            settingsStore.settings.captionKeySlots[idx].modelName = inferred.defaultModel
                                        }
                                    }
                                ))
                                .textFieldStyle(.roundedBorder)

                                let preview = KeychainKeyStore.shared.maskedPreview(for: slot.id)
                                if !preview.isEmpty {
                                    Text("Saved: \(preview)")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(palette.secondaryText)
                                    MonochromeButton("Remove Key", isActive: false) {
                                        KeychainKeyStore.shared.deleteKey(for: slot.id)
                                        draftKeys[slot.id] = ""
                                    }
                                }
                            }

                            Text("Audio and this key are sent to: \(slot.recipientDisclosure)")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(palette.primaryText)
                        }
                        .padding(12)
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(palette.borderColor, lineWidth: 1)
                        )
                    }

                    if let keychainError {
                        Text(keychainError)
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(palette.primaryText)
                    }

                    MonochromeButton("+ Add Fallback API Key", isActive: false) {
                        let nextProvider: CaptionProviderKind = settingsStore.settings.captionKeySlots.count == 1 ? .gemini : .openAI
                        settingsStore.settings.captionKeySlots.append(CaptionAPIKeySlot(provider: nextProvider))
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("Text Mode Typography (Font Style & Font Color)")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(palette.primaryText)

                    HStack(spacing: 8) {
                        ForEach(NoteFontFamily.allCases) { family in
                            MonochromeButton(
                                family.displayTitle,
                                isActive: settingsStore.settings.textFontFamily == family.rawValue
                            ) {
                                settingsStore.settings.textFontFamily = family.rawValue
                            }
                        }
                    }

                    HStack(spacing: 8) {
                        ForEach(NoteFontColorPresets.all) { preset in
                            MonochromeButton(
                                preset.name,
                                isActive: settingsStore.settings.textFontColorHex.caseInsensitiveCompare(preset.hex) == .orderedSame
                            ) {
                                settingsStore.settings.textFontColorHex = preset.hex
                            }
                        }
                    }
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

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Shortcuts Mapping")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(palette.primaryText)
                        Spacer()
                        MonochromeButton("Clear All Shortcuts", isActive: false) {
                            shortcutRecorder.stopCapture()
                            settingsStore.settings.shortcutMappings.resetToDefaults()
                            shortcutRecorder.statusMessage = "All shortcuts cleared (default: no shortcuts assigned)."
                        }
                    }

                    Text("Click Record Shortcut on any action, then press a modifier key combo (e.g. ⌘ ⇧ R). Press Esc to cancel.")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.secondaryText)

                    if let msg = shortcutRecorder.statusMessage {
                        Text(msg)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(palette.primaryText)
                    }

                    ForEach(OrbPaneShortcutAction.allCases) { action in
                        let isRecordingThis = (shortcutRecorder.capturingAction == action)
                        let currentText = settingsStore.settings.shortcutMappings.binding(for: action)?.formattedDisplay ?? "Unassigned"
                        HStack(spacing: 10) {
                            Text(action.displayTitle)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(palette.primaryText)
                            Spacer()
                            Text(currentText)
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(palette.primaryText)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .stroke(palette.borderColor, lineWidth: 1)
                                )
                            MonochromeButton(
                                isRecordingThis ? "Press Keys…" : "Record Shortcut",
                                isActive: isRecordingThis
                            ) {
                                if isRecordingThis {
                                    shortcutRecorder.stopCapture()
                                } else {
                                    shortcutRecorder.beginCapture(for: action, settingsStore: settingsStore)
                                }
                            }
                            if settingsStore.settings.shortcutMappings.binding(for: action) != nil {
                                MonochromeButton("Clear", isActive: false) {
                                    shortcutRecorder.stopCapture()
                                    settingsStore.settings.shortcutMappings.clear(action: action)
                                    shortcutRecorder.statusMessage = "Cleared shortcut for \(action.displayTitle)."
                                }
                            }
                        }
                        .padding(10)
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(palette.borderColor, lineWidth: 1)
                        )
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(palette.windowBackground)
        .foregroundStyle(palette.primaryText)
        .frame(minWidth: 620, minHeight: 540)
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
                if topic == .privacyAndSecurity, let url = URL(string: "https://crispvanelabs.com/orbpane/privacy") {
                    Link("Open Privacy Policy", destination: url)
                }
                if topic == .reportAConcern, let url = URL(string: "https://crispvanelabs.com/orbpane/support") {
                    Link("Open Support Page", destination: url)
                }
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

    private var versionText: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "—"
        let build = info?["CFBundleVersion"] as? String ?? "—"
        return "Version \(version) (\(build))"
    }

    public var body: some View {
        let palette = MonochromePalette.forColorScheme(colorScheme)

        VStack(alignment: .leading, spacing: 12) {
            Text("OrbPane")
                .font(.system(size: 24, weight: .bold))
                .foregroundStyle(palette.primaryText)
            Text(versionText)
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
