import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a3965_sameIdentifiersStayOnTheirMacAndAnUnknownOrAmbiguousChoiceIsHidden() {
    var lists = ModelLists()
    let workspace = BastionID.make()
    let chat = BastionID.make()
    func host(_ id: String) -> PhoneHost {
        var mac = NeedsYouChiefSample.host
        mac.record.id = id
        mac.state = .ready
        mac.catchingUp = false
        mac.row = nil
        let snapshot = phoneSnapshot(workspace: workspace, chat: chat)
        mac.work = WorkState()
        mac.work.workspaces = snapshot.workspaces
        mac.work.workspaces[0].createdMs = 2
        mac.work.projects = snapshot.projects
        mac.work.projects[0].createdMs = 1
        mac.work.chats = snapshot.chats
        mac.work.chats[0].createdMs = 3
        mac.work.chats[0].agent = "claude"
        mac.work.chats[0].model = "opus"
        mac.work.agents = AgentSamples.agents
        mac.work.agents[0].name = "\(id) agent"
        var choice = BNModelList()
        choice.models = [.with { $0.id = "opus"; $0.name = "\(id) model" }]
        lists.remember(choice, host: id, agent: "claude")
        return mac
    }
    let home = host("Home")
    let office = host("Office")
    func label(_ mac: PhoneHost, record: String = "Home") -> String? {
        let key = PhoneGitKey(recordID: record, workspaceID: workspace)
        return PhoneRoot.chatCaptions(for: key, host: mac, lists: lists)[chat]
    }
    #expect(label(home) == "Home agent · Home model")
    #expect(label(office, record: office.id) == "Office agent · Office model")
    #expect(label(office) == nil)
    let invalid: [(inout PhoneHost) -> Void] = [
        { $0.catchingUp = true }, { $0.state = .disconnected }, { $0.work.projects[0].chief = true },
        { $0.work.workspaces[0].moveID = BastionID.make() }, { $0.work.workspaces[0].state = .archived },
        { $0.work.workspaces.append(home.work.workspaces[0]) }, { $0.work.chats[0].workspaceID = BastionID.make() },
        { $0.work.chats.append(home.work.chats[0]) }, { $0.work.chats[0].parentChatID = chat },
        { $0.work.chats[0].model = "" }, { $0.work.chats[0].model = "absent" },
        { $0.work.chats[0].agent = "absent" }, { $0.work.agents[0].kind = .UNRECOGNIZED(99) },
        { $0.work.agents.append(home.work.agents[0]) }, { $0.work.agents[0].name = "Bad\u{202e}label" }
    ]
    for change in invalid {
        var mac = home
        change(&mac)
        #expect(label(mac) == nil)
    }
    var list = AgentSamples.claudeModels
    lists.remember(list, host: home.id, agent: "claude")
    #expect(label(home) == "Home agent · Opus 5.5")
    lists.markStale(host: home.id)
    #expect(label(home) == nil)
    #expect(label(office, record: office.id) == "Office agent · Office model")
    list.models.append(.with { $0.id = "opus"; $0.name = "Other model" })
    lists.remember(list, host: home.id, agent: "claude")
    #expect(label(home) == nil)
}

@MainActor @Test func a3965_theLivePickerFollowsAChangedSelectionWithoutLoadingAnyOtherChat() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let model = setup.model
    let record = setup.record.id
    let workspace = BastionID.make()
    let key = PhoneGitKey(recordID: record, workspaceID: workspace)
    let foreground = BastionID.make()
    var snapshot = phoneSnapshot(workspace: workspace, chat: foreground, chatState: .requiresAction, lastSeq: 1)
    snapshot.projects[0].createdMs = 1
    snapshot.workspaces[0].createdMs = 2
    snapshot.chats[0].createdMs = 3
    snapshot.chats[0].pendingApprovals = 1
    snapshot.chats[0].agent = "claude"
    snapshot.chats[0].model = "opus"
    snapshot.agents = AgentSamples.agents
    var sibling = snapshot.chats[0]
    sibling.chatID = BastionID.make()
    sibling.createdMs = 4
    sibling.lastSeq = 0
    sibling.state = .idle
    sibling.pendingApprovals = 0
    sibling.model = "sonnet"
    snapshot.chats.append(sibling)
    var reset = a710_session()
    reset.chat = snapshot.chats[0]
    await setup.host.set(snapshot: snapshot)
    await setup.host.set(session: reset, for: foreground)
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("Published chat list") { model.hosts.first?.work.chats.count == 2 }
    model.modelLists.remember(AgentSamples.claudeModels, host: record, agent: "claude")
    model.watchChat(foreground, on: record)
    func values() -> ChatValues? { PhoneRoot.chatValues(of: model, recordID: record, workspaceID: workspace) }
    func history() -> PhoneAgentCalls? {
        guard let chat = values() else { return nil }
        return PhoneAgentCalls(model, values: chat)
    }
    await phoneEventually("Watched chat matches this Mac") { history() != nil }
    let calls = try #require(history())
    let watches = await setup.host.subscribes
    func labels() -> [String: String] { PhoneRoot.chatCaptions(for: key, model: model, calls: calls) }
    #expect(labels()[foreground] == "Claude Code · Opus 5.5")
    #expect(labels()[sibling.chatID] == "Claude Code · Sonnet 5.5")
    sibling.model = "haiku"
    try await setup.host.pushHostEvent(.with { $0.chatUpserted = sibling })
    await phoneEventually("Updated model on the sibling") { labels()[sibling.chatID] == "Claude Code · Haiku 5.5" }

    #if os(macOS)
    let chat = try #require(values())
    let sheet = ChatsSheet(workspace: chat.workspace, tabs: chat.tabs, select: { _ in }, openTerminal: {}, agentCalls: history)
        .environment(\.phoneChatCaptions, { PhoneRoot.chatCaptions(for: key, model: model, calls: $0) })
        .environment(\.scenePhase, .active)
        .frame(width: PhoneTheme.Drawer.width)
    let (window, view) = PhoneSnapshot.laidOutView(of: sheet, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let nodes = a3012Nodes(view)
    let row = try #require(nodes.first { $0.id == "chat.tab." + sibling.chatID })
    let label: String = row.object.accessibilityLabel?() ?? ""
    #expect(label.contains("Idle") && label.contains("Claude Code · Haiku 5.5"))
    #endif

    #expect(await setup.host.subscribes == watches)
    let reads = await setup.host.commands.filter {
        switch $0 {
        case .listModels, .readChatPreview, .readEvents: true
        default: false
        }
    }
    #expect(reads.isEmpty)
    #expect(model.chat?.state.approvals.count == 1)
    #expect(await setup.answers().isEmpty)
    model.setActive(false, chatID: nil)
    #expect(labels().isEmpty)
}
