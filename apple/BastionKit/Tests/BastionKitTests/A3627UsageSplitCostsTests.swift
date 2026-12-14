import Foundation
import Testing
@testable import BastionKit

private struct A3627Fixture {
    var work = WorkState()
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    var point = LimitPoint(tsMs: 1_800_000_000_000, account: "Team", window: "session", usedPercent: 80,
                           resetsAtMs: 1_800_000_060_000, kind: "claude")

    init() {
        let owner = BNOrganization.with {
            $0.organizationID = BastionID.make()
            $0.name = "Studio"
            $0.accounts = [.with { $0.accountID = BastionID.make(); $0.agent = "claude"; $0.name = "Team" }]
        }
        let project = BNProject.with { $0.projectID = BastionID.make(); $0.organizationID = owner.organizationID }
        work.organizations = [owner]
        work.projects = [project]
        work.agents = [
            .with { $0.agentID = "claude"; $0.kind = .claude },
            .with { $0.agentID = "custom-entry"; $0.kind = .claude },
            .with { $0.agentID = "codex"; $0.kind = .codex }
        ]
        work.workspaces = ["Landing", "Accounts", "Chat"].map { name in
            .with { $0.workspaceID = BastionID.make(); $0.projectID = project.projectID; $0.name = name }
        }
    }

    var request: UsageSplitCosts.Request? {
        .init(point: point, cut: false, in: work, now: now)
    }

    func row(_ workspace: Int, _ amount: Double, agent: String = "claude", model: String = "model") -> BNUsageRow {
        .with {
            $0.keys = [work.organizations[0].organizationID, agent, point.account, model, work.workspaces[workspace].workspaceID]
            $0.costReportedUsd = amount
            $0.turns = 1
        }
    }
}

@Test func a3627_aWindowStartsAtItsActualResetMinusTheSpanAndEndsWithTheReading() throws {
    var fixture = A3627Fixture()
    let session = try #require(fixture.request)
    #expect(session.groupBy == [.organization, .agent, .account, .model, .workspace])
    #expect(session.fromMs == 1_799_982_060_000 && session.toMs == fixture.point.tsMs + 1)
    #expect(session.period == "5-hour window")
    fixture.point.window = "weekly_all"
    let week = try #require(fixture.request)
    #expect(week.fromMs == 1_799_395_260_000 && week.toMs == session.toMs)
    #expect(week.period == "7-day window")
    fixture.point.tsMs = week.fromMs
    #expect(fixture.request != nil)
    fixture.point.tsMs -= 1
    #expect(fixture.request == nil)
    for window in ["weekly_fable", "weekly_opus", "five_hour", ""] {
        fixture.point.tsMs = session.toMs - 1
        fixture.point.window = window
        #expect(fixture.request == nil)
    }
}

@Test func a3627_aCutHistoryOrUnverifiedSampleHasNoRequest() {
    let base = A3627Fixture()
    #expect(UsageSplitCosts.Request(point: base.point, cut: true, in: base.work, now: base.now) == nil)
    let invalid: [(inout LimitPoint) -> Void] = [
        { $0.kind = "codex" }, { $0.kind = "" }, { $0.account = "team" }, { $0.account = "missing" },
        { $0.usedPercent = nil }, { $0.usedPercent = .nan }, { $0.usedPercent = -1 }, { $0.usedPercent = .infinity },
        { $0.tsMs += 1 }, { $0.tsMs = 0 }, { $0.resetsAtMs = $0.tsMs }, { $0.resetsAtMs = .max }, { $0.resetsAtMs = 1 }
    ]
    for edit in invalid {
        var changed = base
        edit(&changed.point)
        #expect(changed.request == nil)
    }
    var changed = base
    changed.work.organizations += base.work.organizations
    #expect(changed.request == nil)
    changed = base
    changed.work.agents += base.work.agents
    #expect(changed.request == nil)
    changed = base
    changed.work.agents.removeAll()
    #expect(changed.request == nil)
    changed = base
    changed.work.workspaces[0].createdMs += 1
    #expect(changed.request != base.request)
    changed = base
    changed.work.agents[1].kind = .codex
    #expect(changed.request != base.request)
    changed = base
    changed.work.organizations[0].accounts[0].accountID = BastionID.make()
    #expect(changed.request != base.request)
}

@Test func a3627_mergeModelAndAgentEntriesOnlyForTheRightClaudeAccount() throws {
    let fixture = A3627Fixture()
    let request = try #require(fixture.request)
    var other = fixture.row(1, 25)
    other.keys[2] = "Other"
    var differentOwner = fixture.row(0, 100)
    differentOwner.keys[0] = BastionID.make()
    let report = BNUsageReport.with {
        $0.rows = [fixture.row(0, 2), fixture.row(0, 1, agent: "custom-entry"), fixture.row(0, 1, model: "second"),
                   fixture.row(1, 2), fixture.row(2, 2), fixture.row(0, 0, agent: "codex"), other, differentOwner]
    }
    let costs = try #require(UsageSplitCosts(report, request: request))
    #expect(costs.total == 8)
    #expect(costs.parts.map(\.amount) == [4, 2, 2])
    #expect(costs.parts.map(\.offset) == [0, 0.5, 0.75])
    #expect(costs.parts.map(\.width) == [0.5, 0.25, 0.25])
    #expect(costs.parts[1].id < costs.parts[2].id)
    #expect(costs.parts[0].title == "Landing")
    #expect(costs.parts[0].readout.contains("$4.00") && costs.parts[0].readout.contains("reported cost"))
    #expect(costs.summary.contains(request.period) && costs.summary.contains("$8.00"))
    #expect(costs.note.contains("this Mac") && costs.note.contains("elsewhere") && costs.note.contains("unpriced"))
    var reversed = report
    reversed.rows.reverse()
    #expect(UsageSplitCosts(reversed, request: request) == costs)
    var lower = fixture
    lower.point.usedPercent = 1
    let smaller = try #require(lower.request)
    #expect(UsageSplitCosts(report, request: smaller) == costs)
}

@Test func a3627_incompletePricesDuplicateNamesInvalidRowsAndOverflowsHideTheSplit() throws {
    let fixture = A3627Fixture()
    let request = try #require(fixture.request)
    let row = fixture.row(0, 1)
    var report = BNUsageReport.with { $0.rows = [row]; $0.cut = true }
    #expect(UsageSplitCosts(report, request: request) == nil)
    report.cut = false
    for amount in [0, -1, .nan, .infinity] {
        report.rows = [row, fixture.row(1, amount)]
        #expect(UsageSplitCosts(report, request: request) == nil)
    }
    let big = fixture.row(0, .greatestFiniteMagnitude)
    for rows in [[], [row, row], [big, fixture.row(1, .greatestFiniteMagnitude)],
                 [big, fixture.row(0, .greatestFiniteMagnitude, model: "second")],
                 [row, fixture.row(1, .leastNonzeroMagnitude)]] {
        report.rows = rows
        #expect(UsageSplitCosts(report, request: request) == nil)
    }
    let invalid: [(inout BNUsageRow) -> Void] = [
        { $0.keys.removeLast() }, { $0.keys[1] = "absent" }, { $0.keys[3] = "unknown" }, { $0.keys[3] = "" },
        { $0.keys[4] = BastionID.make() }, { $0.turns = 0 }, { $0.sharedTurns = 2 }
    ]
    for edit in invalid {
        var changed = fixture.row(1, 2)
        edit(&changed)
        report.rows = [row, changed]
        #expect(UsageSplitCosts(report, request: request) == nil)
    }
    report.rows = [row, fixture.row(1, 2)]
    var duplicate = fixture
    duplicate.work.workspaces[1].title = "landing"
    let ambiguous = try #require(duplicate.request)
    #expect(UsageSplitCosts(report, request: ambiguous) == nil)
    duplicate = fixture
    duplicate.work.workspaces.append(fixture.work.workspaces[0])
    let unresolved = try #require(duplicate.request)
    #expect(UsageSplitCosts(report, request: unresolved) == nil)
}
