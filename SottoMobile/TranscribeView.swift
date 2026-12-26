import SottoKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Records or imports audio and shows its text, for anything longer than a dictation.
struct TranscribeView: View {
    @State private var transcription = AudioTranscription()
    @State private var isChoosingFile = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Form {
            RecordingSection(transcription: transcription)

            Section {
                Button("Choose Audio File", systemImage: "folder") { isChoosingFile = true }
                    .modifier(RowButton(isDisabled: transcription.isBusy))
            } footer: {
                Text("Supports WAV, MP3, M4A, AIFF, CAF")
            }

            TranscriptSection(transcription: transcription)
        }
        .navigationTitle("Transcribe Audio")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $isChoosingFile, allowedContentTypes: [.audio]) { result in
            guard case .success(let file) = result else { return }
            transcription.transcribe(file)
        }
        .onChange(of: scenePhase) {
            // iOS stops the microphone in the background, so what was said so far is transcribed.
            guard scenePhase == .background else { return }
            transcription.stopRecording()
        }
        .onChange(of: transcription.phase) { _, phase in
            UIApplication.shared.isIdleTimerDisabled = transcription.isBusy
            announce(phase)
        }
        .onDisappear {
            transcription.cancel()
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    private func announce(_ phase: AudioTranscription.Phase) {
        switch phase {
        case .done(let text): AccessibilityNotification.Announcement(text).post()
        case .failed(let failure): AccessibilityNotification.Announcement(String(localized: failure.message)).post()
        case .idle, .recording, .transcribing, .downloadingSpeechModel: break
        }
    }
}

// MARK: - Recording

private struct RecordingSection: View {
    let transcription: AudioTranscription
    @AppStorage(SharedSettings.Keys.waveformPreset, store: SharedSettings.defaults) private var preset = WaveformColorPreset.aurora

    var body: some View {
        Section {
            AuroraWaveform(level: transcription.level, preset: preset, glow: .bloom)
                .frame(height: 120)
                .frame(maxWidth: .infinity)
                .background(.black)
                .overlay(alignment: .bottom) {
                    if isRecording {
                        Text(length, format: .time(pattern: .minuteSecond))
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.bottom, 8)
                    }
                }
                .accessibilityHidden(true)
                .listRowInsets(EdgeInsets())

            if isRecording {
                Button("Stop", systemImage: "stop.fill", role: .destructive) { transcription.stopRecording() }
                    .modifier(RowButton(color: .red))
                    .accessibilityValue(Text(length, format: .units(allowed: [.minutes, .seconds], width: .wide)))
            } else {
                Button("Record", systemImage: "mic.fill") { transcription.startRecording() }
                    .modifier(RowButton(isDisabled: transcription.isBusy))
            }
        } footer: {
            Text("Record yourself or import an audio file, then copy the full transcription.")
        }
        .sensoryFeedback(.impact, trigger: isRecording)
    }

    private var isRecording: Bool { transcription.phase == .recording }
    private var length: Duration { .seconds(transcription.duration) }
}

// MARK: - Transcript

private struct TranscriptSection: View {
    let transcription: AudioTranscription

    var body: some View {
        switch transcription.phase {
        case .idle, .recording:
            EmptyView()
        case .transcribing:
            ProgressSection(title: "Transcribing…", onCancel: transcription.cancel)
        case .downloadingSpeechModel:
            ProgressSection(title: "Downloading speech recognition…", onCancel: transcription.cancel)
        case .done(let text):
            Section("Transcription") {
                Text(verbatim: text)
                    .textSelection(.enabled)
                CopyButton(text: text)
                    .id(text)
                ShareLink(item: text)
            }
        case .failed(let failure):
            Section {
                Label {
                    Text(failure.message)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
                if failure == .microphoneNotAllowed {
                    SettingsButton()
                }
                if transcription.canTryAgain {
                    Button("Try Again") { transcription.tryAgain() }
                }
            }
        }
    }
}

private struct ProgressSection: View {
    let title: LocalizedStringKey
    let onCancel: () -> Void

    var body: some View {
        Section {
            HStack(spacing: 12) {
                ProgressView()
                Text(title)
                Spacer()
                Button("Cancel", action: onCancel)
            }
        }
    }
}

/// Colors a button's icon and text alike. A form only does that for some of them.
private struct RowButton: ViewModifier {
    var color: Color?
    var isDisabled = false

    func body(content: Content) -> some View {
        content
            .foregroundStyle(.tint)
            .tint(isDisabled ? .gray : color)
            .disabled(isDisabled)
    }
}

private struct CopyButton: View {
    let text: String
    @State private var isCopied = false

    var body: some View {
        Button(isCopied ? "Copied" : "Copy", systemImage: isCopied ? "checkmark" : "doc.on.doc") {
            UIPasteboard.general.string = text
            isCopied = true
        }
        .contentTransition(.symbolEffect(.replace))
        .sensoryFeedback(.success, trigger: isCopied) { _, isCopied in isCopied }
        .task(id: isCopied) {
            guard isCopied else { return }
            try? await Task.sleep(for: .seconds(2))
            isCopied = false
        }
    }
}

private extension AudioTranscription.Failure {
    var message: LocalizedStringResource {
        switch self {
        case .microphoneNotAllowed: "Sotto needs the microphone to record. Allow it in Settings."
        case .microphoneUnavailable: "The microphone isn't available. Try again."
        case .unreadableFile: "This file doesn't have audio Sotto can read."
        case .languageUnavailable: "Apple can't transcribe this language here. Pick another one."
        case .nothingHeard: "No speech detected."
        case .transcriptionFailed: "Couldn't transcribe that. Try again."
        }
    }
}

#Preview {
    NavigationStack { TranscribeView() }
}
