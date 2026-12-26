import CoreML
import FluidAudio
import Foundation

/// Cohere Transcribe 2.0 Nano, set up like in the Mac app.
nonisolated enum CohereModel {
    private static let checkpoint = CohereAsrConfig.Model.transcribe2Nano
    /// Skips the word timestamp files (55 MB), which Sotto has no use for.
    private static let downloadVariant = "base"
    /// The Core ML bundles `downloadVariant` downloads.
    private static let requiredBundles = [
        ModelNames.CohereTranscribe.encoderV3CompiledFile,
        ModelNames.CohereTranscribe.crossKVCompiledFile,
        ModelNames.CohereTranscribe.decoderCacheExternalV5Int8CompiledFile,
    ]

    /// Whether it knows a language.
    /// - Parameter identifier: BCP 47.
    static func covers(_ identifier: String) -> Bool {
        language(for: identifier) != nil
    }

    // MARK: - Files

    /// FluidAudio expects its own name for the folder.
    static var directory: URL { LocalModel.folder.appending(path: checkpoint.repo.folderName) }

    /// Checks the files inside each bundle, because an interrupted download leaves partial ones behind.
    static var isDownloaded: Bool {
        let bundleFiles = requiredBundles.flatMap { bundle in
            ["coremldata.bin", "model.mil", "weights/weight.bin"].map { "\(bundle)/\($0)" }
        }
        return (bundleFiles + [ModelNames.CohereTranscribe.vocab]).allSatisfy { file in
            FileManager.default.fileExists(atPath: directory.appending(path: file).path)
        }
    }

    static func download(onProgress: @escaping @Sendable (Double) -> Void) async throws {
        try await ModelHub.download(checkpoint.repo, to: LocalModel.folder, variant: downloadVariant) { progress in
            // FluidAudio keeps the second half of the range for compiling, which this call doesn't do.
            onProgress(min(progress.fractionCompleted * 2, 1))
        }
        try Task.checkCancellation()
        guard isDownloaded else { throw CocoaError(.fileNoSuchFile) }
    }

    // MARK: - Transcription

    @concurrent
    static func load() async throws -> CoherePipeline.LoadedModels {
        try await CoherePipeline.loadModels(
            encoderDir: directory,
            decoderDir: directory,
            vocabDir: directory,
            model: checkpoint,
            // The Neural Engine's memory doesn't count against the keyboard. The GPU's does.
            computeUnits: .cpuAndNeuralEngine,
            wordTimestamps: false
        )
    }

    @concurrent
    static func transcribe(
        _ recording: URL,
        with models: CoherePipeline.LoadedModels,
        language identifier: String?
    ) async throws -> String {
        let samples = try AudioConverter().resampleAudioFile(recording)
        let result = try await CoherePipeline().transcribeLong(
            audio: samples,
            models: models,
            // Without one, the model detects it.
            language: identifier.flatMap(language),
            transcriptMode: .clean,
            skipSilentWindows: true
        )
        return removingWrappingQuotes(from: result.text)
    }

    private static func language(for identifier: String) -> CohereAsrConfig.Language? {
        Locale(identifier: identifier).language.languageCode.flatMap { CohereAsrConfig.Language(rawValue: $0.identifier) }
    }

    /// Nano sometimes puts a whole dictation in quotation marks nobody said (anomalyco/hex#3716).
    /// Quotes around only part of the text are left alone.
    private static func removingWrappingQuotes(from text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let quotePairs: [(open: Character, close: Character)] = [("\"", "\""), ("\u{201C}", "\u{201D}")]

        for pair in quotePairs where trimmed.count > 2 && trimmed.first == pair.open && trimmed.last == pair.close {
            let inner = trimmed.dropFirst().dropLast()
            guard !inner.contains(pair.open), !inner.contains(pair.close) else { return trimmed }
            return inner.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return trimmed
    }
}
