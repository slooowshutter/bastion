import AppKit
import BastionKit

// Card A403. The MCP servers of a host (CONTRACTS-4.md 11.4): the list of
// outside servers with their state dots, and the add and edit form with
// write-only secret fields and the organization where a new server is on
// (6.1). The wiring (card A408) sends the commands. Card A948: the sheet
// that showed them is gone; the Settings window's Agents page shows them
// (`Settings/Pages/AgentsPage.swift`, its form and its state in
// `AgentsForms.swift`) from the models and actions below.
//
// A secret is typed into a secure field, goes into one `.setSecret` action
// at "Save", and is then cleared: neither the model nor the page keeps it,
// shows it again, or logs it. After a save a slot shows "Set" (from
// `secrets_set`) and a "Replace" button, never a value.

/// One row of the list of servers.
public struct McpServerRow: Equatable, Sendable {
    public var serverID: String
    public var name: String
    /// HTTP: the origin of the URL only (`McpServersModel.origin(of:)`):
    /// the path and a query, which can hold a token, show only in the edit
    /// form (CONTRACTS-4.md section 3). STDIO: `command[0]`.
    public var detail: String
    public var dot: ToolsDot
    /// "Ready", "Connecting…", "Log in to use this server.", "Failed",
    /// "Off", with `<n> tools` after " · " for `READY`.
    public var stateText: String
    /// The `error` of the server (a fixed text of section 18). Empty: none.
    public var error: String
    /// HTTP with `OAUTH`: the row has "Log in".
    public var canLogIn: Bool

    public init(serverID: String, name: String, detail: String, dot: ToolsDot, stateText: String, error: String, canLogIn: Bool) {
        self.serverID = serverID
        self.name = name
        self.detail = detail
        self.dot = dot
        self.stateText = stateText
        self.error = error
        self.canLogIn = canLogIn
    }
}

/// The add or edit form of one server.
public struct McpServerForm: Equatable, Sendable {
    /// True for "Add": the "On in" picker shows, and "Save" also turns the
    /// server off in the other organizations.
    public var isNew: Bool
    public var serverID: String
    public var name = ""
    public var transport: BNMcpTransport = .stdio
    /// STDIO: the command line as typed, split by `CommandSplit.split`.
    public var commandLine = ""
    /// STDIO: the environment names, in order.
    public var envNames: [String] = []
    /// HTTP: the whole URL.
    public var url = ""
    public var auth: BNMcpAuth = .none
    /// HEADER: the name of the header.
    public var headerName = ""
    public var enabled = true
    /// The slots that hold a value on the host (`secrets_set`).
    public var secretsSet: [String] = []
    /// Values typed into secure fields, by slot ("env:<NAME>", "header").
    /// They leave in `.setSecret` actions at "Save" and are then emptied.
    public var typedSecrets: [String: String] = [:]
    /// For a new server: the organization where it is on (by default the
    /// organization of the open chat).
    public var onIn = ""

    /// A new server with a new `server_id` (`BastionID.make()`).
    public init(onIn: String) {
        self.isNew = true
        self.serverID = BastionID.make()
        self.onIn = onIn
    }

    /// The form of a server of the host. `commandLine` is its `command`
    /// joined back so that `CommandSplit.split` gives the same texts (a
    /// text with a space, a quote or a backslash, or an empty one, in
    /// single quotes, a `'` in it as `'\''`).
    public init(server: BNMcpServer) {
        isNew = false
        serverID = server.serverID
        name = server.name
        transport = server.transport
        commandLine = server.command.map(Self.quoted).joined(separator: " ")
        envNames = server.envNames
        url = server.url
        auth = server.auth == .unspecified ? .none : server.auth
        headerName = server.headerName
        enabled = server.enabled
        secretsSet = server.secretsSet
    }

    /// One text of a command, written so that `CommandSplit.split` gives it
    /// back: in single quotes when it needs them.
    private static func quoted(_ part: String) -> String {
        let needs = part.isEmpty || part.unicodeScalars.contains { " \t'\"\\".unicodeScalars.contains($0) }
        guard needs else { return part }
        return "'" + part.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// The rules of 6.1 that the form breaks, one text each, in the order
    /// of the fields; empty when it may be saved. The texts:
    /// - name: "The name is 1 to <MCP_SERVER_NAME_MAX> characters of a-z,
    ///   0-9 and -, the first a letter." · "The name bastion is Bastion's own."
    /// - STDIO command: the `message` of `CommandSplitError` · "The command
    ///   is empty." · "The command has more than <MCP_COMMAND_ARGS_MAX>
    ///   parts." · "A part of the command is empty or longer than
    ///   <MCP_COMMAND_ARG_MAX_BYTES> bytes." · "The command holds a NUL."
    /// - STDIO environment: "More than <MCP_ENV_MAX> environment names." ·
    ///   "<NAME> is not an environment name." (1 to `Limits.mcpEnvNameMax`
    ///   of A-Z, 0-9 and _, the first not a digit) · "<NAME> is there two times."
    /// - HTTP URL: "The URL is longer than <MCP_URL_MAX_BYTES> bytes." ·
    ///   "The URL must be https, or http on 127.0.0.1, [::1] or localhost."
    ///   · "The URL must not hold a user or a password." · "The URL must
    ///   not have a fragment."
    /// - HEADER: "The header name is 1 to 64 characters of the token set of
    ///   HTTP." (the count is `Limits.mcpHeaderNameMax`) · "Bastion sets the header <name> itself." (Host,
    ///   Content-Type, Content-Length, Accept, Mcp-Session-Id,
    ///   MCP-Protocol-Version, with no case)
    /// - a typed secret above `SECRET_MAX_BYTES` or with a NUL: "The secret
    ///   <slot> is too long or holds a NUL."
    ///
    /// STDIO takes only `NONE`; the fields of the other transport are not
    /// checked and not sent.
    public func validate() -> [String] {
        var problems: [String] = []

        if !Self.isServerName(name) {
            problems.append("The name is 1 to \(Limits.mcpServerNameMax) characters of a-z, 0-9 and -, the first a letter.")
        } else if name == "bastion" {
            problems.append("The name bastion is Bastion's own.")
        }

        var secretSlots: [String] = []
        switch transport {
        case .stdio:
            problems += validateCommand()
            problems += validateEnvNames()
            secretSlots = envNames.map { "env:\($0)" }
        case .http:
            problems += validateURL()
            if auth == .header {
                problems += validateHeaderName()
                secretSlots = ["header"]
            }
        default:
            break
        }

        for slot in secretSlots {
            guard let value = typedSecrets[slot] else { continue }
            if value.utf8.count > Limits.secretMaxBytes || value.unicodeScalars.contains("\u{0}") {
                problems.append("The secret \(slot) is too long or holds a NUL.")
            }
        }
        return problems
    }

    private static func isServerName(_ name: String) -> Bool {
        let scalars = Array(name.unicodeScalars)
        guard (1...Limits.mcpServerNameMax).contains(scalars.count), let first = scalars.first else { return false }
        guard ("a"..."z").contains(first) else { return false }
        return scalars.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "-" }
    }

    private func validateCommand() -> [String] {
        let parts: [String]
        do {
            parts = try CommandSplit.split(commandLine)
        } catch let error as CommandSplitError {
            return [error.message]
        } catch {
            return [error.localizedDescription]
        }
        guard !parts.isEmpty else { return ["The command is empty."] }
        var problems: [String] = []
        if parts.count > Limits.mcpCommandArgsMax {
            problems.append("The command has more than \(Limits.mcpCommandArgsMax) parts.")
        }
        if parts.contains(where: { $0.isEmpty || $0.utf8.count > Limits.mcpCommandArgMaxBytes }) {
            problems.append("A part of the command is empty or longer than \(Limits.mcpCommandArgMaxBytes) bytes.")
        }
        if parts.contains(where: { $0.unicodeScalars.contains("\u{0}") }) {
            problems.append("The command holds a NUL.")
        }
        return problems
    }

    private func validateEnvNames() -> [String] {
        var problems: [String] = []
        if envNames.count > Limits.mcpEnvMax {
            problems.append("More than \(Limits.mcpEnvMax) environment names.")
        }
        var seen: Set<String> = []
        for name in envNames {
            let scalars = Array(name.unicodeScalars)
            let shape = (1...Limits.mcpEnvNameMax).contains(scalars.count)
                && scalars.allSatisfy { ("A"..."Z").contains($0) || ("0"..."9").contains($0) || $0 == "_" }
                && !("0"..."9").contains(scalars[0])
            if !shape {
                problems.append("\(name) is not an environment name.")
            } else if !seen.insert(name).inserted {
                problems.append("\(name) is there two times.")
            }
        }
        return problems
    }

    private func validateURL() -> [String] {
        var problems: [String] = []
        if url.utf8.count > Limits.mcpUrlMaxBytes {
            problems.append("The URL is longer than \(Limits.mcpUrlMaxBytes) bytes.")
        }
        guard let parts = McpServersModel.components(of: url) else {
            problems.append("The URL must be https, or http on 127.0.0.1, [::1] or localhost.")
            return problems
        }
        let host = (parts.host ?? "").lowercased()
        let loopback = ["127.0.0.1", "::1", "[::1]", "localhost"].contains(host)
        let scheme = (parts.scheme ?? "").lowercased()
        if !((scheme == "https" && !host.isEmpty) || (scheme == "http" && loopback)) {
            problems.append("The URL must be https, or http on 127.0.0.1, [::1] or localhost.")
        }
        if parts.user != nil || parts.password != nil {
            problems.append("The URL must not hold a user or a password.")
        }
        if parts.fragment != nil {
            problems.append("The URL must not have a fragment.")
        }
        return problems
    }

    private func validateHeaderName() -> [String] {
        let token = Set("!#$%&'*+-.^_`|~0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ".unicodeScalars)
        let scalars = headerName.unicodeScalars
        guard (1...Limits.mcpHeaderNameMax).contains(scalars.count), scalars.allSatisfy({ token.contains($0) }) else {
            return ["The header name is 1 to \(Limits.mcpHeaderNameMax) characters of the token set of HTTP."]
        }
        let own = ["host", "content-type", "content-length", "accept", "mcp-session-id", "mcp-protocol-version"]
        if own.contains(headerName.lowercased()) {
            return ["Bastion sets the header \(headerName) itself."]
        }
        return []
    }

    /// Where a secret of `slot` goes, as the form shows it: the URL for
    /// "header" and "oauth", the program (`command[0]`) for an "env:" slot;
    /// empty for any other (CONTRACTS-4.md section 5, `seen_target`). It is
    /// what the upsert of the same save sends, so a server that another
    /// device changed after it is refused, never sent the secret.
    public func target(of slot: String) -> String {
        if slot == "header" || slot == "oauth" { return url }
        guard slot.hasPrefix("env:") else { return "" }
        return (try? CommandSplit.split(commandLine))?.first ?? ""
    }

    /// The server to send in `upsert_mcp_server`: the fields of the
    /// transport only (STDIO: `command` from the split and `env_names`,
    /// `auth` `NONE`; HTTP: `url`, `auth`, and `header_name` for `HEADER`).
    /// Call it only when `validate()` is empty.
    public func server() -> BNMcpServer {
        var server = BNMcpServer()
        server.serverID = serverID
        server.name = name
        server.transport = transport
        server.enabled = enabled
        switch transport {
        case .stdio:
            // `validate()` was empty, so the split worked; an empty command
            // would be refused by the host anyway.
            server.command = (try? CommandSplit.split(commandLine)) ?? []
            server.envNames = envNames
            server.auth = .none
        case .http:
            server.url = url
            server.auth = auth
            if auth == .header { server.headerName = headerName }
        default:
            break
        }
        return server
    }
}

/// What the MCP servers of a host show.
public struct McpServersModel: Equatable, Sendable {
    /// The servers of the host (`ToolsStore.servers`), by name.
    public var servers: [BNMcpServer] = []
    /// The organizations of the host, for "On in".
    public var organizations: [BNOrganization] = []
    /// The form over the list. `nil`: the list shows.
    public var form: McpServerForm?
    /// The error of the last command, or "The server gave a login page that
    /// Bastion does not open." (8.5 rule 2). Empty: none.
    public var error = ""

    public init() {}

    /// The rows of the list, in the order of `servers`.
    public var rows: [McpServerRow] {
        servers.map { server in
            let dot: ToolsDot
            let state: String
            switch server.state {
            case .ready:
                dot = .ok
                state = "Ready · \(server.toolCount) tools"
            case .connecting:
                dot = .warn
                state = "Connecting…"
            case .needsLogin:
                dot = .warn
                state = "Log in to use this server."
            case .failed:
                dot = .del
                state = "Failed"
            default:
                dot = .faint
                state = "Off"
            }
            let isHTTP = server.transport == .http
            return McpServerRow(
                serverID: server.serverID,
                name: server.name,
                detail: isHTTP ? Self.origin(of: server.url) : (server.command.first ?? ""),
                dot: dot,
                stateText: state,
                error: server.error,
                canLogIn: isHTTP && server.auth == .oauth
            )
        }
    }

    /// The origin of a URL: "<scheme>://<host>[:<port>]", the port only
    /// when the URL has one. A text that is not a URL with a host: empty.
    public static func origin(of url: String) -> String {
        guard let parts = components(of: url), let scheme = parts.scheme, !scheme.isEmpty,
            let host = parts.host, !host.isEmpty
        else { return "" }
        // An IPv6 host needs its brackets back, whether Foundation kept them or not.
        let shown = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        let port = parts.port.map { ":\($0)" } ?? ""
        return "\(scheme)://\(shown)\(port)"
    }

    /// The parts of a URL, or `nil` for a text with a space or a control
    /// character (Foundation would encode it and accept it).
    static func components(of url: String) -> URLComponents? {
        guard !url.unicodeScalars.contains(where: { $0.properties.isWhitespace || $0.properties.generalCategory == .control }) else {
            return nil
        }
        return URLComponents(string: url)
    }
}

/// What the owner did to the MCP servers of a host.
public enum McpServersAction: Equatable, Sendable {
    /// "Add": the owner of the view opens a new form.
    case add
    /// "Edit" of a row.
    case edit(serverID: String)
    /// "Cancel" of the form.
    case cancel
    /// "Save" of a valid form, then the two actions below.
    case upsert(BNMcpServer)
    /// One for each typed secret, after `.upsert`. `seenTarget`: where the
    /// form showed the secret going (`McpServerForm.target(of:)`); the host
    /// refuses it when the server changed on another device meanwhile.
    case setSecret(serverID: String, slot: String, value: String, seenTarget: String)
    /// For a new server: one `.setToolState(o, "server:<name>", .off)` for
    /// each organization `o` but `onIn`, right after `.upsert` (6.1).
    case setToolState(organizationID: String, key: String, state: BNToolState)
    /// "Remove" after its confirmation.
    case remove(serverID: String)
    case reconnect(serverID: String)
    /// "Log in" (8.5): the wiring starts the catcher and the login.
    case logIn(serverID: String)
}
