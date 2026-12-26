import FoundationModels
import SottoKit
import SwiftUI

struct AISettingsView: View {
    @Environment(DictationCoordinator.self) private var coordinator

    var body: some View {
        @Bindable var coord = coordinator

        Form {
            availabilitySection

            Section("Polish") {
                Toggle("Polish transcriptions", isOn: $coord.polishEnabled)
                Text("Rewrites your spoken text into clean, well-structured writing. Removes filler words, fixes grammar, and formats lists and steps automatically.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .disabled(!coordinator.aiService.isAvailable)

            Section("Translate") {
                Toggle("Translate after transcription", isOn: $coord.translateEnabled)

                if coordinator.translateEnabled {
                    Picker("Target Language", selection: $coord.translateTargetLanguage) {
                        Text("Select a language").tag("")
                        ForEach(AILanguage.supported, id: \.code) { lang in
                            Text(lang.name).tag(lang.code)
                        }
                    }
                }

                Text("Translates your spoken words into the selected language before inserting. Speak in any language — the output will be in your target language.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .disabled(!coordinator.aiService.isAvailable)
        }
        .formStyle(.grouped)
        .padding()
    }

    @ViewBuilder
    private var availabilitySection: some View {
        if !coordinator.aiService.isAvailable {
            Section {
                HStack(spacing: 10) {
                    Image(systemName: "apple.intelligence")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Apple Intelligence Required")
                            .font(.headline)
                        Text(coordinator.aiService.unavailableReason ?? "Apple Intelligence is not available on this Mac.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        } else {
            Section {
                HStack(spacing: 10) {
                    Image(systemName: "apple.intelligence")
                        .font(.title2)
                        .foregroundStyle(.tint)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Apple Intelligence")
                            .font(.headline)
                        Text("On-device language model ready.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

private extension AIService {
    var unavailableReason: String? {
        switch availability {
        case .available:
            nil
        case .unavailable(.deviceNotEligible):
            "This Mac doesn't support Apple Intelligence."
        case .unavailable(.appleIntelligenceNotEnabled):
            "Turn on Apple Intelligence in System Settings."
        case .unavailable(.modelNotReady):
            "The language model is still downloading."
        case .unavailable:
            "The language model is currently unavailable."
        }
    }
}
