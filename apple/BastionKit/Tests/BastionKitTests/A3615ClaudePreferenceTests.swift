import Foundation
import Testing
@testable import BastionKit

@Test func a3615_priorityIsScopedToClaudeSlotsAndKeepsTheFallbackPolicy() throws {
    var owner = BNOrganization()
    owner.organizationID = BastionID.make()
    owner.name = "Studio"
    owner.accountChange = "manual"
    owner.accounts = [
        .with { $0.accountID = BastionID.make(); $0.agent = "codex"; $0.name = "Work" },
        .with { $0.accountID = BastionID.make(); $0.agent = "claude"; $0.name = "Work" },
        .with { $0.accountID = BastionID.make(); $0.agent = "codex"; $0.name = "Next" },
        .with { $0.accountID = BastionID.make(); $0.agent = "claude"; $0.name = "Backup" },
        .with { $0.accountID = BastionID.make(); $0.agent = "claude"; $0.name = "Last" },
    ]
    let first = try #require(ClaudePreference("Work", in: [owner]))
    let selected = try #require(ClaudePreference("Last", in: [owner]))
    #expect(first.first && !selected.first && !selected.automatic)
    #expect(ClaudePreference.preferred(first.request, in: owner) == nil)
    #expect(ClaudePreference("Next", in: [owner]) == nil)
    #expect(ClaudePreference("Last", in: [owner, owner]) == nil)
    let expected = try #require(ClaudePreference.preferred(selected.request, in: owner))
    #expect(expected.accountChange == owner.accountChange)
    #expect(expected.accounts == [0, 4, 2, 1, 3].map { owner.accounts[$0] })
    #expect(ClaudePreference.preferred(selected.request, in: expected) == nil)
    let explanation = selected.confirmation(on: "Laptop")
    #expect(["Studio", "Last", "Laptop", "room", "limit", "restarts"].allSatisfy { explanation.contains($0) })
    owner.accounts[3].name = "last"
    #expect(ClaudePreference("Last", in: [owner]) == nil)
}
