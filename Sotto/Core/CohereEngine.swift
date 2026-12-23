import FluidAudio
import Foundation
import os.log

private let logger = Logger(subsystem: "com.sotto.app", category: "CohereEngine")

/// Cohere Transcribe 2.0 Nano on the Neural Engine, through FluidAudio's `CoherePipeline`.
@MainActor
final class CohereEngine: TranscriptionEngine {
    let engineName = "Cohere"

    /// Skips the word timestamp files (55 MB), which Sotto has no use for.
    private static let downloadVariant = "base"
    /// The Core ML bundles `downloadVariant` downloads.
    private static let requiredBundles = [
        ModelNames.CohereTranscribe.encoderV3CompiledFile,
        ModelNames.CohereTranscribe.crossKVCompiledFile,
        ModelNames.CohereTranscribe.decoderCacheExternalV5Int8CompiledFile,
    ]

    private let pipeline = CoherePipeline()
    private var models: CoherePipeline.LoadedModels?

    func loadModel(_ model: SottoModel, onPhaseChange: @escaping (LoadPhase) -> Void) async throws {
        guard let checkpoint = cohereModel(for: model) else {
            throw TranscriptionError.unknownModel(model.id)
        }

        // The download lists the repo first, so it needs the network even when every file is here.
        if !isModelDownloaded(model) {
            onPhaseChange(.downloading(progress: 0))
            try await ModelHub.download(
                checkpoint.repo,
                to: MLModelConfigurationUtils.defaultModelsDirectory(),
                variant: Self.downloadVariant
            ) { progress in
                // FluidAudio keeps the second half of the range for compiling, which this call doesn't do.
                onPhaseChange(.downloading(progress: min(progress.fractionCompleted * 2, 1)))
            }
            try Task.checkCancellation()
        }

        onPhaseChange(.loading)
        let directory = MLModelConfigurationUtils.defaultModelsDirectory(for: checkpoint.repo)
        let loaded = try await CoherePipeline.loadModels(
            encoderDir: directory,
            decoderDir: directory,
            vocabDir: directory,
            model: checkpoint,
            wordTimestamps: false
        )
        try Task.checkCancellation()

        models = loaded
        logger.info("Cohere model loaded: \(model.displayName)")
    }

    func unloadModel() {
        models = nil
    }

    func deleteModel(_ model: SottoModel) {
        guard let checkpoint = cohereModel(for: model) else { return }
        ModelHub.clearCache(for: checkpoint.repo, directory: MLModelConfigurationUtils.defaultModelsDirectory())
    }

    /// Checks the files inside each bundle, because quitting mid-download leaves partial bundle folders behind.
    func isModelDownloaded(_ model: SottoModel) -> Bool {
        guard let checkpoint = cohereModel(for: model) else { return false }
        let directory = MLModelConfigurationUtils.defaultModelsDirectory(for: checkpoint.repo)
        let bundleFiles = Self.requiredBundles.flatMap { bundle in
            ["coremldata.bin", "model.mil", "weights/weight.bin"].map { "\(bundle)/\($0)" }
        }
        return (bundleFiles + [ModelNames.CohereTranscribe.vocab]).allSatisfy { file in
            FileManager.default.fileExists(atPath: directory.appendingPathComponent(file).path)
        }
    }

    func transcribe(samples: [Float], language: String?) async throws -> SottoTranscription {
        guard let models else { throw TranscriptionError.engineNotConfigured }

        // Without a supported language, the model detects it from the audio.
        let cohereLanguage = language.flatMap { code in
            let primary = code.split(separator: "-").first.map(String.init) ?? code
            return CohereAsrConfig.Language(rawValue: primary.lowercased())
        }

        let result = try await pipeline.transcribeLong(
            audio: samples,
            models: models,
            language: cohereLanguage,
            transcriptMode: .clean,
            skipSilentWindows: true
        )

        return SottoTranscription(
            text: Self.removingWrappingQuotes(from: result.text),
            detectedLanguage: nil,
            duration: Double(samples.count) / Double(CohereAsrConfig.sampleRate)
        )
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

    private func cohereModel(for model: SottoModel) -> CohereAsrConfig.Model? {
        switch model.id {
        case "cohere-transcribe-2.0-nano": .transcribe2Nano
        default: nil
        }
    }
}
