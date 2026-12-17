import BastionKit
import CryptoKit
import SwiftUI

/// A list from a chat describes one login and the effort choices of one model.
/// The ordinary host cache can still display names after that evidence expires.
struct ProjectModelSource: Equatable {
    let connection: ObjectIdentifier
    let visit: UUID?
    let agent: BNAgent
    let chatID: String?
    let created: UInt64?
    let account: String
    let model: String

    @MainActor init?(_ chat: ChatController, _ hostID: String, agent: BNAgent, chatID: String? = nil) {
        guard let link = chat.connection(hostID), chat.isReady(hostID) else { return nil }
        connection = ObjectIdentifier(link)
        visit = chat.part5.projectListVisit[hostID]
        self.agent = agent
        self.chatID = chatID
        if let chatID {
            let records = chat.work(ofHost: hostID)?.chats.filter { $0.chatID == chatID } ?? []
            guard records.count == 1, let record = records.first, record.agent == agent.agentID else { return nil }
            created = record.createdMs
            account = record.account
            model = record.model
        } else {
            created = nil
            account = AgentChoices.account(forNewChat: agent, accounts: [])
            model = ""
        }
    }
}

extension ChatController {
    func invalidateProjectModels(_ hostID: String) {
        part5.projectListVisit[hostID] = UUID()
        part5.projectLists[hostID] = nil
        chatSettings.objectWillChange.send()
    }

    func rememberModels(_ list: BNModelList, host: String, agent: String, source: ProjectModelSource?) {
        part5.agentLists.remember(list, host: host, agent: agent)
        part5.projectLists[host, default: [:]][agent] = source
        chatSettings.objectWillChange.send()
    }

    func projectChatChoice(_ workspaceID: String, on hostID: String) -> ProjectChatDefaults.Choice? {
        guard let app = projectDefaultsApp(), app.chat === self,
              let work = app.hosts[hostID]?.work, work.chief.home?.workspaceID != workspaceID,
              work.workspaces.count(where: { $0.workspaceID == workspaceID }) == 1,
              let workspace = work.workspaces.first(where: { $0.workspaceID == workspaceID }), workspace.state == .ready
        else { return nil }
        let ref = ProjectSettingsRef(hostID: hostID, projectID: workspace.projectID)
        return ProjectChatDefaults(ref, app: app)?.choice
    }
}

/// The same local preference key must survive a reconnect but not a change
/// of pairing, organization or project. A visible control pins the live visit too.
@MainActor
struct ProjectPreferenceScope: Equatable {
    let ref: ProjectSettingsRef
    let machine: LiveMachineTarget
    let organization: BNOrganization
    let epoch: UInt32
    let generation: Int
    let key: String

    init?(_ ref: ProjectSettingsRef, app: AppModel) {
        let id = ref.hostID
        guard let mac = LiveMachineTarget.resolve(id, in: app), !mac.welcome.isEmpty,
              let host = app.hosts[id], let epoch = host.state.epoch, let generation = app.dashboardGeneration(id),
              BastionID.isValid(ref.projectID), host.work.chief.home?.projectID != ref.projectID,
              host.work.projects.count(where: { $0.projectID == ref.projectID }) == 1,
              let project = host.work.projects.first(where: { $0.projectID == ref.projectID }),
              !project.chief, project.createdMs > 0, BastionID.isValid(project.organizationID),
              host.work.organizations.count(where: { $0.organizationID == project.organizationID }) == 1,
              let org = host.work.organizations.first(where: { $0.organizationID == project.organizationID }),
              org.createdMs > 0 else { return nil }
        self.ref = ref
        machine = mac
        organization = org
        self.epoch = epoch
        self.generation = generation
        key = ProjectChatDefaults.digest([id, mac.welcome, mac.record.deviceID, mac.record.hostKey ?? "", ref.projectID,
                                          String(project.createdMs), org.organizationID, String(org.createdMs)])
    }
}

@MainActor
struct ProjectChatDefaults: Equatable {
    struct Choice: Equatable {
        let scope: String
        let login: String
        let agent: String
        let model: String
        let effort: String
    }

    let ref: ProjectSettingsRef
    let scope: String
    private let connection: ObjectIdentifier
    private let epoch: UInt32
    private let generation: Int
    private let revision: UUID
    private let visit: UUID?
    private let logins: [String: String]
    private let saved: [String: String]?
    let models: [NewChatModel]
    let selected: NewChatModel?
    let efforts: [AgentChoice]

    /// Keep names, addresses and account aliases out of the preference keys and values.
    fileprivate static func digest(_ parts: [String]) -> String {
        let key = parts.map { Data($0.utf8).base64EncodedString() }.joined(separator: ".")
        return Data(SHA256.hash(data: Data(key.utf8))).base64EncodedString()
    }

    private static func valid(_ id: String) -> Bool {
        !id.hasPrefix("-") && !id.contains(where: \.isWhitespace) && !ToolCallText.sensitive(id)
            && !id.unicodeScalars.contains { $0.properties.generalCategory == .control || $0.properties.isBidiControl }
    }

    init?(_ ref: ProjectSettingsRef, app: AppModel) {
        let id = ref.hostID
        guard let context = ProjectPreferenceScope(ref, app: app), let host = app.hosts[id] else { return nil }
        let org = context.organization
        self.ref = ref
        epoch = context.epoch
        generation = context.generation
        connection = ObjectIdentifier(context.machine.connection)
        let chat = app.chat
        revision = chat.chatSettings.projectRevision
        visit = chat.part5.projectListVisit[id]
        scope = context.key
        let saved = chat.chatSettings.projectChat(scope)
        self.saved = saved
        var logins = [String: String]()
        var lists = [String: BNModelList]()
        var effortModels = [String: String]()
        let agents = host.work.agents.filter { agent in
            let key = agent.agentID
            guard !key.isEmpty, !key.contains("/"), Self.valid(key),
                  host.work.agents.count(where: { $0.agentID == key }) == 1,
                  !chat.part5.logins.values.contains(where: { $0.hostID == id && $0.agentID == key && $0.isLogin })
            else { return false }
            let accounts = org.accounts.filter { $0.agent == AgentKinds.id(agent.kind) }
            let account = AgentChoices.account(forNewChat: agent, accounts: accounts)
            logins[key] = Self.digest([key, String(agent.kind.rawValue), agent.modelProvider.provider, account]
                                         + accounts.flatMap { [$0.accountID, $0.name] })
            if agent.hasModelProvider { return !agent.modelProvider.models.isEmpty }
            guard let source = chat.part5.projectLists[id]?[key],
                  source == ProjectModelSource(chat, id, agent: agent, chatID: source.chatID),
                  agent.kind == .claude || source.account.utf8.elementsEqual(account.utf8),
                  chat.part5.agentLists.isFresh(host: id, agent: key),
                  let list = chat.part5.agentLists.list(host: id, agent: key) else { return false }
            lists[key] = list
            // An automatic switch can run Codex under a different login than the one we checked.
            if agent.kind == .codex && accounts.count <= 1 { effortModels[key] = source.model }
            if agent.kind == .claude { effortModels[key] = saved?["model"] }
            return true
        }
        self.logins = logins
        let models = NewChatModel.choices(agents: agents, lists: lists).filter { Self.valid($0.model) }
        self.models = models
        let selected = models.first {
            saved?["agent"] == $0.agent && saved?["model"]?.utf8.elementsEqual($0.model.utf8) == true
                && saved?["login"] == logins[$0.agent]
        }
        self.selected = selected
        if let selected, effortModels[selected.agent]?.utf8.elementsEqual(selected.model.utf8) == true,
           let list = lists[selected.agent] {
            efforts = ModelChoices.efforts(list.efforts.filter(Self.valid), current: "")
        } else {
            efforts = ModelChoices.efforts([], current: "")
        }
    }

    var choice: Choice? {
        guard let selected, let login = logins[selected.agent] else { return nil }
        let effort = efforts.first { saved?["effort"] == $0.id }?.id ?? ""
        return Choice(scope: scope, login: login, agent: selected.agent, model: selected.model, effort: effort)
    }

    var unavailable: Bool { saved != nil && selected == nil }

    var modelChoices: [ProjectsMenuChoice] {
        // Both the closed field and the palette need the agent to disambiguate names.
        [ProjectsMenuChoice(value: "", label: "Use Chat settings")] + models.map {
            ProjectsMenuChoice(value: $0.id, label: $0.model.isEmpty ? "\($0.agentName) default" : "\($0.name) · \($0.agentName)")
        }
    }

    var effortChoices: [ProjectsMenuChoice] {
        guard selected != nil else { return [ProjectsMenuChoice(value: "", label: "Use Chat settings")] }
        return efforts.map { ProjectsMenuChoice(value: $0.id, label: $0.name) }
    }

    func save(model id: String, in store: ChatSettings) {
        if id.isEmpty { store.saveProjectChat(nil, scope: scope); return }
        guard let model = models.first(where: { $0.id == id }), model != selected, let login = logins[model.agent] else { return }
        store.saveProjectChat(["agent": model.agent, "model": model.model, "login": login], scope: scope)
    }

    func save(effort id: String, in store: ChatSettings) {
        guard var saved, selected != nil, efforts.contains(where: { $0.id == id }) else { return }
        saved["effort"] = id
        store.saveProjectChat(saved, scope: scope)
    }

    /// Only this explicit action can request a list. Creating a chat uses the evidence already in memory.
    func refresh(in app: AppModel) {
        let id = ref.hostID
        guard let work = app.hosts[id]?.work, let project = work.projects.first(where: { $0.projectID == ref.projectID }),
              let accounts = work.organizations.first(where: { $0.organizationID == project.organizationID })?.accounts else { return }
        for agent in work.agents where logins[agent.agentID] != nil && !agent.hasModelProvider {
            let account = AgentChoices.account(forNewChat: agent, accounts: accounts)
            if agent.kind == .codex {
                let chats = work.chats.filter { $0.agent == agent.agentID && $0.account == account }
                if let record = chats.first(where: { $0.model == selected?.model }) ?? chats.first {
                    let chat = ShownChat(hostID: id, workspaceID: record.workspaceID, chatID: record.chatID)
                    if case .loading? = app.chat.part5.modelLists[chat.chatID]?.state { continue }
                    app.chat.askModels(chat, model: record.model)
                    continue
                }
                guard account == AgentChoices.account(forNewChat: agent, accounts: []) else { continue }
            }
            if agent.kind == .claude || agent.kind == .codex { app.chat.askAgentModels(agent, onHost: id) }
        }
    }
}

struct ProjectChatSection: View {
    @ObservedObject var settings: SettingsModel
    @ObservedObject var store: ChatSettings
    let ref: ProjectSettingsRef
    @State private var visible = false

    private func current(_ shown: ProjectChatDefaults) -> AppModel? {
        guard visible, settings.page == .projects, settings.query.isEmpty, !settings.confirmingRestore,
              let app = settings.app, app.chat.chatSettings === store, app.work.settingsProject == ref,
              ProjectChatDefaults(ref, app: app) == shown else { return nil }
        return app
    }

    var body: some View {
        let tokens = settings.tokens
        VStack(alignment: .leading, spacing: SettingsMetrics.rowPadding) {
            SettingsHeading(title: "New chats", tokens: tokens) {
                Text("Saved on this Mac only.").foregroundStyle(Color(tokens.soft)).text(tokens, SettingsMetrics.noteFont)
            }
            if let app = settings.app, let shown = ProjectChatDefaults(ref, app: app) {
                row("Model", id: "project.model", choices: shown.modelChoices, value: shown.selected?.id ?? "") { id in
                    guard current(shown) != nil else { return }
                    shown.save(model: id, in: store)
                }
                row("Effort", id: "project.effort", choices: shown.effortChoices, value: shown.choice?.effort ?? "") { id in
                    guard current(shown) != nil else { return }
                    shown.save(effort: id, in: store)
                }
                .disabled(shown.selected == nil)
                if shown.unavailable {
                    Text("The saved model is unavailable. New chats use Chat settings until it returns.")
                        .foregroundStyle(Color(tokens.soft)).text(tokens, SettingsMetrics.descriptionFont)
                }
                Button("Refresh models") {
                    guard let current = current(shown) else { return }
                    shown.refresh(in: current)
                }
                .accessibilityIdentifier("project.refreshModels")
            } else {
                Text("Connect this project’s Mac to choose a model.")
                    .foregroundStyle(Color(tokens.soft)).text(tokens, SettingsMetrics.descriptionFont)
            }
        }
        .onAppear { visible = true }
        .onDisappear { visible = false }
    }

    private func row(_ label: String, id: String, choices: [ProjectsMenuChoice], value: String,
                     onChoose: @escaping @MainActor (String) -> Void) -> some View {
        let tokens = settings.tokens
        return HStack(spacing: SettingsMetrics.rowSpacing) {
            Text(label).foregroundStyle(Color(tokens.text)).text(tokens, SettingsMetrics.labelFont)
            Spacer()
            ProjectMenuField(id: id, choices: choices, value: value, label: label, tokens: tokens, onChoose: onChoose)
        }
        .settingsRow(id, model: settings)
    }
}
