import Foundation
import BastionKit
import os

// The model and effort menus of the composer (owner, 21 Nov 2026: they only
// showed on the phone). The same lists as the Mac's pickers (CONTRACTS-5.md
// section 11): the host gives every list, Claude Code's too (25 Nov 2026).
// A pick is `update_chat`, as on the Mac; the next turn of the chat runs
// with it.

private let pickLog = Logger(subsystem: "com.marclamy.bastion", category: "pick")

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

    var source: Source?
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
        for agent in host.work.agents {
            do {
                let account = AgentChoices.account(forNewChat: agent, accounts: accounts)
                let chat = host.work.chats.first { $0.agent == agent.agentID && $0.account == account }
                // Claude Code's own list, and Codex's before any chat of it. A Codex chat's own list comes
                // first, as an older engine has no entry lists; an ACP entry lists its models only in a chat.
                if agent.kind == .claude || (agent.kind == .codex && !agent.hasModelProvider && chat == nil) {
                    lists[agent.agentID] = try await agentList(agent, on: recordID, connection: connection)
                    continue
                }
                guard let chat else { continue }
                lists[agent.agentID] = try await connection.listModels(chat.chatID)
            } catch {
                pickLog.error("new chat models failed: \(String(describing: error), privacy: .public)")
                result.notices.append("\(AgentKinds.name(of: agent)): \(failure(error, on: recordID).message)")
            }
        }
        guard let source, choiceSource(chatID, on: recordID) == source, registry == host.work.agents,
              hosts.first(where: { $0.id == recordID })?.work.agents == host.work.agents
        else { throw PhoneCreateError.notConnected }
        result.source = source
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
        return PhoneChoices(
            models: PhoneChoice.models(list, current: chat.model),
            efforts: efforts.map { PhoneChoice(id: $0.id, name: $0.name) })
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
