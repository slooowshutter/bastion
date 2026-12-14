import AppKit
import SwiftUI

enum DashboardPageFocus: Hashable {
    case page(DashboardPageID)
    case atWork

    var pageID: DashboardPageID? {
        if case .page(let id) = self { return id }
        return nil
    }
}

/// A key belongs only to the header that had focus when the key was pressed.
/// A menu can keep the run loop going while the page or the whole tab changes.
@MainActor
struct DashboardPageKeys {
    private let model: DashboardModel
    private let selected: DashboardPageID
    private let forward: Int
    private let registration: Int
    private let project: AgentsProject.ID?
    private let layout: PageLayout

    init(_ model: DashboardModel) {
        self.model = model
        selected = model.page
        forward = model.forward
        registration = model.appGeneration
        project = model.titleProject
        layout = model.layout()
    }

    private var active: Bool {
        guard model.page == selected, model.forward == forward, model.appGeneration == registration,
              model.titleProject == project, model.layout() == layout,
              !model.needsYou.windowHidden,
              let owner = model.owner, let dashboard = owner.dashboard, dashboard.isInHome || dashboard.isInFront,
              !owner.root.hasSheet, !owner.palette.isOpen, !owner.chief.isOn,
              let window = owner.window, dashboard.view.window === window,
              window.attachedSheet == nil, !(window.firstResponder is NSTextView),
              !PageCover.isCovered(dashboard.view) else { return false }
        return true
    }

    func handle(_ target: DashboardPageFocus, focused: DashboardPageFocus?, key: KeyEquivalent,
                modifiers: EventModifiers, present: ((NSMenu) -> Bool)? = nil, restore: () -> Void = {}) -> Bool {
        guard target == focused, key == .return || key == .space,
              modifiers.intersection([.command, .option, .shift, .control]).isEmpty,
              !(model.owner?.window?.firstResponder is NSTextView) else { return false }
        // A stale press still belongs to this button. If it bubbles up, the
        // native Space action could open the page behind the cover.
        guard active, model.activeAtWorkMenu == nil else { return true }
        switch target {
        case .page(let id): model.page = id
        case .atWork:
            guard let present else { return false }
            if presentMenu(present), active { restore() }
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
