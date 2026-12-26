import Foundation

public enum WordDeletion {
    /// How many characters to delete to remove the last word of `text`, with everything after it.
    /// Languages written without spaces have words too.
    public static func count(in text: String) -> Int {
        var start = text.startIndex
        text.enumerateSubstrings(in: text.startIndex..., options: [.byWords, .reverse, .substringNotRequired]) { _, range, _, stop in
            start = range.lowerBound
            stop = true
        }
        return text.distance(from: start, to: text.endIndex)
    }
}
