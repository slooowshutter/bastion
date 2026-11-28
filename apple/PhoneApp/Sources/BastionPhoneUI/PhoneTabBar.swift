import SwiftUI

// Card A1001 (CONTRACTS-10.md 5.1). The tab bar of the phone: Workspaces,
// Needs you (card A1713, CONTRACTS-17.md 11.2) and Ideas. It sits under the
// first screen of each tab and leaves with it when a screen is pushed over
// it, as a tab bar of iOS does.

private typealias C = PhoneTheme.Color
private typealias T = PhoneTheme.TabBar

extension PhoneTheme.TabBar {
    /// Card A1713. The red count of Needs you, over the top right of its icon.
    static let badgeSize: CGFloat = 11
    static let badgeHeight: CGFloat = 17
    static let badgeSide: CGFloat = 5
    /// How far the middle of the count sits right of, and above, the corner of the icon.
    static let badgeOffset: CGFloat = 6
    /// Above this the count says "99+".
    static let badgeMost = 99
}

/// The main screens of the phone.
enum PhoneTab: String, CaseIterable, Sendable {
    case workspaces
    case needsYou
    case ideas

    var title: String {
        switch self {
        case .workspaces: "Workspaces"
        case .needsYou: "Needs you"
        case .ideas: "Ideas"
        }
    }

    func symbol(selected: Bool) -> String {
        switch self {
        case .workspaces: selected ? "rectangle.stack.fill" : "rectangle.stack"
        case .needsYou: selected ? "hand.raised.fill" : "hand.raised"
        case .ideas: selected ? "lightbulb.fill" : "lightbulb"
        }
    }
}

struct PhoneTabBar: View {
    var selected: PhoneTab
    /// A talk runs: the Ideas tab shows a green dot while another tab is on screen.
    var talking = false
    /// Card A1713. The items of Needs you that stop an agent: a red count on its tab.
    var needsYou = 0
    var select: @MainActor @Sendable (PhoneTab) -> Void = { _ in }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(PhoneTab.allCases, id: \.self) { tab in
                item(tab)
            }
        }
        .frame(minHeight: T.height)
        .background(C.bg.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { PhoneHairline() }
        // The list fades into the bar, as the chat fades into its composer.
        .overlay(alignment: .top) {
            LinearGradient(colors: [C.bg.opacity(0), C.bg], startPoint: .top, endPoint: .bottom)
                .frame(height: PhoneTheme.Chat.fade)
                .offset(y: -PhoneTheme.Chat.fade)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tabbar")
    }

    private func item(_ tab: PhoneTab) -> some View {
        let on = tab == selected
        return Button { select(tab) } label: {
            VStack(spacing: T.iconToLabel) {
                Image(systemName: tab.symbol(selected: on))
                    .phoneFont(T.icon, on ? .semibold : .regular)
                    .overlay(alignment: .topTrailing) {
                        if tab == .ideas, talking, !on {
                            Circle()
                                .fill(C.add)
                                .frame(width: T.talkDot, height: T.talkDot)
                                .offset(x: T.talkDotOffset, y: -T.talkDotOffset / 2)
                                .accessibilityHidden(true)
                        }
                        if tab == .needsYou, needsYou > 0 {
                            NeedsYouBadge(count: needsYou)
                        }
                    }
                Text(tab.title)
                    .phoneFont(T.labelSize, .medium)
                    .lineLimit(1)
            }
            .foregroundStyle(on ? C.accent : C.mute)
            .frame(maxWidth: .infinity, minHeight: T.height)
            .contentShape(Rectangle())
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityLabel(Self.spoken(tab, talking: talking, needsYou: needsYou))
        .accessibilityAddTraits(on ? [.isSelected] : [])
        .accessibilityIdentifier("tab.\(tab.rawValue)")
    }

    /// "Ideas, a talk runs"; "Needs you, 2 agents stopped".
    static func spoken(_ tab: PhoneTab, talking: Bool, needsYou: Int) -> String {
        switch tab {
        case .ideas where talking: "\(tab.title), a talk runs"
        case .needsYou where needsYou > 0: "\(tab.title), \(needsYou) \(needsYou == 1 ? "agent" : "agents") stopped"
        default: tab.title
        }
    }
}

/// The red count of Needs you: a pill that grows with its digits, in the
/// theme's red, the number in the screen's color as the accent square of a
/// head has its letter.
private struct NeedsYouBadge: View {
    var count: Int

    @Environment(\.dynamicTypeSize) private var setting

    var body: some View {
        let factor = PhoneTheme.factor(setting)
        Text(count > T.badgeMost ? "\(T.badgeMost)+" : "\(count)")
            .phoneFont(T.badgeSize, .bold)
            .monospacedDigit()
            .foregroundStyle(C.bg)
            .lineLimit(1)
            .padding(.horizontal, T.badgeSide * factor)
            .frame(minWidth: T.badgeHeight * factor, minHeight: T.badgeHeight * factor)
            .background(Capsule().fill(C.del))
            .fixedSize()
            .offset(x: T.badgeOffset * factor, y: -T.badgeOffset * factor)
            .accessibilityHidden(true)
    }
}

extension View {
    /// The tab bar under the first screen of a tab, with `tab` selected. It
    /// stays under the keyboard, as the bar of iOS does.
    func phoneTabBar(
        _ tab: PhoneTab, talking: Bool = false, needsYou: Int = 0, select: @escaping @MainActor @Sendable (PhoneTab) -> Void = { _ in }
    ) -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) {
            PhoneTabBar(selected: tab, talking: talking, needsYou: needsYou, select: select)
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
    }
}
