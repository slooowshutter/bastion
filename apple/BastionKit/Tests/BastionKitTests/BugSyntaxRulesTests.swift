import Testing

@testable import BastionKit

// swift-BastionKit-03-B2: the dot of a file name is found in the string that
// is sliced, because lowercasing changes the byte length of some letters.

@Test func bug_theLanguageOfAPathWithLettersThatChangeLengthWhenLowercased() {
    #expect(CodeLanguage.of(path: "src/\u{130}ndex.ts") == .typescript)
    #expect(CodeLanguage.of(path: "\u{1E9E}\u{1E9E}\u{1E9E}\u{1E9E}.rs") == .rust)
}
