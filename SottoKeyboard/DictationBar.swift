import SottoKit
import SwiftUI

/// The keyboard's one big button. Tap to talk, and the wave fills it. Tap again to type what was said.
struct DictationBar: View {
    /// Concentric with the keyboard's top corners: their radius, minus the margin between them.
    static let shape = RoundedRectangle(
        cornerRadius: KeyboardView.cornerRadius - KeyboardView.margin,
        style: .continuous
    )

    let session: DictationSession
    let hasFullAccess: Bool

    @AppStorage(SharedSettings.Keys.waveformPreset, store: SharedSettings.defaults) private var preset = WaveformColorPreset.aurora
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isListening: Bool {
        session.phase == .starting || session.phase == .recording
    }

    var body: some View {
        Button(action: session.toggle) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background {
                    GlassBar {
                        if isListening {
                            wave
                        }
                    }
                }
        }
        .buttonStyle(DictationBarStyle())
        .disabled(!hasFullAccess)
        .accessibilityLabel(spokenLabel)
        .overlay(alignment: .leading) {
            if isListening {
                cancelButton
            }
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: session.phase)
        .sensoryFeedback(trigger: session.phase) { old, new in
            feedback(from: old, to: new)
        }
    }

    @ViewBuilder
    private var content: some View {
        if hasFullAccess {
            phaseContent
        } else {
            message("To dictate, allow Full Access for Sotto in Settings", systemImage: "lock.fill")
        }
    }

    @ViewBuilder
    private var phaseContent: some View {
        switch session.phase {
        case .idle:
            message("Tap to dictate", systemImage: "mic.fill")
        case .starting, .recording:
            listeningContent
                .transition(.opacity)
        case .transcribing:
            ProgressView()
                .tint(.white)
                .transition(.opacity)
        case .downloadingSpeechModel:
            HStack(spacing: 10) {
                ProgressView()
                    .tint(.white)
                Text("Downloading speech recognition…")
            }
            .transition(.opacity)
        case .failed(let failure):
            message(failure.message, systemImage: "exclamationmark.circle.fill")
        }
    }

    /// A tap anywhere but the cancel button finishes, so the check mark only shows what a tap does.
    private var listeningContent: some View {
        wave
            .overlay(alignment: .trailing) {
                if session.phase == .recording {
                    BarIcon(systemName: "checkmark")
                        .transition(.opacity)
                }
            }
    }

    /// Drawn twice: under the glass, which bends its light along the rim, and sharp on top.
    /// It fades out at the icons, and is tall enough for a normal voice to reach the rim.
    private var wave: some View {
        AuroraWaveform(level: waveLevel, preset: preset, glow: .bloom)
            .padding(.horizontal, 24)
            .padding(.vertical, -16)
            .clipShape(Self.shape)
            .opacity(session.phase == .recording ? 1 : 0.4)
    }

    /// Lifts quiet and normal voices, so the wave moves more without a loud one going off the bar.
    private var waveLevel: Float { pow(session.level, 0.6) }

    private var cancelButton: some View {
        Button(action: session.cancel) {
            BarIcon(systemName: "xmark")
                .opacity(0.7)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Cancel dictation")
        .transition(.opacity)
    }

    private func message(_ text: LocalizedStringKey, systemImage: String) -> some View {
        Label(text, systemImage: systemImage)
            .lineLimit(2)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 24)
            .padding(.vertical, 6)
            .transition(.opacity)
    }

    private var spokenLabel: Text {
        guard hasFullAccess else { return Text("To dictate, allow Full Access for Sotto in Settings") }
        return switch session.phase {
        case .idle: Text("Dictate")
        case .starting: Text("Starting")
        case .recording: Text("Stop and insert text")
        case .transcribing: Text("Transcribing")
        case .downloadingSpeechModel: Text("Downloading speech recognition…")
        case .failed(let failure): Text(failure.message)
        }
    }

    private func feedback(from old: DictationSession.Phase, to new: DictationSession.Phase) -> SensoryFeedback? {
        switch (old, new) {
        case (_, .recording): .impact(weight: .medium)
        case (.recording, .transcribing): .impact(weight: .light)
        case (_, .failed): .error
        default: nil
        }
    }
}

// MARK: - Style

private struct BarIcon: View {
    let systemName: String

    var body: some View {
        Image(systemName: systemName)
            .font(.body.weight(.semibold))
            .foregroundStyle(.white)
            .frame(width: 60)
            .frame(maxHeight: .infinity)
    }
}

private struct DictationBarStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.medium))
            .foregroundStyle(.white)
            .contentShape(DictationBar.shape)
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// Liquid Glass over black, with `content` in between for the glass to refract. The keyboard behind
/// it is a flat gray, so without light of its own the glass would have nothing to bend.
///
/// Always dark, because the wave is made of light and washes out on a light keyboard.
private struct GlassBar<Content: View>: View {
    @ViewBuilder let content: Content

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        if reduceTransparency {
            DictationBar.shape
                .fill(.black)
                .strokeBorder(.white.opacity(0.2))
        } else {
            ZStack {
                Color.black
                content
            }
            .clipShape(DictationBar.shape)
            .overlay {
                Color.clear
                    // The glass lightens what's under it. The tint brings the black back.
                    .glassEffect(.clear.tint(.black.opacity(0.35)), in: DictationBar.shape)
            }
        }
    }
}

// MARK: - Messages

private extension DictationSession.Failure {
    var message: LocalizedStringKey {
        switch self {
        case .microphoneNotAllowed: "Open Sotto to allow the microphone"
        case .microphoneUnavailable: "The microphone isn't available. Tap to try again."
        case .notEnoughMemory: "Not enough memory to dictate here"
        case .languageUnavailable: "Open Sotto to pick another language"
        case .nothingHeard: "Didn't hear anything. Tap to try again."
        case .transcriptionFailed: "Couldn't transcribe that. Tap to try again."
        }
    }
}
