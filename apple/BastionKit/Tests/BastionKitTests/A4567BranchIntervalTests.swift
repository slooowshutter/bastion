import Foundation
import Testing
@testable import BastionKit

private struct BranchInterval67 {
    let host = BastionID.make()
    let workspace = BNWorkspace.with {
        $0.workspaceID = BastionID.make()
        $0.projectID = BastionID.make()
        $0.createdMs = 1
        $0.state = .ready
    }
    let root: BNChat
    let child: BNChat
    let leaf: BNChat
    var chats: [BNChat] { [root, child, leaf] }

    init() {
        let workspaceID = workspace.workspaceID
        func chat(_ parent: String, _ created: UInt64) -> BNChat {
            .with {
                $0.workspaceID = workspaceID
                $0.chatID = BastionID.make()
                $0.parentChatID = parent
                $0.createdMs = created
                $0.state = .idle
            }
        }
        root = chat("", 10)
        child = chat(root.chatID, 20)
        leaf = chat(child.chatID, 30)
    }

    func request(_ range: Range<UInt64>, _ members: [BNChat]? = nil) -> AgentBranchReport.Request? {
        .init(root: root, chats: members ?? chats, workspace: workspace, interval: range)
    }

    func row(_ chat: BNChat, at time: UInt64, tokens: UInt64, cost: Double?) -> BNUsageRow {
        .with {
            $0.chatID = chat.chatID
            $0.turnID = "one"
            $0.keys = [workspace.workspaceID, chat.chatID + "/one", "completed",
                       cost == nil ? "missing" : "reported", "reported"]
            $0.turns = 1
            $0.tsMs = time
            $0.durationMs = 1
            $0.costReportedUsd = cost ?? 0
            $0.inputNew.value = tokens
            $0.inputNew.reported = 1
            $0.cacheRead.reported = 1
            $0.cacheWrite.reported = 1
            $0.output.reported = 1
            $0.reasoning.reported = 1
        }
    }
}

@Test func a4567_theReportBoundsRemainExactEvenWhenEveryChatStartedLater() throws {
    let f = BranchInterval67()
    let request = try #require(f.request(2..<50))
    #expect(request == f.request(2..<50, Array(f.chats.reversed())))
    #expect(request != f.request(3..<50))
    #expect(request != f.request(2..<51))
    #expect(request != f.request(50..<100))
    #expect(f.request(0..<50) == nil)
    #expect(f.request(10..<10) == nil)
    #expect(f.request(1..<10) == nil)
    #expect(f.request(1..<UInt64.max) == nil)
    let query = try #require(request.query)
    #expect(query.fromMs == 2 && query.toMs == 50)
    #expect(query.filter.map(\.key) == [.workspace, .chat])
    #expect(query.filter.map(\.values) == [[f.workspace.workspaceID], f.chats.map(\.chatID)])
    #expect(query.groupBy == [.workspace, .turn, .turnStatus, .costReported, .durationReported])
    let member = try #require(AgentTurnReport.Request(chat: f.child, fromMs: 2, toMs: 50))
    #expect(member.fromMs == f.child.createdMs)
    #expect(request.contains(member, parent: f.root.chatID))
    #expect(!request.contains(member, parent: f.leaf.chatID))
}

@Test func a4567_aLaterDescendantCannotChangeEarlierUsageOrBypassLineageChecks() throws {
    let f = BranchInterval67()
    let earlier = try #require(f.request(10..<30))
    #expect(earlier.chatIDs == [f.root.chatID, f.child.chatID])
    #expect(earlier == f.request(10..<30, [f.root, f.child]))
    #expect(f.request(10..<30, f.chats + [f.leaf]) == nil)
    var leaf = f.leaf
    leaf.workspaceID = BastionID.make()
    #expect(f.request(10..<30, [f.root, f.child, leaf]) == nil)
    leaf = f.leaf
    leaf.createdMs = f.child.createdMs - 1
    #expect(f.request(10..<30, [f.root, f.child, leaf]) == nil)
    leaf = f.leaf
    leaf.parentChatID = f.root.chatID
    let later = try #require(f.request(30..<60))
    #expect(later != f.request(30..<60, [f.root, f.child, leaf]))
    var changed = f.child
    changed.lastSeq += 1
    #expect(later != f.request(30..<60, [f.root, changed, f.leaf]))
    changed = f.child
    changed.nativeSessionID = BastionID.make()
    #expect(later != f.request(30..<60, [f.root, changed, f.leaf]))
    changed = f.child
    changed.agent = "codex"
    #expect(later != f.request(30..<60, [f.root, changed, f.leaf]))
    var space = f.workspace
    space.branch = "feature"
    #expect(later != AgentBranchReport.Request(root: f.root, chats: f.chats, workspace: space, interval: 30..<60))
}

@Test func a4567_eachMemberHasItsOwnMeasuredUsageForTheHalfOpenPeriod() throws {
    let f = BranchInterval67()
    let request = try #require(f.request(40..<60))
    func read(_ rows: [BNUsageRow]) -> AgentBranchReport? {
        AgentBranchReport(.with { $0.rows = rows }, request: request, hostID: f.host)
    }
    let own = f.row(f.root, at: 40, tokens: 1, cost: 0)
    let child = f.row(f.child, at: 59, tokens: 7, cost: nil)
    let report = try #require(read([child, own]))
    #expect(report.summary(for: f.root.chatID, includingChildren: false)
            == "1 reported turn this period · Agent time 1 ms · Cost $0.00 · 1 reported token")
    #expect(report.summary(for: f.child.chatID, includingChildren: false)
            == "1 reported turn this period · Agent time 1 ms · Cost not reported · 7 reported tokens")
    #expect(report.summary(for: f.root.chatID, includingChildren: true)
            == "2 reported turns this period · Agent time 2 ms · Cost not reported · 8 reported tokens")
    #expect(report.summary(for: f.leaf.chatID, includingChildren: false) == "No turns reported this period.")
    #expect(read([f.row(f.root, at: 39, tokens: 1, cost: 0)]) == nil)
    #expect(read([f.row(f.child, at: 60, tokens: 1, cost: 0)]) == nil)
    #expect(read([own, f.row(f.child, at: 59, tokens: .max, cost: nil)]) == nil)
    let wrongGroup = BNUsageReport.with {
        $0.rows = [own]
        $0.workspaceModels = [.init()]
    }
    #expect(AgentBranchReport(wrongGroup, request: request, hostID: f.host) == nil)
}

@Test func a4567_theSameBoundsDoNotTurnAnExplicitIntervalIntoToday() throws {
    let f = BranchInterval67()
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    let now = Date(timeIntervalSince1970: 100_000)
    let today = try #require(AgentBranchReport.Request(root: f.root, chats: f.chats, workspace: f.workspace,
                                                       now: now, calendar: calendar))
    let selected = try #require(f.request(today.interval))
    #expect(today.query == selected.query)
    #expect(today != selected)
    #expect(today.matches(root: f.root, chats: f.chats, workspace: f.workspace, now: now, calendar: calendar))
    #expect(!selected.matches(root: f.root, chats: f.chats, workspace: f.workspace, now: now, calendar: calendar))
    let legacy = try #require(AgentBranchReport(BNUsageReport(), request: today, hostID: f.host))
    #expect(legacy.summary(for: f.root.chatID, includingChildren: false) == "No turns reported today.")
}
