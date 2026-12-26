import Foundation
import Observation
import SottoKit
import os

private let logger = Logger(subsystem: "com.sotto.app", category: "SpeechModel")

/// The speech model for the picked language, and whether it's on this device.
@Observable
final class SpeechModel {
    enum State {
        case checking
        case notDownloaded
        case downloading(Progress?)
        case ready
        case unsupported
        case failed
    }

    struct Language: Identifiable {
        /// BCP 47.
        let id: String
        let name: String
    }

    private(set) var state: State = .checking
    private(set) var languages: [Language] = []

    @ObservationIgnored private var transcriber: AppleSpeechTranscriber?

    func loadLanguages() async {
        languages = await AppleSpeechTranscriber.supportedLanguages()
            .map { Language(id: $0, name: Locale.current.localizedString(forIdentifier: $0) ?? $0) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Checks the model for the language in `SharedSettings`.
    func refresh() async {
        state = .checking
        let supported = await AppleSpeechTranscriber.firstSupported(of: SharedSettings.dictationLanguages)
        let isInstalled = await supported?.isInstalled() ?? false
        // Another language was picked meanwhile, and its own refresh is on the way.
        guard !Task.isCancelled else { return }

        transcriber = supported
        guard supported != nil else {
            state = .unsupported
            return
        }
        state = isInstalled ? .ready : .notDownloaded
    }

    func download() async {
        guard let transcriber else { return }
        state = .downloading(nil)
        // iOS does the downloading, so there's nothing to stop when it ends this early.
        let activity = BackgroundActivity(title: String(localized: "Downloading speech recognition"), onStart: {}, onStop: {})
        var isInstalled = false
        defer { activity.finish(success: isInstalled) }
        do {
            try await transcriber.install { [weak self] progress in
                self?.state = .downloading(progress)
                activity.follow(progress)
            }
            isInstalled = true
            guard transcriber.locale == self.transcriber?.locale else { return }
            state = .ready
        } catch {
            logger.error("Speech model download failed: \(error.localizedDescription)")
            guard transcriber.locale == self.transcriber?.locale else { return }
            state = .failed
        }
    }
}
