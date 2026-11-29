import Foundation
import Testing

@testable import BastionKit

// Extra tests of card A26a, for the corners that the acceptance tests do
// not reach.

/// The spans as "<color>:<text>", so a failure reads well.
private func pair(_ text: String, _ language: CodeLanguage?) -> [String] {
    let units = Array(text.utf16)
    return SyntaxRules.spans(text, language: language).map { span in
        let end = min(units.count, span.start + span.length)
        let part = span.start <= end ? String(decoding: units[span.start..<end], as: UTF16.self) : "?"
        return "\(span.color.rawValue):\(part)"
    }
}

@Test func a26a_extra_aLineEndAloneHasNoSpan() {
    #expect(SyntaxRules.spans("\n", language: .swift).isEmpty)
    #expect(SyntaxRules.spans("\n\n", language: .markdown).isEmpty)
    #expect(SyntaxRules.spans("\r", language: .swift).isEmpty)
}

@Test func a26a_extra_aKeywordAtTheVeryEndOfTheText() {
    #expect(pair("let func", .swift) == ["keyword:let", "keyword:func"])
    #expect(pair("select", .sql) == ["keyword:select"])
    #expect(pair("x for", .swift) == ["keyword:for"])
}

@Test func a26a_extra_aBlockCommentCutByTheEndOfTheText() {
    // The "close" is cut by the end of the text: the comment runs to the end.
    #expect(pair("/* a *", .swift) == ["comment:/* a *"])
    #expect(pair("/* a *", .javascript) == ["comment:/* a *"])
    // A nested open with no close at all.
    #expect(pair("/* a /* b", .swift) == ["comment:/* a /* b"])
    #expect(SyntaxRules.spans("/* a *", language: .swift) == [ColoredSpan(start: 0, length: 6, color: .comment)])
}

@Test func a26a_extra_aQuoteInsideALineCommentIsNoString() {
    #expect(pair("// \"x", .swift) == ["comment:// \"x"])
    #expect(pair("# \"x", .python) == ["comment:# \"x"])
    #expect(pair("-- \"x", .sql) == ["comment:-- \"x"])
}

@Test func a26a_extra_aCommentStarterInsideAStringIsNoComment() {
    #expect(pair("\"// x\"", .swift) == ["string:\"// x\""])
    #expect(pair("'# x'", .python) == ["string:'# x'"])
    #expect(pair("\"/* x */\"", .javascript) == ["string:\"/* x */\""])
}
