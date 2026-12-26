import AVFAudio
import SottoKit
import SwiftUI
import UIKit

struct WelcomeStep: View {
    let onNext: () -> Void

    var body: some View {
        OnboardingPage(
            title: "Welcome to Sotto",
            message: "Speak in any app, and Sotto types it for you. Your voice never leaves this device.",
            isHeroFirst: true
        ) {
            AuroraWaveform(level: 0.55, preset: .aurora, glow: .bloom)
                .frame(height: 220)
                .accessibilityHidden(true)
        } actions: {
            OnboardingButton("Get Started", action: onNext)
        }
    }
}

// MARK: - Microphone

struct MicrophoneStep: View {
    let onNext: () -> Void
    @Environment(SetupStatus.self) private var status

    var body: some View {
        OnboardingPage(title: "Microphone", message: message, isHeroFirst: true) {
            OnboardingSymbol(systemImage: status.microphone == .denied ? "mic.slash.fill" : "mic.fill")
        } actions: {
            if status.microphone == .denied {
                SettingsButton()
                    .buttonStyle(OnboardingLinkStyle())
                OnboardingSecondaryButton("Not Now", action: onNext)
            } else {
                // App Review doesn't want a button before iOS's question to say "Allow".
                OnboardingButton("Continue") {
                    Task {
                        await status.requestMicrophone()
                        guard status.microphone == .granted else { return }
                        onNext()
                    }
                }
            }
        }
    }

    private var message: LocalizedStringResource {
        guard status.microphone == .denied else { return "Sotto only listens while you dictate." }
        return "Sotto can't hear you without the microphone. You can allow it in Settings."
    }
}

private struct OnboardingSymbol: View {
    let systemImage: String

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 52))
            .foregroundStyle(.white)
            .contentTransition(.symbolEffect(.replace))
            .frame(width: 128, height: 128)
            .background(.white.opacity(0.1), in: .circle)
            .accessibilityHidden(true)
    }
}

/// Makes `SettingsButton` look like an `OnboardingButton`, or a gray one next to it.
struct OnboardingLinkStyle: ButtonStyle {
    var isProminent = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(isProminent ? .black : .white)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(.white.opacity(isProminent ? 1 : 0.18), in: .capsule)
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

// MARK: - Language

struct LanguageStep: View {
    let onNext: () -> Void
    @AppStorage(SharedSettings.Keys.dictationLanguage, store: SharedSettings.defaults) private var language = ""
    @State private var hasChangedLanguage = false
    @Environment(SpeechModel.self) private var appleModel
    @Environment(ModelDownloads.self) private var downloads

    var body: some View {
        OnboardingPage(title: "What do you speak?", message: "You can change this later.") {
            VStack(spacing: 10) {
                if LocalModel.parakeetUltra.isSupported {
                    LanguageChoice(
                        title: Text("Automatic"),
                        detail: "Recognizes 25 European languages, even mixed together. Uses Parakeet Ultra, a \(LocalModel.parakeetUltra.formattedSize) download.",
                        isSelected: language == SharedSettings.automaticLanguage
                    ) {
                        language = SharedSettings.automaticLanguage
                    }
                }
                LanguageChoice(
                    title: Text(verbatim: Self.phoneLanguage),
                    detail: "Uses Apple's speech recognition.",
                    isSelected: language.isEmpty
                ) {
                    language = ""
                }
                otherLanguages
            }
            .padding(.horizontal, 24)
        } actions: {
            if parakeet.state == .notEnoughSpace {
                Text("There isn't enough free space on this device.")
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .padding(.bottom, 8)
            }
            OnboardingButton(needsDownload ? "Download and Continue" : "Continue", action: proceed)
        }
        .onAppear(perform: suggestLanguage)
        .onChange(of: language) { hasChangedLanguage = true }
        .task { await appleModel.loadLanguages() }
        .task(id: language) { await appleModel.refresh() }
    }

    private var otherLanguages: some View {
        Menu {
            Picker("Another language", selection: $language) {
                ForEach(appleModel.languages) { language in
                    Text(verbatim: language.name).tag(language.id)
                }
            }
        } label: {
            LanguageChoiceLabel(
                title: pickedLanguage.map { Text(verbatim: $0.name) } ?? Text("Another language"),
                detail: "Uses Apple's speech recognition.",
                isSelected: pickedLanguage != nil
            )
        }
        .buttonStyle(.plain)
    }

    private var pickedLanguage: SpeechModel.Language? {
        appleModel.languages.first { $0.id == language }
    }

    private var isAutomatic: Bool { language == SharedSettings.automaticLanguage }
    private var parakeet: ModelDownload { downloads[.parakeetUltra] }

    /// Someone who picked a model in the app came back to this guide, and didn't change anything here.
    private var keepsModel: Bool { SharedSettings.speechModel != nil && !hasChangedLanguage }

    private var needsDownload: Bool {
        if keepsModel { return false }
        if isAutomatic {
            return parakeet.state != .ready && !parakeet.isDownloading
        }
        switch appleModel.state {
        case .notDownloaded, .failed: return true
        case .checking, .downloading, .ready, .unsupported: return false
        }
    }

    /// The downloads continue through the next steps, and after leaving the app.
    private func proceed() {
        guard !keepsModel else {
            onNext()
            return
        }
        if isAutomatic {
            downloads.use(.parakeetUltra)
            guard parakeet.state == .ready || parakeet.isDownloading else { return }
        } else {
            downloads.use(nil)
        }
        if needsDownload, !isAutomatic {
            Task { await appleModel.download() }
        }
        onNext()
    }

    /// Only the first time, so it never replaces a choice.
    private func suggestLanguage() {
        guard SharedSettings.defaults.object(forKey: SharedSettings.Keys.dictationLanguage) == nil else { return }
        guard LocalModel.parakeetUltra.isSupported, let phone = Locale.preferredLanguages.first, ParakeetModel.ultraCovers(phone) else { return }
        language = SharedSettings.automaticLanguage
    }

    private static var phoneLanguage: String {
        let identifier = Locale.preferredLanguages.first ?? Locale.current.identifier
        return Locale.current.localizedString(forIdentifier: identifier) ?? identifier
    }
}

private struct LanguageChoice: View {
    let title: Text
    let detail: LocalizedStringKey
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            LanguageChoiceLabel(title: title, detail: detail, isSelected: isSelected)
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: isSelected) { _, isSelected in isSelected }
    }
}

private struct LanguageChoiceLabel: View {
    let title: Text
    let detail: LocalizedStringKey
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                title
                    .font(.headline)
                    .foregroundStyle(.white)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .font(.title2)
                .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.tertiary))
                .accessibilityHidden(true)
        }
        .padding(16)
        .background(.white.opacity(isSelected ? 0.16 : 0.08), in: .rect(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(.white.opacity(isSelected ? 0.6 : 0))
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Practice

struct PracticeStep: View {
    let onNext: () -> Void
    /// Both written by the keyboard.
    @AppStorage(SharedSettings.Keys.keyboardHasFullAccess, store: SharedSettings.defaults) private var hasFullAccess = false
    @AppStorage(SharedSettings.Keys.lastDictation, store: SharedSettings.defaults) private var lastDictation = 0.0
    @State private var startedAt = Date().timeIntervalSinceReferenceDate
    @State private var isSottoShowing = false
    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        OnboardingPage(title: title, message: message) {
            VStack(spacing: 16) {
                if needsSwitch {
                    GlobeKeyPicture()
                }
                TextField("Your words show up here", text: $text, axis: .vertical)
                    .focused($isFocused)
                    .lineLimit((needsSwitch ? 1 : 3)...)
                    .padding(16)
                    .background(.white.opacity(0.1), in: .rect(cornerRadius: 22, style: .continuous))
                PracticeDownload()
            }
            .padding(.horizontal, 24)
        } actions: {
            if hasDictated {
                OnboardingButton("Done", action: onNext)
            } else {
                OnboardingSecondaryButton("Finish Later", action: onNext)
            }
        }
        .onAppear { isFocused = true }
        .onReceive(NotificationCenter.default.publisher(for: UITextInputMode.currentInputModeDidChangeNotification)) { _ in
            updateKeyboard()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in
            updateKeyboard()
        }
        .sensoryFeedback(.success, trigger: hasDictated) { _, hasDictated in hasDictated }
    }

    private func updateKeyboard() {
        guard let keyboard = UITextInputMode.current else { return }
        let isSotto = keyboard.isSotto
        guard isSotto != isSottoShowing else { return }
        withAnimation { isSottoShowing = isSotto }
        // VoiceOver is on the keyboard at this point, away from the new instructions.
        guard !hasDictated else { return }
        AccessibilityNotification.Announcement(String(localized: message)).post()
    }

    private var hasDictated: Bool { lastDictation > startedAt }
    private var needsSwitch: Bool { !isSottoShowing && !hasDictated }

    private var title: LocalizedStringKey {
        if hasDictated { return "You're all set" }
        return isSottoShowing ? "Say something" : "Switch to Sotto"
    }

    private var message: LocalizedStringResource {
        if hasDictated { return "Tap the globe key to go back to your other keyboard, and again to return to Sotto. It works in every app." }
        if needsSwitch { return "Touch and hold the globe key below, then pick Sotto." }
        if hasFullAccess { return "Tap the bar and talk." }
        return "Tap the bar and talk. If it asks for Full Access, turn it on in Settings."
    }
}

/// Holding the globe key, and the list of keyboards iOS opens from it.
private struct GlobeKeyPicture: View {
    private enum Phase: CaseIterable {
        case idle, holding, picking
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if reduceMotion {
                picture(.picking)
            } else {
                PhaseAnimator(Phase.allCases) { phase in
                    picture(phase)
                } animation: { phase in
                    // The last phase stays the longest.
                    .snappy.delay(phase == .idle ? 2.5 : 0.8)
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func picture(_ phase: Phase) -> some View {
        HStack(alignment: .bottom, spacing: 14) {
            Image(systemName: "globe")
                .font(.title)
                .foregroundStyle(.white)
                .frame(width: 60, height: 60)
                .background(.white.opacity(phase == .idle ? 0.1 : 0.3), in: .circle)
                .scaleEffect(phase == .idle ? 1 : 0.9)
            VStack(spacing: 0) {
                row(Text(otherKeyboard), isPicked: false)
                row(Text(verbatim: "Sotto"), isPicked: phase == .picking)
            }
            .padding(6)
            .background(.white.opacity(0.1), in: .rect(cornerRadius: 22, style: .continuous))
            .opacity(phase == .idle ? 0 : 1)
            .scaleEffect(phase == .idle ? 0.8 : 1, anchor: .bottomLeading)
        }
    }

    private func row(_ name: Text, isPicked: Bool) -> some View {
        name
            .foregroundStyle(isPicked ? .black : .white)
            .lineLimit(1)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
            .background(.white.opacity(isPicked ? 1 : 0), in: .rect(cornerRadius: 16, style: .continuous))
    }

    private var otherKeyboard: String {
        let language = UITextInputMode.activeInputModes
            .first { !$0.isSotto && $0.primaryLanguage != "emoji" }?
            .primaryLanguage ?? "en"
        return Locale.current.localizedString(forIdentifier: language) ?? language
    }
}

extension UITextInputMode {
    /// iOS doesn't say which keyboard this is, only its language. This one is `PrimaryLanguage`
    /// in Sotto's keyboard, and Apple's keyboards never use it.
    var isSotto: Bool { primaryLanguage == "mul" }

    /// The keyboard on screen.
    static var current: UITextInputMode? {
        let windows = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }
        return windows.first?.textInputMode
    }
}

/// The download from the last step, while it runs or if it stopped.
private struct PracticeDownload: View {
    @Environment(ModelDownloads.self) private var downloads
    private var parakeet: ModelDownload { downloads[.parakeetUltra] }

    var body: some View {
        switch parakeet.state {
        case .downloading(let fraction):
            VStack(alignment: .leading, spacing: 8) {
                ProgressView(value: fraction)
                    .tint(.white)
                    .accessibilityLabel("Downloading…")
                Text(parakeet.downloadingMessage)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        case .failed:
            HStack {
                Text("The download stopped. Tap Download to continue it.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Download") { downloads.use(.parakeetUltra) }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
            }
        case .notDownloaded, .notEnoughSpace, .ready:
            EmptyView()
        }
    }
}
