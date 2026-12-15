import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private func ship4228(_ workspace: String) async throws -> A710Setup {
    var snapshot = phoneSnapshot(workspace: workspace)
    snapshot.projects[0].kind = .git
    snapshot.projects[0].organizationID = "org"
    snapshot.projects[0].originURL = PhoneShipSample.repository
    snapshot.organizations = [.with { $0.organizationID = "org"; $0.gitLoginID = "login" }]
    snapshot.workspaces[0].createdMs = 1
    snapshot.chats[0].createdMs = 2
    snapshot.workspaceProgress = NeedsYouFixture.progress(nowMs: NeedsYouFixture.updatedMs).filter { $0.workspaceID == workspace }
    var session = phoneSession()
    session.chat = snapshot.chats[0]
    let setup = try await A710Setup.make(session: session, bundle: nil, inFront: true, start: false)
    await setup.host.set(snapshot: snapshot)
    let model = setup.model
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("workspace ready") {
        model.hosts.first?.catchingUp == false && model.hosts.first?.work.progress[workspace] != nil
    }
    model.watchChat(session.chat.chatID, on: setup.record.id)
    await phoneEventually("active chat") { !model.chatCatchingUp && model.chat?.chatID == session.chat.chatID }
    return setup
}

@MainActor private func values4228(_ model: PhoneModel, _ key: PhoneGitKey) throws -> ChatValues {
    var values = try #require(PhoneRoot.chatValues(of: model, recordID: key.recordID, workspaceID: key.workspaceID))
    values.blocks = [.init(id: "message", block: .agentText([.plain("Review the changes.")]))]
    return values
}

@MainActor @Test func a4228_ambiguousOrStaleEvidenceCannotSuggestMerge() async throws {
    let id = PhoneShipSample.readyID
    let setup = try await ship4228(id)
    defer { Task { await setup.end() } }
    let mac = try #require(setup.model.hosts.first)
    let key = PhoneGitKey(recordID: mac.id, workspaceID: id)
    let values = try values4228(setup.model, key)
    func bar(_ host: PhoneHost, git: BNGitState? = nil) -> PhoneShipBar.Info? {
        PhoneShipBar.Info.current(on: [host], key, values: values, git: git)
    }
    var git = PhoneShipSample.git(of: id)
    git.branch = values.workspace.branch
    #expect(bar(mac, git: git)?.nextAction == "Merge")
    git.pullRequest.url = "https://github.com/other/project/pull/205"
    #expect(bar(mac, git: git)?.nextAction == "Details")
    git.pullRequest.number += 1
    #expect(bar(mac, git: git) == nil)
    let changes: [(inout PhoneHost) -> Void] = [
        { $0.work.workspaces[0].createdMs += 1 }, { $0.work.workspaces[0].moveID = "move" },
        { $0.work.chats[0].queued = 1 },
        { $0.work.chats += $0.work.chats }, { $0.work.organizations += $0.work.organizations },
        { $0.work.projects[0].originURL = "https://github.com/other/project" },
        { $0.work.progress[id]?.left.removeFirst() }, { $0.work.progress[id]?.left = [] }
    ]
    for edit in changes {
        var host = mac
        edit(&host)
        #expect(bar(host)?.nextAction == "Details")
    }
    var stale = mac
    stale.catchingUp = true
    #expect(bar(stale) == nil)
    var ambiguous = mac
    ambiguous.work.workspaces += mac.work.workspaces
    #expect(bar(ambiguous) == nil)
}

#if os(macOS)
import AppKit

@MainActor private final class ShipRoutes4228 {
    var opened: [PhoneRootSheet] = []
}

@MainActor @Test func a4228_oneReviewButtonRetainsStageCountsDisclosureAndGuardedRoute() async throws {
    for (id, action) in [("ws-images", "Create PR"), ("ws-f1", "Details"), (PhoneShipSample.readyID, "Merge")] {
        let setup = try await ship4228(id)
        defer { Task { await setup.end() } }
        let model = setup.model
        let key = PhoneGitKey(recordID: setup.record.id, workspaceID: id)
        let values = try values4228(model, key)
        let entry = try #require(PhoneRoot.shipEntry(of: model, key))
        let info = try #require(entry.bar?(values))
        #expect(info.nextAction == action)
        for (width, size) in [(CGFloat(430), DynamicTypeSize.large), (CGFloat(320), PhoneTheme.largestTextSize)] {
            let routes = ShipRoutes4228()
            let bar = PhoneShipBar(info: info) { _ in Issue.record("Unexpected route") }.frame(width: width)
            let image = try PhoneSnapshot.png(drawing: bar, dynamicTypeSize: size)
            Attachment.record(image, named: "a4228-\(id)-\(Int(width)).png")
            let screen = ChatScreen(values: values, actions: .none, ship: entry)
                .environment(\.phoneShipRoute, { routes.opened.append($0) })
                .frame(width: width)
            let (window, view) = PhoneSnapshot.laidOutView(of: screen, dynamicTypeSize: size)
            defer { window.orderOut(nil) }
            let nodes = a3012Nodes(view)
            let buttons = nodes.filter { $0.id == "chat.ship.open" }
            #expect(buttons.count == 1)
            let open = try #require(buttons.first)
            let label = try #require(open.object.accessibilityLabel?() ?? nil)
            #expect(label.contains(info.title) && label.contains(action))
            #expect(info.spokenDetail.isEmpty || label.contains(info.spokenDetail))
            let toggle = try #require(nodes.first { $0.id == "chat.ship.toggle" })
            let frame = try #require(open.object.accessibilityFrame?())
            let disclosure = try #require(toggle.object.accessibilityFrame?())
            #expect(frame.width > 0 && !frame.intersects(disclosure) && frame.union(disclosure).width <= width)
            #expect(routes.opened.isEmpty)
            #expect(open.press())
            #expect(routes.opened == [.ship(key)])
            if width == 320 {
                model.unwatchChat()
                #expect(open.press())
                #expect(routes.opened == [.ship(key)])
            }
        }
        #expect(model.gitWatchers.isEmpty)
        let commands = await setup.host.commands.filter { if case .setPresence = $0 { false } else { true } }
        #expect(commands.isEmpty)
    }
}
#endif
