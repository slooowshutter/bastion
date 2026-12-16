import Foundation
import Testing
@testable import BastionKit

private let now4409 = Date(timeIntervalSince1970: 1_800_000_000)

private func addWait4409(_ work: inout WorkState, owner: BNOrganization, account: Int) {
    let project = BastionID.make(), workspace = BastionID.make()
    work.organizations.append(owner)
    work.projects.append(.with { $0.projectID = project; $0.organizationID = owner.organizationID })
    work.workspaces.append(.with {
        $0.workspaceID = workspace; $0.projectID = project; $0.state = .ready; $0.name = owner.name
    })
    work.chats.append(.with {
        $0.chatID = BastionID.make(); $0.workspaceID = workspace; $0.state = .limitWait
        $0.title = "Review"; $0.lastSeq = 2
        $0.agent = owner.accounts[account].agent; $0.account = owner.accounts[account].name
        $0.resetsAtMs = 1_800_003_600_000; $0.continuesAtMs = 1_800_003_660_000
    })
}

private func summary4409(_ work: WorkState, rows: [UsageWait]? = nil, now: Date = now4409) -> String? {
    UsageWait.accountSummary(rows ?? UsageWait.list(in: work) ?? [], in: work, latest: [],
                             now: now, timeZone: .gmt, locale: .init(identifier: "en_US"))
}

@Test func a4409_currentSwitchingPolicyIsIndependentOfTheRestartSchedule() throws {
    var work = WorkState()
    addWait4409(&work, owner: organization91(), account: 0)
    let base = try #require(summary4409(work))
    #expect(base.contains("1 automatic restart scheduled"))
    for policy in ["automatic", "unknown"] {
        work.organizations[0].accountChange = policy
        #expect(summary4409(work) == base)
    }
    work.organizations[0].accountChange = "manual"
    #expect(summary4409(work) == base + "\nAutomatic account switching is currently off for Studio.")
    #expect(summary4409(work, now: now4409.addingTimeInterval(3600)) == nil)
    work.organizations[0].accounts.remove(at: 2)
    #expect(summary4409(work) == base) // The other two accounts are for Codex.
}

@Test func a4409_onlyTheMatchingOrganizationIsNamedOnceAcrossAccountGroups() throws {
    var work = WorkState()
    var owner = organization91()
    owner.accountChange = "manual"
    addWait4409(&work, owner: owner, account: 1)
    var another = work.chats[0]
    another.chatID = BastionID.make()
    another.title = "Build"
    another.account = owner.accounts[4].name
    work.chats.append(another)
    var other = organization91()
    other.name = "Office"
    for i in other.accounts.indices { other.accounts[i].name = "Office \(i)" }
    addWait4409(&work, owner: other, account: 0)
    let summary = try #require(summary4409(work))
    let notes = summary.components(separatedBy: "\n").filter { $0.contains("switching") }
    #expect(notes == ["Automatic account switching is currently off for Studio."])
    #expect(summary.contains("Claude Code · Office 0") && summary.contains("Codex · Account 4"))
}

@Test func a4409_staleOrAmbiguousWaitsCannotExposeThePolicy() throws {
    var work = WorkState()
    var owner = organization91()
    owner.accountChange = "manual"
    addWait4409(&work, owner: owner, account: 1)
    let rows = try #require(UsageWait.list(in: work))
    for change: (inout WorkState) -> Void in [
        { $0.chats[0].account = "Account 4" },
        { $0.projects.append($0.projects[0]) },
        { $0.organizations[0].accounts[4].name = "account 1" },
        { $0.organizations[0].accounts[4].accountID = owner.accounts[1].accountID },
        { $0.agents = [.with { $0.agentID = "codex"; $0.kind = .codex; $0.modelProvider.provider = "custom" }] }
    ] {
        var changed = work
        change(&changed)
        #expect(summary4409(changed, rows: rows) == nil)
    }
    work.organizations[0].accounts[4].name = " Account 4"
    let text = try #require(summary4409(work))
    #expect(!text.contains("switching"))
}
