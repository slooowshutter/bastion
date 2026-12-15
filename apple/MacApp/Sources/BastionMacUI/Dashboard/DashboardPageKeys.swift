import AppKit
import SwiftUI

enum DashboardPageFocus: Hashable {
    case page(DashboardPageID)
    case projects
    case bookmarks
    case artifacts
    case atWork

    var title: String? {
        switch self {
        case .projects: "Projects"
        case .bookmarks: "Bookmarks"
        case .artifacts: "Artifacts"
        case .page, .atWork: nil
        }
    }

    var pageID: DashboardPageID? {
        switch self {
        case .page(let id): id
        case .projects: .overview
        case .bookmarks: .ideas
        case .artifacts: .machines
        case .atWork: nil
        }
    }
}

/// A key belongs only to the header that had focus when the key was pressed.
/// A menu can keep the run loop going while the page or the whole tab changes.
@MainActor
struct DashboardPageKeys {
    private let model: DashboardModel
    let selected: DashboardPageFocus
    private let forward: Int
    private let registration: Int
    private let ownerID: ObjectIdentifier?
    private let placement: UUID?
    private let project: AgentsProject.ID?
    private let visit: UUID
    private let layout: PageLayout

    init(_ model: DashboardModel) {
        self.model = model
        selected = .selected(in: model)
        forward = model.forward
        registration = model.appGeneration
        let owner = model.owner
        ownerID = owner.map(ObjectIdentifier.init)
        placement = owner?.dashboard?.placement
        project = model.titleProject
        visit = model.overviewVisit
        layout = model.layout()
    }

    private func active(keyboard: Bool, overviewNavigation: Bool = false) -> Bool {
        guard DashboardPageFocus.selected(in: model) == selected, model.forward == forward, model.appGeneration == registration,
              model.titleProject == project, model.overviewVisit == visit, model.layout() == layout,
              !model.needsYou.windowHidden else { return false }
        guard let owner = model.owner else { return !keyboard && ownerID == nil }
        guard let dashboard = owner.dashboard, dashboard.placement == placement, ObjectIdentifier(owner) == ownerID,
              dashboard.allowsPresentationAction, dashboard.isInHome || dashboard.isInFront,
              !owner.root.hasSheet, !owner.palette.isOpen, !owner.chief.isOn,
              let window = dashboard.presentationWindow,
              window.attachedSheet == nil, !keyboard || !(window.firstResponder is NSTextView) else { return false }
        let page = dashboard.view
        if overviewNavigation {
            let visible = page.visibleRect.intersection(page.bounds)
            return !page.isHiddenOrHasHiddenAncestor && !visible.isEmpty && !PageCover.isCovered(page, in: visible)
        }
        return !PageCover.isCovered(page)
    }

    var canPress: Bool { active(keyboard: false) && model.activeAtWorkMenu == nil }

    fileprivate var canNavigateOverview: Bool {
        active(keyboard: false, overviewNavigation: true) && model.activeAtWorkMenu == nil
    }

    func press(_ target: DashboardPageFocus) {
        guard canPress else { return }
        target.open(in: model) { model.page = $0 }
    }

    func handle(_ target: DashboardPageFocus, focused: DashboardPageFocus?, key: KeyEquivalent,
                modifiers: EventModifiers, present: ((NSMenu) -> Bool)? = nil, restore: () -> Void = {}) -> Bool {
        guard target == focused, key == .return || key == .space,
              modifiers.intersection([.command, .option, .shift, .control]).isEmpty,
              !(model.owner?.dashboard?.presentationWindow?.firstResponder is NSTextView) else { return false }
        // A stale press still belongs to this button. If it bubbles up, the
        // native Space action could open the page behind the cover.
        guard active(keyboard: true), model.activeAtWorkMenu == nil else { return true }
        switch target {
        case .page, .projects, .bookmarks, .artifacts: target.open(in: model) { model.page = $0 }
        case .atWork:
            guard let present else { return false }
            if presentMenu(present), active(keyboard: true) { restore() }
        }
        return true
    }

    /// NSMenu handles navigation and Escape. Restore focus only for a dismissal
    /// of this very menu, never after following a chat or opening Agents.
    @discardableResult
    func presentMenu(_ present: (NSMenu) -> Bool) -> Bool {
        let menu = model.makeAtWorkMenu()
        defer { if model.activeAtWorkMenu === menu { model.activeAtWorkMenu = nil } }
        return !present(menu) && model.activeAtWorkMenu === menu
    }
}

extension DashboardModel {
    func acceptsOverviewAction(_ visit: UUID) -> Bool {
        page == .overview && !showingProjects && overviewVisit == visit && DashboardPageKeys(self).canNavigateOverview
    }
}

struct DashboardPageButton: ViewModifier {
    let keys: DashboardPageKeys
    let target: DashboardPageFocus
    let focus: FocusState<DashboardPageFocus?>.Binding
    let tint: Color
    let radius: CGFloat
    var present: ((NSMenu) -> Bool)?

    func body(content: Content) -> some View {
        content
            .focusable()
            .focusEffectDisabled()
            .focused(focus, equals: target)
            .overlay {
                if focus.wrappedValue == target {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(tint, lineWidth: SettingsMetrics.cardOutlineOn)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .onKeyPress(keys: [.return, .space], phases: .down) { event in
                let handled = keys.handle(target, focused: focus.wrappedValue, key: event.key,
                                          modifiers: event.modifiers, present: present) {
                    if focus.wrappedValue == nil { focus.wrappedValue = target }
                }
                return handled ? .handled : .ignored
            }
    }
}
