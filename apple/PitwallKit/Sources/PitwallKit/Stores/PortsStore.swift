import Foundation

// Card A35 (lead). The ports that listen in each workspace of a host, from
// the `host` stream (CONTRACTS-6.md 11.1). Pure.

public struct PortsState: Equatable, Sendable {
    /// By workspace ID, the lowest port first, each port once.
    public var byWorkspace: [String: [PWListeningPort]] = [:]

    public init() {}
}

public enum PortsStore {
    /// Applies one message of a host. `resume_reset` with a `host` state:
    /// the lists of the snapshot replace everything. `workspace_ports`:
    /// the list of that workspace is replaced (an empty one removes it).
    /// `workspace_removed`: its list goes. Anything else changes nothing.
    /// Returns true when the state changed.
    @discardableResult
    public static func reduce(_ state: inout PortsState, _ message: PWHostMessage) -> Bool {
        let before = state
        switch message.body {
        case .resumeReset(let reset)?:
            if case .host(let host)? = reset.state {
                state.byWorkspace = [:]
                for ports in host.snapshot.ports { set(&state, ports) }
            }
        case .hostEvent(let event)?:
            switch event.event {
            case .workspacePorts(let ports)?: set(&state, ports)
            case .workspaceRemoved(let removed)?: state.byWorkspace[removed.id] = nil
            default: break
            }
        default:
            break
        }
        return state != before
    }

    private static func set(_ state: inout PortsState, _ ports: PWWorkspacePorts) {
        var seen: Set<UInt32> = []
        // A port number of the schema is a `uint32`: one that is no TCP port is dropped.
        let list = ports.ports.filter { (1...65_535).contains($0.port) && seen.insert($0.port).inserted }.sorted { $0.port < $1.port }
        state.byWorkspace[ports.workspaceID] = list.isEmpty ? nil : list
    }
}
