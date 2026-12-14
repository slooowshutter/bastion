import BastionKit
import Foundation
#if os(iOS)
import UIKit
#endif

/// This is only an address. The receiving phone needs its own pairing and
/// an explicit choice to open the idea. No source text goes in the URL.
struct PhoneIdeaLink: Equatable, Sendable, Identifiable {
    let hostID: String
    let ideaID: String
    var id: String { "bastion://idea/\(hostID)/\(ideaID)" }

    init?(hostID: String, ideaID: String) {
        guard BastionID.isValid(hostID), BastionID.isValid(ideaID) else { return nil }
        self.hostID = hostID
        self.ideaID = ideaID
    }

    init?(_ url: URL) {
        let path = url.absoluteString.split(separator: "/")
        guard path.count == 4, let link = Self(hostID: String(path[2]), ideaID: String(path[3])),
              link.id.utf8.elementsEqual(url.absoluteString.utf8) else { return nil }
        self = link
    }

    @MainActor private func pairing(_ model: PhoneModel) -> PhoneMachineLink.ID? {
        guard let first = model.hosts.first, first.record.firstHostID == hostID,
              let connection = model.connection(ofRecord: first.id),
              let link = PhoneMachineLink(first.id, hosts: model.hosts, connection: connection,
                                          generation: model.modelListsConnection[first.id, default: 0]),
              link.id.epoch != nil else { return nil }
        return link.id
    }

    struct Target: Equatable, Sendable {
        let link: PhoneIdeaLink
        let source: PhoneMachineLink.ID
        let owner: Int
    }

    @MainActor func target(_ model: PhoneModel, ideas: IdeasStore) -> Target? {
        guard let source = pairing(model), ideas.hostReady, !ideas.isPending(ideaID),
              ideas.refused[ideaID] == nil, ideas.saved.count(where: { $0.ideaID == ideaID }) <= 1 else { return nil }
        return Target(link: self, source: source, owner: ideas.x.hostVersion)
    }

    @MainActor static func copyTarget(_ idea: PhoneIdea, model: PhoneModel, ideas: IdeasStore) -> Target? {
        guard let host = model.hosts.first?.record.firstHostID,
              let link = Self(hostID: host, ideaID: idea.ideaID),
              let saved = ideas.saved.first(where: { $0.ideaID == idea.ideaID }),
              saved.createdMs == idea.createdMs, saved.editedMs == idea.editedMs else { return nil }
        return link.target(model, ideas: ideas)
    }

    @MainActor static func copy(
        _ target: Target, idea: PhoneIdea, model: PhoneModel, ideas: IdeasStore,
        write: (String) -> Bool
    ) {
        guard ideas.notices.active, target == copyTarget(idea, model: model, ideas: ideas) else { return }
        ideas.notices.linkCopied(write(target.link.id), owner: target.owner)
    }

    #if os(iOS)
    @MainActor static func write(_ value: String) -> Bool {
        let board = UIPasteboard.general
        let previous = board.changeCount
        board.setItems([["public.utf8-plain-text": value]], options: [.localOnly: true])
        return board.changeCount != previous
    }
    #endif
}
