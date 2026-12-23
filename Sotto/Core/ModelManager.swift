import Foundation
import os.log

private let logger = Logger(subsystem: "com.sotto.app", category: "ModelManager")

struct SottoTranscription: Sendable {
    let text: String
    let detectedLanguage: String?
    let duration: TimeInterval
}

struct SottoModel: Identifiable {
    let id: String
    let displayName: String
    let size: String
    let engine: Engine
    let speed: Double        // 0...1
    let accuracy: Double     // 0...1
    let languages: String
    let description: String

    enum Engine: String, CaseIterable {
        case whisperKit = "WhisperKit"
        case parakeet = "Parakeet"
        case cohere = "Cohere"
        case mlx = "MLX Audio"
    }
}

enum LoadPhase: Sendable {
    case downloading(progress: Double)
    case loading
}

@MainActor
protocol TranscriptionEngine {
    var engineName: String { get }
    func loadModel(_ model: SottoModel, onPhaseChange: @escaping (LoadPhase) -> Void) async throws
    func unloadModel()
    func deleteModel(_ model: SottoModel)
    func isModelDownloaded(_ model: SottoModel) -> Bool
    func transcribe(samples: [Float], language: String?) async throws -> SottoTranscription
}

@Observable
@MainActor
final class ModelManager {
    enum ModelState: Equatable {
        case notLoaded
        case downloading(progress: Double)
        case loading
        case ready
        case error(String)
    }

    private(set) var state: ModelState = .notLoaded
    private(set) var selectedModelId: String?
    private(set) var loadedModelId: String?
    private(set) var downloadedModelIds: Set<String> = []

    private var activeEngine: (any TranscriptionEngine)?
    private let engines: [SottoModel.Engine: any TranscriptionEngine]
    private var loadTask: Task<Void, Never>?

    static let availableModels: [SottoModel] = [
        SottoModel(id: "openai_whisper-tiny", displayName: "Whisper Tiny", size: "~39 MB", engine: .whisperKit,
                   speed: 0.95, accuracy: 0.4, languages: "99+ languages",
                   description: "Fastest Whisper model, good for quick notes"),
        SottoModel(id: "openai_whisper-base", displayName: "Whisper Base", size: "~74 MB", engine: .whisperKit,
                   speed: 0.85, accuracy: 0.55, languages: "99+ languages",
                   description: "Good balance for everyday use"),
        SottoModel(id: "openai_whisper-small", displayName: "Whisper Small", size: "~244 MB", engine: .whisperKit,
                   speed: 0.7, accuracy: 0.7, languages: "99+ languages",
                   description: "Reliable accuracy across many languages"),
        SottoModel(id: "openai_whisper-large-v3_turbo", displayName: "Whisper Large Turbo", size: "~800 MB", engine: .whisperKit,
                   speed: 0.6, accuracy: 0.85, languages: "99+ languages",
                   description: "Near-best accuracy with faster inference"),
        SottoModel(id: "openai_whisper-large-v3", displayName: "Whisper Large v3", size: "~1.5 GB", engine: .whisperKit,
                   speed: 0.35, accuracy: 0.95, languages: "99+ languages",
                   description: "Highest accuracy for professional transcription"),
        SottoModel(id: "parakeet-tdt-0.6b-v2", displayName: "Parakeet v2", size: "~600 MB", engine: .parakeet,
                   speed: 0.95, accuracy: 0.9, languages: "English only",
                   description: "Extremely fast, optimized for English"),
        SottoModel(id: "parakeet-ultra", displayName: "Parakeet Ultra", size: "~630 MB", engine: .parakeet,
                   speed: 0.9, accuracy: 0.95, languages: "25 European languages",
                   description: "Retrained v3, more accurate in every language at the same speed"),
        SottoModel(id: "phonon-2", displayName: "Phonon-2", size: "~360 MB", engine: .parakeet,
                   speed: 1.0, accuracy: 0.88, languages: "English only",
                   description: "Fastest Parakeet-family model, compact and English-only"),
        SottoModel(id: "cohere-transcribe-2.0-nano", displayName: "Cohere Transcribe Nano", size: "~455 MB", engine: .cohere,
                   speed: 0.9, accuracy: 0.93, languages: "14 languages",
                   description: "Fast and accurate in 14 languages, detected automatically"),
        SottoModel(id: "qwen3-asr-0.6b", displayName: "Qwen3 ASR", size: "~1 GB", engine: .mlx,
                   speed: 0.75, accuracy: 0.85, languages: "52 languages",
                   description: "Alibaba's multilingual ASR with automatic language detection"),
        SottoModel(id: "qwen3-asr-1.7b", displayName: "Qwen3 ASR Large", size: "~1.6 GB", engine: .mlx,
                   speed: 0.55, accuracy: 0.92, languages: "52 languages",
                   description: "Larger Qwen3 ASR for the best multilingual accuracy"),
        SottoModel(id: "sensevoice-small", displayName: "SenseVoice", size: "~890 MB", engine: .mlx,
                   speed: 0.85, accuracy: 0.8, languages: "5 languages",
                   description: "FunAudioLLM multilingual ASR with emotion detection"),
    ]

    var isModelReady: Bool { activeEngine != nil && loadedModelId != nil }
    var canTranscribe: Bool { isModelReady }

    var activeModelName: String? {
        guard let loadedModelId else { return nil }
        return Self.availableModels.first { $0.id == loadedModelId }?.displayName
    }

    var activeEngineName: String? {
        activeEngine?.engineName
    }

    init() {
        self.engines = [
            .whisperKit: WhisperKitEngine(),
            .parakeet: ParakeetEngine(),
            .cohere: CohereEngine(),
            .mlx: MLXEngine(),
        ]

        self.downloadedModelIds = Set(
            Self.availableModels
                .filter { self.engines[$0.engine]?.isModelDownloaded($0) ?? false }
                .map(\.id)
        )

        let savedId = UserDefaults.standard.string(forKey: UserDefaultsKeys.selectedModelId)
        self.selectedModelId = savedId

        // Only claim .loading when restoreLastModel will actually load something,
        // otherwise the row shows "Loading..." forever with nothing behind it.
        if let savedId, downloadedModelIds.contains(savedId) || Self.replacedModelIds[savedId] != nil {
            self.state = .loading
        }
    }

    func loadModel(_ model: SottoModel) {
        guard let engine = engines[model.engine] else { return }

        loadTask?.cancel()

        activeEngine?.unloadModel()
        activeEngine = nil
        loadedModelId = nil

        selectedModelId = model.id
        UserDefaults.standard.set(model.id, forKey: UserDefaultsKeys.selectedModelId)

        if engine.isModelDownloaded(model) {
            state = .loading
        } else {
            state = .downloading(progress: 0)
        }

        loadTask = Task { [weak self] in
            await self?.performLoad(model: model, engine: engine)
        }
    }

    private func performLoad(model: SottoModel, engine: any TranscriptionEngine) async {
        do {
            try await engine.loadModel(model) { [weak self] phase in
                Task { @MainActor in
                    guard let self, self.selectedModelId == model.id else { return }
                    switch phase {
                    case .downloading(let progress):
                        self.state = .downloading(progress: progress)
                    case .loading:
                        self.state = .loading
                    }
                }
            }
            try Task.checkCancellation()

            activeEngine = engine
            loadedModelId = model.id
            downloadedModelIds.insert(model.id)
            state = .ready
            logger.info("Model \(model.displayName) (\(model.engine.rawValue)) loaded")
        } catch is CancellationError {
            // The user (or a follow-up loadModel call) cancelled this load.
            // Don't clobber state — whoever cancelled is responsible for it.
            engine.unloadModel()
        } catch {
            engine.unloadModel()
            if Task.isCancelled {
                return
            }
            // Most post-download load failures (CoreML "Unable to load model",
            // "Error in reading the MIL network", "Compile the model with…")
            // are caused by partial/corrupt files left on disk from an
            // interrupted download. Wipe the cache so the next attempt
            // re-downloads instead of failing the same way again. The cost is
            // an extra download on a genuinely incompatible model, which is
            // acceptable next to the alternative of an unrecoverable loop.
            engine.deleteModel(model)
            downloadedModelIds.remove(model.id)
            activeEngine = nil
            loadedModelId = nil
            state = .error(error.localizedDescription)
            logger.error("Failed to load model, cache cleared: \(error.localizedDescription)")
        }
    }

    func cancelLoad() {
        switch state {
        case .downloading, .loading:
            break
        case .notLoaded, .ready, .error:
            return
        }

        // Capture which model was loading before we clear it, so we can wipe
        // its partial cache. Without this, AsrModels.downloadAndLoad on retry
        // sees partial files, returns "successfully", and the next step
        // (AsrManager.loadModels) hangs on the corrupt CoreML data —
        // AsrManager.loadModels does not honor Task cancellation.
        let cancelledModel = selectedModelId.flatMap { id in
            Self.availableModels.first { $0.id == id }
        }

        loadTask?.cancel()
        loadTask = nil
        activeEngine?.unloadModel()
        activeEngine = nil
        loadedModelId = nil
        state = .notLoaded
        // Forget the selection so a corrupt cached model can't re-trigger
        // the hang on next launch via restoreLastModel().
        selectedModelId = nil
        UserDefaults.standard.removeObject(forKey: UserDefaultsKeys.selectedModelId)

        if let cancelledModel {
            engines[cancelledModel.engine]?.deleteModel(cancelledModel)
            downloadedModelIds.remove(cancelledModel.id)
        }
    }

    func unloadModel() {
        loadTask?.cancel()
        loadTask = nil
        activeEngine?.unloadModel()
        activeEngine = nil
        loadedModelId = nil
        state = .notLoaded
    }

    func deleteModel(_ model: SottoModel) {
        if loadedModelId == model.id { unloadModel() }
        engines[model.engine]?.deleteModel(model)
        downloadedModelIds.remove(model.id)
    }

    func isModelDownloaded(_ model: SottoModel) -> Bool {
        downloadedModelIds.contains(model.id)
    }

    /// Models Sotto no longer ships, mapped to the model that replaced them.
    private static let replacedModelIds = [
        "parakeet-tdt-0.6b-v3": "parakeet-ultra",
    ]

    func restoreLastModel() {
        guard let savedId = UserDefaults.standard.string(forKey: UserDefaultsKeys.selectedModelId) else { return }

        // The saved model was retired in an update. Move to its replacement even if that
        // means a download, so updating never leaves dictation without a model.
        if let replacementId = Self.replacedModelIds[savedId],
           let replacement = Self.availableModels.first(where: { $0.id == replacementId }) {
            logger.info("Saved model \(savedId) was retired, switching to \(replacementId)")
            loadModel(replacement)
            return
        }

        guard let model = Self.availableModels.first(where: { $0.id == savedId }),
              isModelDownloaded(model) else { return }
        loadModel(model)
    }

    func transcribe(samples: [Float], language: String?) async throws -> SottoTranscription {
        guard let engine = activeEngine else {
            throw TranscriptionError.engineNotConfigured
        }
        return try await engine.transcribe(samples: samples, language: language)
    }
}

enum TranscriptionError: LocalizedError {
    case engineNotConfigured
    case unknownModel(String)

    var errorDescription: String? {
        switch self {
        case .engineNotConfigured:
            "No model loaded. Please download and select a model in Settings."
        case .unknownModel(let id):
            "Unknown model \"\(id)\"."
        }
    }
}
