import Foundation
import PitwallKit
import os

// The model and effort menus of the composer (owner, 21 Nov 2026: they only
// showed on the phone). The same lists as the Mac's pickers (CONTRACTS-5.md
// section 11): Claude's own (`AgentModels`), or the list that the host gives
// for an agent with "model_list". A pick is `update_chat`, as on the Mac; the
// next turn of the chat runs with it.

private let pickLog = Logger(subsystem: "dev.pitwall.phone", category: "pick")

/// One entry of a menu: what `update_chat` takes, and its name for the owner.
struct PhoneChoice: Equatable, Sendable, Identifiable {
    var id: String
    var name: String
}

/// What the two menus of a chat offer. An empty list: that menu only shows.
struct PhoneChoices: Equatable, Sendable {
    var models: [PhoneChoice] = []
    var efforts: [PhoneChoice] = []
    /// The models of every agent: the sections "Continue with <name>" of the
    /// model menu (part 14) and the default model of a new chat.
    var newChatModels: [NewChatModel] = []
    /// The agent of the chat when the lists were asked.
    var currentAgent = ""
    var notices: [String] = []
}

extension PhoneModel {
    /// The menus of `chatID` on `recordID`: the host's list when the chat has
    /// "model_list"; Claude's own lists for a Claude chat (the efforts only
    /// with "effort"); else none. `newChatModels` holds every agent's models.
    /// Failed lists leave a notice alongside the available choices.
    func choices(ofChat chatID: String, on recordID: String) async throws -> PhoneChoices {
        var result: PhoneChoices
        do { result = try await currentChoices(ofChat: chatID, on: recordID) }
        catch {
            pickLog.error("current models failed: \(String(describing: error), privacy: .public)")
            result = PhoneChoices(notices: [PhoneCreateError.of(error).message])
        }
        guard let host = hosts.first(where: { $0.id == recordID }),
            let current = host.work.chats.first(where: { $0.chatID == chatID }),
            let connection = connection(ofRecord: recordID)
        else { return result }
        result.currentAgent = current.agent
        let workspace = host.work.workspaces.first { $0.workspaceID == current.workspaceID }
        let project = host.work.projects.first { $0.projectID == workspace?.projectID }
        let accounts = host.work.organizations.first { $0.organizationID == project?.organizationID }?.accounts ?? []
        var lists: [String: PWModelList] = [:]
        for agent in host.work.agents where agent.kind != .claude {
            let account = AgentChoices.account(forNewChat: agent, accounts: accounts)
            guard let chat = host.work.chats.first(where: { $0.agent == agent.agentID && $0.account == account }) else { continue }
            do { lists[agent.agentID] = try await connection.listModels(chat.chatID) }
            catch {
                pickLog.error("new chat models failed: \(String(describing: error), privacy: .public)")
                result.notices.append("\(agent.name): \(PhoneCreateError.of(error).message)")
            }
        }
        result.newChatModels = NewChatModel.choices(agents: host.work.agents, lists: lists)
        return result
    }

    private func currentChoices(ofChat chatID: String, on recordID: String) async throws -> PhoneChoices {
        guard let host = hosts.first(where: { $0.id == recordID }), let chat = host.work.chats.first(where: { $0.chatID == chatID }) else {
            return PhoneChoices()
        }
        if chat.capabilities.contains("model_list") {
            guard let connection = connection(ofRecord: recordID) else { throw PhoneCreateError.notConnected }
            do {
                let list = try await connection.listModels(chatID)
                // As the Mac's picker: "Default" first, so a chat on the agent's default shows its check.
                return PhoneChoices(
                    models: ModelChoices.models(list, current: chat.model).map { PhoneChoice(id: $0.id, name: $0.name) },
                    efforts: chat.capabilities.contains("effort") ? list.efforts.map { PhoneChoice(id: $0, name: AgentModels.effortName($0)) } : [])
            } catch {
                pickLog.error("list_models failed: \(String(describing: error), privacy: .public)")
                throw PhoneCreateError.of(error)
            }
        }
        let kind = host.work.agents.first { $0.agentID == chat.agent }?.kind
        guard kind == .claude || (kind == nil && (chat.agent.isEmpty || chat.agent == "claude")) else { return PhoneChoices() }
        let claude = { (choices: [AgentChoice]) in choices.map { PhoneChoice(id: $0.id, name: $0.name) } }
        return PhoneChoices(models: claude(AgentModels.models), efforts: chat.capabilities.contains("effort") ? claude(AgentModels.efforts) : [])
    }

    /// A pick of a menu: `update_chat` with the model or the effort. Throws a
    /// `PhoneCreateError`.
    func pick(model: String? = nil, effort: String? = nil, chat chatID: String, on recordID: String) async throws {
        guard let connection = connection(ofRecord: recordID) else { throw PhoneCreateError.notConnected }
        do {
            _ = try await connection.updateChat(chatID, model: model, effort: effort)
        } catch {
            pickLog.error("update_chat failed: \(String(describing: error), privacy: .public)")
            throw PhoneCreateError.of(error)
        }
    }
}
