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
    ///   0-9 and -, the first a letter." · "The name pitwall is Bastion's own."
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
        } else if name == "pitwall" {
            problems.append("The name pitwall is Bastion's own.")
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

    /// The server to send in `upsert_mcp_server`: the fields of the
    /// transport only (STDIO: `command` from the split and `env_names`,
    /// `auth` `NONE`; HTTP: `url`, `auth`, and `header_name` for `HEADER`).
    /// Call it only when `validate()` is empty.
    public func server() -> PWMcpServer {
        var server = PWMcpServer()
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

/// What the servers sheet shows.
public struct McpServersModel: Equatable, Sendable {
    /// The servers of the host (`ToolsStore.servers`), by name.
    public var servers: [PWMcpServer] = []
    /// The organizations of the host, for "On in".
    public var organizations: [PWOrganization] = []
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
public final class McpServersSheet: NSView, NSTextFieldDelegate, NSTextViewDelegate {
    public static let size = NSSize(width: 640, height: 560)

    private var stored: McpServersModel
    /// The form that the owner is typing in. `nil`: the list shows.
    private var formCopy: McpServerForm?
    /// The slots whose "Replace" was pressed.
    private var replacing: Set<String> = []
    /// The server whose "Remove" asks for its confirmation.
    private var confirming: String?
    /// What the form was built from; the same signature needs no new build,
    /// so a model that arrives while the owner types does not take the focus.
    private var builtSignature = ""

    private let titleField = shellLabel("", font: Theme.Font.ui(Theme.Sheet.titleSize, .semibold), color: Theme.Color.text)
    private let addButton = McpButton()
    private let errorField = NSTextField(wrappingLabelWithString: "")
    private let scroll = NSScrollView()
    private let saveButton = McpButton()
    private let cancelButton = McpButton()
    private let headerRow = NSStackView()
    private let buttonRow = NSStackView()

    // The fields of the form that is built now.
    private var nameField: NSTextField?
    private var commandField: NSTextField?
    private var envView: NSTextView?
    private var urlField: NSTextField?
    private var headerNameField: NSTextField?
    private var secretFields: [String: NSSecureTextField] = [:]
    private var enabledBox: NSButton?
    private var onInPopup: NSPopUpButton?
    private var problemsField: NSTextField?

    public var model: McpServersModel {
        get {
            var model = stored
            if formCopy != nil { model.form = formCopy }
            return model
        }
        set {
            stored = newValue
            if let form = newValue.form {
                if formCopy?.serverID != form.serverID {
                    formCopy = form
                    replacing = []
                } else {
                    formCopy?.secretsSet = form.secretsSet
                }
            } else {
                formCopy = nil
                replacing = []
            }
            if formCopy == nil || signature() != builtSignature { rebuild() } else { refreshProblems() }
        }
    }

    public var onAction: (@MainActor (McpServersAction) -> Void)?

    public init(model: McpServersModel) {
        stored = model
        formCopy = model.form
        super.init(frame: NSRect(origin: .zero, size: McpServersSheet.size))
        build()
        rebuild()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("McpServersSheet is made in code")
    }

    public override func draw(_ dirtyRect: NSRect) {
        Theme.Color.surface.setFill()
        dirtyRect.fill()
    }

    // MARK: The frame of the sheet

    private func build() {
        let pad = Theme.Sheet.padding
        titleField.lineBreakMode = .byTruncatingMiddle
        titleField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleField.setContentHuggingPriority(.defaultLow, for: .horizontal)

        addButton.identifier = NSUserInterfaceItemIdentifier(McpServersID.add)
        addButton.show(title: "Add", style: .main, enabled: true)
        addButton.onPress = { [weak self] in self?.onAction?(.add) }

        errorField.identifier = NSUserInterfaceItemIdentifier(McpServersID.error)
        errorField.font = Theme.Font.ui(Theme.Sheet.problemSize)
        errorField.textColor = Theme.Color.del
        errorField.isSelectable = false

        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.setContentHuggingPriority(.init(1), for: .vertical)
        scroll.setContentCompressionResistancePriority(.init(1), for: .vertical)

        cancelButton.identifier = NSUserInterfaceItemIdentifier(McpServersID.cancel)
        cancelButton.show(title: "Cancel", style: .normal, enabled: true)
        cancelButton.onPress = { [weak self] in self?.onAction?(.cancel) }
        saveButton.identifier = NSUserInterfaceItemIdentifier(McpServersID.save)
        saveButton.onPress = { [weak self] in self?.save() }

        headerRow.orientation = .horizontal
        headerRow.spacing = Theme.Sheet.buttonGap
        headerRow.alignment = .centerY
        headerRow.addArrangedSubview(titleField)
        headerRow.addArrangedSubview(addButton)

        buttonRow.orientation = .horizontal
        buttonRow.spacing = Theme.Sheet.buttonGap
        buttonRow.alignment = .centerY
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        buttonRow.addArrangedSubview(spacer)
        buttonRow.addArrangedSubview(cancelButton)
        buttonRow.addArrangedSubview(saveButton)

        let outer = NSStackView(views: [])
        outer.orientation = .vertical
        outer.spacing = Theme.Sheet.gap
        outer.alignment = .leading
        outer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(outer)
        NSLayoutConstraint.activate([
            outer.topAnchor.constraint(equalTo: topAnchor, constant: pad),
            outer.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -pad),
            outer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: pad),
            outer.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -pad),
        ])
        for view in [headerRow, errorField, scroll, buttonRow] {
            outer.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: outer.widthAnchor).isActive = true
        }
    }

    // MARK: Building the content

    private func rebuild() {
        let form = formCopy
        titleField.stringValue = form.map { $0.isNew ? "Add a server" : "Edit \($0.name)" } ?? "MCP servers"
        addButton.isHidden = form != nil
        buttonRow.isHidden = form == nil
        errorField.stringValue = stored.error
        errorField.isHidden = stored.error.isEmpty

        nameField = nil
        commandField = nil
        envView = nil
        urlField = nil
        headerNameField = nil
        secretFields = [:]
        enabledBox = nil
        onInPopup = nil
        problemsField = nil

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.translatesAutoresizingMaskIntoConstraints = false
        let document = FlippedView()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)
        scroll.documentView = document
        let clip = scroll.contentView
        NSLayoutConstraint.activate([
            document.topAnchor.constraint(equalTo: clip.topAnchor),
            document.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            document.widthAnchor.constraint(equalTo: clip.widthAnchor),
            stack.topAnchor.constraint(equalTo: document.topAnchor),
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor),
        ])

        if let form {
            buildForm(form, into: stack)
            builtSignature = signature()
            refreshProblems()
        } else {
            buildList(into: stack)
            builtSignature = ""
        }
        needsLayout = true
    }

    private func signature() -> String {
        guard let form = formCopy else { return "" }
        let organizations = stored.organizations.map { "\($0.organizationID):\($0.name)" }
        return [
            form.serverID, "\(form.isNew)", "\(form.transport)", "\(form.auth)", form.envNames.joined(separator: ","),
            form.secretsSet.joined(separator: ","), replacing.sorted().joined(separator: ","), organizations.joined(separator: ","),
        ].joined(separator: "|")
    }

    private func add(_ view: NSView, to stack: NSStackView) {
        stack.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    // MARK: The list

    private func buildList(into stack: NSStackView) {
        stack.spacing = 0
        let rows = stored.rows
        if !rows.contains(where: { $0.serverID == confirming }) { confirming = nil }
        for (index, row) in rows.enumerated() {
            add(listRow(row), to: stack)
            if index < rows.count - 1 { add(line(), to: stack) }
        }
    }

    private func line() -> NSView {
        let view = shellLine()
        view.translatesAutoresizingMaskIntoConstraints = false
        view.heightAnchor.constraint(equalToConstant: 1).isActive = true
        return view
    }

    private func label(_ text: String, size: CGFloat, color: NSColor, mono: Bool = false, weight: NSFont.Weight = .regular, id: String? = nil) -> NSTextField {
        let field = shellLabel(text, font: mono ? Theme.Font.mono(size, weight) : Theme.Font.ui(size, weight), color: color)
        if let id { field.identifier = NSUserInterfaceItemIdentifier(id) }
        return field
    }

    private func listRow(_ row: McpServerRow) -> NSView {
        let id = row.serverID
        let pad = Theme.Sheet.fieldPaddingX
        let box = NSStackView()
        box.identifier = NSUserInterfaceItemIdentifier(McpServersID.row(id))
        box.orientation = .vertical
        box.alignment = .leading
        box.spacing = Theme.Sheet.rowLineGap + 2
        box.edgeInsets = NSEdgeInsets(top: pad, left: 0, bottom: pad, right: 0)

        let dot = McpDot(color: dotColor(row.dot))
        dot.identifier = NSUserInterfaceItemIdentifier(McpServersID.dot(id))
        let name = label(row.name, size: Theme.Sheet.textSize, color: Theme.Color.text, weight: .semibold, id: McpServersID.name(id))
        let detail = label(row.detail, size: Theme.Sheet.metaSize, color: Theme.Color.mute, mono: true, id: McpServersID.detail(id))
        detail.lineBreakMode = .byTruncatingMiddle
        detail.setContentHuggingPriority(.init(1), for: .horizontal)
        detail.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        name.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)

        let top = NSStackView(views: [dot, name, detail])
        top.orientation = .horizontal
        top.alignment = .centerY
        top.spacing = Theme.Sheet.buttonGap

        func button(_ title: String, _ buttonID: String, _ action: @escaping @MainActor () -> Void) -> McpButton {
            let button = McpButton()
            button.identifier = NSUserInterfaceItemIdentifier(buttonID)
            button.show(title: title, style: .normal, enabled: true)
            button.onPress = action
            return button
        }
        let confirm = confirmRow(row)
        top.addArrangedSubview(button("Edit", McpServersID.edit(id)) { [weak self] in self?.onAction?(.edit(serverID: id)) })
        top.addArrangedSubview(button("Remove", McpServersID.remove(id)) { [weak self] in
            self?.confirming = id
            confirm.isHidden = false
        })
        top.addArrangedSubview(button("Reconnect", McpServersID.reconnect(id)) { [weak self] in self?.onAction?(.reconnect(serverID: id)) })
        if row.canLogIn {
            top.addArrangedSubview(button("Log in", McpServersID.logIn(id)) { [weak self] in self?.onAction?(.logIn(serverID: id)) })
        }
        box.addArrangedSubview(top)
        top.widthAnchor.constraint(equalTo: box.widthAnchor).isActive = true

        let info = NSStackView()
        info.orientation = .horizontal
        info.alignment = .firstBaseline
        info.spacing = Theme.Sheet.buttonGap
        info.addArrangedSubview(label(row.stateText, size: Theme.Sheet.metaSize, color: Theme.Color.soft, id: McpServersID.state(id)))
        // The text of a login state is its error too: one line is enough.
        if !row.error.isEmpty && row.error != row.stateText {
            let error = label(row.error, size: Theme.Sheet.metaSize, color: Theme.Color.del, id: McpServersID.rowError(id))
            error.setContentCompressionResistancePriority(.init(1), for: .horizontal)
            info.addArrangedSubview(error)
        }
        box.addArrangedSubview(info)
        box.addArrangedSubview(confirm)
        confirm.widthAnchor.constraint(equalTo: box.widthAnchor).isActive = true
        return box
    }

    /// "Remove <name>?" with its two buttons. Hidden until "Remove" of the row.
    private func confirmRow(_ row: McpServerRow) -> NSStackView {
        let id = row.serverID
        let text = label(
            "Remove \(row.name)? Its tools, their settings and its secrets go.", size: Theme.Sheet.textSize, color: Theme.Color.body,
            id: McpServersID.confirmText(id))
        text.setContentHuggingPriority(.init(1), for: .horizontal)
        text.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        let remove = McpButton()
        remove.identifier = NSUserInterfaceItemIdentifier(McpServersID.confirmRemove(id))
        remove.show(title: "Remove", style: .destructive, enabled: true)
        let keep = McpButton()
        keep.identifier = NSUserInterfaceItemIdentifier(McpServersID.keep(id))
        keep.show(title: "Keep", style: .normal, enabled: true)
        let stack = NSStackView(views: [text, keep, remove])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = Theme.Sheet.buttonGap
        stack.isHidden = confirming != id
        remove.onPress = { [weak self, weak stack] in
            self?.confirming = nil
            stack?.isHidden = true
            self?.onAction?(.remove(serverID: id))
        }
        keep.onPress = { [weak self, weak stack] in
            self?.confirming = nil
            stack?.isHidden = true
        }
        return stack
    }

    private func dotColor(_ dot: ToolsDot) -> NSColor {
        switch dot {
        case .ok: Theme.Color.add
        case .warn: Theme.Color.amber
        case .del: Theme.Color.del
        case .faint: Theme.Color.faint
        }
    }

    // MARK: The form

    private func buildForm(_ form: McpServerForm, into stack: NSStackView) {
        stack.spacing = Theme.Sheet.gap

        let name = textField(form.name, id: McpServersID.formName)
        nameField = name
        add(labeled("Name", name), to: stack)

        let transport = popup(id: McpServersID.formTransport, items: [("STDIO", PWMcpTransport.stdio), ("HTTP", PWMcpTransport.http)], selected: form.transport)
        transport.isEnabled = form.isNew
        transport.target = self
        transport.action = #selector(transportChanged(_:))
        add(labeled("Transport", transport), to: stack)

        switch form.transport {
        case .stdio:
            let command = textField(form.commandLine, id: McpServersID.formCommand, mono: true)
            commandField = command
            add(labeled("Command", command), to: stack)

            let env = envTextView(form.envNames.joined(separator: "\n"))
            add(labeled("Environment names, one per line", env), to: stack)
            for name in form.envNames where !name.isEmpty {
                add(secretRow(slot: "env:\(name)", title: name, form: form, mono: true), to: stack)
            }
        case .http:
            let url = textField(form.url, id: McpServersID.formURL, mono: true)
            urlField = url
            add(labeled("URL", url), to: stack)

            let auth = popup(
                id: McpServersID.formAuth, items: [("None", PWMcpAuth.none), ("Header", PWMcpAuth.header), ("OAuth", PWMcpAuth.oauth)], selected: form.auth)
            auth.target = self
            auth.action = #selector(authChanged(_:))
            add(labeled("Login", auth), to: stack)
            if form.auth == .header {
                let header = textField(form.headerName, id: McpServersID.formHeaderName, mono: true)
                headerNameField = header
                add(labeled("Header name", header), to: stack)
                add(secretRow(slot: "header", title: "Header value", form: form, mono: false), to: stack)
            }
        default:
            break
        }

        if form.isNew {
            let items = stored.organizations.map { ($0.name, $0.organizationID) }
            let picker = popup(id: McpServersID.formOnIn, items: items, selected: form.onIn)
            picker.target = self
            picker.action = #selector(fieldsChanged)
            onInPopup = picker
            add(labeled("On in", picker), to: stack)
        }

        let enabled = NSButton(checkboxWithTitle: "On", target: self, action: #selector(fieldsChanged))
        enabled.identifier = NSUserInterfaceItemIdentifier(McpServersID.formEnabled)
        enabled.state = form.enabled ? .on : .off
        enabled.attributedTitle = NSAttributedString(
            string: "On", attributes: [.font: Theme.Font.ui(Theme.Sheet.textSize), .foregroundColor: Theme.Color.text])
        enabled.appearance = NSAppearance(named: .darkAqua)
        enabledBox = enabled
        add(enabled, to: stack)

        let problems = NSTextField(wrappingLabelWithString: "")
        problems.identifier = NSUserInterfaceItemIdentifier(McpServersID.formProblems)
        problems.font = Theme.Font.ui(Theme.Sheet.problemSize)
        problems.textColor = Theme.Color.del
        problems.isSelectable = false
        problemsField = problems
        add(problems, to: stack)
    }

    private func labeled(_ title: String, _ view: NSView) -> NSView {
        let caption = label(title, size: Theme.Sheet.textSize, color: Theme.Color.soft)
        let stack = NSStackView(views: [caption, view])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = Theme.Sheet.labelGap
        view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        return stack
    }

    private func textField(_ value: String, id: String, mono: Bool = false) -> NSTextField {
        let field = NSTextField()
        field.cell = McpFieldCell(textCell: value)
        style(field, id: id, mono: mono)
        field.stringValue = value
        return field
    }

    private func style(_ field: NSTextField, id: String, mono: Bool) {
        field.identifier = NSUserInterfaceItemIdentifier(id)
        field.isEditable = true
        field.isSelectable = true
        field.isBordered = false
        field.drawsBackground = true
        field.backgroundColor = Theme.Color.raised
        field.textColor = Theme.Color.text
        field.font = mono ? Theme.Font.mono(Theme.Sheet.textSize) : Theme.Font.ui(Theme.Sheet.textSize)
        field.focusRingType = .none
        field.wantsLayer = true
        field.layer?.cornerRadius = Theme.Sheet.fieldRadius
        field.delegate = self
        field.target = self
        field.action = #selector(fieldsChanged)
        field.translatesAutoresizingMaskIntoConstraints = false
        field.heightAnchor.constraint(equalToConstant: Theme.Sheet.fieldHeight).isActive = true
    }

    private func popup<Value>(id: String, items: [(String, Value)], selected: Value) -> NSPopUpButton where Value: Equatable {
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.identifier = NSUserInterfaceItemIdentifier(id)
        popup.font = Theme.Font.ui(Theme.Sheet.textSize)
        popup.appearance = NSAppearance(named: .darkAqua)
        for (title, value) in items {
            popup.addItem(withTitle: title)
            popup.lastItem?.representedObject = value
        }
        if let index = items.firstIndex(where: { $0.1 == selected }) { popup.selectItem(at: index) }
        popup.translatesAutoresizingMaskIntoConstraints = false
        popup.heightAnchor.constraint(equalToConstant: Theme.Sheet.fieldHeight).isActive = true
        return popup
    }

    private func envTextView(_ value: String) -> NSView {
        let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 72))
        text.identifier = NSUserInterfaceItemIdentifier(McpServersID.formEnvNames)
        text.string = value
        text.isRichText = false
        text.drawsBackground = true
        text.backgroundColor = Theme.Color.raised
        text.textColor = Theme.Color.text
        text.insertionPointColor = Theme.Color.text
        text.font = Theme.Font.mono(Theme.Sheet.textSize)
        text.textContainerInset = NSSize(width: Theme.Sheet.fieldPaddingX - 5, height: 6)
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        text.isAutomaticTextReplacementEnabled = false
        text.isVerticallyResizable = true
        text.isHorizontallyResizable = false
        text.minSize = NSSize(width: 0, height: 72)
        text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        text.autoresizingMask = [.width]
        text.textContainer?.widthTracksTextView = true
        text.delegate = self
        envView = text

        let frame = NSScrollView()
        frame.documentView = text
        frame.drawsBackground = true
        frame.backgroundColor = Theme.Color.raised
        frame.borderType = .noBorder
        frame.hasVerticalScroller = true
        frame.scrollerStyle = .overlay
        frame.autohidesScrollers = true
        frame.wantsLayer = true
        frame.layer?.cornerRadius = Theme.Sheet.fieldRadius
        frame.translatesAutoresizingMaskIntoConstraints = false
        frame.heightAnchor.constraint(equalToConstant: 72).isActive = true
        return frame
    }

    /// One slot: its secure field, or "Set" and "Replace" when the host holds
    /// a value and "Replace" was not pressed. A value is never shown.
    private func secretRow(slot: String, title: String, form: McpServerForm, mono: Bool) -> NSView {
        let content: NSView
        if form.secretsSet.contains(slot) && !replacing.contains(slot) {
            let set = label("Set", size: Theme.Sheet.textSize, color: Theme.Color.soft, id: McpServersID.secretSet(slot))
            let replace = McpButton()
            replace.identifier = NSUserInterfaceItemIdentifier(McpServersID.replace(slot))
            replace.show(title: "Replace", style: .normal, enabled: true)
            replace.onPress = { [weak self] in
                guard let self else { return }
                self.readFields()
                self.replacing.insert(slot)
                self.rebuild()
            }
            let stack = NSStackView(views: [set, replace])
            stack.orientation = .horizontal
            stack.alignment = .centerY
            stack.spacing = Theme.Sheet.buttonGap
            content = stack
        } else {
            let field = NSSecureTextField()
            field.cell = McpSecureCell(textCell: "")
            style(field, id: McpServersID.secret(slot), mono: false)
            field.placeholderString = "Value"
            field.stringValue = form.typedSecrets[slot] ?? ""
            secretFields[slot] = field
            content = field
        }
        let caption = label(title, size: Theme.Sheet.metaSize, color: Theme.Color.mute, mono: mono)
        let stack = NSStackView(views: [caption, content])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = Theme.Sheet.labelGap
        if content is NSTextField { content.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        return stack
    }

    // MARK: What the owner types

    /// Takes every field into the copy of the form.
    private func readFields() {
        guard var form = formCopy else { return }
        if let nameField { form.name = nameField.stringValue }
        if let commandField { form.commandLine = commandField.stringValue }
        if let envView {
            form.envNames = envView.string.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        if let urlField { form.url = urlField.stringValue }
        if let headerNameField { form.headerName = headerNameField.stringValue }
        if let enabledBox { form.enabled = enabledBox.state == .on }
        if let onInPopup, let id = onInPopup.selectedItem?.representedObject as? String { form.onIn = id }
        form.typedSecrets = secretFields.compactMapValues { $0.stringValue.isEmpty ? nil : $0.stringValue }
        formCopy = form
    }

    @objc private func fieldsChanged() {
        readFields()
        refreshProblems()
    }

    public func controlTextDidChange(_ obj: Notification) {
        fieldsChanged()
    }

    public func textDidChange(_ notification: Notification) {
        fieldsChanged()
    }

    /// New environment names need their secret rows.
    public func textDidEndEditing(_ notification: Notification) {
        readFields()
        if signature() != builtSignature { rebuild() }
    }

    @objc private func transportChanged(_ sender: NSPopUpButton) {
        readFields()
        if let transport = sender.selectedItem?.representedObject as? PWMcpTransport { formCopy?.transport = transport }
        rebuild()
    }

    @objc private func authChanged(_ sender: NSPopUpButton) {
        readFields()
        if let auth = sender.selectedItem?.representedObject as? PWMcpAuth { formCopy?.auth = auth }
        rebuild()
    }

    private func refreshProblems() {
        let problems = formCopy?.validate() ?? []
        problemsField?.stringValue = problems.joined(separator: "\n")
        problemsField?.isHidden = problems.isEmpty
        saveButton.show(title: "Save", style: .main, enabled: formCopy != nil && problems.isEmpty)
    }

    private func save() {
        readFields()
        guard let form = formCopy, form.validate().isEmpty else { return }
        onAction?(.upsert(form.server()))
        if form.isNew {
            for organization in stored.organizations where organization.organizationID != form.onIn {
                onAction?(.setToolState(organizationID: organization.organizationID, key: "server:\(form.name)", state: .off))
            }
        }
        for slot in form.typedSecrets.keys.sorted() {
            guard let value = form.typedSecrets[slot], !value.isEmpty else { continue }
            onAction?(.setSecret(serverID: form.serverID, slot: slot, value: value))
        }
        // The values are sent: no field and no copy keeps one.
        for field in secretFields.values { field.stringValue = "" }
        formCopy?.typedSecrets = [:]
        replacing = []
        rebuild()
    }
}

// MARK: Parts

/// A button of the sheet in the look of `Theme.Sheet`. It reports a press
/// through `onPress` and has the width of its title.
@MainActor
private final class McpButton: NSButton {
    enum Style { case main, destructive, normal }

    var onPress: (@MainActor () -> Void)?

    init() {
        super.init(frame: .zero)
        isBordered = false
        setButtonType(.momentaryChange)
        focusRingType = .none
        wantsLayer = true
        layer?.cornerRadius = Theme.Sheet.buttonRadius
        target = self
        action = #selector(fire)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("McpButton is made in code")
    }

    func show(title: String, style: Style, enabled: Bool) {
        self.title = title
        isEnabled = enabled
        let background: NSColor
        let foreground: NSColor
        switch style {
        case .main:
            background = enabled ? Theme.Color.text : Theme.Color.raised
            foreground = enabled ? Theme.Color.bg : Theme.Color.mute
        case .destructive:
            background = enabled ? Theme.Color.del : Theme.Color.raised
            foreground = enabled ? Theme.Color.bg : Theme.Color.mute
        case .normal:
            background = Theme.Color.raised
            foreground = enabled ? Theme.Color.text : Theme.Color.mute
        }
        layer?.backgroundColor = background.cgColor
        attributedTitle = NSAttributedString(
            string: title, attributes: [.font: Theme.Font.ui(Theme.Sheet.buttonSize, .medium), .foregroundColor: foreground])
        invalidateIntrinsicContentSize()
    }

    override var intrinsicContentSize: NSSize {
        let width = ceil(attributedTitle.size().width) + Theme.Sheet.buttonPaddingX * 2
        return NSSize(width: width, height: Theme.Sheet.buttonHeight)
    }

    @objc private func fire() {
        onPress?()
    }
}

/// The state dot of a row.
@MainActor
private final class McpDot: NSView {
    init(color: NSColor) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = color.cgColor
        layer?.cornerRadius = Theme.Metric.railDot / 2
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: Theme.Metric.railDot).isActive = true
        heightAnchor.constraint(equalToConstant: Theme.Metric.railDot).isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("McpDot is made in code")
    }
}

/// The text of a field starts `fieldPaddingX` from its edge and sits in the
/// middle of its height, also while it is edited.
private func mcpFieldRect(_ rect: NSRect, font: NSFont?) -> NSRect {
    let lineHeight = ceil(((font ?? Theme.Font.ui(Theme.Sheet.textSize)).boundingRectForFont).height)
    let vertical = max(0, (rect.height - lineHeight) / 2)
    return rect.insetBy(dx: Theme.Sheet.fieldPaddingX, dy: vertical)
}

private final class McpFieldCell: NSTextFieldCell {
    override func drawingRect(forBounds rect: NSRect) -> NSRect {
        mcpFieldRect(rect, font: font)
    }
}

private final class McpSecureCell: NSSecureTextFieldCell {
    override func drawingRect(forBounds rect: NSRect) -> NSRect {
        mcpFieldRect(rect, font: font)
    }
}
