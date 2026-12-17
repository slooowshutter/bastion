import BastionKit
import Foundation
import Testing
@testable import BastionMacUI

private struct SwitchHost4506: Sendable {
    var actions: [BNAgentInventoryAction.OneOf_Action] = []
    var inventory = BNAgentInventory.with {
        $0.agent = "claude"
        $0.account = "a"
        $0.readMs = 1
        $0.servers = ["Alpha", "Beta"].map { name in .with { $0.name = name; $0.status = "failed" } }
    }
    var refuse = false

    mutating func answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
        switch command.body {
        case .listAgentInventory(let read):
            if read.refresh { inventory.readMs += 1 }
            return .agentInventory(inventory)
        case .agentInventoryAction(let request):
            guard let action = request.action else { return nil }
            actions.append(action)
            if refuse { return .error(.with { $0.code = .toolFailed; $0.message = "Private diagnostic" }) }
            for index in inventory.servers.indices {
                if action == .serverOff(inventory.servers[index].name) {
                    inventory.servers[index].off = true
                    inventory.servers[index].status = "off"
                } else if action == .serverOn(inventory.servers[index].name) {
                    inventory.servers[index].off = false
                    inventory.servers[index].status = "pending"
                }
            }
            return .agentInventory(inventory)
        default: return nil
        }
    }
}

@MainActor private func withSwitch4506(
    _ test: @MainActor (AppModel, AgentLoadsState, AgentLoadsState.Keys, Shared<SwitchHost4506>) async throws -> Void
) async throws {
    let fixture = Shared(SwitchHost4506())
    let snapshot = BNHostSnapshot.with {
        $0.agents = [.with { $0.agentID = "claude"; $0.kind = .claude; $0.name = "Claude" }]
        $0.organizations = [.with {
            $0.organizationID = BastionID.make()
            $0.accounts = [.with { $0.agent = "claude"; $0.name = "a" }]
        }]
    }
    try await withFixApp(snapshot: snapshot, answer: { command in
        var reply: BNCommandResult.OneOf_Result?
        fixture.change { reply = $0.answer(command) }
        return reply
    }) { app, _ in
        try await a35Until("paired host snapshot") { app.hosts["rec-box"]?.state.epoch != nil }
        let state = AgentLoadsState(app: app)
        state.follow(hostID: "rec-box")
        state.appeared()
        try await a35Until("inventory read") { state.inventory?.readMs == 1 }
        let keys = try #require(state.keys)
        try await test(app, state, keys, fixture)
    }
}

@MainActor @Test func a4506_onlyVerifiedChangesAreShownAndAnnouncedInBatchOrder() async throws {
    try await withSwitch4506 { _, state, keys, host in
        var announcements: [String] = []
        state.announceSwitch = { announcements.append($0) }
        let ordered: [BNAgentInventoryAction.OneOf_Action] = [.serverOff("Beta"), .serverOff("Alpha")]
        state.switchServers(ordered, shown: keys, revision: state.switchRevision)
        #expect(announcements.isEmpty && state.confirmedSwitches.isEmpty)
        try await a35Until("both switches") { state.busy.isEmpty }
        #expect(host.value.actions == ordered)
        #expect(state.inventory?.servers.map(\.off) == [true, true])
        let first = try #require(state.confirmedSwitches["server:Beta"])
        let second = try #require(state.confirmedSwitches["server:Alpha"])
        #expect(announcements == [first, second])
        #expect(["Beta", "off", "Claude", "Box", "next prompt", "all accounts and folders"].allSatisfy { first.contains($0) })
        state.perform(.serverOn("Alpha"), shown: keys)
        try await a35Until("turn back on") { state.busy.isEmpty }
        #expect(state.inventory?.servers.map(\.off) == [false, true])
        #expect(state.confirmedSwitches["server:Alpha"]?.contains("is on") == true)
        #expect(announcements.count == 3)

        host.change { $0.refuse = true }
        state.perform(.serverOn("Beta"), shown: keys)
        try await a35Until("refused switch") { state.busy.isEmpty }
        #expect(state.confirmedSwitches["server:Beta"] == nil && announcements.count == 3)
        #expect(state.rowErrors["server:Beta"]?.contains("Private") == false)
        #expect(state.inventory?.servers.last?.off == true)
    }
}

@MainActor @Test func a4506_staleMenusDuplicateNamesAndAnotherVisitCannotSwitch() async throws {
    try await withSwitch4506 { _, state, keys, host in
        let old = state.switchRevision
        state.disappeared()
        state.appeared()
        state.switchServers([.serverOff("Alpha")], shown: keys, revision: old)
        state.perform(.serverOn("Beta"), shown: keys)
        state.perform(.serverOff("Missing"), shown: keys)
        #expect(state.busy.isEmpty)
        let before = state.switchRevision
        host.change { $0.inventory.servers[1].name = "ALPHA" }
        state.refresh()
        try await a35Until("refreshed duplicate") { state.inventory?.readMs == 2 }
        state.switchServers([.serverOff("Beta")], shown: keys, revision: before)
        state.perform(.serverOff("Alpha"), shown: keys)
        #expect(state.busy.isEmpty && state.confirmedSwitches.isEmpty)
        #expect(host.value.actions.isEmpty)
    }
}

@MainActor @Test func a4506_replacingThePairedMacDuringABatchStopsTheNextSwitch() async throws {
    try await withSwitch4506 { app, state, keys, host in
        var announcements: [String] = []
        state.announceSwitch = { message in
            announcements.append(message)
            app.hosts[keys.hostID]?.welcomeHostID = BastionID.make()
            state.follow(hostID: keys.hostID)
        }
        defer { state.announceSwitch = { _ in } }
        state.perform([.serverOff("Alpha"), .serverOff("Beta")], shown: keys)
        try await a35Until("replacement cancels batch") { state.busy.isEmpty }
        #expect(host.value.actions == [.serverOff("Alpha")])
        #expect(announcements.count == 1 && state.confirmedSwitches.isEmpty)
        state.perform(.serverOff("Beta"), shown: keys)
        #expect(state.busy.isEmpty)
    }
}

@MainActor @Test func a4506_anActionQueuedJustBeforeLeavingIsNotSentOnReturn() async throws {
    try await withSwitch4506 { _, state, keys, host in
        state.perform(.serverOff("Alpha"), shown: keys)
        #expect(!state.busy.isEmpty)
        state.disappeared()
        state.appeared()
        state.refresh()
        try await a35Until("new visit") { state.inventory?.readMs == 2 }
        #expect(host.value.actions.isEmpty && state.busy.isEmpty && state.confirmedSwitches.isEmpty)
    }
}
