import AppKit
import BastionKit

/// An approval read from an existing chat subscription, bound to this live connection.
struct NeedsYouFollow: Equatable, Sendable {
    let source: AgentsFollow
    let generation: Int
    let visit: UUID
}

/// The Dashboard reads synchronously. Until the same watch has a confirmed live
/// connection, it can only offer Open the chat.
@MainActor
final class NeedsYouWatches {
    private struct Entry {
        let source: AgentsFollow
        let visit = UUID()
        var generation: Int?
    }

    var changed: (@MainActor () -> Void)?
    private var entries: [String: Entry] = [:]
    private var seen = Set<String>()

    func question(_ agent: DashboardAgent, in chat: ChatController, pane: Bool = false) -> NeedsYouFollow? {
        guard changed != nil, let source = AgentsFollow(agent, in: chat, pane: pane),
              let connection = chat.connection(agent.hostID) else { return nil }
        let key = NeedsYouKey.item(agent.hostID, agent.id)
        seen.insert(key)
        if let entry = entries[key], entry.source == source {
            guard let generation = entry.generation else { return nil }
            return NeedsYouFollow(source: source, generation: generation, visit: entry.visit)
        }
        let entry = Entry(source: source)
        entries[key] = entry
        Task { [weak self, weak chat] in
            let generation = await connection.chatActionGeneration
            guard let self, entries[key]?.visit == entry.visit else { return }
            guard let generation, let chat, chat.connection(agent.hostID) === connection,
                  AgentsFollow(agent, in: chat, pane: pane) == source else {
                entries[key] = nil
                return
            }
            entries[key]?.generation = generation
            changed?()
        }
        return nil
    }

    func finishRead() {
        entries = entries.filter { seen.contains($0.key) }
        seen.removeAll(keepingCapacity: true)
    }
}

extension DashboardController {
    /// Check the card that received the click again after any earlier commands.
    func sendFollowed(_ item: NeedsYouItem, action: NeedsYouAction, chat: ChatController?,
                      done: @escaping @MainActor (String?) -> Void) {
        let refused = "The request changed. Check the chat before answering."
        guard let chat, let follow = item.follow, case .approval(let requestID, let answer) = action,
              let key = item.frontKey, let shown = model.needsYou.shown[key], shown.card == item.frontCard,
              let pending = model.needsYou.answers[key], case .sending = pending.state,
              requestID.utf8.elementsEqual(follow.source.row.requestID.utf8) else { return done(refused) }
        let page = model.page
        let home = isInHome
        let placement = self.placement
        let project = model.needsYou.projectID
        let forward = model.forward
        let app = model.appGeneration
        let classicInbox = page == .overview && model.layout() == .classic
        let call = follow.source.enqueue(answer, generation: follow.generation, for: item.agent, in: chat) { [weak self, weak chat] in
            guard let self, self.placement == placement, allowsPresentationAction, let chat,
                  model.owner?.chat === chat, home == isInHome, home || isInFront,
                  model.page == page, view.window != nil, view.window?.attachedSheet == nil,
                  model.forward == forward, model.appGeneration == app, model.needsYou.projectID == project,
                  page != .needsYou || model.needsYou.picked == item.id,
                  model.needsYou.answers[key] == pending, model.needsYouAnswer(key).sending,
                  model.destination(for: item.agent) == follow.source.route,
                  model.agentDestinations()[item.agent.id] == follow.source.route,
                  !classicInbox || model.inboxApproval(for: item.agent)?.follow == follow,
                  !view.isHiddenOrHasHiddenAncestor, !PageCover.isCovered(view),
                  !model.needsYou.windowHidden, !model.needsYou.cover.covered, model.needsYou.inView.contains(key),
                  model.needsYou.shown[key] == shown, model.needsYouProjectAllows(key),
                  let live = model.read().asks.first(where: { $0.id == item.id }) else { return false }
            return live.offers(action, as: item)
        }
        guard let call else { return done(refused) }
        Task {
            do {
                try await call.value
                done(nil)
            } catch {
                done(error is ChatController.Unsent ? refused : ChatController.text(of: error))
            }
        }
    }
}
