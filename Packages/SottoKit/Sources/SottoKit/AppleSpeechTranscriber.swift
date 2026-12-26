import AVFAudio
import Foundation
import Speech

/// Transcribes a recording on-device with Apple's speech recognition, in one language.
///
/// Uses `SpeechTranscriber`, or `DictationTranscriber` for the languages and devices it doesn't cover.
public struct AppleSpeechTranscriber: Sendable {
    private enum Backend: Sendable {
        case speech
        case dictation
    }

    private enum Module {
        case speech(SpeechTranscriber)
        case dictation(DictationTranscriber)

        var speechModule: any SpeechModule {
            switch self {
            case .speech(let transcriber): transcriber
            case .dictation(let transcriber): transcriber
            }
        }
    }

    /// Apple's limit.
    private static let maximumContextualStrings = 100

    public let locale: Locale
    private let backend: Backend

    /// Picks the first language of `identifiers` that Apple can transcribe, or `nil` if there is none.
    public static func firstSupported(of identifiers: [String]) async -> AppleSpeechTranscriber? {
        for identifier in identifiers {
            let locale = Locale(identifier: identifier)
            if SpeechTranscriber.isAvailable,
               let match = await SpeechTranscriber.supportedLocale(equivalentTo: locale) {
                return AppleSpeechTranscriber(locale: match, backend: .speech)
            }
            if let match = await DictationTranscriber.supportedLocale(equivalentTo: locale) {
                return AppleSpeechTranscriber(locale: match, backend: .dictation)
            }
        }
        return nil
    }

    /// The BCP 47 identifiers of every language Apple can transcribe on this device.
    public static func supportedLanguages() async -> [String] {
        let speech = SpeechTranscriber.isAvailable ? await SpeechTranscriber.supportedLocales : []
        let dictation = await DictationTranscriber.supportedLocales
        return Array(Set((speech + dictation).map { $0.identifier(.bcp47) }))
    }

    /// Whether this language's model is already on the device.
    public func isInstalled() async -> Bool {
        await AssetInventory.status(forModules: [makeModule().speechModule]) == .installed
    }

    /// Downloads this language's model if it's missing. Returns right away when there's nothing to do.
    /// - Parameter onProgress: receives the download's progress once it starts.
    public func install(onProgress: @MainActor @Sendable (Progress) -> Void = { _ in }) async throws {
        await makeRoomForReservation()
        let module = makeModule().speechModule
        guard let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) else { return }
        await onProgress(request.progress)
        try await request.downloadAndInstall()
    }

    /// The text spoken in `recording`, or an empty string if nobody spoke.
    /// - Parameter vocabulary: words to listen for. Only `DictationTranscriber` uses them:
    ///   `SpeechTranscriber` accepts them, but the text comes out the same.
    public func transcribe(_ recording: URL, vocabulary: Vocabulary) async throws -> String {
        let module = makeModule()
        let analyzer = SpeechAnalyzer(
            modules: [module.speechModule],
            options: SpeechAnalyzer.Options(priority: .userInitiated, modelRetention: .whileInUse)
        )
        if case .dictation = module, !vocabulary.words.isEmpty {
            let context = AnalysisContext()
            context.contextualStrings[.general] = Array(vocabulary.words.prefix(Self.maximumContextualStrings))
            try await analyzer.setContext(context)
        }
        let file = try AVAudioFile(forReading: recording)
        try await analyzer.start(inputAudioFile: file, finishAfterFile: true)

        var text = ""
        switch module {
        case .speech(let transcriber):
            for try await result in transcriber.results where result.isFinal {
                text += String(result.text.characters)
            }
        case .dictation(let transcriber):
            for try await result in transcriber.results where result.isFinal {
                text += String(result.text.characters)
            }
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A module only works for one analysis, so every use gets a new one.
    private func makeModule() -> Module {
        switch backend {
        case .speech: .speech(SpeechTranscriber(locale: locale, preset: .transcription))
        case .dictation: .dictation(DictationTranscriber(locale: locale, preset: .longDictation))
        }
    }

    /// iOS limits how many languages an app can hold, so the oldest one is released when it's full.
    private func makeRoomForReservation() async {
        let reserved = await AssetInventory.reservedLocales
        guard !reserved.contains(where: { $0.identifier(.bcp47) == locale.identifier(.bcp47) }) else { return }
        guard reserved.count >= AssetInventory.maximumReservedLocales, let oldest = reserved.first else { return }
        await AssetInventory.release(reservedLocale: oldest)
    }
}
