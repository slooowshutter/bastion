import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@Test @MainActor func a3915_activityBelongsToTheChiefWorkspaceEvenWhenItsListOfThreadsIsEmpty() throws {
    var host = NeedsYouChiefSample.host
    host.record.firstHostID = "mac"
    host.work.chief = ChiefState()
    host.work.projects = [ChiefSamples.project()]
    host.work.workspaces = [ChiefSamples.workspace()]
    host.work.chats = []

    func target(_ host: PhoneHost) -> PhoneChiefAgents.Activity? {
        let identity = PhoneToolActivity.Identity(recordID: host.id, hostID: "mac", connection: ObjectIdentifier(NSObject.self), generation: 1)
        let roots = PhoneChiefAgents.roots([host], facts: [:], now: NeedsYouChiefSample.now) { source in
            PhoneMachineLink.ID(source: identity, commandGeneration: source.commandGeneration, device: source.record.deviceID, epoch: 1)
        }
        return roots.first?.activity
    }
    let empty = try #require(target(host))
    #expect(empty.workspaceID == ChiefSamples.workspaceID)
    #expect(empty.createdMs == host.work.workspaces.first?.createdMs)
    host.work.chats = ChiefSamples.threads()
    #expect(target(host) == empty)
    for change: (inout PhoneHost) -> Void in [
        { $0.commandGeneration += 1 }, { $0.catchingUp = true }, { $0.state = .disconnected },
        { $0.work.projects[0].chief = false }, { $0.work.projects[0].createdMs += 1 },
        { $0.work.workspaces[0].createdMs += 1 }, { $0.work.workspaces[0].state = .moved },
        { $0.work.workspaces.append(ChiefSamples.workspace()) }, { $0.work.chats.append(ChiefSamples.threads()[0]) }
    ] {
        var changed = host
        change(&changed)
        #expect(target(changed) != empty)
    }
}

@Test @MainActor func a3915_oneExplicitWorkspaceReadDropsStaleResultsWithoutWatchingAnyThread() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    var snapshot = phoneSnapshot(workspace: BastionID.make(), chat: BastionID.make())
    snapshot.projects[0].kind = .folder
    snapshot.projects[0].chief = true
    snapshot.projects[0].createdMs = 1
    snapshot.workspaces[0].createdMs = 2
    snapshot.chats[0].agent = "claude"
    snapshot.chats[0].createdMs = 3
    var second = snapshot.chats[0]
    second.chatID = BastionID.make()
    snapshot.chats.append(second)
    snapshot.chief.workspaceID = snapshot.workspaces[0].workspaceID
    snapshot.chief.projectID = snapshot.projects[0].projectID
    await setup.host.set(snapshot: snapshot)
    setup.model.start()
    setup.model.setActive(true, chatID: nil)
    let controls = PhoneAgentControls(setup.model)
    await phoneEventually("Chief workspace active") { controls.chiefRoots.first?.activity != nil }
    let target = try #require(controls.chiefRoots.first?.activity)
    let subscriptions = await setup.host.subscribes
    func queries() async -> [BNUsageQuery] {
        await setup.host.commands.compactMap { command in
            if case .usageQuery(let query) = command { return query }
            return nil
        }
    }

    let now = Date()
    let calendar = Calendar(identifier: .iso8601)
    #expect(await controls.chiefActivity(target, now: now, calendar: calendar) { false } == nil)
    #expect(await queries().isEmpty)
    let answer = await controls.chiefActivity(target, now: now, calendar: calendar) { true }
    guard case .failure(let issue) = answer else { Issue.record("The test host returns no usage report."); return }
    #expect(issue.message.contains("verified activity report"))
    let got = await queries()
    #expect(got.count == 1)
    let query = try #require(got.first)
    #expect(query.filter.count == 1 && query.filter.first?.key == .workspace)
    #expect(query.filter.first?.values == [snapshot.chief.workspaceID])
    #expect(query.groupBy == [.workspace, .turn])
    #expect(query.fromMs == UInt64(calendar.startOfDay(for: now).timeIntervalSince1970 * 1000))
    #expect(query.toMs == UInt64(now.timeIntervalSince1970 * 1000))

    var expanded = true
    let dismissed = await controls.chiefActivity(target, now: now, calendar: calendar) {
        defer { expanded = false }
        return expanded
    }
    #expect(dismissed == nil)
    #expect(await queries().count == 2)
    setup.model.modelListsConnection[setup.record.id, default: 0] += 1
    #expect(await controls.chiefActivity(target, now: now, calendar: calendar) { true } == nil)
    #expect(await queries().count == 2)
    #expect(await setup.host.subscribes == subscriptions)
    #expect(setup.model.chat == nil)
}
