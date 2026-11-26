import AppKit
import PitwallKit
import SwiftUI

// Card A948. The three forms of the Agents page, each a state that the page
// draws and a test drives, with the rules of the cards they come from:
// - an agent's (card A40, `AgentDraft`): the whole draft goes out at each
//   change, a new model never undoes what was typed;
// - an MCP server's (card A403, `McpServerForm`): the form keeps its own
//   copy while it is open, a typed secret leaves only in `.setSecret` at
//   "Save" and is then emptied, "Remove" asks first;
// - a sub-agent's (card A405, `SubAgentForm`): a prompt that arrives is
//   taken, the rest that was typed stays, an unread prompt is never saved.

// MARK: - An agent

/// The form of an entry of "Installed".
@MainActor
final class AgentFormState: ObservableObject {
    /// The draft as the fields show it now.
    @Published private(set) var draft: AgentDraft
    @Published private(set) var model: AgentEditModel
    /// The name of the entry when its form opened, for its title.
    let openedName: String
    private let send: @MainActor (AgentEditAction) -> Void

    init(model: AgentEditModel, send: @escaping @MainActor (AgentEditAction) -> Void) {
        self.model = model
        draft = model.draft
        openedName = model.draft.name
        self.send = send
    }

    /// A new model of the same form: its state (saving, the refusal). What was typed stays.
    func take(_ model: AgentEditModel) {
        self.model = model
    }

    /// A field changed by the hand of the owner: the whole new draft goes out.
    func change(_ edit: (inout AgentDraft) -> Void) {
        var next = draft
        edit(&next)
        guard next != draft else { return }
        draft = next
        send(.changed(next))
    }

    var title: String { model.isNew ? "Add an agent" : "Edit \(openedName)" }

    /// The kinds a new entry can have (CONTRACTS-5.md 18.4).
    static let newKinds: [PWAgentKind] = [.acp, .codex]

    /// A new entry chooses its kind; the kind of an entry that exists never changes.
    var kindChoices: [ThemeChoice]? {
        guard model.isNew else { return nil }
        return Self.newKinds.map { kind in
            var agent = PWAgent()
            agent.kind = kind
            return ThemeChoice(value: AgentKinds.id(kind), label: AgentRegistry.kindText(agent))
        }
    }

    var kindText: String {
        var agent = PWAgent()
        agent.kind = draft.kind
        agent.flavor = draft.flavor
        return AgentRegistry.kindText(agent)
    }

    static let commandNote = "The program and its first arguments, split by spaces. The host finds the program in its PATH."
    static let variablesNote = "One variable on each line: NAME=value. Never put a key or a password here. A variable is stored as it is."
    static let providerNote = "The address and the key of a provider live in the agent's own setup. Bastion stores neither."
    static let providerHint = "The ID in the agent's own config, for example local"
    static let modelsHint = "Model names, split by commas. The first is the default."

    var showsProvider: Bool { draft.canHaveProvider }
    /// "Log in…" of the provider, for an entry that exists (18.5).
    var showsLogIn: Bool { draft.canHaveProvider && !model.isNew }
    /// The host's refusal, else the first problem of the draft.
    var problem: String { model.error.isEmpty ? draft.problems.first ?? "" : model.error }
    var canSave: Bool { draft.problems.isEmpty && !model.isSaving }
    var saveTitle: String { model.isSaving ? "Saving…" : "Save" }

    func save() {
        guard canSave else { return }
        send(.save(draft))
    }

    func logIn() {
        guard showsLogIn else { return }
        send(.logIn)
    }

    func cancel() {
        send(.cancel)
    }

    func binding(_ path: WritableKeyPath<AgentDraft, String>) -> Binding<String> {
        Binding(get: { self.draft[keyPath: path] }, set: { value in self.change { $0[keyPath: path] = value } })
    }
}

struct AgentFormView: View {
    @ObservedObject var state: AgentFormState
    let tokens: StyleTokens

    var body: some View {
        AgentsFormFrame(title: state.title, problem: state.problem, tokens: tokens) {
            AgentsFormRow(label: "Name", tokens: tokens) {
                AgentsTextField(text: state.binding(\.name), label: "Name", tokens: tokens)
            }
            AgentsFormRow(label: "Kind", tokens: tokens) {
                if let choices = state.kindChoices {
                    SegmentedControl(choices: choices, value: AgentKinds.id(state.draft.kind), label: "Kind", tokens: tokens) { value in
                        state.change { $0.kind = AgentKinds.of(id: value)?.kind ?? .acp }
                    }
                } else {
                    Text(state.kindText).foregroundStyle(Color(tokens.soft)).text(tokens, AgentsMetrics.fieldFont)
                        .frame(width: AgentsMetrics.fieldWidth, height: AgentsMetrics.fieldHeight, alignment: .leading)
                }
            }
            AgentsFormRow(label: "Command", note: AgentFormState.commandNote, tokens: tokens) {
                AgentsTextField(text: state.binding(\.command), label: "Command", mono: true, tokens: tokens)
            }
            AgentsFormRow(label: "Variables", note: AgentFormState.variablesNote, warns: true, tokens: tokens) {
                AgentsTextArea(text: state.binding(\.variables), label: "Variables", tokens: tokens)
            }
            if state.showsProvider {
                AgentsFormRow(label: "Model provider", note: AgentFormState.providerNote, tokens: tokens) {
                    VStack(alignment: .trailing, spacing: AgentsMetrics.buttonSpacing) {
                        AgentsTextField(text: state.binding(\.provider), label: "Model provider", placeholder: AgentFormState.providerHint, tokens: tokens)
                        if state.showsLogIn {
                            AgentsButton(title: "Log in…", small: true, tokens: tokens) { state.logIn() }
                        }
                    }
                }
                AgentsFormRow(label: "Models", tokens: tokens) {
                    AgentsTextField(text: state.binding(\.models), label: "Models", placeholder: AgentFormState.modelsHint, tokens: tokens)
                }
            }
        } leading: {
            EmptyView()
        } trailing: {
            AgentsButton(title: "Cancel", tokens: tokens) { state.cancel() }
            AgentsButton(title: state.saveTitle, kind: .main, isEnabled: state.canSave, tokens: tokens) { state.save() }
        }
    }
}

// MARK: - The MCP servers

/// The MCP servers of a host: the list with its confirmations, and the copy of the form that is open.
@MainActor
final class McpServersState: ObservableObject {
    @Published private(set) var model: McpServersModel
    /// The form that the owner types in. `nil`: none is open.
    @Published private(set) var form: McpServerForm?
    /// The environment names as typed, one on each line.
    @Published private(set) var envText = ""
    /// The slots whose "Replace" was pressed.
    @Published private(set) var replacing: Set<String> = []
    /// The server whose "Remove" asks for its confirmation.
    @Published private(set) var confirming: String?
    /// Where its actions go. The page's feed sets its own once it is made.
    var sender: @MainActor (McpServersAction) -> Void

    private func send(_ action: McpServersAction) {
        sender(action)
    }

    init(model: McpServersModel, send: @escaping @MainActor (McpServersAction) -> Void) {
        self.model = model
        sender = send
        take(model)
    }

    /// A new model: a form of another server replaces the copy; the same one keeps what was typed and takes
    /// its new `secretsSet`.
    func take(_ model: McpServersModel) {
        self.model = model
        if let next = model.form {
            if form?.serverID != next.serverID {
                form = next
                envText = next.envNames.joined(separator: "\n")
                replacing = []
            } else {
                form?.secretsSet = next.secretsSet
            }
        } else {
            form = nil
            replacing = []
        }
        if let confirming, !model.rows.contains(where: { $0.serverID == confirming }) { self.confirming = nil }
    }

    // The list.

    var rows: [McpServerRow] { model.rows }

    func add() { send(.add) }
    func edit(_ serverID: String) { send(.edit(serverID: serverID)) }
    func reconnect(_ serverID: String) { send(.reconnect(serverID: serverID)) }

    /// "Log in", only for a server that logs in with OAuth.
    func logIn(_ serverID: String) {
        guard rows.first(where: { $0.serverID == serverID })?.canLogIn == true else { return }
        send(.logIn(serverID: serverID))
    }

    /// "Remove" asks first, in its row.
    func askRemove(_ serverID: String) { confirming = serverID }
    func keep() { confirming = nil }

    func confirmRemove(_ serverID: String) {
        guard confirming == serverID else { return }
        confirming = nil
        send(.remove(serverID: serverID))
    }

    static func confirmText(_ name: String) -> String { "Remove \(name)? Its tools, their settings and its secrets go." }

    // The form.

    var title: String { form.map { $0.isNew ? "Add a server" : "Edit \($0.name)" } ?? "" }
    var problems: [String] { form?.validate() ?? [] }
    var canSave: Bool { form != nil && problems.isEmpty }
    /// "On in", only for a new server.
    var showsOnIn: Bool { form?.isNew == true }

    /// A change of the form. A secret whose slot went (its environment name, the header) goes with it: it is
    /// never sent (card A948b).
    func change(_ edit: (inout McpServerForm) -> Void) {
        guard var next = form else { return }
        edit(&next)
        let slots = Set(Self.slots(of: next).map(\.slot))
        next.typedSecrets = next.typedSecrets.filter { slots.contains($0.key) }
        form = next
    }

    func binding(_ path: WritableKeyPath<McpServerForm, String>) -> Binding<String> {
        Binding(get: { self.form?[keyPath: path] ?? "" }, set: { value in self.change { $0[keyPath: path] = value } })
    }

    /// The environment names as typed: each line, trimmed, the empty ones left out.
    func typeEnvNames(_ text: String) {
        envText = text
        change { $0.envNames = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
    }

    /// The secrets of the form: one for each environment name of STDIO, the header's for HTTP with `HEADER`.
    var secretSlots: [(slot: String, title: String, mono: Bool)] {
        form.map(Self.slots(of:)) ?? []
    }

    static func slots(of form: McpServerForm) -> [(slot: String, title: String, mono: Bool)] {
        switch form.transport {
        case .stdio: return form.envNames.map { ("env:\($0)", $0, true) }
        case .http: return form.auth == .header ? [("header", "Header value", false)] : []
        default: return []
        }
    }

    /// The host holds a value for the slot and "Replace" was not pressed: "Set", never a value.
    func isSet(_ slot: String) -> Bool {
        (form?.secretsSet.contains(slot) ?? false) && !replacing.contains(slot)
    }

    func replace(_ slot: String) { replacing.insert(slot) }

    func typeSecret(_ slot: String, _ value: String) {
        change { $0.typedSecrets[slot] = value.isEmpty ? nil : value }
    }

    func secretBinding(_ slot: String) -> Binding<String> {
        Binding(get: { self.form?.typedSecrets[slot] ?? "" }, set: { self.typeSecret(slot, $0) })
    }

    /// "Save": the server, for a new one its state off in every other organization (6.1), then each typed
    /// secret; then no field and no copy keeps a value.
    func save() {
        guard let form, form.validate().isEmpty else { return }
        send(.upsert(form.server()))
        if form.isNew {
            for organization in model.organizations where organization.organizationID != form.onIn {
                send(.setToolState(organizationID: organization.organizationID, key: "server:\(form.name)", state: .off))
            }
        }
        // Only the slots of the form now (card A948b).
        for slot in Self.slots(of: form).map(\.slot).sorted() {
            guard let value = form.typedSecrets[slot], !value.isEmpty else { continue }
            send(.setSecret(serverID: form.serverID, slot: slot, value: value, seenTarget: form.target(of: slot)))
        }
        self.form?.typedSecrets = [:]
        replacing = []
    }

    /// The Settings window closes (card A948b): the copy of the form and every typed secret go now, before the
    /// form's cancel comes back from the app.
    func discard() {
        form = nil
        envText = ""
        replacing = []
        confirming = nil
    }

    func cancel() { send(.cancel) }
}

struct McpServerFormView: View {
    @ObservedObject var state: McpServersState
    let tokens: StyleTokens

    var body: some View {
        if let form = state.form {
            AgentsFormFrame(title: state.title, problem: state.problems.joined(separator: "\n"), tokens: tokens) {
                AgentsFormRow(label: "Name", note: "1 to \(Limits.mcpServerNameMax) of a-z, 0-9 and -, the first a letter.", tokens: tokens) {
                    AgentsTextField(text: state.binding(\.name), label: "Name", mono: true, tokens: tokens)
                }
                AgentsFormRow(label: "Transport", tokens: tokens) {
                    if form.isNew {
                        SegmentedControl(
                            choices: [ThemeChoice(value: "stdio", label: "STDIO"), ThemeChoice(value: "http", label: "HTTP")],
                            value: form.transport == .http ? "http" : "stdio", label: "Transport", tokens: tokens
                        ) { value in state.change { $0.transport = value == "http" ? .http : .stdio } }
                    } else {
                        Text(form.transport == .http ? "HTTP" : "STDIO").foregroundStyle(Color(tokens.soft)).text(tokens, AgentsMetrics.fieldFont)
                            .frame(width: AgentsMetrics.fieldWidth, height: AgentsMetrics.fieldHeight, alignment: .leading)
                    }
                }
                switch form.transport {
                case .http:
                    AgentsFormRow(label: "URL", tokens: tokens) {
                        AgentsTextField(text: state.binding(\.url), label: "URL", placeholder: "https://", mono: true, tokens: tokens)
                    }
                    AgentsFormRow(label: "Login", tokens: tokens) {
                        SegmentedControl(
                            choices: [ThemeChoice(value: "none", label: "None"), ThemeChoice(value: "header", label: "Header"), ThemeChoice(value: "oauth", label: "OAuth")],
                            value: form.auth == .header ? "header" : form.auth == .oauth ? "oauth" : "none", label: "Login", tokens: tokens
                        ) { value in state.change { $0.auth = value == "header" ? .header : value == "oauth" ? .oauth : .none } }
                    }
                    if form.auth == .header {
                        AgentsFormRow(label: "Header name", tokens: tokens) {
                            AgentsTextField(text: state.binding(\.headerName), label: "Header name", mono: true, tokens: tokens)
                        }
                    }
                default:
                    AgentsFormRow(label: "Command", note: "The program and its arguments, as a shell splits them.", tokens: tokens) {
                        AgentsTextField(text: state.binding(\.commandLine), label: "Command", mono: true, tokens: tokens)
                    }
                    AgentsFormRow(label: "Environment names", note: "One on each line. Each gets a secret below.", tokens: tokens) {
                        AgentsTextArea(
                            text: Binding(get: { state.envText }, set: { state.typeEnvNames($0) }), label: "Environment names", lines: 3, tokens: tokens)
                    }
                }
                ForEach(state.secretSlots, id: \.slot) { secret in
                    McpSecretRow(state: state, slot: secret.slot, title: secret.title, mono: secret.mono, tokens: tokens)
                }
                if state.showsOnIn {
                    AgentsFormRow(label: "On in", note: "Off in the other organizations until you turn it on there.", tokens: tokens) {
                        MenuField(
                            choices: state.model.organizations.map { ThemeChoice(value: $0.organizationID, label: $0.name) }, value: form.onIn,
                            label: "On in", tokens: tokens
                        ) { value in state.change { $0.onIn = value } }
                    }
                }
                AgentsFormRow(label: "On", tokens: tokens) {
                    SettingsSwitch(on: form.enabled, label: "On") { on in state.change { $0.enabled = on } }
                        .frame(height: AgentsMetrics.fieldHeight)
                }
            } leading: {
                EmptyView()
            } trailing: {
                AgentsButton(title: "Cancel", tokens: tokens) { state.cancel() }
                AgentsButton(title: "Save", kind: .main, isEnabled: state.canSave, tokens: tokens) { state.save() }
            }
        }
    }
}

/// One secret of the form: its field, or "Set" and "Replace" when the host holds a value. A value is never shown.
private struct McpSecretRow: View {
    @ObservedObject var state: McpServersState
    let slot: String
    let title: String
    let mono: Bool
    let tokens: StyleTokens

    var body: some View {
        HStack(alignment: .center, spacing: SettingsMetrics.rowSpacing) {
            Text(title)
                .foregroundStyle(Color(tokens.text))
                .font(mono ? tokens.mono(AgentsMetrics.monoFont) : tokens.ui(SettingsMetrics.labelFont))
                .frame(maxWidth: .infinity, alignment: .leading)
            if state.isSet(slot) {
                HStack(spacing: AgentsMetrics.buttonSpacing) {
                    Text("Set").foregroundStyle(Color(tokens.soft)).text(tokens, AgentsMetrics.fieldFont)
                    Spacer(minLength: 0)
                    AgentsButton(title: "Replace", small: true, tokens: tokens) { state.replace(slot) }
                }
                .frame(width: AgentsMetrics.fieldWidth)
            } else {
                AgentsSecureField(text: state.secretBinding(slot), label: "The secret \(title)", tokens: tokens)
            }
        }
        .padding(.vertical, AgentsMetrics.formRowPadding)
    }
}

// MARK: - The sub-agents

/// The sub-agents of one organization: the list, and the copy of the form that is open.
@MainActor
final class SubAgentsState: ObservableObject {
    @Published private(set) var model: SubAgentsModel
    @Published private(set) var form: SubAgentForm?
    /// Where its actions go. The page's feed sets its own once it is made.
    var sender: @MainActor (SubAgentsAction) -> Void

    private func send(_ action: SubAgentsAction) {
        sender(action)
    }

    init(model: SubAgentsModel, send: @escaping @MainActor (SubAgentsAction) -> Void) {
        self.model = model
        sender = send
        take(model)
    }

    /// A new model: a form of another sub-agent replaces the copy; the same one takes a prompt that arrived and
    /// keeps the rest that was typed.
    func take(_ model: SubAgentsModel) {
        self.model = model
        guard let next = model.form else {
            form = nil
            return
        }
        if form?.subagentID != next.subagentID {
            form = next
        } else if form?.promptLoaded == false, next.promptLoaded {
            form?.prompt = next.prompt
            form?.promptLoaded = true
        }
    }

    /// One sub-agent of the list: the web's row.
    struct Entry: Equatable, Identifiable {
        let id: String
        let name: String
        let description: String
        /// "Claude, opus"; with no model, "the chat's model".
        let aside: String
    }

    /// The sub-agents of the organization, Claude's then OpenCode's, each by name.
    var entries: [Entry] { Self.entries(of: model) }

    static func entries(of model: SubAgentsModel) -> [Entry] {
        let own = model.subagents.filter { $0.organizationID == model.organizationID }
        return [("claude", "Claude"), ("opencode", "OpenCode")].flatMap { family, title in
            own.filter { $0.family == family }.sorted { $0.name < $1.name }.map { subagent in
                Entry(
                    id: subagent.subagentID, name: subagent.name, description: subagent.description_p,
                    aside: "\(title), \(subagent.model.isEmpty ? "the chat's model" : subagent.model)")
            }
        }
    }

    func add() { send(.add) }
    func open(_ subagentID: String) { send(.read(subagentID: subagentID)) }

    var title: String { form.map { $0.isNew ? "Add a sub-agent" : "Edit \($0.name)" } ?? "" }
    var problems: [String] { form?.validate() ?? [] }
    var canSave: Bool { form != nil && problems.isEmpty }
    var showsRemove: Bool { form.map { !$0.isNew } ?? false }

    func change(_ edit: (inout SubAgentForm) -> Void) {
        guard var next = form else { return }
        edit(&next)
        form = next
    }

    func binding(_ path: WritableKeyPath<SubAgentForm, String>) -> Binding<String> {
        Binding(get: { self.form?[keyPath: path] ?? "" }, set: { value in self.change { $0[keyPath: path] = value } })
    }

    func save() {
        guard let form, form.validate().isEmpty else { return }
        send(.upsert(form.subagent()))
    }

    func remove() {
        guard let form, !form.isNew else { return }
        send(.remove(subagentID: form.subagentID))
    }

    func cancel() { send(.cancel) }
}

struct SubAgentFormView: View {
    @ObservedObject var state: SubAgentsState
    let tokens: StyleTokens

    var body: some View {
        if let form = state.form {
            AgentsFormFrame(title: state.title, problem: ([state.model.error].filter { !$0.isEmpty } + state.problems).joined(separator: "\n"), tokens: tokens) {
                AgentsFormRow(label: "Name", tokens: tokens) {
                    AgentsTextField(text: state.binding(\.name), label: "Name", mono: true, tokens: tokens)
                }
                AgentsFormRow(label: "Family", note: "Codex is not supported yet.", tokens: tokens) {
                    SegmentedControl(
                        choices: [ThemeChoice(value: "claude", label: "Claude"), ThemeChoice(value: "opencode", label: "OpenCode")], value: form.family,
                        label: "Family", tokens: tokens
                    ) { value in state.change { $0.family = value } }
                }
                AgentsFormRow(label: "Description", note: "When the agent hands it a task.", tokens: tokens) {
                    AgentsTextField(text: state.binding(\.description), label: "Description", tokens: tokens)
                }
                AgentsFormRow(label: "Prompt", tokens: tokens) {
                    AgentsTextArea(
                        text: state.binding(\.prompt), label: "Prompt", mono: false, lines: 5, isEnabled: form.promptLoaded,
                        placeholder: form.promptLoaded ? "" : "Reading the prompt…", tokens: tokens)
                }
                AgentsFormRow(label: "Model", note: "Empty: the model of the chat.", tokens: tokens) {
                    AgentsTextField(
                        text: state.binding(\.model), label: "Model", placeholder: form.family == "opencode" ? "provider/model" : "A model, as claude --model takes it",
                        mono: true, tokens: tokens)
                }
                AgentsFormRow(label: "Tools", note: "One name on each line. Empty: all tools.", tokens: tokens) {
                    AgentsTextArea(text: state.binding(\.toolsText), label: "Tools", lines: 3, tokens: tokens)
                }
            } leading: {
                if state.showsRemove {
                    AgentsButton(title: "Remove", kind: .destructive, tokens: tokens) { state.remove() }
                }
            } trailing: {
                AgentsButton(title: "Cancel", tokens: tokens) { state.cancel() }
                AgentsButton(title: "Save", kind: .main, isEnabled: state.canSave, tokens: tokens) { state.save() }
            }
        }
    }
}
