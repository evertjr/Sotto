import CoreML
import Foundation
import SottoKit
import WhisperKit

/// Whisper, which takes the words in Vocabulary as a prompt, like in the Mac app.
nonisolated struct WhisperModel {
    static let largeTurbo = WhisperModel(variant: "openai_whisper-large-v3-v20240930_626MB", tokenizer: .largev3)
    static let small = WhisperModel(variant: "openai_whisper-small_216MB", tokenizer: .small)
    static let base = WhisperModel(variant: "openai_whisper-base", tokenizer: .base)
    static let tiny = WhisperModel(variant: "openai_whisper-tiny", tokenizer: .tiny)

    private static let repository = "argmaxinc/whisperkit-coreml"

    /// The folder's name in `repository`.
    private let variant: String
    private let tokenizer: ModelVariant

    /// Whether it knows a language.
    /// - Parameter identifier: BCP 47.
    static func covers(_ identifier: String) -> Bool {
        languageCode(for: identifier) != nil
    }

    // MARK: - Files

    /// Everything the model needs, including its tokenizer, which comes from another repository.
    var directory: URL { LocalModel.folder.appending(path: variant) }

    private var modelFolder: URL { directory.appending(path: "models/\(Self.repository)/\(variant)") }

    /// Written last, since an interrupted download leaves files behind too.
    private var completionMark: URL { directory.appending(path: "complete") }

    var isDownloaded: Bool {
        FileManager.default.fileExists(atPath: completionMark.path)
    }

    func download(onProgress: @escaping @Sendable (Double) -> Void) async throws {
        _ = try await WhisperKit.download(variant: variant, downloadBase: directory, from: Self.repository) { progress in
            onProgress(progress.fractionCompleted)
        }
        try Task.checkCancellation()
        // Downloaded here so the keyboard never has to go online.
        _ = try await ModelUtilities.loadTokenizer(for: tokenizer, tokenizerFolder: directory)
        try Task.checkCancellation()
        try Data().write(to: completionMark)
    }

    // MARK: - Transcription

    @concurrent
    func load() async throws -> WhisperKit {
        try await WhisperKit(WhisperKitConfig(
            modelFolder: modelFolder.path,
            tokenizerFolder: directory,
            // The Neural Engine's memory doesn't count against the keyboard. The GPU's does.
            computeOptions: ModelComputeOptions(
                melCompute: .cpuOnly,
                audioEncoderCompute: .cpuAndNeuralEngine,
                textDecoderCompute: .cpuAndNeuralEngine
            ),
            verbose: false,
            logLevel: .error,
            // Compiles one part at a time, to use as little memory as possible.
            prewarm: true,
            load: true,
            download: false
        ))
    }

    @concurrent
    static func transcribe(
        _ recording: URL,
        with kit: WhisperKit,
        vocabulary: Vocabulary,
        language: String?
    ) async throws -> String {
        let code = language.flatMap(languageCode)
        let options = DecodingOptions(
            verbose: false,
            task: .transcribe,
            language: code,
            temperature: 0,
            temperatureFallbackCount: 3,
            usePrefillPrompt: true,
            detectLanguage: code == nil,
            skipSpecialTokens: true,
            withoutTimestamps: false,
            promptTokens: promptTokens(for: vocabulary, tokenizer: kit.tokenizer),
            concurrentWorkerCount: 1,
            chunkingStrategy: .vad
        )
        let results = try await kit.transcribe(audioPath: recording.path, decodeOptions: options)
        return results.map(\.text).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func promptTokens(for vocabulary: Vocabulary, tokenizer: WhisperTokenizer?) -> [Int]? {
        guard let tokenizer, !vocabulary.words.isEmpty else { return nil }
        let tokens = tokenizer.encode(text: vocabulary.words.joined(separator: ", "))
            .filter { $0 < tokenizer.specialTokens.specialTokenBegin }
        return tokens.isEmpty ? nil : tokens
    }

    /// Whisper's code for a language, or `nil` if it doesn't know it.
    private static func languageCode(for identifier: String) -> String? {
        guard let code = Locale(identifier: identifier).language.languageCode?.identifier else { return nil }
        // Whisper uses older codes for these.
        let whisperCode = switch code {
        case "nb": "no"
        case "fil": "tl"
        case "jv": "jw"
        default: code
        }
        return Constants.languageCodes.contains(whisperCode) ? whisperCode : nil
    }
}
