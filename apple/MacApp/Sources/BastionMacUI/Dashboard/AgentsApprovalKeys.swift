import AppKit
import BastionKit
import SwiftUI

extension AgentsRequest {
    /// An engine question or an agent-defined choice can carry the same labels.
    var commandKeys: (once: AgentsRequestButton, deny: AgentsRequestButton)? {
        guard live?.source.row.isPlainCommand == true, !readOnly, why == nil,
              buttons.count == 2, buttons.allSatisfy(\.enabled),
              let once = buttons.first(where: { $0.answer == .decision(.allowOnce) }),
              let deny = buttons.first(where: { $0.answer == .decision(.deny) }) else { return nil }
        return (once, deny)
    }
}

struct AgentsApprovalKeys: ApprovalKeyCard {
    let model: DashboardModel
    let link: AgentsLink
    let agent: DashboardAgent
    let request: AgentsRequest
    let generation: Int

    var page: DashboardPageID { .agents }
    var keyID: String { "\(AgentsID.monitor).approval.keys" }

    struct Visit: Equatable {
        let project: UUID
        let still: Int
        let layout: PageLayout
    }

    func sameCommand(as other: Self) -> Bool {
        link === other.link && generation == other.generation && request == other.request
    }

    func visit(in window: NSWindow) -> Visit? {
        guard model.page == .agents, model.activeAtWorkMenu == nil, let owner = model.owner,
              !owner.root.hasSheet, !owner.palette.isOpen, !owner.chief.isOn,
              let dashboard = owner.dashboard, dashboard.model === model,
              dashboard.presentationWindow === window, window.attachedSheet == nil,
              !dashboard.view.isHiddenOrHasHiddenAncestor,
              !link.isSending(request.requestID, of: agent), link.isArmed(request, of: agent),
              request.live?.target.current(in: model, link: link) != nil else { return nil }
        return Visit(project: link.projectVisit, still: link.arming.starts, layout: model.layout())
    }

    func answer(allow: Bool) -> Bool {
        guard let keys = request.commandKeys else { return false }
        return link.answer(allow ? keys.once : keys.deny, request: request, of: agent, generation: generation)
    }
}
