/// The languages Apple Intelligence can translate into.
public enum AILanguage {
    public struct Info: Sendable {
        public let code: String
        public let name: String
    }

    public static let supported: [Info] = [
        Info(code: "English", name: "English"),
        Info(code: "Chinese (Simplified)", name: "中文 (简体)"),
        Info(code: "Chinese (Traditional)", name: "中文 (繁體)"),
        Info(code: "French", name: "Français"),
        Info(code: "German", name: "Deutsch"),
        Info(code: "Italian", name: "Italiano"),
        Info(code: "Japanese", name: "日本語"),
        Info(code: "Korean", name: "한국어"),
        Info(code: "Portuguese", name: "Português"),
        Info(code: "Spanish", name: "Español"),
        Info(code: "Vietnamese", name: "Tiếng Việt"),
    ]

    public static func shortCode(for language: String) -> String {
        switch language {
        case "English": return "EN"
        case "Chinese (Simplified)": return "简"
        case "Chinese (Traditional)": return "繁"
        case "French": return "FR"
        case "German": return "DE"
        case "Italian": return "IT"
        case "Japanese": return "日"
        case "Korean": return "한"
        case "Portuguese": return "PT"
        case "Spanish": return "ES"
        case "Vietnamese": return "VI"
        default: return String(language.prefix(2)).uppercased()
        }
    }
}
