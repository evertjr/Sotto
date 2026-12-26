import SottoKit
import SwiftUI

/// The speech model, and the language to dictate in.
struct SpeechSection: View {
    @AppStorage(SharedSettings.Keys.speechModel, store: SharedSettings.defaults) private var pickedModel: LocalModel?
    @Environment(SpeechModel.self) private var appleModel
    @Environment(ModelDownloads.self) private var downloads

    var body: some View {
        Section {
            NavigationLink {
                ModelsView()
            } label: {
                LabeledContent("Model") {
                    Text(verbatim: pickedModel?.name ?? "Apple")
                }
            }
            LanguageRow(model: pickedModel)

            if pickedModel == nil {
                AppleSpeechRow(model: appleModel)
            }
            ForEach(downloads.unfinished) { download in
                DownloadRow(download: download)
            }
        } header: {
            Text("Dictation")
        } footer: {
            if let pickedModel {
                KeyboardStatusText(model: pickedModel)
                    .id(pickedModel)
            }
        }
    }
}

// MARK: - Language

private struct LanguageRow: View {
    /// `nil` for Apple's speech recognition.
    let model: LocalModel?
    @AppStorage(SharedSettings.Keys.dictationLanguage, store: SharedSettings.defaults) private var language = ""
    @Environment(SpeechModel.self) private var appleModel

    var body: some View {
        Group {
            switch model?.languageChoice {
            case .detected:
                LabeledContent("Language") { Text("Automatic") }
            case .englishOnly:
                LabeledContent("Language") {
                    Text(verbatim: Locale.current.localizedString(forLanguageCode: "en") ?? "English")
                }
            case .any, nil:
                picker
            }
        }
        .task { await appleModel.loadLanguages() }
        .task(id: language) { await appleModel.refresh() }
    }

    private var picker: some View {
        Picker("Language", selection: Binding(get: { shownLanguage }, set: { language = $0 })) {
            if model != nil {
                Text("Automatic").tag(SharedSettings.automaticLanguage)
            }
            Text("Same as device").tag("")
            ForEach(languages) { language in
                Text(verbatim: language.name).tag(language.id)
            }
        }
        .pickerStyle(.navigationLink)
    }

    private var languages: [SpeechModel.Language] {
        guard let model else { return appleModel.languages }
        return appleModel.languages.filter { model.covers($0.id) }
    }

    /// What this model does with a language picked for another one.
    private var shownLanguage: String {
        guard let model else { return language == SharedSettings.automaticLanguage ? "" : language }
        guard !language.isEmpty, !model.covers(language) else { return language }
        return SharedSettings.automaticLanguage
    }
}

// MARK: - Apple

private struct AppleSpeechRow: View {
    let model: SpeechModel

    var body: some View {
        SetupRow(title: "Speech recognition", detail: detail, systemImage: "waveform") {
            accessory
        }
    }

    private var detail: LocalizedStringKey {
        switch model.state {
        case .checking, .ready: "Runs on this device, using Apple's speech recognition."
        case .notDownloaded: "Apple's speech recognition for this language has to download once."
        case .downloading: "Downloading…"
        case .unsupported: "Apple can't transcribe this language here. Pick another one."
        case .failed: "The download didn't finish. Check your connection and try again."
        }
    }

    @ViewBuilder
    private var accessory: some View {
        switch model.state {
        case .checking:
            ProgressView()
        case .notDownloaded, .failed:
            Button("Download") {
                Task { await model.download() }
            }
        case .downloading(let progress):
            DownloadProgress(progress: progress)
        case .ready:
            DoneMark()
        case .unsupported:
            EmptyView()
        }
    }
}

private struct DownloadProgress: View {
    let progress: Progress?

    var body: some View {
        if let progress {
            ProgressView(progress)
                .progressViewStyle(.circular)
                .labelsHidden()
        } else {
            ProgressView()
        }
    }
}

// MARK: - Sotto's models

private struct DownloadRow: View {
    let download: ModelDownload
    @Environment(ModelDownloads.self) private var downloads

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if download.state == .failed {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: download.model.name)
                        message("The download stopped. Tap Download to continue it.")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Download") { downloads.use(download.model) }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .accessibilityLabel("Download \(download.model.name)")
                }
            } else {
                message(download.downloadingMessage)
                DownloadControls(download: download)
            }
        }
        .padding(.vertical, 4)
    }

    private func message(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.secondary)
    }
}

/// How much is done, and a way to stop it.
struct DownloadControls: View {
    let download: ModelDownload
    @Environment(ModelDownloads.self) private var downloads

    var body: some View {
        if case .downloading(let fraction) = download.state {
            HStack(spacing: 12) {
                ProgressView(value: fraction)
                    .accessibilityLabel("Downloading…")
                Button("Cancel") { downloads.cancel(download.model) }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
            }
        }
    }
}

/// Why the keyboard isn't using the picked model, if it isn't.
private struct KeyboardStatusText: View {
    let model: LocalModel
    /// Written by the keyboard.
    @AppStorage private var status: LocalModel.KeyboardStatus?

    init(model: LocalModel) {
        self.model = model
        _status = AppStorage(SharedSettings.Keys.keyboardStatus(of: model), store: SharedSettings.defaults)
    }

    var body: some View {
        switch status {
        case .preparing:
            Text("The keyboard is getting \(model.name) ready. The first time can take a few minutes.")
        case .closedByIOS:
            Text("iOS closed the keyboard twice while it was running \(model.name), so it used Apple's speech recognition. To try again, pick the model again.")
        case .notEnoughMemory:
            Text("The keyboard didn't have enough memory for \(model.name), so it used Apple's speech recognition.")
        case .failed:
            Text("\(model.name) didn't start in the keyboard, so it used Apple's speech recognition.")
        case .ready, .tooLong, nil:
            EmptyView()
        }
    }
}
