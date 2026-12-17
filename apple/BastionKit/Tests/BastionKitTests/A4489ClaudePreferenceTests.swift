import Testing
@testable import BastionKit

@Test func a4489_onlyTheExactPromotionOfTheSelectedClaudeAccountConfirmsIt() throws {
    let owner = BNOrganization.with {
        $0.organizationID = BastionID.make()
        $0.name = "Café"
        $0.gitName = "René"
        $0.createdMs = 42
        $0.accountChange = "manual"
        $0.accounts = ["One", "Codé", "Two", "Thrée"].map { name in
            .with { $0.accountID = BastionID.make(); $0.agent = name == "Codé" ? "codex" : "claude"; $0.name = name }
        }
    }
    let selected = try #require(ClaudePreference("Thrée", in: [owner]))
    let next = try #require(ClaudePreference.preferred(selected.request, in: owner))
    let first = try #require(ClaudePreference("Thrée", in: [next]))
    #expect(first.confirmsChange(from: selected))
    #expect(!first.confirmsChange(from: first))
    #expect(!selected.confirmsChange(from: selected))
    #expect(first.success(on: "Studio") == "On Studio, new Claude chats in Café now try Thrée first when it has room.")
    let edits: [(inout BNOrganization) -> Void] = [
        { $0.accounts.swapAt(2, 3) }, { $0.organizationID = BastionID.make() }, { $0.createdMs += 1 },
        { $0.accountChange = "automatic" }, { $0.continueAtReset = "off" }, { $0.gitName = "Rene\u{301}" },
        { $0.name = "Cafe\u{301}" }, { $0.accounts[1].name = "Code\u{301}" }, { $0.accounts[0].name = "Thre\u{301}e" }
    ]
    for edit in edits {
        var wrong = next
        edit(&wrong)
        let other = try #require(ClaudePreference(wrong.accounts[0].name, in: [wrong]))
        #expect(other != first)
        #expect(!other.confirmsChange(from: selected))
    }
    var stale = owner
    stale.accounts[1].name = "Code\u{301}"
    #expect(ClaudePreference.preferred(selected.request, in: stale) == nil)
}
