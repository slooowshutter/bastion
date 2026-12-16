import CryptoKit
import Foundation
import BastionKit
import os

// The model and effort menus of the composer (owner, 21 Nov 2026: they only
// showed on the phone). The same lists as the Mac's pickers (CONTRACTS-5.md
// section 11): the host gives every list, Claude Code's too (25 Nov 2026).
// A pick is `update_chat`, as on the Mac; the next turn of the chat runs
// with it.

private let pickLog = Logger(subsystem: "com.marclamy.bastion", category: "pick")

extension NewChatModel {
    func sameModel(as other: NewChatModel?) -> Bool {
        guard let other else { return false }
        return agent.utf8.elementsEqual(other.agent.utf8) && model.utf8.elementsEqual(other.model.utf8)
    }
}

/// One entry of a menu: what `update_chat` takes, and its name for the owner.
struct PhoneChoice: Equatable, Sendable, Identifiable {
    var id: String
    var name: String
    var note: String = ""

    static func models(_ list: BNModelList, current: String) -> [Self] {
        let rows = Dictionary(grouping: list.models, by: \.id)
        return ModelChoices.models(list, current: current).map { choice in
            let candidates = rows[choice.id] ?? []
            let unique = candidates.isEmpty
                ? (!choice.id.isEmpty || list.models.count(where: \.isDefault) <= 1)
                : candidates.count == 1 && candidates[0].id.utf8.elementsEqual(choice.id.utf8)
            let note = choice.note
            let safe = unique && !ToolCallText.sensitive(note) && !note.unicodeScalars.contains {
                $0.properties.generalCategory == .control || $0.properties.isBidiControl
            }
            return Self(id: choice.id, name: choice.name, note: safe ? note : "")
        }
    }
}

/// What the two menus of a chat offer. An empty list: that menu only shows.
struct PhoneChoices: Equatable, Sendable {
    struct Source: Equatable, Sendable {
        let route: PhoneAttachmentTarget.Route
        let machine: PhoneToolActivity.Identity
        let created: UInt64
        let agent: Data
        let model: Data
        let account: Data
    }

    /// Entry lists describe all Claude models, but only Codex's own login and default model.
    /// Other lists describe the exact chat that supplied them (CONTRACTS-5 §11).
    struct EffortList: Equatable, Sendable {
        let agent: BNAgent
        let account: String
        let chat: Source?
        let models: Set<Data>
        let efforts: [String]

        init?(_ list: BNModelList, agent: BNAgent, account: String, chat: Source?) {
            // An ACP list can describe the session before its requested model took effect.
            guard agent.kind == .claude || agent.kind == .codex,
                  !agent.hasModelProvider, !list.efforts.isEmpty, !agent.agentID.isEmpty else { return nil }
            if let chat {
                guard chat.agent == Data(agent.agentID.utf8), chat.account == Data(account.utf8) else { return nil }
            } else if agent.kind != .claude {
                guard agent.kind == .codex, account == AgentChoices.account(forNewChat: agent, accounts: []) else { return nil }
            }
            self.agent = agent
            self.account = account
            self.chat = chat
            let ids = Dictionary(grouping: list.models, by: \.id).values.compactMap { group in
                group.count == 1 ? Data(group[0].id.utf8) : nil
            }
            models = Set(ids)
            efforts = list.efforts
        }

        func supports(_ choice: NewChatModel, accounts: [BNAgentAccount]) -> Bool {
            guard AgentChoices.account(forNewChat: agent, accounts: accounts).utf8.elementsEqual(account.utf8)
            else { return false }
            // CreateChat lets the host skip full accounts. A Codex list only proves support for one login.
            if agent.kind == .codex, accounts.contains(where: {
                $0.agent == AgentKinds.id(.codex) && !$0.name.utf8.elementsEqual(account.utf8)
            }) { return false }
            let model = Data(choice.model.utf8)
            return choice.agent.utf8.elementsEqual(agent.agentID.utf8)
                && (model.isEmpty || models.contains(model))
                && (agent.kind == .claude || model == (chat?.model ?? Data()))
        }

        /// Bind the preference to the verified pairing, model and login without saving account names.
        func scope(for choice: NewChatModel, on machine: PhoneToolActivity.Identity) -> String {
            let scope = [machine.recordID, machine.hostID, choice.agent, choice.model, account]
                .map { Data($0.utf8).base64EncodedString() }.joined(separator: ".")
            return Data(SHA256.hash(data: Data(scope.utf8))).base64EncodedString()
        }

        var options: [AgentChoice] {
            let safe = efforts.filter { value in
                !ToolCallText.sensitive(value) && !value.unicodeScalars.contains {
                    $0.properties.generalCategory == .control || $0.properties.isBidiControl
                }
            }
            return ModelChoices.efforts(safe, current: "")
        }
    }

    var source: Source?
    var currentEffortList: EffortList?
    var models: [PhoneChoice] = []
    var efforts: [PhoneChoice] = []
    var newChatModels: [NewChatModel] = []
    var currentAgent = ""
    var currentAgentName = ""
    var notices: [String] = []

    // Keep host notes out of NewChatModel, which can become a stored preference.
    // Identifier bytes are significant even when two spellings look identical.
    var notes: [Data: [Data: String]] = [:]

    mutating func describe(_ agents: [BNAgent], lists: [String: BNModelList]) {
        currentAgentName = ""
        notes = [:]
        var current = false
        for group in Dictionary(grouping: agents, by: \.agentID).values {
            guard group.count == 1, let agent = group.first, !agent.agentID.isEmpty else { continue }
            if agent.agentID.utf8.elementsEqual(AgentKinds.orClaude(currentAgent).utf8) {
                currentAgentName = AgentKinds.name(of: agent)
                current = !agent.hasModelProvider
                continue
            }
            guard !agent.hasModelProvider, let index = lists.index(forKey: agent.agentID),
                  lists[index].key.utf8.elementsEqual(agent.agentID.utf8) else { continue }
            for model in PhoneChoice.models(lists[index].value, current: "") where !model.note.isEmpty {
                notes[Data(agent.agentID.utf8), default: [:]][Data(model.id.utf8)] = model.note
            }
        }
        if !current {
            for index in models.indices { models[index].note = "" }
        }
    }

    func note(for choice: NewChatModel) -> String {
        notes[Data(choice.agent.utf8)]?[Data(choice.model.utf8)] ?? ""
    }
}

extension PhoneModel {
    func efforts(for choice: NewChatModel, from source: PhoneChoices.Source) -> [AgentChoice] {
        supportedEfforts(for: choice, from: source)?.options ?? ModelChoices.efforts([], current: "")
    }

    func supportedEfforts(for choice: NewChatModel, from source: PhoneChoices.Source) -> PhoneChoices.EffortList? {
        let route = source.route
        guard let evidence = newChatEfforts, evidence.source == source,
              chatRecordID == route.recordID, chat?.chatID == route.chatID, !chatCatchingUp,
              choiceSource(route.chatID, on: route.recordID) == source,
              let host = hosts.first(where: { $0.id == route.recordID }),
              host.work.workspaces.count(where: { $0.workspaceID == route.workspaceID }) == 1,
              let workspace = host.work.workspaces.first(where: { $0.workspaceID == route.workspaceID }),
              host.work.projects.count(where: { $0.projectID == workspace.projectID }) == 1,
              let project = host.work.projects.first(where: { $0.projectID == workspace.projectID }), !project.chief,
              host.work.organizations.count(where: { $0.organizationID == project.organizationID }) == 1,
              let org = host.work.organizations.first(where: { $0.organizationID == project.organizationID }),
              let list = evidence.lists.first(where: { $0.supports(choice, accounts: org.accounts) }),
              host.work.agents.filter({ $0.agentID == choice.agent }) == [list.agent]
        else { return nil }
        if let chat = list.chat {
            guard choiceSource(chat.route.chatID, on: route.recordID) == chat,
                  host.work.chats.first(where: { $0.chatID == chat.route.chatID })?.capabilities.contains("effort") == true
            else { return nil }
        }
        if list.chat == nil || list.chat == source {
            guard modelLists.isFresh(host: route.recordID, agent: choice.agent),
                  let current = modelLists.list(host: route.recordID, agent: choice.agent),
                  PhoneChoices.EffortList(current, agent: list.agent, account: list.account, chat: list.chat) == list,
                  current.efforts.elementsEqual(list.efforts, by: { $0.utf8.elementsEqual($1.utf8) })
            else { return nil }
        }
        return list
    }

    func choiceSource(_ chatID: String, on recordID: String) -> PhoneChoices.Source? {
        guard !recordID.isEmpty, !chatID.isEmpty, hosts.count(where: { $0.id == recordID }) == 1,
              let host = hosts.first(where: { $0.id.utf8.elementsEqual(recordID.utf8) }),
              host.state == .ready, host.row == nil, !host.catchingUp,
              let pin = host.record.firstHostID, !pin.isEmpty, let epoch = host.host.epoch,
              let connection = connection(ofRecord: recordID), let generation = modelListsConnection[recordID],
              host.work.chats.count(where: { $0.chatID == chatID }) == 1,
              let chat = host.work.chats.first(where: { $0.chatID.utf8.elementsEqual(chatID.utf8) })
        else { return nil }
        return .init(route: .init(recordID: recordID, workspaceID: chat.workspaceID, chatID: chatID),
                     machine: .init(recordID: recordID, hostID: pin, connection: ObjectIdentifier(connection),
                                    generation: generation, epoch: epoch),
                     created: chat.createdMs, agent: Data(chat.agent.utf8), model: Data(chat.model.utf8), account: Data(chat.account.utf8))
    }

    /// The menus of `chatID` on `recordID`: the host's list for a Claude Code
    /// chat and a chat with "model_list" (the efforts only with "effort");
    /// else none. Fresh-chat choices include other agents. Failed lists
    /// leave a notice alongside the available choices.
    func choices(ofChat chatID: String, on recordID: String) async throws -> PhoneChoices {
        let source = choiceSource(chatID, on: recordID)
        if chatRecordID == recordID && chat?.chatID == chatID { newChatEfforts = nil }
        let registry = hosts.first(where: { $0.id == recordID })?.work.agents
        var result: PhoneChoices
        do { result = try await currentChoices(ofChat: chatID, on: recordID) }
        catch {
            pickLog.error("current models failed: \(String(describing: error), privacy: .public)")
            result = PhoneChoices(notices: [failure(error, on: recordID).message])
        }
        guard let host = hosts.first(where: { $0.id == recordID }),
            let current = host.work.chats.first(where: { $0.chatID == chatID }),
            let connection = connection(ofRecord: recordID)
        else { throw PhoneCreateError.notConnected }
        result.currentAgent = current.agent
        let workspace = host.work.workspaces.first { $0.workspaceID == current.workspaceID }
        let project = host.work.projects.first { $0.projectID == workspace?.projectID }
        let accounts = host.work.organizations.first { $0.organizationID == project?.organizationID }?.accounts ?? []
        var lists: [String: BNModelList] = [:]
        var effortLists: [PhoneChoices.EffortList] = []
        for agent in host.work.agents {
            do {
                let account = AgentChoices.account(forNewChat: agent, accounts: accounts)
                let chat = host.work.chats.first { $0.agent == agent.agentID && $0.account == account }
                // Claude Code's own list, and Codex's before any chat of it. A Codex chat's own list comes
                // first, as an older engine has no entry lists; an ACP entry lists its models only in a chat.
                if agent.kind == .claude || (agent.kind == .codex && !agent.hasModelProvider && chat == nil) {
                    let list = try await agentList(agent, on: recordID, connection: connection)
                    lists[agent.agentID] = list
                    if agent.kind == .claude || !chatModelLists.contains("\(recordID)/\(agent.agentID)"),
                       let options = PhoneChoices.EffortList(list, agent: agent, account: account, chat: nil) {
                        effortLists.append(options)
                    }
                    continue
                }
                guard let chat else { continue }
                let asked = choiceSource(chat.chatID, on: recordID)
                let list = try await connection.listModels(chat.chatID)
                lists[agent.agentID] = list
                if let asked, asked.model == Data(chat.model.utf8), chat.capabilities.contains("effort"),
                   let options = PhoneChoices.EffortList(list, agent: agent, account: account, chat: asked) {
                    effortLists.append(options)
                }
            } catch {
                pickLog.error("new chat models failed: \(String(describing: error), privacy: .public)")
                result.notices.append("\(AgentKinds.name(of: agent)): \(failure(error, on: recordID).message)")
            }
        }
        guard let source, choiceSource(chatID, on: recordID) == source, registry == host.work.agents,
              hosts.first(where: { $0.id == recordID })?.work.agents == host.work.agents
        else { throw PhoneCreateError.notConnected }
        result.source = source
        // The current chat can be a different model from the first chat of its account.
        if let current = result.currentEffortList,
           !effortLists.contains(where: { $0.chat?.agent == source.agent && $0.chat?.model == source.model }) {
            effortLists.append(current)
        }
        if !Task.isCancelled, chatRecordID == recordID, chat?.chatID == chatID {
            newChatEfforts = (source, effortLists)
        }
        result.newChatModels = NewChatModel.choices(agents: host.work.agents, lists: lists)
        result.describe(host.work.agents, lists: lists)
        return result
    }

    /// A chat comes on screen: when its host has no list of its agent from this connection,
    /// the entry's own list is asked, so the chat names its model ("Opus
    /// 5.5" for `opus`) before any menu opens. An ACP entry lists its models
    /// only inside a chat; a model provider's are in the registry.
    func askModelListEarly(ofChat chatID: String, on recordID: String) {
        guard let host = hosts.first(where: { $0.id == recordID }), let chat = host.work.chats.first(where: { $0.chatID == chatID }),
            let entry = host.work.agents.first(where: { $0.agentID == AgentKinds.orClaude(chat.agent) }),
            entry.kind == .claude || (entry.kind == .codex && !entry.hasModelProvider),
            !modelLists.isFresh(host: recordID, agent: entry.agentID), let connection = connection(ofRecord: recordID)
        else { return }
        Task {
            do { _ = try await agentList(entry, on: recordID, connection: connection) }
            catch { pickLog.error("the list of \(entry.agentID, privacy: .public) failed: \(String(describing: error), privacy: .public)") }
        }
    }

    /// `list_models { agent_id }`, kept as the agent's last list: asked once
    /// on each connection of the record. Claude Code on an older engine has
    /// none: "Default" alone.
    func agentList(_ agent: BNAgent, on recordID: String, connection: Connection) async throws -> BNModelList {
        let key = "\(recordID)/\(agent.agentID)"
        if let known = modelLists.list(host: recordID, agent: agent.agentID), modelListsAsked.contains(key) { return known }
        let asking = modelListsAsking[key] ?? Task {
            do { return try await connection.listModels(agentID: agent.agentID) }
            catch {
                guard let fallback = ModelChoices.entryList(after: error, kind: agent.kind) else { throw error }
                return fallback
            }
        }
        modelListsAsking[key] = asking
        let asked = modelListsConnection[recordID, default: 0]
        // A refusal is asked again by the next menu: only a list counts as asked.
        let result = await asking.result
        // An answer of an earlier connection leaves this one's requests and lists alone.
        guard modelListsConnection[recordID, default: 0] == asked else { return try result.get() }
        if modelListsAsking[key] == asking { modelListsAsking[key] = nil }
        let list = try result.get()
        modelListsAsked.insert(key)
        chatModelLists.remove(key)
        modelLists.remember(list, host: recordID, agent: agent.agentID)
        return list
    }

    private func currentChoices(ofChat chatID: String, on recordID: String) async throws -> PhoneChoices {
        guard let host = hosts.first(where: { $0.id == recordID }), let chat = host.work.chats.first(where: { $0.chatID == chatID }) else {
            return PhoneChoices()
        }
        let id = AgentKinds.orClaude(chat.agent)
        let kind = host.work.agents.first { $0.agentID == id }?.kind ?? (id == AgentKinds.claude.builtInID ? .claude : nil)
        guard kind == .claude || chat.capabilities.contains("model_list") else { return PhoneChoices() }
        guard let connection = connection(ofRecord: recordID) else { throw notConnected(recordID) }
        let source = choiceSource(chatID, on: recordID)
        let list: BNModelList
        do {
            list = try await connection.listModels(chatID)
            if let source, source == choiceSource(chatID, on: recordID) {
                chatModelLists.insert("\(recordID)/\(id)")
                modelLists.remember(list, host: recordID, agent: id)
            }
        } catch {
            if let kind, let fallback = ModelChoices.list(after: error, kind: kind) {
                list = fallback
            } else {
                pickLog.error("list_models failed: \(String(describing: error), privacy: .public)")
                throw failure(error, on: recordID)
            }
        }
        // As the Mac's pickers: "Default" first, so a chat on the agent's default shows its check.
        let efforts = chat.capabilities.contains("effort") ? ModelChoices.efforts(list.efforts, current: chat.effort) : []
        var result = PhoneChoices(
            models: PhoneChoice.models(list, current: chat.model),
            efforts: efforts.map { PhoneChoice(id: $0.id, name: $0.name) })
        if let source, !efforts.isEmpty, let agent = host.work.agents.first(where: { $0.agentID == id }), agent.kind != .claude {
            result.currentEffortList = .init(list, agent: agent, account: chat.account, chat: source)
        }
        return result
    }

    /// A pick of a menu: `update_chat` with the model or the effort. Throws a
    /// `PhoneCreateError`.
    func pick(model: String? = nil, effort: String? = nil, chat chatID: String, on recordID: String) async throws {
        guard let connection = connection(ofRecord: recordID) else { throw notConnected(recordID) }
        do {
            _ = try await connection.updateChat(chatID, model: model, effort: effort)
        } catch {
            pickLog.error("update_chat failed: \(String(describing: error), privacy: .public)")
            throw failure(error, on: recordID)
        }
    }
}
