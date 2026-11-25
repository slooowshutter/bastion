import SwiftUI

// Card A1001 (CONTRACTS-10.md 5.1). The tab bar of the phone: Workspaces and
// Ideas. It sits under the first screen of each tab and leaves with it when
// a screen is pushed over it, as a tab bar of iOS does.

private typealias C = PhoneTheme.Color
private typealias T = PhoneTheme.TabBar

/// The main screens of the phone.
enum PhoneTab: String, CaseIterable, Sendable {
    case workspaces
    case ideas

    var title: String {
        switch self {
        case .workspaces: "Workspaces"
        case .ideas: "Ideas"
        }
    }

    func symbol(selected: Bool) -> String {
        switch self {
        case .workspaces: selected ? "rectangle.stack.fill" : "rectangle.stack"
        case .ideas: selected ? "lightbulb.fill" : "lightbulb"
        }
    }
}

struct PhoneTabBar: View {
    var selected: PhoneTab
    /// A talk runs: the Ideas tab shows a green dot while another tab is on screen.
    var talking = false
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
        .accessibilityLabel(tab == .ideas && talking ? "\(tab.title), a talk runs" : tab.title)
        .accessibilityAddTraits(on ? [.isSelected] : [])
        .accessibilityIdentifier("tab.\(tab.rawValue)")
    }
}

extension View {
    /// The tab bar under the first screen of a tab, with `tab` selected. It
    /// stays under the keyboard, as the bar of iOS does.
    func phoneTabBar(
        _ tab: PhoneTab, talking: Bool = false, select: @escaping @MainActor @Sendable (PhoneTab) -> Void = { _ in }
    ) -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) {
            PhoneTabBar(selected: tab, talking: talking, select: select)
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
    }
}
