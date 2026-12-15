import Foundation
import SwiftUI
import Testing
@testable import BastionKit

private struct AgentTokens71 {
    let host = BastionID.make()
    let workspace = BNWorkspace.with {
        $0.workspaceID = BastionID.make()
        $0.projectID = BastionID.make()
        $0.state = .ready
        $0.createdMs = 1
    }
    let root: BNChat
    let child: BNChat
    let sibling: BNChat

    init() {
        let space = workspace.workspaceID
        func chat(_ parent: String) -> BNChat {
            .with {
                $0.chatID = BastionID.make()
                $0.workspaceID = space
                $0.state = .idle
                $0.createdMs = 2
                $0.parentChatID = parent
            }
        }
        let lead = chat("")
        root = lead
        child = chat(lead.chatID)
        sibling = chat(lead.chatID)
    }

    func row(_ chat: BNChat, input: UInt64?, turn: String = "turn", priced: Bool = true) -> BNUsageRow {
        .with {
            $0.chatID = chat.chatID
            $0.turnID = turn
            $0.turns = 1
            $0.tsMs = 99_999_000
            $0.durationMs = 20
            $0.costReportedUsd = priced ? 0.125 : 0
            $0.keys = [workspace.workspaceID, chat.chatID + "/" + turn, "completed", priced ? "reported" : "missing", "reported"]
            if let input {
                $0.inputNew.value = input
                $0.inputNew.reported = 1
                $0.cacheRead.reported = 1
                $0.cacheWrite.reported = 1
                $0.output.reported = 1
                $0.reasoning.reported = 1
            }
        }
    }

    func own(_ rows: [BNUsageRow]) -> AgentTurnReport? {
        guard let request = AgentTurnReport.Request(chat: root, fromMs: 86_400_000, toMs: 100_000_000) else { return nil }
        return AgentTurnReport(.with { $0.rows = rows }, request: request, hostID: host)
    }

    func branch(_ rows: [BNUsageRow]) -> AgentBranchReport? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        guard let request = AgentBranchReport.Request(root: root, chats: [root, child, sibling], workspace: workspace,
                                                       now: Date(timeIntervalSince1970: 100_000), calendar: calendar) else { return nil }
        return AgentBranchReport(.with { $0.rows = rows }, request: request, hostID: host)
    }
}

@Test func a4171_sumsEveryMeasuredBucketAndPriceGroupWithoutRepeatingTimeOrInventingCost() throws {
    let f = AgentTokens71()
    var paid = f.row(f.root, input: 1)
    paid.cacheRead.value = 2
    paid.cacheWrite.value = 3
    paid.output.value = 4
    paid.reasoning.value = 5
    let unpriced = f.row(f.root, input: 6, priced: false)
    let report = try #require(f.own([paid, unpriced]))
    #expect(f.own([unpriced, paid]) == report)
    #expect(report.turns.count == 1 && report.durationMs == 20 && report.costUSD == nil)
    #expect(report.tokens.count == 21 && !report.tokens.partial)
    #expect(AgentTurnChartState(report).selected?.tokens == report.tokens)
    #expect(report.tokens.suffix == " · 21 reported tokens")
    var incomplete = unpriced
    incomplete.output.reported = 2
    let partial = try #require(f.own([incomplete, paid]))
    #expect(partial.tokens.count == 21 && partial.tokens.partial)
    #expect(partial.tokens.suffix == " · 21 reported tokens (partial)")
    #expect(f.own([paid, incomplete]) == partial)
}

@Test func a4171_distinguishesMissingFromZeroAndKeepsPartialCountsAcrossTurnsAndSiblings() throws {
    let f = AgentTokens71()
    let zero = f.row(f.root, input: 0)
    let missing = f.row(f.root, input: nil, turn: "earlier")
    let available = try #require(f.own([zero]))
    #expect(available.tokens.count == 0 && !available.tokens.partial)
    #expect(available.tokens.suffix == " · 0 reported tokens")
    let absent = try #require(f.own([missing]))
    #expect(absent.tokens.count == nil && absent.tokens.suffix.isEmpty)
    let combination = try #require(f.own([zero, missing]))
    #expect(combination.tokens.count == 0 && combination.tokens.partial)
    #expect(combination.durationMs == 40 && combination.costUSD == 0.25)
    var child = f.row(f.child, input: 1)
    child.sharedTurns = 1
    let sibling = f.row(f.sibling, input: 8)
    let tree = try #require(f.branch([sibling, missing, child, zero]))
    let branch = try #require(tree.summary(for: f.root.chatID, includingChildren: true))
    #expect(branch.contains("4 reported turns today") && branch.contains("Agent time 80 ms"))
    #expect(branch.contains("Cost $0.50") && branch.hasSuffix("9 reported tokens (partial)"))
    #expect(tree.summary(for: f.root.chatID, includingChildren: false)?.hasSuffix("0 reported tokens (partial)") == true)
    #expect(tree.summary(for: f.child.chatID, includingChildren: true)?.hasSuffix("1 reported token") == true)
    #expect(tree.summary(for: f.sibling.chatID, includingChildren: false)?.hasSuffix("8 reported tokens") == true)
    let only = try #require(f.branch([child]))
    #expect(only.summary(for: f.sibling.chatID, includingChildren: true) == "No turns reported today.")
    #expect(only.summary(for: f.root.chatID, includingChildren: true)?.hasSuffix("1 reported token") == true)
}

@Test func a4171_rejectsUnreportedValuesRepeatsAndOverflowWithinAndAcrossTurnsAndAgents() throws {
    let f = AgentTokens71()
    let huge = f.row(f.root, input: .max)
    let tiny = f.row(f.root, input: 1)
    #expect(f.own([huge])?.tokens.count == UInt64.max)
    var invalid = tiny
    invalid.inputNew.reported = 0
    #expect(f.own([invalid]) == nil)
    #expect(f.own([tiny, tiny]) == nil)
    #expect(f.own([f.row(f.child, input: 1)]) == nil)
    var combined = huge
    combined.output.value = 1
    #expect(f.own([combined]) == nil)
    #expect(f.own([huge, f.row(f.root, input: 1, priced: false)]) == nil)
    #expect(f.own([huge, f.row(f.root, input: 1, turn: "next")]) == nil)
    #expect(f.branch([huge, f.row(f.child, input: 1)]) == nil)
    #expect(f.branch([f.row(f.sibling, input: 1), f.row(f.child, input: .max)]) == nil)
}

@MainActor @Test func a4171_chartFitsLongTokenCountsWithLargeText() throws {
    let f = AgentTokens71()
    var row = f.row(f.root, input: .max)
    row.reasoning.reported = 0
    let report = try #require(f.own([row]))
    #expect(report.tokens.partial && report.tokens.suffix.contains(UInt64.max.formatted()))
    let chart = AgentTurnChart(report: report).frame(width: 208).environment(\.dynamicTypeSize, .accessibility2)
    let image = try #require(ImageRenderer(content: chart).cgImage)
    #expect(image.width == 208 && image.height > 100)
}
