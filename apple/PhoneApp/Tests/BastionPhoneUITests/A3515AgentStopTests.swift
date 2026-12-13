import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private func a3515Item(_ host: PhoneHost) throws -> PhoneAgentsTreeRow {
    let rows = PhoneRoot.drawerRows(hosts: [host], facts: [:], now: Date())
    let row = try #require(rows.first)
    return try #require(PhoneAgentsTreeRow.tree(in: row, matches: row.chats, folded: [:]).first)
}

@MainActor @Test func a3515_onlyAReadyRunningParentCanBeStopped() throws {
    var host = NeedsYouChiefSample.host
    host.record.firstHostID = "paired"
    host.work = WorkState()
    let snapshot = phoneSnapshot(chatState: .running, lastSeq: 4)
    host.work.workspaces = snapshot.workspaces
    host.work.projects = snapshot.projects
    host.work.chats = snapshot.chats
    let item = try a3515Item(host)
    let link = Connection(dialer: FixtureDialer(), credentials: Credentials(deviceID: BastionID.make(), token: BastionID.make(), build: "test"))
    func resolve(_ host: PhoneHost, generation: Int = 0) -> PhoneAgentTurn? {
        let source = PhoneDrawerGroups(host, machine: host.record.name, connection: link)
        return PhoneAgentTurn(item.workspace, chat: item.chat, host: host, source: source, generation: generation)
    }
    let ready = try #require(resolve(host))
    #expect(ready.request.hasExpected)
    #expect(ready.request.expected == snapshot.chats[0])
    #expect(ready.request.interrupt.chatID == item.chat.id)
    #expect(!ready.request.interrupt.cancelQueued)
    #expect(resolve(host, generation: 1) != ready)
    let invalid: [(inout PhoneHost) -> Void] = [
        { $0.record.id += "-different" }, { $0.record.firstHostID = nil }, { $0.catchingUp = true },
        { $0.state = .disconnected }, { $0.work.projects[0].chief = true },
        { $0.work.workspaces[0].state = .moving }, { $0.work.workspaces[0].branch += "-other" },
        { $0.work.chats[0].parentChatID = "other" }, { $0.work.chats[0].lastSeq = 0 },
        { $0.work.chats[0].state = .idle }, { $0.work.chats[0].pendingApprovals = 1 },
        { $0.work.chats[0].createdMs += 1 }, { $0.work.chats[0].workspaceID = "other" },
        { $0.work.chats.append(snapshot.chats[0]) },
    ]
    for change in invalid {
        var changed = host
        change(&changed)
        #expect(resolve(changed) == nil)
    }
    var next = host
    next.work.chats[0].account = "another"
    #expect(resolve(next) != ready)
    next.record.firstHostID = "other"
    #expect(resolve(next) != ready)
}

@MainActor @Test func a3515_guardTheCurrentTurnAndSendOnlyOnce() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true)
    defer { Task { await setup.end() } }
    let model = setup.model
    let controls = PhoneAgentControls(model)
    func requests() async -> [BNCheckedChatAction] {
        await setup.host.commands.compactMap {
            if case .checkedChatAction(let command) = $0 { return command }
            return nil
        }
    }
    func select(_ seq: UInt64) async throws -> (PhoneAgentsTreeRow, PhoneAgentControls.Confirmation) {
        try await setup.upsert(.running, lastSeq: seq)
        await phoneEventually("new turn") { model.hosts.first?.work.chats.first?.lastSeq == seq }
        let item = try a3515Item(#require(model.hosts.first))
        let turn = try #require(controls.target(item))
        let ready = await controls.prepare(turn, item: item)
        return (item, try #require(ready))
    }
    let (first, original) = try await select(1)
    let (second, next) = try await select(2)
    #expect(await requests().isEmpty)
    #expect(await controls.stop(original, item: first) == false)
    #expect(await requests().isEmpty)
    #expect(await controls.stop(next, item: second))
    #expect(await controls.stop(next, item: second) == false)
    #expect(await requests() == [next.turn.request])
    #expect(controls.status(next.turn) != nil)
    let (third, latest) = try await select(3)
    let outdated = PhoneAgentControls.Confirmation(turn: latest.turn, generation: latest.generation + 1)
    #expect(await controls.stop(outdated, item: third))
    #expect(controls.status(latest.turn) == "Stop unconfirmed. Open the chat to check whether the agent is still running.")
    #expect(await requests() == [next.turn.request])
    #expect(await controls.stop(latest, item: third) == false)
    #expect(await setup.host.commands.allSatisfy {
        if case .interruptChat = $0 { return false }
        return true
    })
}
