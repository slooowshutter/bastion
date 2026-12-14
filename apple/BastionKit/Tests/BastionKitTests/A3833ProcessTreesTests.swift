import Testing
@testable import BastionKit

private struct Report33 {
    let listener = BNListeningPort.with {
        $0.port = 4000
        $0.pid = 14
        $0.address = "127.0.0.1"
        $0.command = "sample"
    }

    var report: BNWorkspacePorts {
        .with {
            $0.workspaceID = "workspace"
            $0.ports = [listener]
            $0.sources = [.with { $0.port = listener.port; $0.pid = listener.pid; $0.tree = .terminal }]
        }
    }

    func event(_ report: BNWorkspacePorts) -> BNHostMessage {
        .with { $0.hostEvent.event = .workspacePorts(report) }
    }

    func label(_ state: PortsState) -> String? {
        state.treeLabel(workspaceID: report.workspaceID, listener: listener)
    }
}

@Test func a3833_onlyCurrentAndExactListenersGetLabels() {
    let source = Report33()
    var state = PortsState()
    let snapshot = BNHostMessage.with { $0.resumeReset.host.snapshot.ports = [source.report] }
    #expect(PortsStore.reduce(&state, snapshot))
    #expect(source.label(state) == "Terminal process")
    #expect(!PortsStore.reduce(&state, source.event(source.report)))
    var changed = source.report
    changed.sources[0].tree = .agent
    #expect(PortsStore.reduce(&state, source.event(changed)))
    #expect(source.label(state) == "Agent process")
    var other = source.listener
    other.pid += 1
    #expect(state.treeLabel(workspaceID: changed.workspaceID, listener: other) == nil)
    #expect(state.treeLabel(workspaceID: "different", listener: source.listener) == nil)
    changed.sources = []
    #expect(PortsStore.reduce(&state, source.event(changed)))
    #expect(source.label(state) == nil)
    #expect(state.byWorkspace[changed.workspaceID] == [source.listener])
}

@Test func a3833_ambiguousReportsNeverBorrowLabelsOrRemoveTheExistingRow() {
    let source = Report33()
    for i in 0...6 {
        var state = PortsState()
        PortsStore.reduce(&state, source.event(source.report))
        var invalid = source.report
        switch i {
        case 0: invalid.sources[0].pid += 1
        case 1: invalid.sources[0].port += 1
        case 2: invalid.sources.append(source.report.sources[0])
        case 3: invalid.ports.append(source.listener)
        case 4: invalid.sources[0].tree = .UNRECOGNIZED(99)
        case 5: invalid.sources[0].tree = .unspecified
        default: invalid.sources.removeAll()
        }
        #expect(PortsStore.reduce(&state, source.event(invalid)))
        #expect(source.label(state) == nil)
        #expect(state.byWorkspace[invalid.workspaceID] == [source.listener])
    }
}

@Test func a3833_resetRemovalAndDuplicateListsHaveNoPreviousSources() {
    let source = Report33()
    var state = PortsState()
    let duplicate = BNHostMessage.with { $0.resumeReset.host.snapshot.ports = [source.report, source.report] }
    PortsStore.reduce(&state, duplicate)
    #expect(source.label(state) == nil)
    var empty = source.report
    empty.ports = []
    empty.sources = []
    var removed = BNHostMessage()
    removed.hostEvent.workspaceRemoved.id = source.report.workspaceID
    for message in [source.event(empty), removed, BNHostMessage.with({ $0.resumeReset.host.snapshot = BNHostSnapshot() })] {
        PortsStore.reduce(&state, source.event(source.report))
        #expect(source.label(state) == "Terminal process")
        #expect(PortsStore.reduce(&state, message))
        #expect(state == PortsState())
    }
}

@Test func a3833_disconnectRetainsPortNumbersButRequiresFreshTreeEvidence() {
    let source = Report33()
    var state = PortsState()
    let message = source.event(source.report)
    PortsStore.reduce(&state, message)
    state.clearTreeLabels()
    #expect(source.label(state) == nil)
    #expect(state.byWorkspace[source.report.workspaceID] == [source.listener])
    #expect(PortsStore.reduce(&state, message))
    #expect(source.label(state) == "Terminal process")
}
