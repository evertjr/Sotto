import Foundation

/// Decides how dictated text joins the text already in a field.
public enum DictationSpacing {
    /// `text`, with a leading space when it would otherwise stick to the previous word.
    /// - Parameter context: what's before the cursor, if the field shares it.
    public static func joined(_ text: String, after context: String?) -> String {
        guard let previous = context?.last, let next = text.first else { return text }
        guard needsSpace(after: previous), next.isLetter || next.isNumber else { return text }
        guard !isWrittenWithoutSpaces(previous), !isWrittenWithoutSpaces(next) else { return text }
        return " " + text
    }

    private static func needsSpace(after character: Character) -> Bool {
        character.isLetter || character.isNumber || ".,!?:;)]}%…".contains(character)
    }

    /// Chinese characters and Japanese kana, which don't put spaces between words.
    private static func isWrittenWithoutSpaces(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first?.value else { return false }
        return switch scalar {
        case 0x3040...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x3134F: true
        default: false
        }
    }
}
