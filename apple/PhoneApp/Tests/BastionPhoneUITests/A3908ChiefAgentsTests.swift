import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@Test @MainActor func a3908_directChiefVisitOpensHostsButAnExistingThreadOrPlanNeverDoes() {
    #expect(PhoneRoot.chiefRootVisible(.chief, loaded: true, path: []))
    #expect(!PhoneRoot.chiefRootVisible(.chief, loaded: false, path: []))
    #expect(!PhoneRoot.chiefRootVisible(.workspaces, loaded: true, path: []))
    #expect(!PhoneRoot.chiefRootVisible(.chief, loaded: true, path: [.thread(recordID: "mac", chatID: "chat")]))
    #expect(!PhoneRoot.chiefRootVisible(.chief, loaded: true, path: [.plan(recordID: "mac", planID: "plan")]))
}

@Test @MainActor func a3908_macsKeepSeparateThreadsEvenWithIdenticalNamesAndChatIDs() throws {
    var host = NeedsYouChiefSample.host
    host.record.firstHostID = "host"
    host.work.chief = ChiefState()
    host.work.projects = [ChiefSamples.project()]
    host.work.workspaces = [ChiefSamples.workspace()]
    host.work.chats = ChiefSamples.threads()
    var other = host
    other.record.id = "other"
    other.record.firstHostID = "second"
    other.work.chats[0].state = .requiresAction
    other.work.chats[0].pendingApprovals = 1

    func roots(_ hosts: [PhoneHost]) -> [PhoneChiefAgents] {
        let facts = [ChiefSamples.planThreadID: PhoneChatFacts(seenSeq: 0, lastTurnFailed: true, approvalTool: "")]
        return PhoneChiefAgents.roots(hosts, facts: facts, now: NeedsYouChiefSample.now) { source in
            let identity = PhoneToolActivity.Identity(recordID: source.id, hostID: source.record.firstHostID ?? "",
                                                      connection: ObjectIdentifier(NSObject.self), generation: 1)
            return PhoneMachineLink.ID(source: identity, commandGeneration: 1, device: source.record.deviceID, epoch: 1)
        }
    }

    let both = roots([host, other])
    #expect(both.map(\.status) == ["Working", "Needs you"])
    let first = try #require(both.first)
    let second = try #require(both.last)
    #expect(first.machine != second.machine)
    #expect(first.threads.count == 2 && second.threads.count == 2)
    let thread = try #require(first.threads.first)
    #expect(first.contains(thread.target))
    #expect(!second.contains(thread.target))
    #expect(thread.row.title == "Get the login fix moving")
    #expect(first.threads.last?.row.state != .failed)
    #expect(PhoneRoot.dashboardProjects([host, other]).isEmpty)
    #expect(roots([host, host]).isEmpty)

    for change: (inout PhoneHost) -> Void in [
        { $0.catchingUp = true }, { $0.state = .disconnected },
        { $0.work.projects[0].chief = false }, { $0.work.projects[0].createdMs += 1 },
        { $0.work.workspaces[0].state = .moved }, { $0.work.workspaces[0].createdMs += 1 },
        { $0.work.chats[0].createdMs += 1 }, { $0.work.chats[0].lastSeq += 1 },
        { $0.work.chats[0].nativeSessionID = "replacement" },
        { $0.work.chats.append(ChiefSamples.threads()[0]) }
    ] {
        var changed = host
        change(&changed)
        #expect(!roots([changed, other]).contains(where: { $0.contains(thread.target) }))
    }
    host.work.chats = []
    #expect(roots([host]).first?.status == "No threads")
}

@Test @MainActor func a3908_onlyTheCurrentChiefThreadCanAskForItsOwnRecordedCalls() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    var snapshot = phoneSnapshot(workspace: BastionID.make(), chat: BastionID.make(), lastSeq: 5)
    snapshot.projects[0].kind = .folder
    snapshot.projects[0].chief = true
    snapshot.projects[0].createdMs = 1
    snapshot.workspaces[0].createdMs = 2
    snapshot.chats[0].agent = "claude"
    snapshot.chats[0].createdMs = 3
    snapshot.chief.workspaceID = snapshot.workspaces[0].workspaceID
    snapshot.chief.projectID = snapshot.projects[0].projectID
    await setup.host.set(snapshot: snapshot)
    setup.model.start()
    setup.model.setActive(true, chatID: nil)
    let controls = PhoneAgentControls(setup.model)
    await phoneEventually("Chief thread on a connected host") { controls.chiefRoots.first?.threads.first != nil }
    let thread = try #require(controls.chiefRoots.first?.threads.first)
    let target = thread.target
    let subscriptions = await setup.host.subscribes
    func requests() async -> [BNReadRecentTools] {
        await setup.host.commands.compactMap { command in
            if case .readRecentTools(let request) = command { return request }
            return nil
        }
    }

    #expect(controls.chiefCurrent(target))
    #expect(target.chat == snapshot.chats[0])
    #expect(await controls.chiefCalls(target) { false } == nil)
    #expect(await requests().isEmpty)
    let reply = await controls.chiefCalls(target) { true }
    guard case .failure(let issue) = reply else { Issue.record("The test host doesn’t implement the read."); return }
    #expect(!issue.message.isEmpty)
    let expected = try #require(RecentToolHistory.target(target.chat))
    #expect(await requests() == [expected])
    setup.model.modelListsConnection[setup.record.id, default: 0] += 1
    #expect(!controls.chiefCurrent(target))
    #expect(await controls.chiefCalls(target) { true } == nil)
    #expect(await requests() == [expected])
    #expect(await setup.host.subscribes == subscriptions)
    #expect(setup.model.chat == nil)
    let created = await setup.host.commands.contains { command in
        if case .createChat = command { return true }
        if case .openChief = command { return true }
        return false
    }
    #expect(!created)
}
