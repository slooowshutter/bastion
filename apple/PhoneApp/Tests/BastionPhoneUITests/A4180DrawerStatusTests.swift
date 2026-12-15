import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private func a4180Drawer(_ setup: A710Setup, workspace: String) async -> PhoneDrawerValues {
    var snapshot = phoneSnapshot(workspace: workspace)
    snapshot.projects[0].kind = .git
    snapshot.projects[0].originURL = PhoneShipSample.repository
    snapshot.projects[0].organizationID = "org"
    snapshot.organizations = [.with { $0.organizationID = "org"; $0.gitLoginID = "login" }]
    snapshot.workspaceProgress = NeedsYouFixture.progress(nowMs: NeedsYouFixture.updatedMs).filter { $0.workspaceID == workspace }
    var sibling = snapshot.chats[0]
    sibling.chatID = "other"
    sibling.title = "Review"
    snapshot.chats.append(sibling)
    await setup.host.set(snapshot: snapshot)
    let model = setup.model
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("Current workspace and progress") {
        model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false
            && model.hosts.first?.work.progress[workspace] != nil
    }
    let rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: model.chatFacts, now: Date())
    return PhoneDrawerValues(rows: rows, groupHosts: PhoneDrawerGroups.live(model),
                             shippingTargets: NeedsYouShipping.live(rows, model: model))
}

@MainActor @Test func a4180_onlyTheVerifiedStatusRowCanOfferShip() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let values = await a4180Drawer(setup, workspace: "ws-images")
    let row = try #require(values.rows.first)
    let source = try #require(values.groupHosts.first)
    let target = try #require(values.statusShipping(row, on: source))
    #expect(target.row.stageAction?.title == "Create PR")
    #expect(target.sheet(in: setup.model) == .ship(.init(recordID: setup.record.id, workspaceID: "ws-images")))
    var other = try #require(setup.model.hosts.first)
    let connection = try #require(setup.model.connection(ofRecord: other.id))
    #expect(values.statusShipping(row, on: PhoneDrawerGroups(other, machine: "Offline", connection: nil)) == nil)
    other.record.firstHostID = "other"
    #expect(values.statusShipping(row, on: PhoneDrawerGroups(other, machine: "Other", connection: connection)) == nil)
    var changed = values
    changed.groupHosts.append(source)
    #expect(changed.statusShipping(row, on: source) == nil)
    changed = values
    changed.shippingTargets = [:]
    #expect(changed.statusShipping(row, on: source) == nil)
    var busy = row
    busy.workspace.state = .working
    #expect(values.statusShipping(busy, on: source) == nil)
    try await setup.upsert(.requiresAction, pending: 1, workspace: row.workspace.id)
    await phoneEventually("Outstanding approval cancels the offered review") { target.sheet(in: setup.model) == nil }
    #expect(await setup.answers().isEmpty)
    #expect(setup.model.gitWatchers.isEmpty)
}

#if os(macOS)
import AppKit

@MainActor @Test func a4180_pinnedStatusKeepsTheChatAndReviewAsDistinctActionsAtLargeType() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let model = setup.model
    var values = await a4180Drawer(setup, workspace: PhoneShipSample.readyID)
    let row = try #require(values.rows.first)
    values.pinned.insert(row.id)
    var opened: [String] = []
    var sheets: [PhoneRootSheet] = []
    let actions = PhoneDrawerActions(
        openWorkspace: { row, _ in opened.append(row.id) },
        workspaceAction: { action, row, source in
            guard case .ship = action, let host = row.currentHost(source, in: model),
                  let sheet = row.shipSheet(on: host) else { Issue.record("Unexpected action"); return }
            sheets.append(sheet)
        },
        canOpenPlaces: { true },
        searchActions: PhoneDrawerActionSearch(model: model, talkReady: { false }, start: { _ in Issue.record("Started a workspace") }))
    let drawer = PhoneDrawer(values: values, actions: actions).frame(width: PhoneTheme.Drawer.width)
    let (window, root) = PhoneSnapshot.laidOutView(of: drawer, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let nodes = a3012Nodes(root)
    let primary = try #require(nodes.first { $0.id == "drawer.workspace." + row.recordID + "." + row.workspace.id })
    let label = try #require(primary.object.accessibilityLabel?() ?? nil)
    #expect(label.contains(row.workspace.age) && label.contains(row.workspace.detail))
    let buttons = nodes.filter { $0.id == "drawer.stageAction." + row.id }
    #expect(buttons.count == 1)
    let button = try #require(buttons.first)
    #expect(button.object.accessibilityLabel?()?.contains("Merge") == true)
    let frame = try #require(button.object.accessibilityFrame?())
    let chat = try #require(primary.object.accessibilityFrame?())
    #expect(frame.width > 0 && !frame.intersects(chat) && frame.union(chat).width <= PhoneTheme.Drawer.width)
    #expect(opened.isEmpty && sheets.isEmpty)
    #expect(primary.press())
    #expect(opened == [row.id] && sheets.isEmpty)
    #expect(button.press())
    #expect(sheets == [.ship(.init(recordID: setup.record.id, workspaceID: PhoneShipSample.readyID))])
    model.modelListsConnection[setup.record.id, default: 0] += 1
    #expect(button.press())
    #expect(sheets.count == 1 && model.gitWatchers.isEmpty)
    let sent = await setup.host.commands.filter { if case .setPresence = $0 { false } else { true } }
    #expect(sent.isEmpty)
}
#endif
