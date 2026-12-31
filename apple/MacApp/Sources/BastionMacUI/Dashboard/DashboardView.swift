import AppKit
import BastionKit
import SwiftUI

// Card A955. The frame of the Dashboard tab (testing-ui/app/dashboard/shell.tsx):
// a row of 48 with the eight pages as quiet words, then Ideas, Talks and
// Feedback, which the web does not have (cards A1002 and A1102) (a short line
// under the page in front, the count of what waits beside "Needs you") and,
// the pill of what works now (compact below 820); under it, the page in front,
// filling the tab.
//
// Part 22, card A2206 (CONTRACTS-22.md 6.2 rule 6). In the Notion layout the
// page row is the web's as `web-home.png` shows it, in Home and in the tab:
// across the whole width, its first word 24 from the left edge and the pill 9
// from the right one, each word's hover in the theme's button corner. In
// Classic, the row stays in the pages' column.

/// The Dashboard, filling its tab.
struct DashboardView: View {
    @ObservedObject var model: DashboardModel
    @FocusState private var headerFocus: DashboardPageFocus?
    /// Card A2206. Counts the changes of the layout, so the view draws again at each; the layout itself is read when
    /// the view draws, also the first time and after a change made while it was not on the screen.
    @State private var layoutChanges = 0

    var body: some View {
        let _ = layoutChanges
        GeometryReader { proxy in
            VStack(spacing: 0) {
                // The quiet design has no row of pages: the Sidebar has Home, Needs you and "More". The room of the
                // window's bar stays, so a page never starts under it (a page that scrolls from the very top of the
                // window draws nothing at all).
                if Quiet.on {
                    Color.clear.frame(height: Quiet.bar)
                } else {
                    DashboardHeader(model: model, width: proxy.size.width, notion: AppearanceSettings.current.layout == .notion,
                                    focus: $headerFocus)
                }
                currentPage
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
        }
        .background(Color(model.look.tokens.work))
        .environment(\.colorScheme, model.look.tokens.isLight ? .light : .dark)
        .onChange(of: model.showingProjects, initial: true) { _, projects in
            if projects { model.announcements.unmount() } else { model.announcements.mount(model) }
        }
        .onDisappear { model.announcements.unmount() }
        .onChange(of: DashboardPageFocus.selected(in: model), initial: true) { _, word in
            NotificationCenter.default.post(name: HomeEvents.pageDidChange, object: model.owner?.window, userInfo: [HomeEvents.pageKey: word])
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { note in
            if let window = note.object as? NSWindow, window === model.owner?.dashboard?.presentationWindow { model.announcements.clear() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            if let window = note.object as? NSWindow, window === model.owner?.dashboard?.presentationWindow { model.announcements.restart(model) }
        }
        .onReceive(NotificationCenter.default.publisher(for: AppearanceSettings.layoutDidChange)) { _ in
            layoutChanges += 1
        }
    }

    private var currentPage: AnyView {
        if let page = model.artifacts {
            return AnyView(DashboardArtifactsPage(model: model, page: page).id(ObjectIdentifier(page)))
        }
        return DashboardPage.of(model.page).view(model)
    }
}

/// The page list and "At work".
struct DashboardHeader: View {
    @ObservedObject var model: DashboardModel
    @Environment(\.accessibilityReduceMotion) private var reduced
    let width: CGFloat
    /// Card A2206. The Notion layout's row: the whole width, the web's insets.
    let notion: Bool
    let focus: FocusState<DashboardPageFocus?>.Binding

    var body: some View {
        let row = self.row
        if notion {
            row.padding(.leading, HomeMetrics.pageRowLead).padding(.trailing, HomeMetrics.pageRowTrail)
        } else {
            row.dashboardColumn()
        }
    }

    private var row: some View {
        let look = model.look
        let keys = DashboardPageKeys(model)
        let failed = model.atWorkFailures.count
        // The web's `var(--theme-button-radius, 8px)` in the Notion layout; Classic keeps its 8.
        let radius = notion ? look.tokens.corner(look.tokens.spec.buttonRadius, height: DashboardMetrics.pageItemHeight) : PageWord.classicRadius
        return HStack(spacing: 12) {
            pages(look, radius: radius, keys: keys, failed: failed)
                .padding(.leading, -DashboardMetrics.pageItemPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
            if width >= DashboardMetrics.atWorkFrom || !model.state.running.isEmpty || model.waitingCount > 0 || failed > 0 {
                AtWorkPill(model: model, compact: width < DashboardMetrics.atWorkFrom, failed: failed, keys: keys, focus: focus)
            }
        }
        .frame(height: DashboardMetrics.header)
    }

    private func pages(_ look: DashboardLook, radius: CGFloat, keys: DashboardPageKeys, failed: Int) -> some View {
        let selected = keys.selected
        let moves = Motion.moves(AppearanceSettings.current.motion, systemReduces: reduced || Motion.systemReduces())
        return ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(DashboardPageFocus.words, id: \.self) { word in
                        if let id = word.pageID {
                            PageWord(title: word.title ?? DashboardPage.of(id).title,
                                     count: id == .needsYou ? model.needsYouPageCount : 0,
                                     failed: id == .needsYou ? failed : 0,
                                     isOn: word == selected, look: look, radius: radius, moves: moves) {
                                keys.press(word)
                            }
                            .modifier(DashboardPageButton(keys: keys, target: word, focus: focus,
                                                          tint: look.accent, radius: radius))
                            .accessibilityIdentifier("dash-nav-" + (word.title?.lowercased() ?? id.rawValue))
                            .anchorPreference(key: SelectedPageBounds.self, value: .bounds) { word == selected ? $0 : nil }
                            .id(word)
                        }
                    }
                }
                .fixedSize()
                .overlayPreferenceValue(SelectedPageBounds.self) { bounds in
                    if let bounds {
                        GeometryReader { proxy in
                            let word = proxy[bounds]
                            let inset = DashboardMetrics.pageItemPadding
                            Capsule().fill(look.strong)
                                .frame(width: max(0, word.width - 2 * inset), height: DashboardMetrics.pageMarkHeight)
                                .offset(x: word.minX + inset, y: word.maxY - DashboardMetrics.pageMarkBottom - DashboardMetrics.pageMarkHeight)
                                .animation(moves ? .timingCurve(0.2, 0, 0, 1, duration: 0.22) : nil, value: word.minX)
                        }
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }
                }
            }
            // Tabbing reveals the word without opening its page. A manual
            // scroll, hover or refresh of the current page stays put.
            .onChange(of: focus.wrappedValue) {
                if let word = focus.wrappedValue, word != .atWork { reader.scrollTo(word) }
            }
            .onChange(of: selected) {
                if let word = focus.wrappedValue, word != .atWork, word != selected { focus.wrappedValue = nil }
                reader.scrollTo(selected)
            }
            .onChange(of: model.forward) {
                focus.wrappedValue = nil
                reader.scrollTo(selected)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                if width > 0 { reader.scrollTo(focus.wrappedValue.flatMap { $0 == .atWork ? nil : $0 } ?? selected) }
            }
        }
    }
}

private struct SelectedPageBounds: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        if let next = nextValue() { value = next }
    }
}

/// One page in the list: its title, quiet unless in front.
private struct PageWord: View {
    /// The corner of a word's hover in the Classic layout.
    static let classicRadius: CGFloat = 8

    let title: String
    let count: Int
    let failed: Int
    let isOn: Bool
    let look: DashboardLook
    let radius: CGFloat
    let moves: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let label = (count > 0 ? "\(title), \(count) waiting" : title) + (failed > 0 ? ", \(failed) failed" : "")
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title).font(look.ui(DashboardMetrics.pageItemFont)).foregroundStyle(isOn || hovering ? look.strong : look.soft).fixedSize()
                if count > 0 { badge(count, status: .needsYou) }
                if failed > 0 { badge(failed, status: .failed) }
            }
            .padding(.horizontal, DashboardMetrics.pageItemPadding)
            .frame(height: DashboardMetrics.pageItemHeight)
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(hovering && !isOn ? look.tint : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(Text(verbatim: label))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func badge(_ value: Int, status: DashboardAgent.Status) -> some View {
        let tone = look.tone(status)
        return (status == .failed ? Text("\(value) failed") : Text("\(value)"))
            .font(look.ui(DashboardMetrics.pageCountFont, .medium))
            .monospacedDigit()
            .foregroundStyle(tone.text)
            .contentTransition(moves ? .numericText(value: Double(value)) : .identity)
            .animation(moves ? .timingCurve(0.2, 0, 0, 1, duration: 0.5) : nil, value: value)
            .padding(.horizontal, 5)
            .frame(minWidth: DashboardMetrics.pageCount, minHeight: DashboardMetrics.pageCount)
            .background(Capsule().fill(tone.wash))
    }
}

/// "3 running · 3 need you": what works now, as the web's Running Now pill. A click lists those agents; one
/// picked opens its chat.
private struct AtWorkPill: View {
    @ObservedObject var model: DashboardModel
    let compact: Bool
    let failed: Int
    let keys: DashboardPageKeys
    let focus: FocusState<DashboardPageFocus?>.Binding
    @State private var hovering = false
    /// Card A955c. The pill's view: its menu opens under it.
    @State private var anchor = DashboardAnchor.Box()

    var body: some View {
        let look = model.look
        let running = model.state.running.count
        // Card A955c: as the status bar counts it.
        let waiting = model.waitingCount
        let label = "At work: \(running) running, \(waiting) need you" + (failed > 0 ? ", \(failed) failed" : "")
        Button {
            keys.presentMenu { menu in
                if anchor.view != nil { return show(menu) }
                return menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
            }
        } label: {
            HStack(spacing: 7) {
                if compact && failed > 0 {
                    if running > 0 { count(running, symbol: "play.fill", color: look.accent) }
                    if waiting > 0 { count(waiting, symbol: "clock", color: look.amber) }
                    count(failed, symbol: "exclamationmark.triangle.fill", color: look.red)
                } else if compact {
                    Image(systemName: "person.2").foregroundStyle(waiting > 0 ? look.amber : look.accent)
                    Text("\(running + waiting)").font(look.ui(DashboardMetrics.smallFont, .medium)).monospacedDigit()
                } else if running == 0 && waiting == 0 && failed == 0 {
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
                    if failed > 0 {
                        if waiting > 0 || running > 0 { Text("·").font(look.ui(12.5)).foregroundStyle(look.faint) }
                        count(failed, symbol: "exclamationmark.triangle.fill", color: look.red)
                        Text("failed").font(look.ui(12.5)).foregroundStyle(look.red)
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
        .modifier(DashboardPageButton(keys: keys, target: .atWork, focus: focus, tint: look.accent, radius: 9,
                                      present: { show($0) }))
        .accessibilityLabel(Text(verbatim: label))
        .accessibilityIdentifier("dash-at-work")
        .onDisappear { model.activeAtWorkMenu = nil }
    }

    // Card A955c: under the pill, its right edges aligned, as the web's.
    private func show(_ menu: NSMenu) -> Bool {
        guard let view = anchor.view, view.window != nil else { return false }
        let x = view.bounds.maxX - menu.size.width
        let y = view.isFlipped ? view.bounds.maxY + 4 : view.bounds.minY - 4
        return menu.popUp(positioning: nil, at: NSPoint(x: x, y: y), in: view)
    }

    private func count(_ value: Int, symbol: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
            Text("\(value)").monospacedDigit()
        }
        .font(model.look.ui(DashboardMetrics.smallFont, .medium))
        .foregroundStyle(color)
    }

    private func number(_ value: Int, _ word: String, _ look: DashboardLook) -> some View {
        HStack(spacing: 4) {
            Text("\(value)").font(look.ui(12.5, .medium)).monospacedDigit().foregroundStyle(look.strong)
            Text(word).font(look.ui(12.5)).foregroundStyle(look.soft)
        }
    }

}

extension DashboardModel {
    /// Keep a direct chat item and an indented Agents action beside each other.
    func makeAtWorkMenu() -> NSMenu {
        let menu = NSMenu()
        activeAtWorkMenu = menu
        menu.autoenablesItems = false
        menu.appearance = NSAppearance(named: .darkAqua)
        func section(_ title: String, _ agents: [DashboardAgent]) {
            guard !agents.isEmpty else { return }
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            let head = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            head.isEnabled = false
            menu.addItem(head)
            for agent in agents {
                let title = agent.taskIsCode || agent.parentID != nil ? agent.name : agent.task
                if agent.status == .failed {
                    let observed = AtWorkFailure(agent, in: self)
                    let item = DockMenuAction.item(title) { [weak self, weak menu] in
                        guard let menu, let observed else { return }
                        self?.openFailedChat(agent, from: menu, observed: observed)
                    }
                    item.isEnabled = observed != nil
                    item.identifier = NSUserInterfaceItemIdentifier("dash-failed-chat-at-work-\(agent.id)")
                    item.toolTip = "Open chat for \(agent.name)"
                    menu.addItem(item)
                    continue
                }
                let target = destination(for: agent)
                let item = DockMenuAction.item(title) { [weak self, weak menu] in
                    guard let menu else { return }
                    self?.openAgent(agent, target: target, atWork: menu, inChat: true)
                }
                item.isEnabled = target != nil
                item.toolTip = "Open chat for \(agent.name)"
                menu.addItem(item)
                let depth = DockMenuAction.item("Open in Agents · \(agent.name)") { [weak self, weak menu] in
                    guard let menu else { return }
                    self?.openAgent(agent, target: target, atWork: menu)
                }
                depth.indentationLevel = 1
                depth.isEnabled = target != nil
                depth.identifier = NSUserInterfaceItemIdentifier("dash-open-agent-at-work-\(agent.id)")
                menu.addItem(depth)
            }
        }
        // Card A955c: the same list as its count, the status bar's.
        section("Needs you", state.waiting)
        section("Running", state.running)
        section("Failed", atWorkFailures)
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
