import AVFAudio
import Foundation
import Observation
import SottoKit
import os

nonisolated private let logger = Logger(subsystem: "com.sotto.app", category: "AudioTranscription")

/// Turns a recording made in the app, or an audio file, into text.
@Observable
final class AudioTranscription {
    enum Phase: Equatable {
        case idle
        case recording
        case transcribing
        case downloadingSpeechModel
        case done(String)
        case failed(Failure)
    }

    enum Failure: Error, Equatable {
        case microphoneNotAllowed
        case microphoneUnavailable
        case unreadableFile
        case languageUnavailable
        case nothingHeard
        case transcriptionFailed
    }

    private(set) var phase: Phase = .idle
    /// How loud the voice is, from 0 to 1.
    private(set) var level: Float = 0
    private(set) var duration: TimeInterval = 0

    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var task: Task<Void, Never>?
    /// The last audio, kept so a failed transcription can be tried again.
    @ObservationIgnored private var source: URL?
    /// Loaded once, since that takes a moment.
    @ObservationIgnored private var loaded: (model: LocalModel, engine: LoadedModel)?

    /// What the larger models need to load here, where their weights count.
    private static let modelMemory = 1_500 * 1_048_576
    private static let recordingURL = URL.temporaryDirectory.appending(path: "recording.wav")

    var isBusy: Bool {
        switch phase {
        case .recording, .transcribing, .downloadingSpeechModel: true
        case .idle, .done, .failed: false
        }
    }

    var canTryAgain: Bool {
        guard case .failed(let failure) = phase, source != nil else { return false }
        return failure == .transcriptionFailed || failure == .languageUnavailable
    }

    // MARK: - Recording

    func startRecording() {
        guard !isBusy else { return }
        source = nil
        level = 0
        duration = 0
        phase = .recording
        task = Task { await record() }
    }

    func stopRecording() {
        guard phase == .recording, let recorder else { return }
        recorder.stop()
        self.recorder = nil
        level = 0
        source = Self.recordingURL
        transcribeSource()
    }

    /// Stops whatever is running and drops its result.
    func cancel() {
        task?.cancel()
        task = nil
        if let recorder {
            recorder.stop()
            self.recorder = nil
            Task { await Self.deactivateAudioSession() }
        }
        level = 0
        guard isBusy else { return }
        phase = .idle
    }

    private func record() async {
        guard await AVAudioApplication.requestRecordPermission() else {
            phase = .failed(.microphoneNotAllowed)
            return
        }
        do {
            try await Self.activateAudioSession()
            guard !Task.isCancelled else {
                await Self.deactivateAudioSession()
                return
            }
            let recorder = try AVAudioRecorder(url: Self.recordingURL, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 16_000,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16,
            ])
            recorder.isMeteringEnabled = true
            guard recorder.record() else { throw Failure.microphoneUnavailable }
            self.recorder = recorder
            await meter(recorder)
        } catch {
            logger.error("Couldn't record: \(error.localizedDescription)")
            await Self.deactivateAudioSession()
            guard !Task.isCancelled else { return }
            phase = .failed(.microphoneUnavailable)
        }
    }

    /// Follows the recording until it ends, which a phone call can also cause.
    private func meter(_ recorder: AVAudioRecorder) async {
        while recorder.isRecording {
            recorder.updateMeters()
            level = AudioLevelMeter.normalizedLevel(rms: pow(10, recorder.averagePower(forChannel: 0) / 20))
            duration = recorder.currentTime
            try? await Task.sleep(for: .milliseconds(33))
        }
        guard self.recorder === recorder else { return }
        stopRecording()
    }

    @concurrent
    nonisolated private static func activateAudioSession() async throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record)
        try session.setActive(true)
    }

    @concurrent
    nonisolated private static func deactivateAudioSession() async {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    // MARK: - Transcription

    func transcribe(_ file: URL) {
        guard !isBusy else { return }
        source = file
        transcribeSource()
    }

    func tryAgain() {
        guard canTryAgain else { return }
        transcribeSource()
    }

    private func transcribeSource() {
        guard let source else { return }
        phase = .transcribing
        task = Task {
            await Self.deactivateAudioSession()
            // Files from outside the app are only readable in between these.
            let isScoped = source.startAccessingSecurityScopedResource()
            defer {
                if isScoped {
                    source.stopAccessingSecurityScopedResource()
                }
            }
            let result: Phase
            do {
                result = .done(try await text(in: source))
            } catch let failure as Failure {
                result = .failed(failure)
            } catch {
                logger.error("Transcription failed: \(error.localizedDescription)")
                result = .failed(.transcriptionFailed)
            }
            guard !Task.isCancelled else { return }
            phase = result
        }
    }

    private func text(in audio: URL) async throws -> String {
        guard let file = try? AVAudioFile(forReading: audio), file.length > 0 else { throw Failure.unreadableFile }
        file.close()

        if let text = await localModelText(in: audio) {
            guard !text.isEmpty else { throw Failure.nothingHeard }
            return text
        }
        try Task.checkCancellation()
        guard let transcriber = await AppleSpeechTranscriber.firstSupported(of: SharedSettings.dictationLanguages) else {
            throw Failure.languageUnavailable
        }
        try await transcriber.install { [weak self] _ in
            guard self?.phase == .transcribing else { return }
            self?.phase = .downloadingSpeechModel
        }
        try Task.checkCancellation()
        phase = .transcribing
        let text = try await transcriber.transcribe(audio, vocabulary: SharedSettings.vocabulary)
        guard !text.isEmpty else { throw Failure.nothingHeard }
        return text
    }

    /// The text Sotto's own model hears, or `nil` when Apple's speech recognition should do it instead.
    private func localModelText(in audio: URL) async -> String? {
        guard let model = LocalModel.inUse else { return nil }
        do {
            guard let engine = try await loadedEngine(for: model) else { return nil }
            return try await engine.transcribe(
                audio,
                vocabulary: SharedSettings.vocabulary,
                language: SharedSettings.spokenLanguage
            )
        } catch {
            logger.error("\(model.name) couldn't transcribe: \(error.localizedDescription)")
            return nil
        }
    }

    private func loadedEngine(for model: LocalModel) async throws -> LoadedModel? {
        if let loaded {
            if loaded.model == model { return loaded.engine }
            self.loaded = nil
            await loaded.engine.unload()
        }
        let available = os_proc_available_memory()
        // The simulator has no limit and reports 0.
        guard available == 0 || available >= Self.modelMemory else { return nil }
        let engine = try await model.load()
        loaded = (model, engine)
        return engine
    }
}
