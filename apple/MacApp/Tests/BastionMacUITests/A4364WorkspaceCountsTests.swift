import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test(.serialized, arguments: [PageLayout.classic, .notion])
func a4364_finishedTurnKeepsTheCurrentWorkspaceTotalsSeparate(_ layout: PageLayout) async throws {
    let application: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let prior = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = application.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = application.perform(set, with: NSNumber(value: prior), with: key) }

    let machine = "rec-box", id = BastionID.make()
    var space = a959Workspace(id, "Journal")
    space.branch = "feature/café"
    space.createdMs = a959NowMs - 7_200_000
    var record = a959Chat(BastionID.make(), id, state: .idle, minutesAgo: 1)
    record.title = "Check dates"
    record.lastSeq = 10
    record.lastTurn.status = .completed
    record.lastTurn.seq = 8
    record.lastTurn.completedMs = record.activeMs
    record.lastTurn.durationMs = 61_000
    var progress = a1712Progress(id, .readyForPr, .you, next: "Review")
    progress.linesAdded = 0
    progress.linesRemoved = 0
    var work = WorkState()
    work.projects = [.with {
        $0.projectID = space.projectID; $0.name = "Writing"; $0.kind = .git
        $0.createdMs = space.createdMs; $0.icon.lookedMs = a959NowMs
    }]
    work.workspaces = [space]
    work.chats = [record]
    work.progress[id] = progress
    let requests = Shared<[BNCommand]>([])
    try await withFixApp(answer: { command in
        requests.change { $0.append(command) }
        return nil
    }) { app, dock in
        try await a35Until("Box has a live host snapshot") { app.hosts[machine]?.state.epoch != nil }
        app.hosts[machine]?.work = work
        dock.controller.attachDashboard()
        let board = try #require(dock.controller.dashboard)
        let model = board.model
        model.registeredApp = { [weak app] in app }
        model.layout = { layout }
        dock.controller.window?.setContentSize(NSSize(width: layout == .notion ? 940 : 1350, height: 1600))
        dock.controller.openDashboard(page: .agents, alone: true)
        model.refresh()
        let link = AgentsLink.of(model)
        let agent = try #require(AgentsData.agent(record.chatID, in: model.state))
        let turn = try #require(agent.lastTurn)
        try #require(link.pin(agent, in: model.state))
        @MainActor func spoken(_ suffix: String = "workspaceChanges") -> String? {
            dock.rootView.layoutSubtreeIfNeeded()
            var stack: [AnyObject] = [board.view]
            var seen = [ObjectIdentifier: AnyObject]()
            while let item = stack.popLast() {
                guard seen.updateValue(item, forKey: ObjectIdentifier(item)) == nil else { continue }
                if item.accessibilityIdentifier?() == "agents.turn." + suffix {
                    if let label = item.accessibilityLabel?(), !label.isEmpty { return label }
                    let value: (() -> Any?)? = item.accessibilityValue
                    return value?() as? String
                }
                stack += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }
        try await a923Until("finished turn and reported zero") {
            spoken() == "Current workspace changes, 0 lines added, 0 lines removed"
                && spoken("outcome") == "Finished in 1m 1s"
        }
        let sent = requests.value.count
        let watches = app.chat.followedChats
        let source = try #require(AgentsDetailFacts(agent, in: model, link: link)?.changes)
        @MainActor func available() -> Bool {
            turn.workspaceCounts(for: agent, in: model, link: link, work: app.work, source: source) != nil
        }
        try #require(available())
        for change: (inout WorkState) -> Void in [
            { $0.workspaces += $0.workspaces }, { $0.workspaces[0].createdMs += 1 },
            { $0.workspaces[0].branch = "feature/cafe\u{301}" }, { $0.workspaces[0].moveID = "moving" },
            { $0.projects[0].kind = .folder }, { $0.projects[0].createdMs += 1 },
            { $0.chats[0].nativeSessionID = "replacement" }, { $0.chats[0].pendingApprovals = 1 },
            { $0.progress[id]?.workspaceID = "other" }, { $0.progress[id]?.updatedMs = space.createdMs - 1 },
            { $0.progress[id]?.updatedMs = record.activeMs - 1 }, { $0.progress[id]?.updatedMs = .max },
            { $0.progress[id]?.clearLinesAdded() }, { $0.progress[id]?.clearLinesRemoved() }
        ] {
            var changed = work
            change(&changed)
            app.hosts[machine]?.work = changed
            #expect(!available())
            app.hosts[machine]?.work = work
        }
        try #require(available())
        app.hosts[machine]?.work.progress[id]?.linesAdded = 4501
        app.hosts[machine]?.work.progress[id]?.linesRemoved = 17
        app.work.objectWillChange.send()
        try await a923Until("full counts follow workspace progress alone") {
            spoken() == "Current workspace changes, 4501 lines added, 17 lines removed"
        }
        app.hosts[machine]?.work.workspaces[0].branch = "other"
        model.refresh()
        app.work.objectWillChange.send()
        try await a923Until("a new branch leaves only the outcome") {
            spoken() == nil && spoken("outcome") == "Finished in 1m 1s"
        }
        #expect(app.chat.followedChats == watches && requests.value.count == sent)
        #expect(dock.controller.window?.isVisible == false)
    }
}
