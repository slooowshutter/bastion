import AppKit
import SwiftUI

/// A focused card and its fold button are separate destinations. Both the
/// keyboard and VoiceOver select only the row that was drawn on this visit.
@MainActor
struct AgentsTreeKeys {
    enum Focus: Hashable { case card, fold }

    let target: DashboardAgentTarget?
    private let model: DashboardModel
    private let link: AgentsLink
    private let agent: DashboardAgent
    private let placement: UUID?
    private let visit: UUID
    private let forward: Int
    private let registration: Int
    private let layout: PageLayout

    init(_ agent: DashboardAgent, in model: DashboardModel, link: AgentsLink) {
        self.agent = agent
        self.model = model
        self.link = link
        target = model.destination(for: agent)
        placement = model.owner?.dashboard?.placement
        visit = link.accessVisit
        forward = model.forward
        registration = model.appGeneration
        layout = model.layout()
    }

    func handle(_ key: KeyEquivalent, modifiers: EventModifiers, phase: KeyPress.Phases,
                focus: Focus?, visible: Bool, select: (DashboardAgent) -> Void) -> Bool {
        guard focus == .card, phase == .down, modifiers.isEmpty, key == .return || key == .space,
              !(model.owner?.dashboard?.presentationWindow?.firstResponder is NSTextView) else { return false }
        return press(visible: visible, select: select)
    }

    @discardableResult
    func press(visible: Bool, select: (DashboardAgent) -> Void) -> Bool {
        guard visible, model.page == .agents, model.forward == forward, model.appGeneration == registration,
              model.layout() == layout, model.activeAtWorkMenu == nil, model.titleProject == nil,
              link.accessVisit == visit, link.arming.onScreen, link.accessCover?.covered == false,
              let owner = model.owner, !owner.root.hasSheet, !owner.palette.isOpen, !owner.chief.isOn,
              let dashboard = owner.dashboard, dashboard.placement == placement,
              let window = dashboard.presentationWindow, dashboard.view.window === window,
              window.attachedSheet == nil, !dashboard.view.isHiddenOrHasHiddenAncestor, !PageCover.isCovered(dashboard.view),
              let target, link.projectID == nil || link.projectID == target.project,
              let (_, drawn, live, chat) = model.currentAgent(agent, target: target),
              link.chat === chat, drawn == agent, live == agent else { return false }
        select(live)
        return true
    }
}
