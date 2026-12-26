import Foundation

/// The names and words someone uses often, which speech recognition tends to mishear.
public struct Vocabulary: Sendable, Equatable {
    public let words: [String]

    /// - Parameter text: the words as typed in Settings, separated by commas or new lines.
    public init(_ text: String) {
        words = text
            .split { $0 == "," || $0.isNewline }
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}
