import AppKit
import PitwallKit

// Card A403. The MCP servers sheet of a host, from the host menu
// (CONTRACTS-4.md 11.4): the list of outside servers with their state dots,
// and the add and edit form with write-only secret fields and the
// organization where a new server is on (6.1). The view gives actions; the
// wiring (card A408) sends the commands. Every color, size and font comes
// from `Theme`.
//
// A secret is typed into a secure field, goes into one `.setSecret` action
// at "Save", and is then cleared: neither the model nor the view keeps it,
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
    public var transport: PWMcpTransport = .stdio
    /// STDIO: the command line as typed, split by `CommandSplit.split`.
    public var commandLine = ""
    /// STDIO: the environment names, in order.
    public var envNames: [String] = []
    /// HTTP: the whole URL.
    public var url = ""
    public var auth: PWMcpAuth = .none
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

    /// A new server with a new `server_id` (`PitwallID.make()`).
    public init(onIn: String) {
        self.isNew = true
        self.serverID = PitwallID.make()
        self.onIn = onIn
    }

    /// The form of a server of the host. `commandLine` is its `command`
    /// joined back so that `CommandSplit.split` gives the same texts (a
    /// text with a space, a quote or a backslash, or an empty one, in
    /// single quotes, a `'` in it as `'\''`).
    public init(server: PWMcpServer) {
        notBuilt("A403")
    }

    /// The rules of 6.1 that the form breaks, one text each, in the order
    /// of the fields; empty when it may be saved. The texts:
    /// - name: "The name is 1 to <MCP_SERVER_NAME_MAX> characters of a-z,
    ///   0-9 and -, the first a letter." · "The name pitwall is Pitwall's own."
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
    ///   HTTP." (the count is `Limits.mcpHeaderNameMax`) · "Pitwall sets the header <name> itself." (Host,
    ///   Content-Type, Content-Length, Accept, Mcp-Session-Id,
    ///   MCP-Protocol-Version, with no case)
    /// - a typed secret above `SECRET_MAX_BYTES` or with a NUL: "The secret
    ///   <slot> is too long or holds a NUL."
    ///
    /// STDIO takes only `NONE`; the fields of the other transport are not
    /// checked and not sent.
    public func validate() -> [String] {
        notBuilt("A403")
    }

    /// The server to send in `upsert_mcp_server`: the fields of the
    /// transport only (STDIO: `command` from the split and `env_names`,
    /// `auth` `NONE`; HTTP: `url`, `auth`, and `header_name` for `HEADER`).
    /// Call it only when `validate()` is empty.
    public func server() -> PWMcpServer {
        notBuilt("A403")
    }
}

/// What the servers sheet shows.
public struct McpServersModel: Equatable, Sendable {
    /// The servers of the host (`ToolsStore.servers`), by name.
    public var servers: [PWMcpServer] = []
    /// The organizations of the host, for "On in".
    public var organizations: [PWOrganization] = []
    /// The form over the list. `nil`: the list shows.
    public var form: McpServerForm?
    /// The error of the last command, or "The server gave a login page that
    /// Pitwall does not open." (8.5 rule 2). Empty: none.
    public var error = ""

    public init() {}

    /// The rows of the list, in the order of `servers`.
    public var rows: [McpServerRow] {
        notBuilt("A403")
    }

    /// The origin of a URL: "<scheme>://<host>[:<port>]", the port only
    /// when the URL has one. A text that is not a URL with a host: empty.
    public static func origin(of url: String) -> String {
        notBuilt("A403")
    }
}

/// What the owner did in the servers sheet.
public enum McpServersAction: Equatable, Sendable {
    /// "Add": the owner of the view opens a new form.
    case add
    /// "Edit" of a row.
    case edit(serverID: String)
    /// "Cancel" of the form.
    case cancel
    /// "Save" of a valid form, then the two actions below.
    case upsert(PWMcpServer)
    /// One for each typed secret, after `.upsert`.
    case setSecret(serverID: String, slot: String, value: String)
    /// For a new server: one `.setToolState(o, "server:<name>", .off)` for
    /// each organization `o` but `onIn`, right after `.upsert` (6.1).
    case setToolState(organizationID: String, key: String, state: PWToolState)
    /// "Remove" after its confirmation.
    case remove(serverID: String)
    case reconnect(serverID: String)
    /// "Log in" (8.5): the wiring starts the catcher and the login.
    case logIn(serverID: String)
}

public enum McpServersID {
    public static let add = "mcp.add"
    public static let error = "mcp.error"
    /// A row of the list and its parts, by the server ID.
    public static func row(_ serverID: String) -> String { "mcp.row.\(serverID)" }
    public static func name(_ serverID: String) -> String { "mcp.name.\(serverID)" }
    public static func detail(_ serverID: String) -> String { "mcp.detail.\(serverID)" }
    public static func dot(_ serverID: String) -> String { "mcp.dot.\(serverID)" }
    public static func state(_ serverID: String) -> String { "mcp.state.\(serverID)" }
    public static func rowError(_ serverID: String) -> String { "mcp.rowError.\(serverID)" }
    public static func edit(_ serverID: String) -> String { "mcp.edit.\(serverID)" }
    public static func remove(_ serverID: String) -> String { "mcp.remove.\(serverID)" }
    public static func reconnect(_ serverID: String) -> String { "mcp.reconnect.\(serverID)" }
    public static func logIn(_ serverID: String) -> String { "mcp.logIn.\(serverID)" }
    /// The confirmation of "Remove": its text and its two buttons.
    public static func confirmText(_ serverID: String) -> String { "mcp.confirmText.\(serverID)" }
    public static func confirmRemove(_ serverID: String) -> String { "mcp.confirmRemove.\(serverID)" }
    public static func keep(_ serverID: String) -> String { "mcp.keep.\(serverID)" }

    /// The fields of the form.
    public static let formName = "mcp.form.name"
    public static let formTransport = "mcp.form.transport"
    public static let formCommand = "mcp.form.command"
    /// The environment names, one per line.
    public static let formEnvNames = "mcp.form.envNames"
    public static let formURL = "mcp.form.url"
    public static let formAuth = "mcp.form.auth"
    public static let formHeaderName = "mcp.form.headerName"
    public static let formEnabled = "mcp.form.enabled"
    public static let formOnIn = "mcp.form.onIn"
    /// The texts of `validate()`.
    public static let formProblems = "mcp.form.problems"
    public static let save = "mcp.form.save"
    public static let cancel = "mcp.form.cancel"
    /// The secret of a slot: an `NSSecureTextField`, or, when the slot is in
    /// `secretsSet` and "Replace" was not pressed, the label "Set" and the
    /// button "Replace".
    public static func secret(_ slot: String) -> String { "mcp.secret.\(slot)" }
    public static func secretSet(_ slot: String) -> String { "mcp.secretSet.\(slot)" }
    public static func replace(_ slot: String) -> String { "mcp.replace.\(slot)" }
}

/// The servers sheet: the list, or the form of `model.form` over it.
///
/// The view is "dumb" for the list: a click sends an action and changes
/// nothing. **The list**: "Add" (`McpServersID.add`), then one row for each
/// of `model.rows` with its dot, name, detail, state text and error, and
/// the buttons "Edit", "Remove", "Reconnect", and "Log in" only when
/// `canLogIn`. "Remove" first shows its confirmation in the row: "Remove
/// <name>? Its tools, their settings and its secrets go." with "Remove"
/// (sends `.remove`) and "Keep" (hides it); only that "Remove" sends.
///
/// **The form** keeps its own copy of `model.form` while it is open (a new
/// model with a form of another `serverID` replaces the copy; one with the
/// same `serverID` keeps what was typed and takes the new `secretsSet`).
/// Typing changes the copy. Its fields: name, transport (only for a new
/// server: it never changes), for STDIO the command line and the
/// environment names with one secret for each name ("env:<NAME>"), for HTTP
/// the URL, the login kind, and for `HEADER` the header name and the secret
/// "header"; "On in" (a pop-up of the organizations, only for a new
/// server), "On" (enabled). "Save" is enabled when `validate()` is empty;
/// it sends `.upsert(form.server())`, for a new server the `.setToolState`
/// actions, then one `.setSecret` for each typed secret, and then empties
/// every secure field and `typedSecrets` of the copy. "Cancel" sends
/// `.cancel`.
public final class McpServersSheet: NSView {
    public var model: McpServersModel {
        get { notBuilt("A403") }
        set { notBuilt("A403") }
    }

    public var onAction: (@MainActor (McpServersAction) -> Void)?

    public init(model: McpServersModel) {
        notBuilt("A403")
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("McpServersSheet is made in code")
    }
}
