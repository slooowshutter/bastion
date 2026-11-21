import Foundation
import Testing

@testable import PitwallKit

// Acceptance tests of card A28a, the pure part: `PullRequestDraft`. The
// rules are in the doc comments of `Review/PullRequestDraft.swift`.

@Test func a28a_theSheetStartsWithTheNewestChat() {
    let draft = PullRequestDraft.make(chatTitles: ["Tie-break rule", "", "Review before merge", "Tie badge copy"])
    #expect(draft.title == "Tie-break rule")
    #expect(draft.body == "Made with Bastion.\n\n- `Tie-break rule`\n- `Review before merge`\n- `Tie badge copy`")
    #expect(draft.isDraft == false && draft.problem == nil)
    let none = PullRequestDraft.make(chatTitles: [])
    #expect(none.title.isEmpty && none.body == "Made with Bastion." && none.problem == .title)
    #expect(PullRequestDraft.make(chatTitles: ["", ""]).body == PullRequestDraft.credit)
}

@Test func a28a_aTitleOfAChatNeverLeavesItsCodeSpan() {
    let draft = PullRequestDraft.make(chatTitles: ["Ask @octocat about `rank`\nand more", "\u{01}Second\tchat "])
    #expect(draft.body == "Made with Bastion.\n\n- `Ask @octocat about 'rank' and more`\n- `\u{01}Second\tchat `")
    // The title of the pull request has no control character.
    #expect(draft.title == "Ask @octocat about `rank` and more")
    #expect(PullRequestDraft.make(chatTitles: ["\u{01} Second\tchat \u{7F}"]).title == "Second chat")
    let long = String(repeating: "é", count: 300)
    #expect(PullRequestDraft.make(chatTitles: [long]).title.count == 256)
}

@Test func a28a_whatTheSheetRefuses() {
    func problem(_ title: String, _ body: String = "") -> PullRequestDraft.Problem? {
        PullRequestDraft(title: title, body: body, isDraft: false).problem
    }
    #expect(problem("Fix the rank") == nil)
    #expect(problem("") == .title && problem("   \n") == .title)
    #expect(problem(String(repeating: "a", count: 256)) == nil && problem(String(repeating: "a", count: 257)) == .title)
    // Characters, not bytes.
    #expect(problem(String(repeating: "é", count: 256)) == nil)
    #expect(problem("a\u{07}b") == .title && problem("a\nb") == .title && problem("a\u{7F}") == .title)
    #expect(problem("ok", String(repeating: "b", count: 65_536)) == nil && problem("ok", String(repeating: "b", count: 65_537)) == .body)
    #expect(problem("ok", String(repeating: "é", count: 32_769)) == .body, "bytes of UTF-8")
    #expect(problem("", String(repeating: "b", count: 65_537)) == .title, "the title first")
    #expect(PullRequestDraft.Problem.title.text == "The title must be 1 to 256 characters, with no control character.")
    #expect(PullRequestDraft.Problem.body.text == "The body must be at most 65,536 bytes.")
    #expect(Limits.prTitleMax == 256 && Limits.prBodyMaxBytes == 65_536)
}

@Test func a28a_theDraftForTheHost() {
    let draft = PullRequestDraft(title: "  Fix the rank \n", body: " body \n", isDraft: true)
    #expect(draft.problem == .title, "a line end is a control character, also at the end")
    #expect(PullRequestDraft(title: "  Fix the rank  ", body: " body \n", isDraft: true).cleaned == PullRequestDraft(title: "Fix the rank", body: " body \n", isDraft: true))
}

@Test func a28a_theLineOfFilesThatAreNotCommitted() {
    #expect(PullRequestDraft.uncommittedText(0) == "")
    #expect(PullRequestDraft.uncommittedText(1) == "1 file is not committed: it is not in the pull request.")
    #expect(PullRequestDraft.uncommittedText(3) == "3 files are not committed: they are not in the pull request.")
}
