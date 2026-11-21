import Foundation
import Testing

@testable import PitwallKit

// Unit tests of card A28a that the acceptance tests do not reach. The rules
// are in the doc comments of `Review/PullRequestDraft.swift`.

@Test func a28a_aTitleOfOnlyControlCharactersIsEmpty() {
    let draft = PullRequestDraft.make(chatTitles: ["\u{01}\u{02}\u{7F}"])
    #expect(draft.title.isEmpty, "every control character became a space, then was trimmed")
    // Only a "`" and a line end are touched inside the body; other control
    // characters stay.
    #expect(draft.body == "Made with Bastion.\n\n- `\u{01}\u{02}\u{7F}`")
}

@Test func a28a_aTitleOf258CharactersWithSpacesAtTheEndsIsRefused() {
    let title = " " + String(repeating: "a", count: 256) + " "
    #expect(title.count == 258)
    let draft = PullRequestDraft(title: title, body: "", isDraft: false)
    #expect(draft.problem == .title, "the limit counts characters, before trimming")
    let cleaned = draft.cleaned
    #expect(cleaned.title.count == 256)
    #expect(cleaned.problem == nil, "the trimmed title of 256 characters is fine")
}
