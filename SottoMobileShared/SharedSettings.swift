import Foundation
import SottoKit

/// Settings the app writes and the keyboard reads, through their shared App Group.
/// iOS only lets the keyboard read them with Full Access.
enum SharedSettings {
    enum Keys {
        static let dictationLanguage = "dictationLanguage"
        /// A `LocalModel`, or `appleModel`. Missing until something is picked.
        static let speechModel = "speechModel"
        /// Set by the keyboard once it runs with Full Access, which only it can see.
        static let keyboardHasFullAccess = "keyboardHasFullAccess"
        /// When the keyboard last typed a dictation, in seconds since the reference date.
        static let lastDictation = "lastDictation"
        static let waveformPreset = "waveformPreset"
        static let vocabulary = "vocabulary"
        static let polishEnabled = "polishEnabled"
        static let translationLanguage = "translationLanguage"

        static func keyboardStatus(of model: LocalModel) -> String {
            "\(model.rawValue)KeyboardStatus"
        }
    }

    nonisolated static let appGroup = "group.com.evercraftlabs.sotto"
    static let defaults = UserDefaults(suiteName: appGroup) ?? .standard

    /// The `dictationLanguage` that lets the model detect the language. The others are BCP 47,
    /// or empty for the iPhone's own.
    nonisolated static let automaticLanguage = "auto"

    /// The `speechModel` that stands for Apple's speech recognition.
    nonisolated static let appleModel = "apple"

    /// The model picked in the app, or `nil` for Apple's speech recognition.
    static var speechModel: LocalModel? {
        defaults.string(forKey: Keys.speechModel).flatMap(LocalModel.init)
    }

    /// `nil` until the keyboard has tried the model.
    static func keyboardStatus(of model: LocalModel) -> LocalModel.KeyboardStatus? {
        defaults.string(forKey: Keys.keyboardStatus(of: model)).flatMap(LocalModel.KeyboardStatus.init)
    }

    static var detectsLanguage: Bool {
        defaults.string(forKey: Keys.dictationLanguage) == automaticLanguage
    }

    /// The languages to try with Apple's speech recognition, in order: the one picked in the app, or the iPhone's own.
    static var dictationLanguages: [String] {
        // Apple's speech recognition fills in for models that can't run, so it should hear the same language.
        if speechModel?.languageChoice == .englishOnly {
            return Locale.preferredLanguages.filter { $0.hasPrefix("en") } + ["en-US"]
        }
        let picked = defaults.string(forKey: Keys.dictationLanguage) ?? ""
        return picked.isEmpty || detectsLanguage ? Locale.preferredLanguages : [picked]
    }

    /// The language spoken, or `nil` when the model should detect it.
    static var spokenLanguage: String? {
        detectsLanguage ? nil : dictationLanguages.first
    }

    static var vocabulary: Vocabulary {
        Vocabulary(defaults.string(forKey: Keys.vocabulary) ?? "")
    }

    static var isPolishEnabled: Bool {
        defaults.bool(forKey: Keys.polishEnabled)
    }

    /// The language to translate dictations into, or `nil` to keep them as spoken.
    static var translationLanguage: String? {
        guard let language = defaults.string(forKey: Keys.translationLanguage), !language.isEmpty else { return nil }
        return language
    }
}
