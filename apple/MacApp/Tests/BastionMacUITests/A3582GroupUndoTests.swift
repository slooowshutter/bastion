import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private struct RemovedGroup82 {
    let group: BNWorkspaceGroup
    let snapshot: BNHostSnapshot

    @MainActor init() throws {
        var work = try A949AppBench.snapshot()
        group = .with {
            $0.groupID = BastionID.make()
            $0.name = "Design"
            $0.glyph = "paintpalette"
            $0.color = "#A57BD9"
            $0.createdMs = 12
        }
        let other = BNWorkspaceGroup.with {
            $0.groupID = BastionID.make()
            $0.name = "Engine"
            $0.position = 2
            $0.createdMs = 13
        }
        work.workspaceGroups = [group, other]
        work.workspaces[0].groupID = group.groupID
        var old = work.workspaces[0]
        old.workspaceID = BastionID.make()
        old.state = .archived
        work.workspaces.append(old)
        snapshot = work
    }

    var before: WorkState {
        var state = WorkState()
        state.workspaceGroups = snapshot.workspaceGroups
        state.workspaces = snapshot.workspaces
        return state
    }

    var removed: WorkState {
        var state = before
        state.workspaceGroups.removeFirst()
        for i in state.workspaces.indices where state.workspaces[i].groupID == group.groupID {
            state.workspaces[i].groupID = ""
        }
        return state
    }

    func answers(_ history: Shared<[BNCommand.OneOf_Body]>) -> @Sendable (BNCommand) -> BNCommandResult.OneOf_Result? {
        { command in
            guard let body = command.body else { return nil }
            switch body {
            case .removeWorkspaceGroup, .reorderWorkspaceGroups:
                history.change { $0.append(body) }
                return .done(BNDone())
            case .upsertWorkspaceGroup(let request):
                history.change { $0.append(body) }
                var answer = request.group
                answer.position = 3
                answer.createdMs = 19
                return .workspaceGroup(answer)
            case .setWorkspaceGroup(let move):
                history.change { $0.append(body) }
                return snapshot.workspaces.first { $0.workspaceID == move.workspaceID }.map { .workspace($0) }
            default: return nil
            }
        }
    }
}

@MainActor @Test func a3582_undoIsOfferedOnlyAfterConfirmedRemovalAndRestoresArchivedMembership() async throws {
    let fixture = try RemovedGroup82()
    let history = Shared<[BNCommand.OneOf_Body]>([])
    try await withFixApp(snapshot: fixture.snapshot, answer: fixture.answers(history)) { app, dock in
        let work = app.work
        try await a35Until("groups loaded") { work.hosts().first?.work.workspaceGroups == fixture.snapshot.workspaceGroups }
        if !work.isListOpen { work.toggleList() }
        let panel = try #require(dock.workShell.view.list as? WorkPanelView)
        let bar = panel.sidebar
        bar.isHidden = false
        bar.frame = CGRect(x: 0, y: 0, width: 280, height: 700)
        bar.byOwner = true
        bar.layoutSubtreeIfNeeded()
        let menu = try #require(bar.block("owner:" + fixture.group.groupID)?.contextMenu?())
        let index = try #require(menu.items.firstIndex { $0.title == "Remove…" })
        menu.performActionForItem(at: index)
        #expect(history.value.isEmpty)
        #expect(press(bar, "sidebar.group.save"))
        try await a35Until("host removed the group") { !bar.ownerBusy && history.value.count == 1 }
        #expect(bar.groupUndo.isHidden)
        let original = work.hosts
        defer { work.hosts = original }
        var box = try #require(original().first)
        let members = box.work.workspaces.filter { $0.groupID == fixture.group.groupID }
        #expect(members.count == 2)
        #expect(members.contains { $0.state == .archived })
        box.work.workspaceGroups = fixture.removed.workspaceGroups
        box.work.workspaces = fixture.removed.workspaces
        work.hosts = { [box] in [box] }
        work.render()
        bar.isHidden = false
        bar.layoutSubtreeIfNeeded()
        #expect(!bar.groupUndo.isHidden)
        #expect(text(bar, "sidebar.group.removed") == "Removed “Design”")
        #expect(text(bar, "sidebar.group.ungrouped") == "2 now in No group")
        Attachment.record(try Snapshotter.png(of: bar, size: bar.frame.size, scale: 1), named: "a3582-confirmed.png")
        #expect(press(bar, "sidebar.group.undo"))
        #expect(bar.groupUndo.isHidden)
        _ = press(bar, "sidebar.group.undo")
        try await a35Until("all restores confirmed") { !bar.ownerBusy }
        let sent = history.value
        try #require(sent.count == 5)
        #expect(sent[0] == .removeWorkspaceGroup(.with { $0.groupID = fixture.group.groupID }))
        #expect(sent[1] == .upsertWorkspaceGroup(.with { $0.group = fixture.group }))
        #expect(sent[2] == .reorderWorkspaceGroups(.with { $0.groupIds = fixture.snapshot.workspaceGroups.map(\.groupID) }))
        for (i, space) in members.enumerated() {
            #expect(sent[i + 3] == .setWorkspaceGroup(.with { $0.workspaceID = space.workspaceID; $0.groupID = fixture.group.groupID }))
        }
    }
}

@MainActor @Test func a3582_noUndoOfReassignedOrRecreatedWorkspacesAndNoRetargetOnHostChange() async throws {
    let fixture = try RemovedGroup82()
    let history = Shared<[BNCommand.OneOf_Body]>([])
    try await withFixApp(snapshot: fixture.snapshot, answer: fixture.answers(history)) { app, _ in
        let host = "rec-box"
        let connection = try #require(app.work.connection(host))
        let generation = try #require(await connection.chatActionGeneration)
        let plan = try #require(SidebarGroupUndo(removing: fixture.group.groupID, on: host, work: fixture.before,
                                               connection: connection, generation: generation))
        var moved = fixture.removed
        moved.workspaces[0].groupID = moved.workspaceGroups[0].groupID
        #expect(!plan.ready(moved))
        var replaced = fixture.removed
        replaced.workspaces[0].createdMs += 1
        #expect(!plan.ready(replaced))
        let view = SidebarGroupUndoView()
        view.begin(plan) { _ in Issue.record("No restore after losing this host") }
        view.refresh(host: host, connection: connection, work: fixture.removed)
        #expect(!view.isHidden)
        view.refresh(host: "different", connection: connection, work: fixture.removed)
        #expect(view.isHidden)
        view.refresh(host: host, connection: connection, work: fixture.removed)
        #expect(view.isHidden)
        await #expect(throws: CommandError.self) {
            try await plan.restore { history.value.count < 2 ? fixture.removed : moved }
        }
        #expect(history.value.count == 2)
        #expect(history.value.allSatisfy { if case .setWorkspaceGroup = $0 { false } else { true } })
    }
}

@MainActor @Test func a3582_emptyLastGroupNeedsJustOneUpsertAndARefusalIsReported() async throws {
    let fixture = try RemovedGroup82()
    let history = Shared<[BNCommand.OneOf_Body]>([])
    let error = CommandError(code: .failedPrecondition, message: "Another change is in progress.")
    try await withFixApp(snapshot: fixture.snapshot, answer: { command in
        if let body = command.body, case .upsertWorkspaceGroup = body {
            history.change { $0.append(body) }
            return a35Error(error.code, error.message)
        }
        return nil
    }) { app, _ in
        let host = "rec-box"
        let connection = try #require(app.work.connection(host))
        let generation = try #require(await connection.chatActionGeneration)
        var empty = fixture.removed
        empty.workspaceGroups.append(fixture.group)
        let plan = try #require(SidebarGroupUndo(removing: fixture.group.groupID, on: host, work: empty,
                                               connection: connection, generation: generation))
        #expect(plan.members.isEmpty)
        await #expect(throws: error) { try await plan.restore { fixture.removed } }
        #expect(history.value.count == 1)
        let view = SidebarGroupUndoView()
        view.begin(plan) { _ in Issue.record("Expired restore must not run") }
        view.refresh(host: host, connection: connection, work: fixture.removed)
        #expect(!view.isHidden)
        try await Task.sleep(for: .seconds(7))
        try await a35Until("Undo expired") { view.isHidden }
        #expect(history.value.count == 1)
    }
}
