import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private struct A3983Workspace: Sendable {
    let created: UInt64 = 1_794_493_390_000
    let workspace = BastionID.make()
    let project = BastionID.make()
    let chat = BastionID.make()
    let reads = Shared(0)

    var snapshot: BNHostSnapshot {
        let organization = BastionID.make()
        return .with { state in
            state.organizations = [.with { $0.organizationID = organization; $0.name = "Studio" }]
            state.projects = [.with {
                $0.projectID = project; $0.organizationID = organization; $0.createdMs = created - 10_000
                $0.name = "Journal"; $0.kind = .git; $0.settings.baseBranch = "main"
            }]
            state.workspaces = [.with {
                $0.projectID = project; $0.workspaceID = workspace; $0.state = .ready
                $0.name = "Issue detail"; $0.branch = "captions"; $0.createdMs = created
            }]
        }
    }

    enum Mode: Sendable { case full, partialHistory, overflow }
    let mode = Shared(Mode.full)

    func answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
        switch command.body {
        case .readBranchCommits(let request):
            reads.change { $0 += 1 }
            var value = BNBranchCommits()
            value.target = request
            value.base = String(repeating: "a", count: 40)
            value.head = String(repeating: "b", count: 40)
            value.cut = mode.value == .partialHistory
            value.commits = [value.head, String(repeating: "c", count: 40)].map { sha in
                .with {
                    $0.sha = sha; $0.subject = "Edit photo captions"; $0.files = 2
                    $0.committedMs = created - 1000
                    $0.linesAdded = mode.value == .overflow ? .max : 16
                    $0.linesRemoved = 2
                }
            }
            return .branchCommits(value)
        case .usageQuery(let query) where query.groupBy.contains(.turn):
            reads.change { $0 += 1 }
            var report = BNUsageReport()
            report.rows = ["start", "finish"].map { name in
                .with {
                    $0.keys = [workspace, chat + "/" + name]
                    $0.tsMs = created + 30_000; $0.chatID = chat; $0.turnID = name; $0.turns = 1
                    $0.durationMs = 7_000
                    $0.output.reported = 1; $0.output.value = 25
                    if name == "finish" { $0.costReportedUsd = 0.125 }
                }
            }
            return .usageReport(report)
        default: return nil
        }
    }
}

@Test @MainActor func a3983_currentApprovalsAreAUnionAcrossDaysAndUnknownIsNotZero() throws {
    let now = Date(timeIntervalSince1970: 1_794_493_390)
    let stamp = WorkspaceStages.ms(now)
    let box = A959States()
    let (window, _) = try a959Window(box) { chips, states in
        let hosts = a959Hosts(chips, states)
        var home = hosts[0].work
        for (index, id) in ["c-ask", "c-wait"].enumerated() {
            guard let row = home.chats.firstIndex(where: { $0.chatID == id }) else { continue }
            let start = stamp - (index == 0 ? 90_000_000 : 60_000)
            home.chats[row].createdMs = stamp - 100_000_000
            home.chats[row].activeMs = start
            var state = a959Asking(home.chats[row], said: "", [a959Request(id)])
            state.lastSeq = 10
            let item = BNItem.with {
                $0.kind = .toolCall; $0.itemID = state.approvals[0].itemID
                $0.toolKind = .read; $0.status = .awaitingApproval
            }
            state.entries.append(ChatEntry(id: item.itemID, turnID: "turn", tsMs: start, body: .item(item)))
            states.states[id] = state
        }
        return [WorkHost(chip: hosts[0].chip, work: home), hosts[1]]
    }
    defer { window.dock.controller.close() }
    let host = try #require(window.work.hosts().first)
    window.work.show(workspaceID: "w-alpha", onHost: host.chip.id)
    window.chat.show("c-wait", inWorkspace: "w-alpha")
    window.refresh()
    window.dock.controller.feed.open()
    let feed = try #require(window.dock.controller.feed.feed)
    var events = feed.waiting.filter { $0.request != nil }.sorted { $0.ms < $1.ms }
    try #require(events.count == 2)
    #expect(FeedHeaderFigures.waits(events, now: now).value == "25h 0m")
    events[0].request = nil
    #expect(FeedHeaderFigures.waits(events, now: now).value == "≥ 1m 0s")
    events[1].ms = stamp + 1
    #expect(FeedHeaderFigures.waits(events, now: now).detail.contains("Time unknown"))
    #expect(FeedHeaderFigures.waits([], now: now).detail == "Nothing open")
    withExtendedLifetime(box) {}
}

@Test @MainActor func a3983_fourFiguresUseOnlyIndependentlyCheckedReportsAcrossAllLayouts() async throws {
    let source = A3983Workspace()
    try await withFixApp(snapshot: source.snapshot, answer: { source.answer($0) }) { app, host in
        try await a35Until("the test journal") { app.hosts["rec-box"]?.work.workspaces.first?.workspaceID == source.workspace }
        let panel = host.controller.feed
        panel.attach(app, visibility: { _ in true })
        app.work.show(workspaceID: source.workspace, onHost: "rec-box")
        panel.layout = .timeline
        panel.open()
        host.rootView.layoutSubtreeIfNeeded()
        try await a35Until("the current report buttons") {
            panel.commits.display?.check != nil && panel.figures.display?.check != nil
        }
        let view = try #require(host.dockView.panel(WorkspaceFeedPanel.id)?.view)
        let feed = try #require(panel.feed)

        @MainActor func summary() -> FeedHeaderFigures {
            FeedHeaderFigures(feed: feed, layout: panel.layout, look: DashboardLook(Theme.style),
                              usage: panel.figures.display?.report, history: panel.commits.display?.report, now: Date())
        }
        #expect(summary().facts.map(\.value) == ["—", "—", "—", "—"])
        #expect(source.reads.value == 0)
        panel.commits.display?.check?()
        panel.figures.display?.check?()
        try await a35Until("both independently checked reports") {
            panel.commits.display?.report != nil && panel.figures.display?.report != nil
        }
        let facts = summary().facts
        #expect(facts[0].value == "14s" && facts[0].detail == "2 turns in 1 chat")
        #expect(facts[2].value == "2" && facts[2].detail == "+32 −4")
        #expect(facts[3].value.contains("partial"))
        for layout in WorkspaceFeed.Layout.allCases {
            panel.layout = layout
            try await a35Until("retained reports") {
                panel.layout == layout && panel.commits.display?.check != nil && summary().facts == facts
            }
            for width in [340, 900] {
                view.frame.size = NSSize(width: width, height: 760)
                view.layoutSubtreeIfNeeded()
                Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size, scale: 1),
                                  named: "a3983-\(layout.preferenceID)-\(width).png")
            }
        }
        #expect(source.reads.value == 2)
        source.mode.change { $0 = .partialHistory }
        panel.commits.display?.check?()
        try await a35Until("cut history") { panel.commits.display?.report?.cut == true }
        #expect(summary().facts[2].detail == "Partial history")
        source.mode.change { $0 = .overflow }
        panel.commits.display?.check?()
        try await a35Until("unrepresentable count") { panel.commits.display?.report?.commits.first?.linesAdded == .max }
        #expect(summary().facts[2].detail == "Line totals unavailable")
        #expect(source.reads.value == 4)
    }
}
