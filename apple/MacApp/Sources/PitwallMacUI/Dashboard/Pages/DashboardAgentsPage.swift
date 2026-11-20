import AppKit
import PitwallKit
import SwiftUI

// Card A964. The Dashboard's page "Agents" (testing-ui/app/dashboard/pages/agents.tsx): on the left, who runs under
// whom, each lead of a workspace with the agents it started under it, joined by the line (affectUI's Agent Tree),
// with the counts and the agents that wait or failed; on the right, the agent in front: the request it waits on with
// the buttons of its chat's card, its last tool calls (Agent Monitor), and the tools those calls used (Tool Access
// Map). A click on a card puts its agent in front; a double click, or "Log", opens its chat. In a narrow tab the two
// stack. Only what the app knows: no cost and no time of a turn (the app keeps none), and no tool an agent has not
// used (the app does not keep an agent's list of tools).

extension DashboardPage {
    static let agents = DashboardPage(id: .agents, title: "Agents") { model in AnyView(DashboardAgentsPage(model: model)) }
}

/// The identifiers that the tests find the parts by.
enum AgentsID {
    static let page = "dashboard.page.agents"
    static func card(_ id: String) -> String { "dashboard.agents.card.\(id)" }
    static let monitor = "dashboard.agents.monitor"
    /// The page's scroll view, as a space: the block of the agent in front is watched in it.
    static let scroll = "dashboard.agents.scroll"
    static let tools = "dashboard.agents.tools"
}

/// The values of the page, each with the web's (agent-tree-clean, agent-monitor-clean, tool-access-map-clean).
enum AgentsMetrics {
    /// The agent in front sits at the right from this width of the page, 548 wide (`@[1040px]:grid-cols-[1fr_548px]`).
    static let sideFrom: CGFloat = 1040
    static let side: CGFloat = 548
    /// A level of the tree is 32 in; the line runs 12 in from the card above, its elbow to the card's head.
    static let indent: CGFloat = 32
    static let lineInset: CGFloat = 20
    static let elbowY: CGFloat = 22
    static let cardGap: CGFloat = 10
    static let cardPadding: CGFloat = 12
    static let cardHeight: CGFloat = 112
    static let ring: CGFloat = 1.5
    /// The request's input scrolls past this height: about 8 lines, as the chat's card (`approvalBoxMaxLines`).
    static let boxMost: CGFloat = 132
    /// The tool graph: a tool's tile, and the agent's card in the middle.
    static let toolTile: CGFloat = 46
    static let toolWidth: CGFloat = 150
    static let toolGap: CGFloat = 12
    static let toolCenter: CGFloat = 184
    /// The least width of the agent's card in the tool graph: a narrower graph takes from the tools' tiles.
    static let centerLeast: CGFloat = 120
}

/// The page: the tree, and the agent in front at its right (or under it).
struct DashboardAgentsPage: View {
    @ObservedObject var model: DashboardModel
    /// The tab's: the agent in front, pinned while the tab lives, and its window's chats.
    @ObservedObject private var link: AgentsLink
    /// Each click that puts an agent in front: a narrow tab scrolls to it.
    @State private var clicks = 0
    @State private var folded: Set<String>?

    init(model: DashboardModel) {
        _model = ObservedObject(wrappedValue: model)
        _link = ObservedObject(wrappedValue: AgentsLink.of(model))
    }

    var body: some View {
        let state = model.state
        let front = link.front(in: state)
        GeometryReader { proxy in
            let stacked = proxy.size.width < AgentsMetrics.sideFrom
            let visible = CGRect(origin: .zero, size: proxy.size)
            ScrollViewReader { scroller in
                ScrollView {
                    VStack(alignment: .leading, spacing: DashboardMetrics.gap) {
                        AgentsHead(model: model) { choose($0) }
                        if state.all.isEmpty {
                            AgentsEmpty(look: model.look)
                        } else if !stacked {
                            HStack(alignment: .top, spacing: DashboardMetrics.gap) {
                                tree(front)
                                side(front, visible: visible).frame(width: AgentsMetrics.side)
                            }
                        } else {
                            tree(front)
                            side(front, visible: visible).id(AgentsID.monitor)
                        }
                    }
                    .padding(.top, DashboardMetrics.pageTop + 6)
                    .padding(.bottom, DashboardMetrics.pageBottom)
                    .dashboardColumn()
                }
                .coordinateSpace(.named(AgentsID.scroll))
                // Stacked (a narrow tab): the agent a click puts in front is under the tree, so it comes into view;
                // its request waits its delay again from there.
                .onChange(of: clicks) {
                    guard stacked else { return }
                    withAnimation(Motion.moves ? .easeOut(duration: 0.3) : nil) { scroller.scrollTo(AgentsID.monitor, anchor: .top) }
                    link.scrolled()
                }
            }
        }
        .background(
            AgentsWindowReader(
                found: { [link] chat in
                    if link.chat !== chat { link.chat = chat }
                    // In a window again (a tab put back): on the screen.
                    link.appeared()
                },
                left: { [link] in link.disappeared() })
        )
        .onAppear { link.appeared() }
        .onDisappear { link.disappeared() }
        .accessibilityIdentifier(AgentsID.page)
    }

    /// Puts an agent in front.
    private func choose(_ id: String) {
        link.pin(id)
        clicks += 1
    }

    private func tree(_ front: DashboardAgent?) -> some View {
        AgentsTree(
            model: model, front: front?.id, folded: folded ?? AgentsData.foldedAtFirst(model.state),
            select: { choose($0) },
            fold: { id in
                var next = folded ?? AgentsData.foldedAtFirst(model.state)
                if next.contains(id) { next.remove(id) } else { next.insert(id) }
                folded = next
            })
            .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    /// The block in view and still: where the page's scroll view shows it, each time it moves.
    private struct Place: Equatable {
        let frame: CGRect
        let visible: CGRect
    }

    @ViewBuilder
    private func side(_ front: DashboardAgent?, visible: CGRect) -> some View {
        if let front {
            let detail = link.detail(of: front, timeZone: model.timeZone, locale: model.locale)
            VStack(alignment: .leading, spacing: DashboardMetrics.gap) {
                AgentsMonitor(model: model, link: link, detail: detail)
                    .onGeometryChange(for: Place.self) { Place(frame: $0.frame(in: .named(AgentsID.scroll)), visible: visible) } action: { [link] place in
                        link.saw(place.frame, in: place.visible)
                    }
                AgentsTools(model: model, link: link, front: front, detail: detail) { choose($0) }
            }
        }
    }
}

/// Finds the window's chats: the dock window's controller the page is in.
private struct AgentsWindowReader: NSViewRepresentable {
    let found: @MainActor (ChatController?) -> Void
    /// The page left its window: it is off the screen.
    let left: @MainActor () -> Void

    func makeNSView(context: Context) -> AgentsWindowView {
        AgentsWindowView(found: found, left: left)
    }

    func updateNSView(_ view: AgentsWindowView, context: Context) {
        view.found = found
        view.left = left
        view.tell()
    }
}

final class AgentsWindowView: NSView {
    var found: @MainActor (ChatController?) -> Void
    var left: @MainActor () -> Void

    init(found: @escaping @MainActor (ChatController?) -> Void, left: @escaping @MainActor () -> Void) {
        self.found = found
        self.left = left
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window == nil else { return tell() }
        // After this pass of the views, unless it came back meanwhile.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.window == nil else { return }
            self.left()
        }
    }

    func tell() {
        guard let controller = window?.windowController as? DockWindowController else { return }
        let chat = controller.chat
        // After this pass of the view, while still in its window: the page draws again with it.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.window != nil else { return }
            self.found(chat)
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// With no chat at all.
private struct AgentsEmpty: View {
    let look: DashboardLook

    var body: some View {
        Text("No agent yet: each chat is one, with the agents it starts under it.")
            .font(look.ui(DashboardMetrics.bodyFont))
            .foregroundStyle(look.muted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 24)
    }
}
