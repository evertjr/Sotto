import Testing
@testable import SottoKit

struct VocabularyTests {
    @Test func splitsWordsOnCommasAndLines() {
        #expect(Vocabulary("Maestri, Sotto,\nSwiftUI,, Qwen, ").words == ["Maestri", "Sotto", "SwiftUI", "Qwen"])
        #expect(Vocabulary(" , \n").words.isEmpty)
    }
}
