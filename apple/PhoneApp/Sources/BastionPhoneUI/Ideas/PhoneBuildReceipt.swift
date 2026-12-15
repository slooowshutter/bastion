import BastionKit
import SwiftUI

/// A Start reply normally arrives before the workspace exists. Keep the
/// identity of that build, without retaining its prompt or the source text.
@MainActor
struct PhoneBuildReceipt {
    struct Target: Equatable, Sendable {
        let visit: UUID
        let machine: PhoneMachineLink.ID
        let owner: Int
        let version: Int
        let project: String
        let created: UInt64
        let agent: String
        let kind: BNAgentKind
        let item: BuildSource
        let saved: Int64
        let revision: Int64
    }

    struct Confirmed: Equatable, Sendable {
        let target: Target
        let askID: String
        let created: Int64
        let workspace: String
        let chat: String

        func matches(_ ask: BNAsk) -> Bool {
            guard created > 0, ask.createdMs == created, ask.askID == askID,
                  ask.deviceID.utf8.elementsEqual(target.machine.device.utf8),
                  ask.projectID == target.project, ask.agent.utf8.elementsEqual(target.agent.utf8),
                  workspace.isEmpty || ask.workspaceID == workspace,
                  chat.isEmpty || ask.chatID == chat else { return false }
            switch target.item {
            case .idea(let id): return ask.door == "idea" && ask.sourceID.utf8.elementsEqual(id.utf8)
            case .xPost(let id): return ask.door == "x_post" && ask.sourceID.utf8.elementsEqual(id.utf8)
            }
        }
    }

    let model: PhoneModel
    let ideas: IdeasStore
    let visit: @MainActor () -> (id: UUID, path: [IdeasRoute])?
    let openChat: @MainActor (PhoneDrawerRow, String) -> Void

    func target(_ item: BuildSource, _ projectID: String, _ agentID: String) -> Target? {
        let store = ideas.x
        guard let visit = visit(), model.presence.active, let host = model.hosts.first,
              host.id == store.recordID, host.row == nil, !host.catchingUp,
              let source = PhoneAskTarget(model, store: store, receipt: true),
              BastionID.isValid(projectID), host.work.projects.count(where: { $0.projectID == projectID }) == 1,
              let project = host.work.projects.first(where: { $0.projectID == projectID }),
              project.kind == .git, !project.chief, project.createdMs > 0,
              !agentID.isEmpty, host.work.agents.count(where: { $0.agentID == agentID }) == 1,
              let agent = host.work.agents.first(where: { $0.agentID.utf8.elementsEqual(agentID.utf8) }),
              AgentKinds.of(agent) != nil else { return nil }

        let saved: Int64
        let revision: Int64
        switch item {
        case .idea(let id):
            guard visit.path.isEmpty || visit.path.last == .idea(id),
                  !id.isEmpty, ideas.list == .loaded, !ideas.isPending(id), !ideas.wasDeleted(id),
                  ideas.saved.count(where: { $0.id == id }) == 1,
                  let idea = ideas.version(id), idea.id.utf8.elementsEqual(id.utf8) else { return nil }
            saved = idea.createdMs
            revision = idea.editedMs
        case .xPost(let id):
            guard visit.path.isEmpty || visit.path.last == .post(id),
                  !id.isEmpty, store.list == .loaded, store.posts.count(where: { $0.id == id }) == 1,
                  let post = store.post(id), post.id.utf8.elementsEqual(id.utf8) else { return nil }
            saved = post.savedMs
            revision = post.seq
        }
        return Target(visit: visit.id, machine: source.machine, owner: store.hostVersion, version: store.buildVersion,
                      project: projectID, created: project.createdMs, agent: agentID, kind: agent.kind,
                      item: item, saved: saved, revision: revision)
    }

    func confirm(_ target: Target, askID: String) -> Confirmed? {
        guard BastionID.isValid(askID), ideas.x.latestBuild == askID,
              self.target(target.item, target.project, target.agent) == target,
              ideas.x.asks.count(where: { $0.askID == askID }) == 1,
              let ask = ideas.x.asks.first(where: { $0.askID == askID }),
              ask.state == "starting" || ask.state == "started" else { return nil }
        let receipt = Confirmed(target: target, askID: askID, created: ask.createdMs, workspace: ask.workspaceID, chat: ask.chatID)
        return receipt.matches(ask) ? receipt : nil
    }

    func open(_ note: BuildStartedNote, in shown: Binding<BuildStartedNote?>) async {
        guard !note.checking, let receipt = note.receipt, note.askID == receipt.askID,
              shown.wrappedValue == note else { return }
        let expected = receipt.target
        let unavailable = "Chat unavailable. Check Asks."
        var checking = note
        checking.checking = true
        checking.message = nil
        shown.wrappedValue = checking

        func current(_ reported: BNAsk? = nil) -> Bool {
            guard !Task.isCancelled, shown.wrappedValue == checking, visit()?.id == expected.visit,
                  ideas.x.latestBuild == receipt.askID,
                  target(expected.item, expected.project, expected.agent) == expected else { return false }
            let asks = ideas.x.asks.filter { $0.askID == receipt.askID }
            guard asks.count == 1, let known = asks.first, receipt.matches(known),
                  known.state == "starting" || known.state == "started" else { return false }
            // A concurrent Asks refresh may already have learned the destination.
            guard let reported else { return true }
            return (known.state != "started" || reported.state == "started")
                && (known.workspaceID.isEmpty || known.workspaceID == reported.workspaceID)
                && (known.chatID.isEmpty || known.chatID == reported.chatID)
        }
        func explain(_ message: String) {
            guard shown.wrappedValue == checking else { return }
            var result = note
            result.message = message
            BuildStartedNote.show(result, in: shown)
        }
        guard current(), let connection = model.connection(ofRecord: expected.machine.source.recordID),
              await connection.chatActionGeneration == expected.machine.commandGeneration, current(),
              let before = PhoneAskTarget(model, store: ideas.x, receipt: true) else { return explain(unavailable) }
        do {
            let asks = try await connection.listAsks(generation: expected.machine.commandGeneration,
                                                     expectedHostID: expected.machine.source.hostID)
            guard await connection.chatActionGeneration == expected.machine.commandGeneration,
                  asks.count(where: { $0.askID == receipt.askID }) == 1,
                  let ask = asks.first(where: { $0.askID == receipt.askID }),
                  receipt.matches(ask), current(ask) else { return explain(unavailable) }
            if ask.state == "starting" { return explain("Still starting. Check Asks in a moment.") }
            let rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: model.chatFacts, now: Date())
            guard let choice = before.selection(receipt.askID, rows: rows, model: model, store: ideas.x, reported: asks)
            else { return explain(unavailable) }
            shown.wrappedValue = nil
            openChat(choice.row, choice.chatID)
        } catch {
            ideasLog.error("Build it list_asks failed: \(String(describing: error), privacy: .private)")
            explain("Couldn’t check the chat. Open Asks.")
        }
    }
}

extension EnvironmentValues {
    @Entry var phoneBuildReceipt: PhoneBuildReceipt?
}
