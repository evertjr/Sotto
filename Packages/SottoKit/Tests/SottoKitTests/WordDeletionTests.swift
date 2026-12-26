import SottoKit
import Testing

struct WordDeletionTests {
    @Test(arguments: [
        ("", 0),
        ("hello", 5),
        ("hello world", 5),
        ("hello world, ", 7),
        ("Olá, você", 4),
        ("don't", 5),
        ("...", 3),
    ])
    func countsTheLastWordAndWhatFollowsIt(text: String, count: Int) {
        #expect(WordDeletion.count(in: text) == count)
    }

    @Test func splitsLanguagesWithoutSpaces() {
        let text = "今日は天気がいいです"
        #expect((1..<text.count).contains(WordDeletion.count(in: text)))
    }
}
