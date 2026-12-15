import Foundation
import SwiftUI
import Testing
#if os(macOS)
import AppKit
#endif
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private final class A4168Records {
    var ideas: [BNIdea]
    var page = PhoneXSample.page()
    var asks: [BNAsk]
    var visit = UUID()

    init() {
        let idea = a1501_stored(a1001_sample("Hill routes").command)
        ideas = [idea]
        var ask = BNAsk()
        ask.askID = BastionID.make()
        ask.door = "idea"
        ask.sourceID = idea.ideaID
        ask.sourceTitle = idea.title
        ask.createdMs = idea.createdMs
        ask.agent = "claude"
        ask.projectID = "proj-1"
        ask.workspaceID = "ws-1"
        ask.chatID = "chat-1"
        ask.deviceName = "Office Mac"
        ask.note = "Show the climb."
        ask.state = "started"
        asks = [ask] + Array(PhoneXSample.asks().prefix(1))
    }

    func respond(_ command: BNCommand.OneOf_Body) -> BNCommandResult.OneOf_Result? {
        switch command {
        case .listIdeas: return .ideas(.with { $0.ideas = ideas })
        case .listXPosts: return .xPosts(page)
        case .listAsks: return .asks(.with { $0.asks = asks })
        default:
            Issue.record("Opening a source must never read a detail, send or change anything.")
            return nil
        }
    }
}

@MainActor @Test func a4168_sourceFollowsTheLoadedListAndCannotRedirectAChatOrLeakAcrossVisits() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let model = setup.model
    var snapshot = phoneSnapshot()
    snapshot.projects[0].kind = .git
    snapshot.supportsIdeaDeletion = true
    snapshot.chats[0].agent = "claude"
    await setup.host.set(snapshot: snapshot)
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("Current machine") { model.hosts.first?.work.chats.count == 1 && model.hosts.first?.catchingUp == false }
    let records = A4168Records()
    let server = A1501Host()
    defer { server.release() }
    server.answer = { records.respond($0) }
    var host = IdeasHost.firstRecord(of: model)
    let ready = host.isReady
    host.isReady = { ready() && server.ready }
    host.run = server.seam.run
    let x = XStore(host: host, fetch: { _ in
        Issue.record("Opening a source must stay offline")
        throw IdeasError.noHost
    }, videos: setup.folder.url.appendingPathComponent("videos"))
    x.selectHost(setup.record.id)
    let ideas = IdeasStore(file: PendingIdeasFile(folder: setup.folder.folder), host: host, x: x)
    await ideas.refresh()
    await x.refreshPosts()
    await x.refreshAsks()
    let owner = PhoneBuildReceipt(model: model, ideas: ideas, visit: { (records.visit, []) },
                                  openChat: { _, _ in Issue.record("Source and chat are different actions") })
    let original = server.commands
    let sent = records.asks[0]
    let saved = records.asks[1]
    let sources = PhoneAskSource.available(owner)
    let idea = try #require(sources[sent.askID])
    let post = try #require(sources[saved.askID])
    let sections = AskRow.sections(x.asks, work: host.work(), now: Date())
    let row = try #require(sections.flatMap(\.rows).first { $0.id == sent.askID })
    #expect(idea.matches(row) && !post.matches(row))
    let rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: [:], now: Date())
    let exact = PhoneAskTarget(model, store: x)?.selection(sent.askID, rows: rows, model: model, store: x)
    #expect(exact?.chatID == sent.chatID)
    #if os(macOS)
    let screen = AsksScreen(sections: sections, note: nil).environment(\.phoneBuildReceipt, owner)
    let (window, root) = PhoneSnapshot.laidOutView(of: screen.frame(width: 320), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let nodes = a3012Nodes(root)
    let originalButton = try #require(nodes.first { $0.id == "ask." + sent.askID })
    #expect(originalButton.object.accessibilityLabel?()?.contains(sent.deviceName) == true)
    #expect(nodes.contains { $0.id == "ask.source." + sent.askID })
    #expect(nodes.contains { $0.id == "ask.source." + saved.askID })
    #endif
    #expect(server.commands == original)
    server.ready = false
    #expect(!idea.current(owner) && !post.current(owner))
    server.ready = true
    await x.refreshAsks()
    #expect(!idea.current(owner) && !post.current(owner))
    let reloaded = try #require(PhoneAskSource.available(owner)[sent.askID])
    records.visit = UUID()
    #expect(!reloaded.current(owner))
    let shown = try #require(PhoneAskSource.available(owner)[sent.askID])
    records.ideas[0].body = "Changed while the row was on screen"
    await ideas.refresh()
    #expect(!shown.current(owner))
    records.ideas[0].editedMs = sent.createdMs + 1
    await ideas.refresh()
    #expect(PhoneAskSource.available(owner)[sent.askID] == nil)
    records.ideas = []
    await ideas.refresh()
    #expect(PhoneAskSource.available(owner)[sent.askID] == nil)
    let first = try #require(PhoneAskSource.available(owner)[saved.askID])
    records.page.account.userID = "second"
    await x.refreshPosts()
    #expect(!first.current(owner))
    #expect(PhoneAskSource.available(owner).isEmpty)
    records.asks.append(saved)
    await x.refreshAsks()
    #expect(PhoneAskSource.available(owner)[saved.askID] == nil)
    records.asks.removeLast()
    await x.refreshAsks()
    let second = try #require(PhoneAskSource.available(owner)[saved.askID])
    model.modelListsConnection[setup.record.id, default: 0] += 1
    #expect(!second.current(owner))
    await x.refreshAsks()
    #expect(PhoneAskSource.available(owner).isEmpty)
    await x.refreshPosts()
    let fresh = try #require(PhoneAskSource.available(owner)[saved.askID])
    x.selectHost(BastionID.make())
    await x.refreshPosts()
    await x.refreshAsks()
    #expect(!fresh.current(owner))
    #expect(PhoneAskSource.available(owner).isEmpty)
    #expect(model.chat == nil)
}
