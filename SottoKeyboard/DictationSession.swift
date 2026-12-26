import AVFAudio
import Foundation
import Observation
import SottoKit
import os

nonisolated private let logger = Logger(subsystem: "com.sotto.app", category: "DictationSession")

/// One keyboard's dictation, from the tap that opens the microphone to the text it types.
@Observable
final class DictationSession {
    enum Phase: Equatable {
        case idle
        /// Waiting for the microphone. Nothing is being heard yet.
        case starting
        case recording
        case transcribing
        /// The language's speech model wasn't on this iPhone, so it's downloading before transcribing.
        case downloadingSpeechModel
        case failed(Failure)
    }

    enum Failure: Equatable {
        case microphoneNotAllowed
        case microphoneUnavailable
        case notEnoughMemory
        case languageUnavailable
        case nothingHeard
        case transcriptionFailed
    }

    private(set) var phase: Phase = .idle
    /// How loud the voice is, from 0 to 1.
    private(set) var level: Float = 0

    /// Types the finished text.
    @ObservationIgnored var onText: ((String) -> Void)?

    @ObservationIgnored private let aiService = AIService()
    @ObservationIgnored private var recording: RecordingFile?
    @ObservationIgnored private var transcription: Task<Void, Never>?

    /// Longer recordings end by themselves, in case the keyboard was left listening.
    private static let maximumDuration: TimeInterval = 5 * 60
    /// iOS closes a keyboard that uses too much memory. Below this, opening the microphone could do that.
    private static let requiredMemory = 32 * 1_048_576
    private static let audioSessionQueue = DispatchQueue(label: "com.sotto.keyboard.audio-session")

    /// What a tap on the dictation bar does.
    func toggle() {
        switch phase {
        case .idle, .failed: start()
        case .starting: cancel()
        case .recording: finish()
        case .transcribing, .downloadingSpeechModel: break
        }
    }

    /// Drops the dictation without typing anything.
    func cancel() {
        WebMicrophone.shared.cancel()
        transcription?.cancel()
        transcription = nil
        discardRecording()
        phase = .idle
    }

    private func start() {
        guard Self.hasEnoughMemory else {
            // Makes room for the next try.
            KeyboardModel.shared.release()
            phase = .failed(.notEnoughMemory)
            return
        }
        phase = .starting
        // In case it isn't loaded yet, or a memory warning removed it.
        KeyboardModel.shared.warmUp()
        allowHapticsWhileRecording()
        if Self.usesAI, aiService.isAvailable {
            aiService.prewarm()
        }
        WebMicrophone.shared.start { [weak self] event in
            self?.handle(event)
        }
    }

    private func finish() {
        level = 0
        phase = .transcribing
        WebMicrophone.shared.stop()
    }

    private func fail(_ failure: Failure) {
        WebMicrophone.shared.cancel()
        discardRecording()
        phase = .failed(failure)
    }

    private func discardRecording() {
        level = 0
        recording?.delete()
        recording = nil
    }

    private func handle(_ event: WebMicrophone.Event) {
        switch event {
        case .started(let sampleRate):
            openRecording(sampleRate: sampleRate)
        case .samples(let samples, let rms):
            append(samples, rms: rms)
        case .stopped:
            transcribeRecording()
        case .failed(.notAllowed):
            fail(.microphoneNotAllowed)
        case .failed(.unavailable):
            fail(.microphoneUnavailable)
        }
    }

    private func openRecording(sampleRate: Double) {
        do {
            recording = try RecordingFile(sampleRate: sampleRate)
        } catch {
            logger.error("Couldn't create the recording: \(error.localizedDescription)")
            fail(.microphoneUnavailable)
        }
    }

    private func append(_ samples: Data, rms: Float) {
        guard let recording else { return }
        do {
            try recording.append(samples)
        } catch {
            logger.error("Couldn't write the recording: \(error.localizedDescription)")
            fail(.microphoneUnavailable)
            return
        }

        // The last samples arrive after `finish`, when the wave should already be at rest.
        guard phase == .starting || phase == .recording else { return }
        phase = .recording
        level = AudioLevelMeter.normalizedLevel(rms: rms)
        if recording.duration >= Self.maximumDuration {
            finish()
        }
    }

    private func transcribeRecording() {
        guard let recording, recording.duration > 0 else {
            fail(.microphoneUnavailable)
            return
        }
        self.recording = nil
        recording.close()
        level = 0
        phase = .transcribing

        transcription = Task {
            let outcome = await transcribe(recording)
            recording.delete()
            guard !Task.isCancelled else { return }
            transcription = nil

            switch outcome {
            case .success(let text):
                phase = .idle
                onText?(text)
            case .failure(let failure):
                phase = .failed(failure)
            }
        }
    }

    private enum Outcome {
        case success(String)
        case failure(Failure)
    }

    private func transcribe(_ recording: RecordingFile) async -> Outcome {
        let transcriber = await AppleSpeechTranscriber.firstSupported(of: SharedSettings.dictationLanguages)
        let hasAppleModel = await transcriber?.isInstalled() ?? false
        if !hasAppleModel {
            // Without Apple's model to fall back on, Sotto's is worth waiting for.
            await KeyboardModel.shared.finishLoading()
        }
        if let text = await KeyboardModel.shared.transcribe(recording.url, duration: recording.duration) {
            guard text.isEmpty else { return .success(await improve(text)) }
            // Apple may catch a short word that Sotto's model missed, but that isn't worth a download.
            guard hasAppleModel else { return .failure(.nothingHeard) }
        }
        guard let transcriber else { return .failure(.languageUnavailable) }
        do {
            try await transcriber.install { [weak self] _ in
                guard self?.phase == .transcribing else { return }
                self?.phase = .downloadingSpeechModel
            }
            let text = try await transcriber.transcribe(recording.url, vocabulary: SharedSettings.vocabulary)
            guard !text.isEmpty else { return .failure(.nothingHeard) }
            return .success(await improve(text))
        } catch {
            logger.error("Transcription failed: \(error.localizedDescription)")
            return .failure(.transcriptionFailed)
        }
    }

    /// Runs the Apple Intelligence steps turned on in the app. A step that fails or takes too long is skipped.
    private func improve(_ text: String) async -> String {
        guard Self.usesAI, aiService.isAvailable else { return text }
        var result = text

        if SharedSettings.isPolishEnabled {
            result = await apply("Polish", to: result, timeout: 10) { [aiService] in
                try await aiService.polish($0)
            }
        }
        if let language = SharedSettings.translationLanguage {
            result = await apply("Translate", to: result, timeout: 15) { [aiService] in
                try await aiService.translate($0, to: language)
            }
        }
        return result
    }

    private func apply(
        _ step: String,
        to text: String,
        timeout: TimeInterval,
        using operation: @escaping @Sendable (String) async throws -> String
    ) async -> String {
        guard !Task.isCancelled else { return text }
        do {
            let result = try await withAITimeout(seconds: timeout) { try await operation(text) }
            return result.isEmpty ? text : result
        } catch {
            logger.warning("\(step) was skipped: \(error.localizedDescription)")
            return text
        }
    }

    private static var usesAI: Bool {
        SharedSettings.isPolishEnabled || SharedSettings.translationLanguage != nil
    }

    /// iOS silences haptics while an app records. This is slow enough to drop frames on the main thread.
    private func allowHapticsWhileRecording() {
        Self.audioSessionQueue.async {
            do {
                try AVAudioSession.sharedInstance().setAllowHapticsAndSystemSoundsDuringRecording(true)
            } catch {
                logger.error("Couldn't keep haptics on: \(error.localizedDescription)")
            }
        }
    }

    private static var hasEnoughMemory: Bool {
        let available = os_proc_available_memory()
        // The simulator has no limit and reports 0.
        return available == 0 || available >= requiredMemory
    }
}
