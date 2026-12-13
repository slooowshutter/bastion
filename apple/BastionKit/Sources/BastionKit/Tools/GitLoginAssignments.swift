import Foundation

/// GitHub logins and the organizations that select each one on a single host.
public struct GitLoginAssignments: Equatable, Sendable {
    public struct Row: Equatable, Identifiable, Sendable {
        public let id: String
        public let name: String
        public let status: String
        public let assignment: String
    }

    public let rows: [Row]
    public let unassigned: [String]
    public let unresolved: [String]

    public init(_ work: WorkState, showing: (String) -> String) {
        // The same account can be signed in to several gh folders. Only the login ID
        // selects the folder that an organization's agents actually use on this Mac.
        let logins = Dictionary(grouping: work.gitLogins, by: \.gitLoginID)
        let assignments = Dictionary(grouping: work.organizations, by: \.gitLoginID)
        func name(_ item: BNOrganization) -> String { showing(item.name) }

        unassigned = (assignments[""] ?? []).map(name)
        unresolved = work.organizations.filter {
            !$0.gitLoginID.isEmpty && logins[$0.gitLoginID]?.count != 1
        }.map(name)
        rows = work.gitLogins.compactMap { login in
            let id = login.gitLoginID
            guard !id.isEmpty, logins[id]?.count == 1 else { return nil }
            let status = switch login.state {
            case .loggedIn where !login.account.isEmpty: "Signed in as @\(showing(login.account))"
            case .loggedIn: "Signed in"
            case .loggedOut: "Signed out"
            default: "Not checked yet"
            }
            let owners = (assignments[id] ?? []).map(name)
            let assignment = owners.isEmpty ? "No organization uses this login." : "Assigned to agents in \(owners.formatted(.list(type: .and)))."
            return Row(id: id, name: showing(login.name), status: status, assignment: assignment)
        }
    }
}
