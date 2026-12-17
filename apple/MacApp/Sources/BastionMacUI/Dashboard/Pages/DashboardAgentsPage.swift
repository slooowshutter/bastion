import AppKit
import BastionKit
import SwiftUI

// Card A964. The Dashboard's page "Agents" (testing-ui/app/dashboard/pages/agents.tsx): on the left, who runs under
// whom, each lead of a workspace with the agents it started under it, joined by the line (affectUI's Agent Tree),
// with the counts and the agents that wait or failed; on the right, the agent in front: the request it waits on with
// the buttons of its chat's card, its last tool calls (Agent Monitor), and the tools those calls used (Tool Access
// Map). A click on a card puts its agent in front; a double click, or "Log", opens its chat. In a narrow tab the two
// stack. The owner can ask the selected agent's Mac for its recorded turns today and its current tool access.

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
enum DashboardAgentsMetrics {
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
    static let toolBridge: CGFloat = 24
    /// Below this card width the tools stack so a status and count still fit.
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
    @State private var usage = AgentsFleetUsage()
    @State private var leadOrder: [DashboardRowKey] = []

    init(model: DashboardModel) {
        _model = ObservedObject(wrappedValue: model)
        _link = ObservedObject(wrappedValue: AgentsLink.of(model))
    }

    var body: some View {
        let state = link.visible(in: model.state)
        let ordered = AgentsData.forTree(state, keeping: leadOrder)
        let front = link.front(in: state)
        let fleet = AgentsFleetTarget(in: model, link: link, matching: usage.target)
        let reports = fleet == nil ? [:] : usage.reports
        let visit = link.projectVisit
        GeometryReader { proxy in
            let stacked = proxy.size.width < DashboardAgentsMetrics.sideFrom
            let visible = CGRect(origin: .zero, size: proxy.size)
            ScrollViewReader { scroller in
                ScrollView {
                    VStack(alignment: .leading, spacing: DashboardMetrics.gap) {
                        AgentsHead(model: model, link: link, state: model.layout() == .notion ? ordered : state) { choose($0, visit: visit) }
                        if !model.isFixture, let work = model.registeredApp()?.work, model.owner?.work === work {
                            AgentsFleetControls(model: model, link: link, usage: usage, shown: fleet, updates: work.objectWillChange)
                        }
                        if !stacked, front != nil || link.showsChief {
                            HStack(alignment: .top, spacing: DashboardMetrics.gap) {
                                tree(front, in: ordered, reports: reports)
                                side(front, in: state, visible: visible).frame(width: DashboardAgentsMetrics.side)
                            }
                        } else {
                            tree(front, in: ordered, reports: reports)
                            side(front, in: state, visible: visible).id(AgentsID.monitor)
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
                link: link,
                found: { [link] chat in
                    if link.chat !== chat { link.chat = chat }
                    // In a window again (a tab put back): on the screen.
                    link.appeared()
                },
                left: { [link] in link.disappeared() },
                moved: { [link] in link.pageMoved() },
                shows: { [link] shows in if shows { link.cameBack() } else { link.disappeared() } })
        )
        .onAppear { link.appeared() }
        .onChange(of: model.state.leads.map(AgentsData.leadKey), initial: true) {
            // Remember every project, including leads temporarily hidden by the sidebar filter.
            leadOrder = AgentsData.forTree(model.state, keeping: leadOrder).leads.map(AgentsData.leadKey)
        }
        .onChange(of: link.runToReveal, initial: true) { _, run in
            guard let run else { return }
            link.runToReveal = nil
            if let front, AgentsLink.shown(front) == run { reveal(front) }
        }
        .onDisappear {
            leadOrder = []
            link.disappeared()
        }
        .accessibilityIdentifier(AgentsID.page)
    }

    /// Puts an agent in front.
    private func choose(_ agent: DashboardAgent, visit: UUID, scroll: Bool = true) {
        if agent.isChief {
            guard let live = AgentsData.agent(agent.id, in: model.state), live.isChief,
                  AgentsLink.shown(live) == AgentsLink.shown(agent) else { return }
            return chooseChief(visit: visit)
        }
        guard visit == link.projectVisit, model.page == .agents, model.allowsDashboardAction,
              link.pin(agent, in: model.state) else { return }
        reveal(agent, scroll: scroll)
    }

    private func chooseChief(visit: UUID) {
        guard visit == link.projectVisit, model.page == .agents, model.allowsDashboardAction else { return }
        link.selectChief()
        clicks += 1
    }

    private func reveal(_ agent: DashboardAgent, scroll: Bool = true) {
        let current = folded ?? AgentsData.foldedAtFirst(model.state)
        let revealed = AgentsData.revealing(agent.id, in: model.state, folded: current)
        if revealed != current { folded = revealed }
        if scroll { clicks += 1 }
    }

    private func tree(_ front: DashboardAgent?, in state: DashboardState, reports: [String: AgentFleetReport]) -> some View {
        let visit = link.projectVisit
        return VStack(alignment: .leading, spacing: DashboardAgentsMetrics.cardGap) {
            AgentsChiefCard(look: model.look, chief: model.chief, selected: link.showsChief) {
                chooseChief(visit: visit)
            }
            if state.leads.isEmpty {
                AgentsEmpty(look: model.look, link: link,
                            project: state.emptyProjects.first(where: { $0.id == link.projectID }))
            } else {
                leads(front, in: AgentsChief.ordinary(state), visit: visit, reports: reports)
            }
        }
    }

    private func leads(_ front: DashboardAgent?, in state: DashboardState, visit: UUID, reports: [String: AgentFleetReport]) -> some View {
        AgentsTree(
            model: model, link: link, state: state, front: front?.id,
            folded: folded ?? AgentsData.foldedAtFirst(model.state), fleet: reports,
            select: { choose($0, visit: visit) },
            fold: { id in
                guard visit == link.projectVisit, model.page == .agents, model.allowsDashboardAction else { return }
                var next = folded ?? AgentsData.foldedAtFirst(model.state)
                if next.contains(id) { next.remove(id) } else { next.insert(id) }
                folded = next
            })
            .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private func side(_ front: DashboardAgent?, in state: DashboardState, visible: CGRect) -> some View {
        if link.showsChief {
            AgentsChiefDetail(model: model, link: link)
        } else if let front {
            let detail = link.detail(of: front, timeZone: model.timeZone, locale: model.locale)
            let visit = link.projectVisit
            VStack(alignment: .leading, spacing: DashboardMetrics.gap) {
                AgentsMonitor(model: model, link: link, detail: detail, visible: visible)
                if !model.isFixture, let work = model.registeredApp()?.work, model.owner?.work === work {
                    AgentsRecordedTurns(model: model, link: link, agent: front, updates: work.objectWillChange)
                }
                // Keyboard navigation stays in the tool group, even in a stacked page.
                AgentsTools(model: model, link: link, state: AgentsChief.ordinary(state), front: front, detail: detail) { choose($0, visit: visit, scroll: false) }
            }
        }
    }
}

/// Finds the window's chats (the dock window's controller the page is in), and tells when the page leaves its
/// window, moves on the screen (its window moves or changes its size, a view that holds it is laid out again: a
/// group maximized, a panel added beside it), or its window stops or starts showing (hidden behind others, in the
/// Dock, the app hidden).
private struct AgentsWindowReader: NSViewRepresentable {
    let link: AgentsLink
    let found: @MainActor (ChatController?) -> Void
    /// The page left its window: it is off the screen.
    let left: @MainActor () -> Void
    let moved: @MainActor () -> Void
    let shows: @MainActor (Bool) -> Void

    func makeNSView(context: Context) -> AgentsWindowView {
        let view = AgentsWindowView()
        update(view)
        // A retained reader from an earlier visit must not publish over its replacement.
        link.accessCover = view.cover
        var covered: Bool?
        view.cover.restart = { [weak link, weak view] in
            guard let link, let view, view.window != nil, link.accessCover === view.cover else { return }
            view.moved()
            if covered != view.cover.covered {
                covered = view.cover.covered
                link.objectWillChange.send()
            }
        }
        return view
    }

    func updateNSView(_ view: AgentsWindowView, context: Context) {
        update(view)
        view.tell()
    }

    private func update(_ view: AgentsWindowView) {
        view.found = found
        view.left = left
        view.moved = moved
        view.shows = shows
    }
}

final class AgentsWindowView: NSView {
    var found: @MainActor (ChatController?) -> Void = { _ in }
    var left: @MainActor () -> Void = {}
    var moved: @MainActor () -> Void = {}
    var shows: @MainActor (Bool) -> Void = { _ in }
    /// Where the page was on the screen when last looked at.
    private var place: CGRect?
    private var watching: [NSObjectProtocol] = []
    /// What lies over the page in its window (the command bar): its coming and going moves the block under the
    /// pointer as a move of the page does.
    let cover = PageCover()

    init() {
        super.init(frame: .zero)
        cover.restart = { [weak self] in self?.moved() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    isolated deinit {
        for token in watching { NotificationCenter.default.removeObserver(token) }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        watch()
        guard window == nil else {
            cover.watch(self)
            look()
            return tell()
        }
        cover.stop()
        place = nil
        // After this pass of the views, unless it came back meanwhile.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.window == nil else { return }
            self.left()
        }
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        look()
    }

    override func layout() {
        super.layout()
        look()
    }

    func tell() {
        guard let window, let controller = DashboardWindow.owner(of: window) else { return }
        let chat = controller.chat
        let placement = controller.dashboard?.placement
        // After this pass of the view, while still in its window: the page draws again with it.
        DispatchQueue.main.async { [weak self, weak window, weak controller] in
            guard let self, let window, self.window === window, let controller,
                  DashboardWindow.owner(of: window) === controller, controller.dashboard?.placement == placement,
                  controller.chat === chat else { return }
            self.found(chat)
        }
    }

    /// Watches its window's moves, sizes and showing, and every view that holds it changing its frame.
    private func watch() {
        for token in watching { NotificationCenter.default.removeObserver(token) }
        watching = []
        guard let window else { return }
        let center = NotificationCenter.default
        for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification, NSWindow.didEndLiveResizeNotification] {
            watching.append(center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.look() }
            })
        }
        watching.append(center.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let window = self.window else { return }
                self.shows(window.occlusionState.contains(.visible))
            }
        })
        // A view that holds the page laid out again (the dock's groups, its splits).
        watching.append(center.addObserver(forName: NSView.frameDidChangeNotification, object: nil, queue: .main) { [weak self] note in
            let sender = (note.object as AnyObject?).map(ObjectIdentifier.init)
            MainActor.assumeIsolated {
                guard let self, let sender else { return }
                var view: NSView? = self
                while let current = view {
                    if ObjectIdentifier(current) == sender { return self.look() }
                    view = current.superview
                }
            }
        })
    }

    /// Where the page is on the screen: a change moves its block under the pointer.
    private func look() {
        guard let window else { return }
        let now = window.convertToScreen(convert(bounds, to: nil))
        defer { place = now }
        guard let place, place != now else { return }
        moved()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// With no chat at all.
private struct AgentsEmpty: View {
    let look: DashboardLook
    let link: AgentsLink
    let project: AgentsProject?

    var body: some View {
        VStack(alignment: .leading, spacing: DashboardMetrics.gap) {
            if let project {
                Text(verbatim: "No agents are currently listed for \(project.name) on \(project.machine).")
                    .accessibilityIdentifier("dashboard.agents.empty.project")
                Button("All projects") {
                    if link.projectID == project.id { link.focus(nil) }
                }
                .buttonStyle(.plain)
                .foregroundStyle(look.accent)
                .accessibilityIdentifier("dashboard.agents.empty.all")
            } else {
                Text("No agents are currently listed. Each chat appears with the agents it starts.")
            }
        }
        .font(look.ui(DashboardMetrics.bodyFont))
        .foregroundStyle(look.muted)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 24)
    }
}
