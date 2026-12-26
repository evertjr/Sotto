import SottoKit
import Testing

struct DictationSpacingTests {
    @Test(arguments: [
        ("Hello", "world", " world"),
        ("Done.", "Next", " Next"),
        ("Hello ", "world", "world"),
        ("Hello\n", "World", "World"),
        ("(", "note", "note"),
        ("Hello", ", world", ", world"),
        ("今日は", "晴れです", "晴れです"),
        ("", "Hello", "Hello"),
    ])
    func joinsTextToWhatIsBeforeTheCursor(context: String, text: String, expected: String) {
        #expect(DictationSpacing.joined(text, after: context) == expected)
    }

    @Test func leavesTextAloneWhenTheFieldSharesNothing() {
        #expect(DictationSpacing.joined("Hello", after: nil) == "Hello")
    }
}
