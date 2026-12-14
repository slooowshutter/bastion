import BastionKit
import Foundation

/// A display-only projection. Neither a command's arguments nor a server URL
/// belong in the phone's model or a diagnostic description of that model.
struct PhoneToolServer: Equatable, Sendable, Identifiable {
    let id: String
    let name: String
    let origin: String
    let state: BNMcpServerState
    let count: UInt32?
    let problem: String?
    // A replacement may have a different command despite the same public description.
    private(set) var retryID: UUID?

    init(_ server: BNMcpServer) {
        id = server.serverID
        name = server.name.range(of: "^[a-z][a-z0-9-]*$", options: .regularExpression) == nil ? "Server" : server.name
        state = server.state
        if server.enabled, state == .failed, name != "Server", !name.contains("\n"),
           name.utf8.count <= Limits.mcpServerNameMax, BastionID.isValid(id),
           server.transport == .http || server.transport == .stdio {
            retryID = UUID()
        }
        count = state == .ready ? server.toolCount : nil
        problem = Self.reason(server)
        switch server.transport {
        case .http:
            if let parts = URLComponents(string: server.url), let host = parts.host, !host.isEmpty,
               let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
               host.unicodeScalars.allSatisfy({ $0.isASCII && (CharacterSet.alphanumerics.contains($0) || ".-:[]".unicodeScalars.contains($0)) }) {
                origin = "Remote address, \(host)"
            } else {
                origin = "Remote address"
            }
        case .stdio:
            if let program = server.command.first.map({ ($0 as NSString).lastPathComponent }),
               !program.isEmpty, program.range(of: "^[A-Za-z0-9._+-]+$", options: .regularExpression) != nil {
                origin = "Local command, \(program)"
            } else {
                origin = "Local command"
            }
        default: origin = "Unknown transport"
        }
    }

    static func ambiguous(_ first: Self, _ latest: Self) -> Self {
        var entry = latest
        entry.retryID = nil
        return entry
    }

    /// Only the fixed error vocabulary is safe here. A missing slot may name a private variable.
    private static func reason(_ server: BNMcpServer) -> String? {
        switch server.state {
        case .failed:
            if server.error.hasPrefix("A secret is missing:") { return "A server credential is missing." }
            switch server.error {
            case "The program did not start.", "The server stopped.", "The server could not be reached.",
                 "The certificate of the server is not valid.", "The server did not answer in time.",
                 "The server did not speak MCP.", "The server refused the login.", "The server answered with a redirect.":
                return server.error
            default: return "Check the connection on your Mac."
            }
        case .needsLogin:
            return server.error == "The login expired. Log in again." ? "The login expired." : nil
        default:
            return nil
        }
    }

    var status: String {
        switch state {
        case .ready: "Connected"
        case .off: "Off"
        case .connecting: "Connecting…"
        case .needsLogin: "Needs a login on Mac"
        case .failed: "Failed"
        default: "Unknown"
        }
    }
}

extension PhoneHost {
    mutating func receiveTools(_ message: BNHostMessage, previousSequence: UInt64, effect: HostEffect) {
        guard effect != .subscribeAgain else {
            toolServers = nil
            return
        }
        switch message.body {
        case .resumeReset(let reset):
            guard case .host(let value) = reset.state else { return }
            toolServers = Dictionary(value.snapshot.mcpServers.map { ($0.serverID, PhoneToolServer($0)) },
                                     uniquingKeysWith: PhoneToolServer.ambiguous)
        case .hostEvent(let event) where host.seq != previousSequence:
            switch event.event {
            case .mcpServerUpserted(let server): toolServers?[server.serverID] = PhoneToolServer(server)
            case .mcpServerRemoved(let removed): toolServers?[removed.id] = nil
            default: break
            }
        default: break
        }
    }
}

enum PhoneToolsSnapshot: Equatable {
    case waiting
    case connected(GitLoginAssignments, [PhoneToolServer])

    @MainActor static func live(recordID: String, model: PhoneModel) -> Self? {
        guard let host = model.hosts.first(where: { $0.id == recordID }), PhoneMachineRow.link(of: host) == .connected else { return nil }
        guard !host.catchingUp, let servers = host.toolServers else { return .waiting }
        let accounts = GitLoginAssignments(host.work) {
            DeviceRequests.escaped($0).replacingOccurrences(of: "\n", with: "")
        }
        return .connected(accounts, servers.values.sorted { $0.name < $1.name })
    }
}
