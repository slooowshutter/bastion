import Foundation

// Card A35 (lead). The ports that listen in each workspace of a host, from
// the `host` stream (CONTRACTS-6.md 11.1). Pure.

public struct PortsState: Equatable, Sendable {
    /// By workspace ID, the lowest port first, each port once.
    public var byWorkspace: [String: [BNListeningPort]] = [:]

    public init() {}

    fileprivate var reports: [String: BNWorkspacePorts] = [:]

    /// Reconnecting can keep the port list visible while its provenance is stale.
    public mutating func clearTreeLabels() {
        reports.removeAll()
    }

    /// The process tree is an observation about this listener on this host.
    public func treeLabel(workspaceID: String, listener: BNListeningPort) -> String? {
        guard let report = reports[workspaceID], report.workspaceID.utf8.elementsEqual(workspaceID.utf8),
              let current = byWorkspace[workspaceID], current == report.ports,
              let port = current.first(where: { $0.port == listener.port }), port == listener,
              port.command.utf8.elementsEqual(listener.command.utf8),
              port.address.utf8.elementsEqual(listener.address.utf8),
              let source = report.sources.first(where: { $0.port == port.port && $0.pid == port.pid })
        else { return nil }
        return switch source.tree {
        case .terminal: "Terminal process"
        case .agent: "Agent process"
        default: nil
        }
    }
}

public enum PortsStore {
    /// Applies one message of a host. `resume_reset` with a `host` state:
    /// the lists of the snapshot replace everything. `workspace_ports`:
    /// the list of that workspace is replaced (an empty one removes it).
    /// `workspace_removed`: its list goes. Anything else changes nothing.
    /// Returns true when the state changed.
    @discardableResult
    public static func reduce(_ state: inout PortsState, _ message: BNHostMessage) -> Bool {
        let before = state
        switch message.body {
        case .resumeReset(let reset)?:
            if case .host(let host)? = reset.state {
                state = PortsState()
                var seen = Set<String>()
                for ports in host.snapshot.ports {
                    set(&state, ports)
                    if !seen.insert(ports.workspaceID).inserted { state.reports[ports.workspaceID] = nil }
                }
            }
        case .hostEvent(let event)?:
            switch event.event {
            case .workspacePorts(let ports)?: set(&state, ports)
            case .workspaceRemoved(let removed)?:
                state.byWorkspace[removed.id] = nil
                state.reports[removed.id] = nil
            default: break
            }
        default:
            break
        }
        return state != before
    }

    private static func set(_ state: inout PortsState, _ ports: BNWorkspacePorts) {
        var seen: Set<UInt32> = []
        // A port number of the schema is a `uint32`: one that is no TCP port is dropped.
        let list = ports.ports.filter { (1...65_535).contains($0.port) && seen.insert($0.port).inserted }.sorted { $0.port < $1.port }
        state.byWorkspace[ports.workspaceID] = list.isEmpty ? nil : list
        state.reports[ports.workspaceID] = nil
        guard !ports.workspaceID.isEmpty, !ports.sources.isEmpty, list == ports.ports,
              list.count <= Limits.portsMax, ports.sources.count <= list.count else { return }
        var previous: UInt32 = 0
        for source in ports.sources {
            guard source.port > previous, source.pid != 0, source.tree == .terminal || source.tree == .agent,
                  list.contains(where: { $0.port == source.port && $0.pid == source.pid }) else { return }
            previous = source.port
        }
        state.reports[ports.workspaceID] = ports
    }
}
