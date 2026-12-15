import Foundation
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a4237_retainedHomeRowsOnlySelectAfterTheFinalChatAndWorkspaceChecks() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let model = setup.model
    let record = setup.record.id
    let workspace = BastionID.make()
    let foreground = BastionID.make()
    var snapshot = phoneSnapshot(workspace: workspace, chat: foreground)
    snapshot.projects[0].createdMs = 1
    snapshot.workspaces[0].createdMs = 2
    snapshot.chats[0].createdMs = 3
    var target = snapshot.chats[0]
    target.chatID = BastionID.make()
    target.createdMs = 4
    target.title = "Original"
    snapshot.chats.append(target)
    await setup.host.set(snapshot: snapshot)
    for chat in snapshot.chats {
        var reset = phoneSession(chat: chat.chatID)
        reset.chat = chat
        await setup.host.set(session: reset, for: chat.chatID)
    }
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("both chats ready") {
        model.hosts.first?.work.chats.count == 2 && model.hosts.first?.catchingUp == false
    }

    func home() -> PhoneHomeValues {
        let rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: model.chatFacts, now: Date())
        var values = PhoneHomeValues.of(rows: rows, needsYou: 0, machines: [])
        values.organizations = PhoneHomeOrganizations(model.hosts, rows: rows)
        return values
    }
    var routes: [PhoneLiveRoute] = []
    func open(_ home: PhoneHomeValues, _ chat: String?) -> Bool {
        guard let row = home.rows.first else { return false }
        return PhoneRoot.openRow(row, chatID: chat, home: home, model: model) { route in
            if let chat { #expect(model.chatRecordID == record && model.chat?.chatID == chat) }
            routes.append(route)
        }
    }
    let original = home()
    let route = PhoneLiveRoute.chat(recordID: record, workspaceID: workspace)
    #expect(open(original, foreground))
    let held = try #require(model.chat)
    target.title = "Automatic title"
    try await setup.host.pushHostEvent(.with { $0.chatUpserted = target })
    await phoneEventually("renamed chat") { model.hosts.first?.work.chats.contains(target) == true }
    #expect(!open(original, target.chatID))
    #expect(model.chat === held && routes == [route])

    let renamed = home()
    #expect(open(renamed, target.chatID))
    #expect(routes == [route, route])
    let selected = try #require(model.chat)
    var replacement = snapshot.workspaces[0]
    replacement.createdMs += 1
    try await setup.host.pushHostEvent(.with { $0.workspaceUpserted = replacement })
    await phoneEventually("workspace replaced") { model.hosts.first?.work.workspaces.first == replacement }
    #expect(!open(renamed, nil))
    #expect(!open(renamed, target.chatID))
    #expect(model.chat === selected && routes == [route, route])
    let fresh = home()
    #expect(open(fresh, nil))

    try await setup.host.pushHostEvent(.with { $0.chatRemoved.id = foreground })
    await phoneEventually("first chat removed") { model.hosts.first?.work.chats.count == 1 }
    #expect(!open(fresh, foreground))
    await model.stop()
    #expect(!open(fresh, nil))
    #expect(!open(home(), nil))
    #expect(routes == [route, route, route])
}
