import Foundation
import Testing

@testable import BastionKit

// Extra tests of card A5. They cover what A05HostStoreTests.swift leaves
// open: a long run of events that must keep the order of the list, and a
// `resume_reset` of the terminal kind, which is not for the host.

private func a05extraInfo(_ id: String, created: UInt64) -> BNTerminalInfo {
    var info = BNTerminalInfo()
    info.terminalID = id
    info.title = "t"
    info.folder = "~/code"
    info.state = .running
    info.epoch = 1
    info.cols = 100
    info.rows = 30
    info.createdMs = created
    return info
}

private func a05extraReset(seq: UInt64, epoch: UInt32, _ terminals: [BNTerminalInfo]) -> BNHostMessage {
    var message = BNHostMessage()
    message.resumeReset.epoch = epoch
    message.resumeReset.host.seq = seq
    message.resumeReset.host.snapshot.terminals = terminals
    return message
}

private func a05extraUpsert(seq: UInt64, _ terminal: BNTerminalInfo) -> BNHostMessage {
    var message = BNHostMessage()
    message.hostEvent.seq = seq
    message.hostEvent.terminalUpserted = terminal
    return message
}

/// The order of the contract is `createdMs`, then `id`.
private func a05extraIsSorted(_ terminals: [TerminalRecord]) -> Bool {
    for (left, right) in zip(terminals, terminals.dropFirst()) {
        if left.createdMs > right.createdMs { return false }
        if left.createdMs == right.createdMs && left.id >= right.id { return false }
    }
    return true
}

@Test func a05_aThousandEventsKeepTheOrder() {
    var state = HostState()
    #expect(HostStore.reduce(&state, a05extraReset(seq: 0, epoch: 1, [])) == .none)

    for i in 0..<1_000 {
        // A scrambled creation time, so each new terminal inserts in the
        // middle instead of at the end.
        let created = UInt64((i * 37) % 1_000)
        let id = String(format: "id-%04d", i)
        #expect(HostStore.reduce(&state, a05extraUpsert(seq: UInt64(i + 1), a05extraInfo(id, created: created))) == .none)
        #expect(a05extraIsSorted(state.terminals), "the list left its order after event \(i)")
    }

    #expect(state.seq == 1_000)
    #expect(state.terminals.count == 1_000)

    let expected = state.terminals.sorted { left, right in
        left.createdMs == right.createdMs ? left.id < right.id : left.createdMs < right.createdMs
    }
    #expect(state.terminals.map(\.id) == expected.map(\.id))
}

@Test func a05_aTerminalResetChangesNothing() {
    var state = HostState()
    _ = HostStore.reduce(&state, a05extraReset(seq: 5, epoch: 1, [a05extraInfo("id-a", created: 1)]))
    let before = state

    var terminalReset = BNHostMessage()
    terminalReset.resumeReset.epoch = 9
    terminalReset.resumeReset.terminal.offset = 3
    terminalReset.resumeReset.terminal.cols = 10
    terminalReset.resumeReset.terminal.rows = 4

    #expect(HostStore.reduce(&state, terminalReset) == .none)
    #expect(state == before)

    // The same message before the first snapshot changes nothing either.
    var fresh = HostState()
    #expect(HostStore.reduce(&fresh, terminalReset) == .none)
    #expect(fresh == HostState())
}
