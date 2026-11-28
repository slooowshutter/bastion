import AppKit
import BastionKit
import SwiftUI

// Card A955. The frame of the Dashboard tab (testing-ui/app/dashboard/shell.tsx):
// a row of 48 with the eight pages as quiet words, then Ideas, Talks and
// Feedback, which the web does not have (cards A1002 and A1102) (a short line
// under the page in front, the count of what waits beside "Needs you") and,
// from 820 wide, the pill of what works now; under it, the page in front,
// filling the tab.

/// The Dashboard, filling its tab.
struct DashboardView: View {
    @ObservedObject var model: DashboardModel

    var body: some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                DashboardHeader(model: model, width: proxy.size.width)
                DashboardPage.of(model.page).view(model)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
        }
        .background(Color(model.look.tokens.work))
        .environment(\.colorScheme, .dark)
    }
}

/// The page list and "At work".
private struct DashboardHeader: View {
    @ObservedObject var model: DashboardModel
    let width: CGFloat

    var body: some View {
        let look = model.look
        HStack(spacing: 12) {
            // A tab too narrow for the eight words scrolls them sideways, as the web's list does.
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(DashboardPage.listed) { page in
                        PageWord(
                            title: page.title, count: page.id == .needsYou ? model.needsYouPageCount : 0, isOn: page.id == model.page, look: look
                        ) { model.page = page.id }
                    }
                }
                .fixedSize()
            }
            .padding(.leading, -DashboardMetrics.pageItemPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            if width >= DashboardMetrics.atWorkFrom { AtWorkPill(model: model) }
        }
        .frame(height: DashboardMetrics.header)
        .dashboardColumn()
    }
}

/// One page in the list: its title, quiet unless in front, with the short line under the page in front.
private struct PageWord: View {
    let title: String
    let count: Int
    let isOn: Bool
    let look: DashboardLook
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title).font(look.ui(DashboardMetrics.pageItemFont)).foregroundStyle(isOn || hovering ? look.strong : look.soft).fixedSize()
                if count > 0 {
                    Text("\(count)")
                        .font(look.ui(DashboardMetrics.pageCountFont, .medium))
                        .monospacedDigit()
                        .foregroundStyle(look.amber)
                        .padding(.horizontal, 5)
                        .frame(minWidth: DashboardMetrics.pageCount, minHeight: DashboardMetrics.pageCount)
                        .background(Capsule().fill(Color(DashboardLook.amber, alpha: 0.16)))
                }
            }
            .padding(.horizontal, DashboardMetrics.pageItemPadding)
            .frame(height: DashboardMetrics.pageItemHeight)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(hovering && !isOn ? look.tint : Color.clear))
            .overlay(alignment: .bottom) {
                if isOn {
                    Capsule().fill(look.strong).frame(height: DashboardMetrics.pageMarkHeight)
                        .padding(.horizontal, DashboardMetrics.pageItemPadding).padding(.bottom, DashboardMetrics.pageMarkBottom)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(count > 0 ? "\(title), \(count) waiting" : title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// "3 running · 3 need you": what works now, as the web's Running Now pill. A click lists those agents; one
/// picked opens its chat.
private struct AtWorkPill: View {
    @ObservedObject var model: DashboardModel
    @State private var hovering = false
    /// Card A955c. The pill's view: its menu opens under it.
    @State private var anchor = DashboardAnchor.Box()

    var body: some View {
        let look = model.look
        let running = model.state.running.count
        // Card A955c: as the status bar counts it.
        let waiting = model.waitingCount
        Button {
            // Card A955c: under the pill, its right edges aligned, as the web's.
            let menu = menu()
            if let view = anchor.view {
                let x = view.bounds.maxX - menu.size.width
                menu.popUp(positioning: nil, at: NSPoint(x: x, y: view.isFlipped ? view.bounds.maxY + 4 : view.bounds.minY - 4), in: view)
            } else {
                menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
            }
        } label: {
            HStack(spacing: 7) {
                if running == 0 && waiting == 0 {
                    Text("No agent at work").font(look.ui(12.5)).foregroundStyle(look.soft)
                } else {
                    if running > 0 {
                        Circle().strokeBorder(look.accent, lineWidth: 1.5).frame(width: 8, height: 8)
                        number(running, "running", look)
                    }
                    if running > 0 && waiting > 0 { Text("·").font(look.ui(12.5)).foregroundStyle(look.faint) }
                    if waiting > 0 {
                        Circle().fill(look.amber).frame(width: 6, height: 6)
                        number(waiting, waiting == 1 ? "needs you" : "need you", look)
                    }
                }
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(look.muted)
            }
            .padding(.horizontal, 12)
            .frame(height: DashboardMetrics.atWorkHeight)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(hovering ? look.card.opacity(0.9) : look.card.opacity(0.7)))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(look.hairline, lineWidth: 0.5))
            .background(DashboardAnchor(box: anchor))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel("At work: \(running) running, \(waiting) need you")
    }

    private func number(_ value: Int, _ word: String, _ look: DashboardLook) -> some View {
        HStack(spacing: 4) {
            Text("\(value)").font(look.ui(12.5, .medium)).monospacedDigit().foregroundStyle(look.strong)
            Text(word).font(look.ui(12.5)).foregroundStyle(look.soft)
        }
    }

    /// The agents that wait for the owner, then those that run; one picked opens its chat.
    private func menu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.appearance = NSAppearance(named: .darkAqua)
        func section(_ title: String, _ agents: [DashboardAgent]) {
            guard !agents.isEmpty else { return }
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            let head = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            head.isEnabled = false
            menu.addItem(head)
            for agent in agents {
                let item = DockMenuAction.item("\(agent.taskIsCode ? agent.name : agent.task)") { [model] in model.openChat(agent) }
                item.toolTip = agent.name
                menu.addItem(item)
            }
        }
        // Card A955c: the same list as its count, the status bar's.
        section("Needs you", model.state.waiting)
        section("Running", model.state.running)
        if menu.items.isEmpty {
            let none = NSMenuItem(title: "No agent works right now.", action: nil, keyEquivalent: "")
            none.isEnabled = false
            menu.addItem(none)
        }
        return menu
    }
}

/// Card A955c. The view under a SwiftUI view, for a menu that opens under it.
struct DashboardAnchor: NSViewRepresentable {
    @MainActor
    final class Box {
        weak var view: NSView?
    }

    let box: Box

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        box.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        box.view = view
    }
}
