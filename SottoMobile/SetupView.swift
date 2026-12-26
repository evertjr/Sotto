import AVFAudio
import FoundationModels
import SottoKit
import SwiftUI
import UIKit

/// Everything the keyboard needs before the first dictation, and a place to try it.
struct SetupView: View {
    @State private var sample = ""

    var body: some View {
        NavigationStack {
            Form {
                WaveSection()

                Section("Set up") {
                    MicrophoneRow()
                    KeyboardRow()
                }

                SpeechSection()
                VocabularySection()
                AISection()

                Section {
                    TextField("Tap here, then switch to Sotto", text: $sample, axis: .vertical)
                        .lineLimit(4...)
                } header: {
                    Text("Try it")
                } footer: {
                    Text("Touch and hold the globe key to switch keyboards. Your voice never leaves this device.")
                }

                Section {
                    NavigationLink {
                        TranscribeView()
                    } label: {
                        Label("Transcribe Audio", systemImage: "waveform.badge.mic")
                    }
                    NavigationLink {
                        AboutView()
                    } label: {
                        Label("About", systemImage: "info.circle")
                    }
                }
            }
            .navigationTitle(Text(verbatim: "Sotto"))
            .scrollDismissesKeyboard(.interactively)
        }
        .background { KeyboardModelSetup() }
    }
}

// MARK: - Wave

/// The wave, and the colors it can have. Picking one changes the wave above right away.
private struct WaveSection: View {
    @AppStorage(SharedSettings.Keys.waveformPreset, store: SharedSettings.defaults) private var preset = WaveformColorPreset.aurora

    var body: some View {
        Section {
            AuroraWaveform(level: 0.45, preset: preset, glow: .bloom)
                .frame(height: 120)
                .frame(maxWidth: .infinity)
                .background(.black)
                .accessibilityHidden(true)

            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    HStack(spacing: 4) {
                        ForEach(WaveformColorPreset.allCases) { option in
                            WaveColorButton(preset: option, isSelected: option == preset) {
                                preset = option
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }
                .scrollIndicators(.hidden)
                .onAppear { proxy.scrollTo(preset.id) }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Waveform Color")
        }
        .listRowInsets(EdgeInsets())
    }
}

private struct WaveColorButton: View {
    let preset: WaveformColorPreset
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(LinearGradient(colors: preset.colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                // Some presets use translucent colors, which look muddy over anything darker.
                .background(.white, in: .circle)
                .overlay { Circle().strokeBorder(.black.opacity(0.1)) }
                .frame(width: 30, height: 30)
                .padding(4)
                .overlay {
                    if isSelected {
                        Circle().strokeBorder(.tint, lineWidth: 2)
                    }
                }
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: preset.displayName))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .sensoryFeedback(.selection, trigger: isSelected) { _, isSelected in isSelected }
    }
}

// MARK: - Microphone

private struct MicrophoneRow: View {
    @Environment(SetupStatus.self) private var status

    var body: some View {
        SetupRow(
            title: "Microphone",
            detail: "Sotto only listens while you dictate.",
            systemImage: "mic.fill"
        ) {
            switch status.microphone {
            case .granted:
                DoneMark()
            case .denied:
                SettingsButton()
            default:
                // App Review doesn't want a button before iOS's question to say "Allow".
                Button("Continue") {
                    Task { await status.requestMicrophone() }
                }
            }
        }
    }
}

// MARK: - Keyboard

private struct KeyboardRow: View {
    @Environment(SetupStatus.self) private var status
    @AppStorage(SharedSettings.Keys.keyboardHasFullAccess, store: SharedSettings.defaults) private var hasFullAccess = false

    var body: some View {
        if status.isKeyboardAdded, hasFullAccess {
            SetupRow(
                title: "Keyboard",
                detail: "Touch and hold the globe key to switch to Sotto.",
                systemImage: "keyboard.fill"
            ) {
                DoneMark()
            }
        } else {
            SetupRow(
                title: "Keyboard",
                detail: "In Settings, tap Keyboards, then turn on Sotto and Allow Full Access. Full Access lets the keyboard use the microphone.",
                systemImage: "keyboard.fill",
                isStacked: true
            ) {
                SettingsButton()
            }
        }
    }
}

// MARK: - Vocabulary

private struct VocabularySection: View {
    @AppStorage(SharedSettings.Keys.vocabulary, store: SharedSettings.defaults) private var vocabulary = ""

    var body: some View {
        Section {
            TextField("Keywords", text: $vocabulary, prompt: Text("e.g. Maestri, Sotto, SwiftUI"), axis: .vertical)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
        } header: {
            Text("Vocabulary")
        } footer: {
            Text("Add words the model often gets wrong, separated by commas. Helps with names, brands, and technical terms. Works with Whisper models.")
        }
    }
}

// MARK: - Apple Intelligence

private struct AISection: View {
    @AppStorage(SharedSettings.Keys.polishEnabled, store: SharedSettings.defaults) private var isPolishEnabled = false
    @AppStorage(SharedSettings.Keys.translationLanguage, store: SharedSettings.defaults) private var translationLanguage = ""
    @State private var aiService = AIService()

    var body: some View {
        Section {
            Toggle("Polish transcriptions", isOn: $isPolishEnabled)
            Picker("Translate to", selection: $translationLanguage) {
                Text("Off").tag("")
                ForEach(AILanguage.supported, id: \.code) { language in
                    Text(verbatim: language.name).tag(language.code)
                }
            }
        } header: {
            Text("Apple Intelligence")
        } footer: {
            Text(footer)
        }
        .disabled(!aiService.isAvailable)
    }

    private var footer: LocalizedStringKey {
        switch aiService.availability {
        case .available: "Polishing removes filler words and fixes punctuation and grammar. It all happens on this device."
        case .unavailable(.deviceNotEligible): "This device doesn't support Apple Intelligence."
        case .unavailable(.appleIntelligenceNotEnabled): "Turn on Apple Intelligence in Settings to use these."
        case .unavailable(.modelNotReady): "Apple Intelligence is still downloading. Try again later."
        case .unavailable: "Apple Intelligence isn't available right now."
        }
    }
}

// MARK: - Rows

struct SetupRow<Accessory: View>: View {
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    let systemImage: String
    /// Puts the accessory under the text, for rows with more to explain.
    var isStacked = false
    @ViewBuilder let accessory: Accessory

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                // A label would wrap each of these texts around the icon.
                VStack(alignment: .leading, spacing: 10) {
                    Image(systemName: systemImage)
                        .foregroundStyle(.tint)
                        .accessibilityHidden(true)
                    content
                }
            } else {
                Label {
                    content
                } icon: {
                    Image(systemName: systemImage)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private var content: some View {
        layout {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            accessory
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
        }
    }

    private var layout: AnyLayout {
        if isStacked || dynamicTypeSize.isAccessibilitySize {
            return AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
        }
        return AnyLayout(HStackLayout(spacing: 12))
    }
}

struct DoneMark: View {
    var body: some View {
        Image(systemName: "checkmark.circle.fill")
            .foregroundStyle(.green)
            .imageScale(.large)
            .accessibilityLabel("Done")
    }
}

/// Opens Sotto's page in Settings, which has the microphone and the keyboard.
struct SettingsButton: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button("Open Settings") {
            guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
            openURL(url)
        }
    }
}

#Preview {
    SetupView()
        .environment(SetupStatus())
        .environment(SpeechModel())
        .environment(ModelDownloads())
}
