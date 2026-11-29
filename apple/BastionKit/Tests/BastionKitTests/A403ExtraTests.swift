import Foundation
import Testing

@testable import BastionKit

// Extra tests of card A403: the corners of `CommandSplit` that the
// acceptance tests do not reach.

@Test func a403_extra_adjacentQuotesJoin() throws {
    #expect(try CommandSplit.split(#"'a'"b"c"#) == ["abc"])
    #expect(try CommandSplit.split(#"'it'\''s'"#) == ["it's"])
    #expect(try CommandSplit.split(#"a'' b"#) == ["a", "b"])
    #expect(try CommandSplit.split(#""" ''"#) == ["", ""])
}

@Test func a403_extra_tabAndUnicode() throws {
    #expect(try CommandSplit.split("a\tb") == ["a", "b"])
    #expect(try CommandSplit.split("caf\u{E9} \u{1F600}") == ["caf\u{E9}", "\u{1F600}"])
    // A combining mark after a quote stays with its text.
    #expect(try CommandSplit.split("'e'\u{301}") == ["e\u{301}"])
}

@Test func a403_extra_backslashInsideDoubleQuotes() throws {
    #expect(try CommandSplit.split(#""a\ b""#) == [#"a\ b"#])
    #expect(try CommandSplit.split(#""end\\""#) == [#"end\"#])
    #expect(try CommandSplit.split(#"\'"#) == ["'"])
}

@Test func a403_extra_errorsHaveTheirText() {
    for (line, message) in [
        (#""a\"#, "A quote is not closed."),
        (#""a\""#, "A quote is not closed."),
        (#"\"#, "The line ends with a backslash."),
    ] {
        #expect(throws: CommandSplitError(message: message), "\(line)") { try CommandSplit.split(line) }
    }
}

@Test func a403_extra_nothingIsExpanded() throws {
    #expect(try CommandSplit.split("a;b && c | d > e `f` $(g)") == ["a;b", "&&", "c", "|", "d", ">", "e", "`f`", "$(g)"])
}
