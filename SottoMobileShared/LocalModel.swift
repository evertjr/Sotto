import FluidAudio
import Foundation
import SottoKit
import WhisperKit
import notify

/// A speech model that Sotto downloads and runs itself, instead of Apple's. They're in the App Group,
/// so the keyboard can load what the app downloads.
///
/// The Mac app's Qwen3 ASR and SenseVoice aren't here because MLX keeps their weights in the keyboard's
/// own memory. Whisper Large v3 is too large, and Phonon-2 takes minutes to get ready the first time.
nonisolated enum LocalModel: String, CaseIterable, Identifiable {
    case parakeetUltra
    case parakeetV2
    case cohereNano
    case whisperLargeTurbo
    case whisperSmall
    case whisperBase
    case whisperTiny

    enum Family: String, CaseIterable, Identifiable {
        case parakeet = "Parakeet"
        case cohere = "Cohere"
        case whisper = "Whisper"

        var id: String { rawValue }
        var models: [LocalModel] { LocalModel.allCases.filter { $0.family == self && $0.isSupported } }
    }

    enum LanguageChoice {
        /// It always finds out by itself.
        case detected
        case englishOnly
        /// Someone can pick a language or leave it automatic.
        case any
    }

    /// What the keyboard last said about a model, for the app to explain.
    enum KeyboardStatus: String {
        case preparing
        case ready
        case notEnoughMemory
        /// iOS closed the keyboard twice while the model was working, so it's left out until it's picked again, or for a day.
        case closedByIOS
        /// The last recording was longer than the keyboard can give it.
        case tooLong
        case failed
    }

    private enum Backend {
        case parakeet(ParakeetModel)
        case cohere
        case whisper(WhisperModel)
    }

    /// The model for the next dictation, or `nil` for Apple's speech recognition.
    @MainActor
    static var inUse: LocalModel? {
        guard let picked = SharedSettings.speechModel, picked.isDownloaded else { return nil }
        return picked
    }

    var id: String { rawValue }

    var name: String {
        switch self {
        case .parakeetUltra: "Parakeet Ultra"
        case .parakeetV2: "Parakeet v2"
        case .cohereNano: "Cohere Transcribe Nano"
        case .whisperLargeTurbo: "Whisper Large Turbo"
        case .whisperSmall: "Whisper Small"
        case .whisperBase: "Whisper Base"
        case .whisperTiny: "Whisper Tiny"
        }
    }

    var family: Family {
        switch backend {
        case .parakeet: .parakeet
        case .cohere: .cohere
        case .whisper: .whisper
        }
    }

    var languageChoice: LanguageChoice {
        switch self {
        case .parakeetUltra: .detected
        case .parakeetV2: .englishOnly
        case .cohereNano, .whisperLargeTurbo, .whisperSmall, .whisperBase, .whisperTiny: .any
        }
    }

    /// Whether this device has the memory to run it.
    var isSupported: Bool {
        // Devices report a bit less than their 6 or 8 GB.
        let minimumMemory: UInt64 = self == .cohereNano ? 7_000_000_000 : 5_000_000_000
        return ProcessInfo.processInfo.physicalMemory > minimumMemory
    }

    var formattedSize: String {
        downloadSize.formatted(.byteCount(style: .file))
    }

    private var downloadSize: Measurement<UnitInformationStorage> {
        let megabytes: Double = switch self {
        case .parakeetUltra: 632
        case .parakeetV2: 465
        case .cohereNano: 455
        case .whisperLargeTurbo: 630
        case .whisperSmall: 220
        case .whisperBase: 150
        case .whisperTiny: 80
        }
        return Measurement(value: megabytes, unit: .megabytes)
    }

    private var backend: Backend {
        switch self {
        case .parakeetUltra: .parakeet(.ultra)
        case .parakeetV2: .parakeet(.v2)
        case .cohereNano: .cohere
        case .whisperLargeTurbo: .whisper(.largeTurbo)
        case .whisperSmall: .whisper(.small)
        case .whisperBase: .whisper(.base)
        case .whisperTiny: .whisper(.tiny)
        }
    }

    /// Whether someone can pick this language for it.
    /// - Parameter identifier: BCP 47.
    func covers(_ identifier: String) -> Bool {
        switch backend {
        case .parakeet: false
        case .cohere: CohereModel.covers(identifier)
        case .whisper: WhisperModel.covers(identifier)
        }
    }

    // MARK: - Files

    static let folder: URL = {
        let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: SharedSettings.appGroup)
        return (container ?? .applicationSupportDirectory).appending(path: "Library/Application Support/Models")
    }()

    var isDownloaded: Bool {
        switch backend {
        case .parakeet(let model): model.isDownloaded
        case .cohere: CohereModel.isDownloaded
        case .whisper(let model): model.isDownloaded
        }
    }

    /// Whether there's room for the download, plus what Core ML writes when it compiles the model.
    var hasFreeSpace: Bool {
        let values = try? URL.homeDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        guard let available = values?.volumeAvailableCapacityForImportantUsage else { return true }
        return Double(available) > downloadSize.converted(to: .bytes).value * 2
    }

    /// Picks up where it left off if an earlier download was interrupted.
    /// - Parameter onProgress: receives how much is done, from 0 to 1.
    func download(onProgress: @escaping @Sendable (Double) -> Void) async throws {
        var folder = Self.folder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)

        switch backend {
        case .parakeet(let model): try await model.download(onProgress: onProgress)
        case .cohere: try await CohereModel.download(onProgress: onProgress)
        case .whisper(let model): try await model.download(onProgress: onProgress)
        }
    }

    func delete() throws {
        let directory = switch backend {
        case .parakeet(let model): model.directory
        case .cohere: CohereModel.directory
        case .whisper(let model): model.directory
        }
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        try FileManager.default.removeItem(at: directory)
    }

    // MARK: - Finished downloads

    private static let downloadNotification = "\(SharedSettings.appGroup).modelDownloaded"

    /// Tells the keyboard, which may be open, that a download finished.
    static func announceDownload() {
        notify_post(downloadNotification)
    }

    /// Runs `action` every time the app finishes a download, for as long as the process lives.
    static func onDownload(_ action: @escaping @MainActor () -> Void) {
        var token: Int32 = 0
        notify_register_dispatch(downloadNotification, &token, .main) { _ in
            MainActor.assumeIsolated(action)
        }
    }

    // MARK: - Transcription

    /// Loads the model. The first time, Core ML also compiles it for this device, which takes a while.
    func load() async throws -> LoadedModel {
        switch backend {
        case .parakeet(let model): .parakeet(try await model.load())
        case .cohere: .cohere(try await CohereModel.load())
        case .whisper(let model): .whisper(try await model.load())
        }
    }
}

/// A `LocalModel` in memory.
nonisolated enum LoadedModel {
    case parakeet(AsrManager)
    case cohere(CoherePipeline.LoadedModels)
    case whisper(WhisperKit)

    /// The text spoken in `recording`, or an empty string if nobody spoke.
    /// - Parameters:
    ///   - vocabulary: words to listen for. Only Whisper can use them.
    ///   - language: BCP 47, or `nil` to detect it. Parakeet always detects it.
    func transcribe(_ recording: URL, vocabulary: Vocabulary, language: String?) async throws -> String {
        switch self {
        case .parakeet(let manager):
            try await ParakeetModel.transcribe(recording, with: manager)
        case .cohere(let models):
            try await CohereModel.transcribe(recording, with: models, language: language)
        case .whisper(let kit):
            try await WhisperModel.transcribe(recording, with: kit, vocabulary: vocabulary, language: language)
        }
    }

    func unload() async {
        switch self {
        case .parakeet(let manager): await manager.cleanup()
        // Its memory goes with the last reference.
        case .cohere: break
        case .whisper(let kit): await kit.unloadModels()
        }
    }
}
