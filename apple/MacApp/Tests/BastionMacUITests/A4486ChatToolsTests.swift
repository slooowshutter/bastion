import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private let key4486 = "builtin:claude:Bash"

private func list4486(_ command: BNCommand, wrong: Bool = false) -> BNCommandResult.OneOf_Result? {
    guard case .listChatTools(let request) = command.body else { return nil }
    return .chatTools(.with {
        $0.chatID = wrong ? BastionID.make() : request.chatID
        $0.builtinKnown = true
        $0.tools = [.with {
            $0.key = key4486
            $0.name = "Bash"
            $0.origin = .builtIn
            $0.scope = .default
            $0.state = .on
            $0.offered = true
            $0.nextPrompt = true
        }]
    })
}

private func reads4486(_ mac: A3997Fixture) async -> [String] {
    await mac.wire.commands.compactMap {
        guard case .listChatTools(let request) = $0.command.body else { return nil }
        return request.chatID
    }
}

private func writes4486(_ mac: A3997Fixture) async -> [BNSetToolState] {
    await mac.wire.commands.compactMap {
        guard case .setToolState(let request) = $0.command.body else { return nil }
        return request
    }
}

@MainActor private struct Drawer4486 {
    let app: AppModel
    let dock: DockAppHost
    let a = A3997Fixture(kind: "first")
    let b = A3997Fixture(kind: "second")
    let workspace = BastionID.make()
    let chat = BastionID.make()
    let project = BastionID.make()
    let organization = BastionID.make()

    func pair(_ machine: A3997Fixture) async throws {
        app.dialer = { _ in machine }
        var record = try #require(app.hosts["rec-box"]?.record)
        record.id = machine.kind
        record.name = "Studio"
        record.firstHostID = machine.hostID
        try await app.addHost(record)
        try await a35Until("a verified Mac and fresh host snapshot") {
            self.app.hosts[machine.kind]?.state.epoch != nil
                && LiveMachineTarget.resolve(machine.kind, in: self.app)?.welcome == machine.hostID
        }
        var host = try #require(app.hosts[machine.kind])
        host.work.organizations = [.with { $0.organizationID = organization; $0.createdMs = 1; $0.name = "Studio" }]
        host.work.projects = [.with {
            $0.projectID = project; $0.organizationID = organization; $0.createdMs = 2; $0.name = "Alpine"; $0.kind = .git
        }]
        host.work.workspaces = [.with {
            $0.workspaceID = workspace; $0.projectID = project; $0.createdMs = 3; $0.state = .ready; $0.name = "Ski"
        }]
        host.work.chats = [.with {
            $0.chatID = chat; $0.workspaceID = workspace; $0.createdMs = 4; $0.title = "Trail"; $0.agent = "claude"; $0.state = .idle
        }]
        app.hosts[machine.kind] = host
        await machine.wire.set { list4486($0) }
    }

    func show(_ machine: A3997Fixture) throws {
        app.work.show(workspaceID: workspace, onHost: machine.kind)
        app.chat.show(chat, inWorkspace: workspace)
        dock.reviewHost.show(.tools)
        dock.rootView.layoutSubtreeIfNeeded()
        try #require(app.chat.shown == ShownChat(hostID: machine.kind, workspaceID: workspace, chatID: chat))
        try #require(dock.shownDrawers.contains(.tools))
    }

    func view() async throws -> ToolsDrawerView {
        try await a35Until("the current chat's Tools drawer") {
            self.app.toolsDrawerModel() != nil && self.app.drawerTools?.reading == false
        }
        dock.rootView.layoutSubtreeIfNeeded()
        let panel = try #require(dock.panelView("tools"))
        return try #require(find(panel, ReviewID.drawerBody) as? ToolsDrawerView)
    }
}

@MainActor @Test func a4486_sameIDAndLabelsUseOnlyTheCurrentMacAndDrawerVisit() async throws {
    try await withFixApp { app, dock in
        let rig = Drawer4486(app: app, dock: dock)
        try await rig.pair(rig.a)
        try await rig.pair(rig.b)
        await rig.a.wire.hold { if case .listChatTools = $0.body { true } else { false } }
        try rig.show(rig.a)
        try await a35Until("first Mac holding the request") { await reads4486(rig.a) == [rig.chat] }
        let first = try #require(app.drawerTools)
        app.toolsChanged(.servers, onHost: rig.a.kind)
        try rig.show(rig.b)
        let second = try await rig.view()
        let oldAction = try #require(second.onAction)
        let source = try #require(second.model.readingID)
        await rig.a.wire.release()
        try await a35Until("retired read discarded") { !first.reading }
        #expect(first.reply == nil)
        #expect(app.toolsDrawerModel()?.readingID == source)
        #expect(await reads4486(rig.a) == [rig.chat])
        #expect(await reads4486(rig.b) == [rig.chat])
        let action = ToolsDrawerAction.set(key: key4486, state: .off)
        try rig.show(rig.a)
        let current = try await rig.view()
        oldAction(action)
        #expect(app.drawerTools?.changing.isEmpty == true)
        try #require(press(current, ToolsDrawerID.toggle(key4486)))
        try await a35Until("the confirmed change on the first Mac") {
            app.toolsDrawerModel()?.changedKeys == [key4486]
        }
        let writes = await writes4486(rig.a)
        try #require(writes.count == 1)
        #expect(writes[0].workspaceID == rig.workspace && writes[0].organizationID == rig.organization)
        #expect(writes[0].key == key4486 && writes[0].state == .off)
        try rig.show(rig.b)
        let returned = try await rig.view()
        oldAction(action)
        #expect(app.drawerTools?.changing.isEmpty == true)
        #expect(returned.model.changedKeys.isEmpty)
        #expect(returned.model.readingID != source)
        #expect(await reads4486(rig.b) == [rig.chat, rig.chat])
        #expect(await writes4486(rig.b).isEmpty)
    }
}

@MainActor @Test func a4486_refreshCoalescesAndRejectsOldControlsAndWrongReply() async throws {
    try await withFixApp { app, dock in
        let rig = Drawer4486(app: app, dock: dock)
        try await rig.pair(rig.a)
        try rig.show(rig.a)
        let view = try await rig.view()
        let action = ToolsDrawerAction.set(key: key4486, state: .off)
        let before = try #require(view.onAction)
        let button = try #require(find(view, ToolsDrawerID.toggle(key4486)) as? NSSwitch)
        let target = try #require(button.target)
        let selector = try #require(button.action)
        await rig.a.wire.hold { if case .listChatTools = $0.body { true } else { false } }
        app.toolsChanged(.servers, onHost: rig.a.kind)
        try await a35Until("one refresh in flight") { await reads4486(rig.a).count == 2 }
        app.toolsChanged(.servers, onHost: rig.a.kind)
        app.sessionStarted(rig.chat)
        before(action)
        #expect(app.drawerTools?.changing.isEmpty == true)
        await rig.a.wire.release()
        let refreshed = try await rig.view()
        #expect(await reads4486(rig.a).count == 3)
        before(action)
        _ = NSApp.sendAction(selector, to: target, from: button)
        #expect(app.drawerTools?.changing.isEmpty == true)
        let after = try #require(refreshed.onAction)
        let id = refreshed.model.readingID
        _ = dock.dockView.setGroup(holding: "tools", visible: false)
        app.review.render()
        try #require(app.drawerTools == nil)
        dock.reviewHost.show(.tools)
        let reopened = try await rig.view()
        #expect(reopened.model.readingID != id)
        after(action)
        #expect(app.drawerTools?.changing.isEmpty == true)
        let retained = try #require(reopened.onAction)
        await rig.a.wire.set { list4486($0, wrong: true) }
        app.toolsChanged(.servers, onHost: rig.a.kind)
        try await a35Until("mismatched chat refused") {
            app.drawerTools?.reading == false && app.toolsDrawerModel() == nil
        }
        retained(action)
        #expect(await writes4486(rig.a).isEmpty)
    }
}

@MainActor @Test func a4486_cannotWriteThroughMovedReplacedOrDisconnectedRows() async throws {
    try await withFixApp { app, dock in
        let rig = Drawer4486(app: app, dock: dock)
        try await rig.pair(rig.a)
        try rig.show(rig.a)
        let view = try await rig.view()
        let saved = try #require(view.onAction)
        let action = ToolsDrawerAction.set(key: key4486, state: .off)
        var rows = view.model
        #expect(rows.permits(action))
        #expect(!rows.permits(.set(key: key4486, state: .always)))
        #expect(!rows.permits(.set(key: key4486, state: .inherit)))
        rows.tools.tools[0].locked = true
        #expect(!rows.permits(action))
        rows.tools.tools[0].locked = false
        let duplicate = rows.tools.tools[0]
        rows.tools.tools.append(duplicate)
        #expect(!rows.permits(action))
        app.hosts[rig.a.kind]?.work.workspaces[0].state = .moving
        saved(action)
        #expect(app.toolsDrawerModel() == nil)
        app.hosts[rig.a.kind]?.work.workspaces[0].state = .ready
        app.hosts[rig.a.kind]?.work.chats[0].createdMs += 1
        saved(action)
        #expect(app.toolsDrawerModel() == nil)
        app.render()
        let fresh = try await rig.view()
        let later = try #require(fresh.onAction)
        saved(action)
        #expect(app.drawerTools?.changing.isEmpty == true)
        app.hosts[rig.a.kind]?.connectionState = .disconnected
        later(action)
        app.render()
        #expect(app.drawerTools == nil)
        try await rig.pair(rig.a)
        try rig.show(rig.a)
        _ = try await rig.view()
        later(action)
        #expect(app.drawerTools?.changing.isEmpty == true)
        #expect(await writes4486(rig.a).isEmpty)
    }
}
