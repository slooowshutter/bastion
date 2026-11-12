import Testing

@testable import PitwallKit

// Acceptance tests of card A29, the pure part. CONTRACTS-6.md section 6.

@Test func a29_thePromptOfTheContract() {
    #expect(
        Rebase.prompt(base: "origin/main")
            == "Rebase this branch on origin/main. Fetch first. Resolve every conflict so that the work of both sides stays, then run the tests and tell me what changed. Do not push."
    )
    #expect(Rebase.prompt(base: "release/2.0").hasPrefix("Rebase this branch on release/2.0. Fetch first."))
    #expect(Rebase.promptTemplate.contains("<base>") && !Rebase.prompt(base: "main").contains("<base>"))
}

@Test func a29_theTextOfTheHeader() {
    #expect(Rebase.behindText(base: "origin/main", behind: 3) == "Behind origin/main by 3")
    #expect(Rebase.behindText(base: "origin/main", behind: 1) == "Behind origin/main by 1")
    #expect(Rebase.behindText(base: "origin/main", behind: 0) == "")
}
