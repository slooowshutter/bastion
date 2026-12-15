import AppKit
import SwiftUI

/// Navigation starts at the button holding the keyboard, which can differ
/// from the selected value when the owner tabs into a group.
@MainActor
struct DashboardChoiceKeys<ID: Hashable> {
    let choices: [ID]
    let select: (ID) -> Bool

    func move(from focused: ID?, key: KeyEquivalent, modifiers: EventModifiers, rtl: Bool) -> ID? {
        guard modifiers.intersection([.command, .option, .shift, .control]).isEmpty,
              let focused, let index = choices.firstIndex(of: focused) else { return nil }
        let next: ID
        switch key {
        case .home: next = choices[choices.startIndex]
        case .end: next = choices[choices.count - 1]
        case .leftArrow, .rightArrow, .upArrow, .downArrow:
            let back = key == .upArrow || key == (rtl ? .rightArrow : .leftArrow)
            next = choices[(index + (back ? choices.count - 1 : 1)) % choices.count]
        default: return nil
        }
        return select(next) ? next : nil
    }
}

extension DashboardModel {
    private func acceptsOverviewKey(_ visit: UUID, placement: UUID?) -> Bool {
        guard page == .overview, layout() == .classic, !showingProjects, overviewVisit == visit,
              let owner, let dashboard = owner.dashboard, dashboard.isInHome || dashboard.isInFront,
              !owner.root.hasSheet, !owner.palette.isOpen, !owner.chief.isOn,
              dashboard.placement == placement, dashboard.allowsPresentationAction,
              !needsYou.cover.covered, let window = dashboard.presentationWindow, window.attachedSheet == nil,
              !(window.firstResponder is NSTextView) else { return false }
        return true
    }

    var filterKeys: DashboardChoiceKeys<DashboardFilter> {
        DashboardChoiceKeys(choices: DashboardFilter.allCases) { [weak self, filter, overviewVisit, placement = owner?.dashboard?.placement] next in
            guard let self, self.acceptsOverviewKey(overviewVisit, placement: placement), self.filter == filter else { return false }
            if next != filter { self.filter = next }
            return true
        }
    }

    func spendKeys(_ usage: DashboardUsage) -> DashboardChoiceKeys<DashboardUsagePeriod> {
        let period = usage.data.period
        let host = usage.usage()?.host()
        return DashboardChoiceKeys(choices: DashboardUsagePeriod.allCases) { [weak self, weak usage, overviewVisit, placement = owner?.dashboard?.placement] next in
            guard let self, self.acceptsOverviewKey(overviewVisit, placement: placement), let usage, usage.data.asked, !usage.data.notConnected,
                  usage.data.period == period, !usage.hostChanged, let host, let current = usage.usage()?.host(),
                  current.id == host.id, current.connection === host.connection else { return false }
            usage.selectPeriod(next)
            return true
        }
    }
}

struct DashboardChoiceButton<ID: Hashable>: ViewModifier {
    let id: ID
    let keys: DashboardChoiceKeys<ID>?
    let focus: FocusState<ID?>.Binding
    let tint: Color
    let radius: CGFloat
    @Environment(\.layoutDirection) private var layout

    @ViewBuilder func body(content: Content) -> some View {
        if let keys {
            content
                .focusable()
                .focusEffectDisabled()
                .focused(focus, equals: id)
                .overlay {
                    if focus.wrappedValue == id {
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .strokeBorder(tint, lineWidth: SettingsMetrics.cardOutlineOn)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .home, .end], phases: .down) { event in
                    guard focus.wrappedValue == id,
                          let next = keys.move(from: id, key: event.key, modifiers: event.modifiers, rtl: layout == .rightToLeft)
                    else { return .ignored }
                    focus.wrappedValue = next
                    return .handled
                }
        } else {
            content
        }
    }
}
