import FluidAudio
import Foundation

/// NVIDIA's Parakeet and the versions retrained from it.
nonisolated struct ParakeetModel {
    /// Detects the language by itself, among `ultraLanguages`.
    static let ultra = ParakeetModel(version: .ultra, repository: .parakeetUltra)
    /// English only.
    static let v2 = ParakeetModel(version: .v2, repository: .parakeetV2)

    private static let ultraLanguages: Set<String> = [
        "bg", "cs", "da", "de", "el", "en", "es", "et", "fi", "fr", "hr", "hu", "it",
        "lt", "lv", "mt", "nl", "pl", "pt", "ro", "ru", "sk", "sl", "sv", "uk",
    ]

    private let version: AsrModelVersion
    private let repository: Repo

    /// Whether Parakeet Ultra knows a language.
    /// - Parameter identifier: BCP 47.
    static func ultraCovers(_ identifier: String) -> Bool {
        guard let code = Locale(identifier: identifier).language.languageCode?.identifier else { return false }
        return ultraLanguages.contains(code)
    }

    // MARK: - Files

    /// FluidAudio expects its own name for the folder.
    var directory: URL { LocalModel.folder.appending(path: repository.folderName) }

    var isDownloaded: Bool {
        AsrModels.modelsExist(at: directory, version: version)
    }

    func download(onProgress: @escaping @Sendable (Double) -> Void) async throws {
        try await ModelHub.download(repository, to: LocalModel.folder) { progress in
            // FluidAudio keeps the second half of the range for compiling, which this call doesn't do.
            onProgress(min(progress.fractionCompleted * 2, 1))
        }
        try Task.checkCancellation()
        guard isDownloaded else { throw CocoaError(.fileNoSuchFile) }
    }

    // MARK: - Transcription

    @concurrent
    func load() async throws -> AsrManager {
        let models = try AsrModels.loadLocal(from: directory, version: version)
        try Task.checkCancellation()
        // One piece at a time, reading longer recordings from disk, to use as little memory as possible.
        let manager = AsrManager(config: ASRConfig(
            parallelChunkConcurrency: 1,
            streamingThreshold: ASRConstants.maxModelSamples
        ))
        try await manager.loadModels(models)
        return manager
    }

    static func transcribe(_ recording: URL, with manager: AsrManager) async throws -> String {
        var decoderState = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
        let result = try await manager.transcribe(recording, decoderState: &decoderState)
        return result.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
