import Testing

@testable import BastionKit

private func terminal4230(_ workspace: String, _ active: Bool?) -> BNTerminalInfo {
    .with {
        $0.terminalID = BastionID.make()
        $0.workspaceID = workspace
        $0.state = .running
        $0.createdMs = 100
        $0.epoch = 1
        if let active { $0.foregroundCommand = active }
    }
}

@Test func a4230_snapshotAndEventsPreserveKnownIdleAndForgetOldSamples() throws {
    let workspace = BastionID.make()
    var info = terminal4230(workspace, false)
    var state = HostState()
    let reset = BNHostMessage.with {
        $0.resumeReset.epoch = 5
        $0.resumeReset.host.snapshot.terminals = [info]
    }
    #expect(HostStore.reduce(&state, reset) == .none)
    let idle = try #require(state.terminalActivity())
    #expect(idle.complete && idle.running.isEmpty)
    func update(_ seq: UInt64) -> BNHostMessage {
        .with {
            $0.hostEvent.seq = seq
            $0.hostEvent.terminalUpserted = info
        }
    }
    info.foregroundCommand = true
    #expect(HostStore.reduce(&state, update(1)) == .none)
    #expect(state.terminalActivity()?.running.map(\.id) == [info.terminalID])
    info.state = .exited
    #expect(HostStore.reduce(&state, update(2)) == .none)
    #expect(state.terminals.first?.foregroundCommand == nil && state.terminalActivity() == nil)
    info.state = .running
    info.epoch += 1
    #expect(HostStore.reduce(&state, update(3)) == .none)
    #expect(HostStore.reduce(&state, update(5)) == .subscribeAgain)
    state.clearTerminalActivity()
    #expect(state.terminalActivity() == nil)
    #expect(HostStore.reduce(&state, update(4)) == .none)
    #expect(state.terminals.count == 1 && state.terminalActivity() == nil)
    #expect(HostStore.reduce(&state, reset) == .none)
    #expect(state.terminalActivity() == idle)
}

@Test func a4230_duplicateAndUnknownShellsCannotProveTotals() throws {
    let one = BastionID.make(), two = BastionID.make()
    let active = terminal4230(one, true)
    var state = HostState()
    state.terminals = [active, terminal4230(two, nil)].map(TerminalRecord.init)
    #expect(state.terminalActivity() == nil)
    state.epoch = 1
    let report = try #require(state.terminalActivity())
    #expect(!report.complete && report.running.map(\.id) == [active.terminalID])
    #expect(state.terminalActivity(workspaceID: one)?.complete == true)
    #expect(state.terminalActivity(workspaceID: two) == nil)
    state.terminals[1].id = active.terminalID
    #expect(state.terminalActivity(workspaceID: one) == nil)
    state.terminals[1] = TerminalRecord(terminal4230(one, false))
    state.terminals[0].epoch = 0
    #expect(state.terminalActivity()?.complete == false)
    state.terminals[0].epoch = 2
    state.terminals[0].id = "invalid"
    #expect(state.terminalActivity()?.running.isEmpty == true)
    state.terminals[0] = TerminalRecord(active)
    state.terminals[0].state = .starting
    #expect(state.terminalActivity()?.complete == false)
}
