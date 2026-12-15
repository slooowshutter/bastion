import SwiftUI
import Testing
#if os(macOS)
import AppKit
#endif
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private func a3684Setup() async throws -> A710Setup {
    var snapshot = phoneSnapshot(chatState: .running)
    snapshot.projects[0].kind = .git
    snapshot.projects[0].organizationID = "studio"
    snapshot.workspaces[0].createdMs = 1
    snapshot.agents = AgentSamples.agents.filter { $0.agentID == "claude" }
    snapshot.chats[0].agent = "claude"
    snapshot.chats[0].createdMs = 2
    let lead = snapshot.chats[0]
    for (name, parent) in [("child", "chat-1"), ("third", "child"), ("other", "")] {
        var chat = lead
        chat.chatID = name
        chat.title = name
        chat.parentChatID = parent
        chat.nativeSessionID = "session-" + name
        snapshot.chats.append(chat)
    }
    var reset = phoneSession()
    reset.chat = lead
    let setup = try await A710Setup.make(session: reset, bundle: nil, inFront: true, start: false)
    await setup.host.set(snapshot: snapshot)
    setup.model.start()
    setup.model.setActive(true, chatID: nil)
    setup.notifier.sceneChanged(active: true)
    await phoneEventually("current Mac") { setup.model.hosts.first?.state == .ready && setup.model.hosts.first?.catchingUp == false }
    return setup
}

@MainActor private func home84(_ host: PhoneHost) -> PhoneHomeValues {
    let rows = PhoneRoot.drawerRows(hosts: [host], facts: [:], now: Date())
    return .of(rows: rows, needsYou: 0, machines: [])
}

@MainActor @Test func a3684_keyboardAndTouchOnlySwitchInsideTheVerifiedFamily() async throws {
    let setup = try await a3684Setup()
    defer { Task { await setup.end() } }
    let model = setup.model
    let host = try #require(model.hosts.first)
    let home = home84(host)
    let row = try #require(home.rows.first)
    let details = PhoneAgentControls(model).details(in: home)
    let child = try #require(details.agents(row).first { $0.chat.id == "child" })
    let family = try #require(PhoneAgentFamily(child.target, in: details))
    #expect(family.members.map(\.chat.id) == ["chat-1", "child", "third"])
    let root = try #require(family.members.first)
    let end = try #require(family.members.last)
    #expect(family.neighbor(of: child.id, key: .home, modifiers: [], rtl: false)?.id == root.id)
    #expect(family.neighbor(of: child.id, key: .end, modifiers: [], rtl: false)?.id == end.id)
    #expect(family.neighbor(of: child.id, key: .rightArrow, modifiers: [], rtl: true)?.id == root.id)
    #expect(family.neighbor(of: end.id, key: .rightArrow, modifiers: [], rtl: false)?.id == root.id)
    #expect(family.neighbor(of: root.id, key: .leftArrow, modifiers: [], rtl: false)?.id == end.id)
    #expect(family.neighbor(of: child.id, key: .rightArrow, modifiers: [.command], rtl: false) == nil)
    #if os(macOS)
    var selection: PhoneAgentDetails.Target?
    let tabs = PhoneAgentFamilyTabs(family: family) { selection = $0.target }.frame(width: 290)
    let image = try PhoneSnapshot.png(drawing: tabs, dynamicTypeSize: PhoneTheme.largestTextSize)
    Attachment.record(image, named: "a3684-family.png")
    let (window, rootView) = PhoneSnapshot.laidOutView(of: tabs, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let nodes = a3012Nodes(rootView)
    #expect(!nodes.contains { $0.id == "inspect.family.other" })
    let tab = try #require(nodes.first { $0.id == "inspect.family.third" })
    #expect(tab.object.accessibilityLabel?()?.contains("third") == true)
    #expect(tab.press())
    #expect(selection == end.target)
    #endif
    #expect(model.chat == nil)
    #expect(await setup.host.commands.allSatisfy { if case .listChatTools = $0 { false } else { true } })
}

@MainActor @Test func a3684_brokenAncestryNeverTurnsADescendantIntoALead() async throws {
    let setup = try await a3684Setup()
    defer { Task { await setup.end() } }
    let model = setup.model
    let original = try #require(model.hosts.first)
    let row = try #require(home84(original).rows.first)
    let link = try #require(model.connection(ofRecord: original.id))
    func family(_ host: PhoneHost) -> PhoneAgentFamily? {
        let details = PhoneAgentDetails(home: home84(host), hosts: [host],
                                        sources: [PhoneDrawerGroups(host, machine: "Mac", connection: link)], generations: [:])
        guard let last = details.agents(row).first(where: { $0.chat.id == "third" }) else { return nil }
        return PhoneAgentFamily(last.target, in: details)
    }
    let expected = try #require(family(original))
    let leading = try #require(original.work.chats.firstIndex { $0.chatID == "chat-1" })
    var host = original
    host.work.chats[leading].nativeSessionID = "different"
    let changed = try #require(family(host))
    #expect(changed.id != expected.id)
    host.work.chats[leading].parentChatID = "third"
    #expect(family(host) == nil)
    host = original
    host.work.chats.append(original.work.chats[leading])
    #expect(family(host) == nil)
    host = original
    host.work.chats[leading].workspaceID = "elsewhere"
    #expect(family(host) == nil)
    host = original
    host.work.projects[0].chief = true
    #expect(family(host) == nil)
}

@MainActor @Test func a3684_protocolTwoOnlyReadsTheSelectedChildAndPreservesTheExistingWatch() async throws {
    let setup = try await a3684Setup()
    defer { Task { await setup.end() } }
    let model = setup.model
    let host = try #require(model.hosts.first)
    let home = home84(host)
    let row = try #require(home.rows.first)
    model.watchChat("chat-1", on: setup.record.id)
    await phoneEventually("visible lead") { model.chat?.state.chat.chatID == "chat-1" && !model.chatCatchingUp }
    let watch = try #require(model.chat)
    let before = await setup.host.subscribes
    let controls = PhoneAgentControls(model)
    let details = controls.details(in: home)
    let agent = try #require(details.agents(row).first { $0.chat.id == "child" })
    let family = try #require(PhoneAgentFamily(agent.target, in: details))
    let hidden = try #require(controls.toolAccess(family.id, in: home) { false })
    #expect(await hidden.read() == nil)
    let source = try #require(controls.toolAccess(family.id, in: home) { true })
    #expect(await source.connection.connectionVersion == 2)
    // This test Mac replies Done. It is not a valid, empty profile.
    guard case .failure(let issue) = await source.read() else {
        Issue.record("Expected an unavailable tool list")
        return
    }
    #expect(issue.message.hasPrefix("Couldn’t check tool access."))
    var event = BNHostEvent()
    event.chatUpserted = try #require(host.work.chats.first { $0.chatID == "child" })
    event.chatUpserted.model = "replacement"
    try await setup.host.pushHostEvent(event)
    await phoneEventually("model change") { model.hosts.first?.work.chats.contains(event.chatUpserted) == true }
    #expect(await source.read() == nil)
    let reads = await setup.host.commands.compactMap { body -> String? in
        if case .listChatTools(let request) = body { return request.chatID }
        return nil
    }
    #expect(reads == ["child"])
    #expect(await setup.host.subscribes == before)
    #expect(model.chat === watch)
}
