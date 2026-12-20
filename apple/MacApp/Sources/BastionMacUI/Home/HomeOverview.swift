import BastionKit
import SwiftUI

// Part 22, card A2207 (CONTRACTS-22.md 7). Home's Overview in the Notion layout: the web's
// testing-ui/app/notion-layout/home.tsx, built from card A2201's Notion parts. On top, the day and the time,
// what happened since you looked as tags, and the agents at work; then "Needs you", one short list where each
// line is answered in its row; then the workspaces touched last with the accounts' limits beside them, and what
// runs on the Macs at the right. It is the Overview page while the layout is Notion (`DashboardModel.layout`);
// the Classic layout keeps card A955's page.
//
// A row of "Needs you" answers through the page "Needs you"'s own models and rules (cards A959, A1712): the scroll
// view is that page's (`NeedsYouScroll`), each row's card is registered with `DashboardModel` as the page's cards
// are, and its buttons take a click only once armed (HomeOverviewNeeds.swift).

/// The lengths and sizes of the Overview, each the web's (home.tsx, notion.tsx), or measured on
/// `design/reference/part22/web-home.png` where the code leaves it to the browser.
enum HomeOverviewMetrics {
    // The page.
    /// The two columns from this width of the tab (CONTRACTS-22.md 7 rule 6); one column under it.
    static let wideFrom: CGFloat = 1000
    /// Between the columns (`gap-x-8`) and between the parts of a column (`gap-y-9`).
    static let columnGap: CGFloat = 32
    static let partGap: CGFloat = 36
    /// Above the parts, under the top lines (`mt-7`).
    static let partsTop: CGFloat = 28
    /// The column of "Running": a third of the page, as web-home.png draws it, within the web's
    /// `minmax(320px, 400px)`.
    static let runningShare: CGFloat = 0.32
    static let runningMin: CGFloat = 320
    static let runningMax: CGFloat = 400
    /// "Workspaces" and "Limits" share the rest 1.25 to 1 (`minmax(0,1.25fr) minmax(0,1fr)`).
    static let workspacesShare: CGFloat = 1.25 / 2.25

    // The top lines.
    static let topGap: CGFloat = 12
    /// "Since you looked" under the day (`mt-2`), its tags 8 apart (`gap-2`), its words 2 more (`mr-0.5`).
    static let sinceTop: CGFloat = 8
    static let sinceGap: CGFloat = 8
    static let sinceWords: CGFloat = 2
    static let sinceFont: CGFloat = 14
    static let lineTracking: CGFloat = -0.01

    // The head of a part: its heading, its tags 12 after it (`gap-x-3`), 6 apart (`gap-1.5`), and a quiet
    // button at its right.
    static let headGap: CGFloat = 12
    static let tagGap: CGFloat = 6
    static let quietFont: CGFloat = 13
    static let quietInsetX: CGFloat = 6
    static let quietInsetY: CGFloat = 2
    static let quietRadius: CGFloat = 5
    /// A line under a heading (`mt-1`, 13).
    static let subTop: CGFloat = 4
    static let subFont: CGFloat = 13
    /// A list under its head (`mt-3`), in a ring of 10.
    static let listTop: CGFloat = 12
    static let listRadius: CGFloat = 10

    // A line of "Needs you".
    /// At most this many lines, then "N more".
    static let needRows = 4
    static let rowInsetX: CGFloat = 14
    static let rowInsetY: CGFloat = 10
    static let rowGap: CGFloat = 12
    static let icon: CGFloat = 28
    static let iconRadius: CGFloat = 7
    /// The SF Symbol's size that draws as large as the web's Lucide glyph of 15.
    static let glyph: CGFloat = 13
    /// The words keep 220 beside the buttons (`min-w-[220px]`); narrower, the buttons go under them.
    static let wordsMin: CGFloat = 220
    static let wordsGap: CGFloat = 16
    static let wrapGap: CGFloat = 8
    /// The title, 14.5 medium, lines 1.4 apart.
    static let titleLeading: CGFloat = 1.4
    static let sublineTop: CGFloat = 4
    static let sublineGap: CGFloat = 8
    /// Between the lines of a subline that wraps (`gap-y-1`).
    static let sublineWrap: CGFloat = 4
    /// The path in a link's button (`text-[12px]`).
    static let linkFont: CGFloat = 12
    static let actionsGap: CGFloat = 6
    static let codeInsetX: CGFloat = 6
    static let codeInsetY: CGFloat = 2
    static let codeRadius: CGFloat = 5
    /// The well of a request: the theme's shade (`DashboardLook.shade`) at this alpha, as dark over the page as
    /// web-home.png's `rgba(0,0,0,0.22)`.
    static let codeShade: Double = 0.46
    /// "N more": a line of 40, 13.5.
    static let moreHeight: CGFloat = 40
    static let moreFont: CGFloat = 13.5
    /// The most of a request a row draws: past it, the row offers the page "Needs you", which draws it whole.
    static let wholeLines = 12
    static let wholeCharacters = 1_200

    // A workspace.
    /// At most this many (CONTRACTS-22.md 7 rule 3).
    static let workspaceRows = 6
    static let workspaceIcon: CGFloat = 20
    static let nameFont: CGFloat = 14
    static let lineTop: CGFloat = 4
    static let lineGap: CGFloat = 8
    /// The right side: how long ago, and what runs (12.5, 4 apart), its dot 6.
    static let sideFont: CGFloat = 12.5
    static let sideGap: CGFloat = 4
    static let runDot: CGFloat = 6

    // What runs.
    static let groupsTop: CGFloat = 12
    static let groupGap: CGFloat = 16
    static let projectFont: CGFloat = 12.5
    static let cardTop: CGFloat = 6
    static let cardRadius: CGFloat = 8
    static let cardInsetX: CGFloat = 10
    static let cardInsetTop: CGFloat = 6
    static let cardInsetBottom: CGFloat = 4
    static let cardFont: CGFloat = 13
    static let hostFont: CGFloat = 12
    /// The workspace's name and its Mac (`gap-1.5`).
    static let cardNameGap: CGFloat = 6
    static let portsTop: CGFloat = 2
    static let portRow: CGFloat = 32
    static let portGap: CGFloat = 8
    static let portIcon: CGFloat = 14
    /// The SF Symbol's size that draws as large as the web's Lucide `Server` of 14.
    static let portGlyph: CGFloat = 11
    static let portNameFont: CGFloat = 13.5
    static let portFont: CGFloat = 12.5
    static let portInsetX: CGFloat = 4

    // The limits.
    static let accountsTop: CGFloat = 12
    static let accountGap: CGFloat = 12
    static let accountFont: CGFloat = 13.5
    static let accountNoteFont: CGFloat = 12.5
    static let accountNoteGap: CGFloat = 8
    static let metersTop: CGFloat = 6
    static let metersGap: CGFloat = 12
    static let meterFont: CGFloat = 12.5
    static let barTop: CGFloat = 4
    static let barHeight: CGFloat = 5
    /// A meter shows at least 2% of its bar, so an empty window still shows where it starts.
    static let barLeast: CGFloat = 2
    static let barAlpha: Double = 0.85
    static let meterOrangeFrom = UsageMeterThresholds.orangeFrom
    static let meterRedFrom = UsageMeterThresholds.redFrom

    /// A hover wash comes in 0.1 s.
    static let hoverTime: Double = 0.1
}

/// The ids that the tests and the pictures find the parts by.
enum HomeOverviewID {
    static let page = "home-overview"
    static let top = "home-overview.top"
    static let since = "home-overview.since"
    static let needs = "home-overview.needs"
    static let needsEmpty = "home-overview.needs.empty"
    static let more = "home-overview.needs.more"
    static let openNeedsYou = "home-overview.needs.open"
    static let workspaces = "home-overview.workspaces"
    static let workspacesEmpty = "home-overview.workspaces.empty"
    static let allWorkspaces = "home-overview.workspaces.all"
    static let running = "home-overview.running"
    static let runningEmpty = "home-overview.running.empty"
    static let limits = "home-overview.limits"
    static func need(_ id: String) -> String { "home-overview.need.\(id)" }
    static func button(_ id: String) -> String { "home-overview.button.\(id)" }
    static func workspace(_ id: String) -> String { "home-overview.workspace.\(id)" }
    static func port(_ workspaceID: String, _ port: UInt32) -> String { "home-overview.port.\(workspaceID).\(port)" }
    static func account(_ name: String) -> String { "home-overview.account.\(name)" }
}

/// Home's Overview in the Notion layout, on the Dashboard's model.
struct HomeOverview: View {
    @ObservedObject var model: DashboardModel

    var body: some View {
        // The page "Needs you"'s own store of tests and to-dos, and the Usage page's asks (none before the window is
        // the app's, as on those pages).
        HomeOverviewPage(model: model, work: NeedsYouWork.of(model) ?? NeedsYouWork.empty, usage: DashboardUsage.forHome(model))
            .id(ObjectIdentifier(model))
    }
}

private typealias M = HomeOverviewMetrics

private struct HomeOverviewPage: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var work: NeedsYouWork
    @ObservedObject var usage: DashboardUsage
    // Dashboard composes several views. Only a single layout can be saved.
    @State private var presentation: HomeWorkspaceMode? = .overview
    @StateObject private var selection = HomeWorkspaceSelection()

    // Opening a saved view or a Dashboard tile must not replace the owner's last direct choice.
    private func presentationBinding(_ keys: DashboardPageKeys, fromPicker: Bool = false) -> Binding<HomeWorkspaceMode?> {
        Binding(
            get: { model.showingProjects ? .projects : presentation },
            set: { choice in
                guard keys.canPress, model.page == .overview else { return }
                if choice == .projects {
                    model.showProjects()
                } else {
                    presentation = choice
                    model.leaveProjects()
                    if fromPicker, let choice { model.workspaceMode = choice }
                }
            })
    }

    var body: some View {
        let tokens = model.look.tokens
        let keys = DashboardPageKeys(model)
        let mode = presentationBinding(keys)
        GeometryReader { proxy in
            let width = proxy.size.width
            // The quiet design: the Overview is one column of reading width, under the question and its box.
            let quiet = Quiet.on && model.layout() != .classic && mode.wrappedValue == .overview
            let column = quiet ? max(0, min(QuietHomeMetrics.column, width - 2 * QuietHomeMetrics.side)) : NotionPage<EmptyView>.column(width: width)
            // The page "Needs you"'s scroll view: the rows' places and the part of them in view are read as there.
            NeedsYouScroll(onMove: { model.restartNeedsYouDelays() }, onViewport: { model.noteNeedsYouViewport($0) }) {
                VStack(alignment: .leading, spacing: 0) {
                    if model.layout() == .classic {
                        HStack(spacing: M.headGap) {
                            Text("Projects").font(tokens.ui(NotionMetrics.lineFont, .semibold)).foregroundStyle(Color(tokens.text))
                            Spacer(minLength: 0)
                            Button("Back to Overview") { keys.press(.page(.overview)) }
                                .accessibilityIdentifier("home.projects.back")
                        }
                    } else if quiet {
                        QuietHomeStart(model: model, work: work)
                    } else {
                        HomeOverviewTop(model: model, work: work, selection: selection, presentation: mode,
                                        picker: presentationBinding(keys, fromPicker: true))
                    }
                    Group {
                        if mode.wrappedValue == .overview {
                            VStack(alignment: .leading, spacing: M.partGap) {
                                HomeOverviewParts(model: model, work: work, usage: usage, column: column, wide: width >= M.wideFrom)
                                // The hours of the day stay on the page "Usage" in the quiet design.
                                if !quiet { DashboardHourlyActivity(model: model) }
                            }
                        } else if let choice = mode.wrappedValue {
                            HomeWorkspaceViews(model: model, work: work, presentation: choice, width: column, selection: selection)
                        } else if model.layout() == .notion {
                            HomeWorkspaceDashboard(model: model, work: work, selection: selection, presentation: mode, width: column)
                        }
                    }
                    .padding(.top, M.partsTop)
                }
                .frame(width: column, alignment: .leading)
                .padding(.top, quiet ? QuietHomeMetrics.top : NotionMetrics.pageTopTight)
                .padding(.bottom, NotionMetrics.pageBottom)
                .frame(maxWidth: .infinity)
            }
            .id(model.showingProjects)
        }
        .notionTokens(tokens)
        .background(NeedsYouCoverWatch(model: model))
        .onAppear {
            work.watch(true)
            if model.layout() == .notion && !model.showingProjects { usage.show() }
        }
        // The page came forward (its tab, or Home): each row waits its delay anew, and the limits are asked again.
        .onChange(of: model.forward) {
            model.restartNeedsYouDelays()
            if model.layout() == .notion && !model.showingProjects { usage.show() }
        }
        .onChange(of: model.showingProjects) { _, projects in
            if projects {
                presentation = .overview
            } else if model.page == .overview, model.layout() == .notion, !usage.data.asked {
                usage.show()
            }
        }
        .onChange(of: mode.wrappedValue) { model.restartNeedsYouDelays() }
        .accessibilityIdentifier(HomeOverviewID.page)
    }
}

/// The day and the time, with the agents at work at the right; under it, "Since you looked" and its three tags.
private struct HomeOverviewTop: View {
    @ObservedObject var model: DashboardModel
    let work: NeedsYouWork
    let selection: HomeWorkspaceSelection
    @Binding var presentation: HomeWorkspaceMode?
    let picker: Binding<HomeWorkspaceMode?>
    @Environment(\.notionTokens) private var tokens

    var body: some View {
        let since = HomeOverviewData.since(model.events)
        let working = model.state.running.count
        VStack(alignment: .leading, spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: M.topGap) {
                    day
                    Spacer(minLength: 0)
                    atWork(working)
                    workspaces
                    saved
                    views
                }
                VStack(alignment: .leading, spacing: M.sinceTop) {
                    day
                    DashboardFlow(spacing: M.topGap, lineSpacing: M.sinceTop) {
                        atWork(working)
                        workspaces
                        saved
                    }
                    ViewThatFits(in: .horizontal) {
                        views
                        Picker("Home view", selection: picker) { choices }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .accessibilityIdentifier("home.view")
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(HomeOverviewID.top)
            DashboardFlow(spacing: M.sinceGap, lineSpacing: M.sinceGap / 2) {
                Text("Since you looked")
                    .font(tokens.ui(M.sinceFont))
                    .foregroundStyle(Color(tokens.soft))
                    .padding(.trailing, M.sinceWords)
                    .frame(height: NotionMetrics.statusHeight)
                    .help("What finished, waits for you or failed in the last three hours")
                NotionStatus("\(since.done) done", tone: .green)
                NotionStatus(DashboardModel.needYou(since.needs), tone: .orange)
                NotionStatus("\(since.failed) failed", tone: .red)
            }
            .padding(.top, M.sinceTop)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(HomeOverviewID.since)
        }
    }

    @ViewBuilder private var workspaces: some View {
        if presentation == .overview {
            Button("Workspaces", systemImage: "rectangle.grid.2x2") {
                guard presentation == .overview else { return }
                presentation = model.workspaceMode
            }
            .fixedSize()
            .accessibilityIdentifier("home.workspaces.open")
            .accessibilityHint("Open the last Board or Table view")
        }
    }

    private var saved: some View {
        HomeViewsMenu(model: model, work: work, saved: model.savedWorkspaceViews,
                      selection: selection, presentation: Binding(get: { presentation ?? .overview }, set: { presentation = $0 }),
                      dashboard: { presentation == nil })
    }

    private var day: some View {
        Text(model.title)
            .font(tokens.ui(NotionMetrics.lineFont, .semibold))
            .tracking(M.lineTracking * NotionMetrics.lineFont)
            .foregroundStyle(Color(tokens.text))
            .lineLimit(1)
            .fixedSize()
    }

    @ViewBuilder
    private var choices: some View {
        ForEach(HomeWorkspaceMode.allCases, id: \.self) { mode in
            Text(mode.rawValue).tag(Optional(mode))
        }
        Text("Dashboard").tag(Optional<HomeWorkspaceMode>.none)
    }

    private var views: some View {
        Picker("Home view", selection: picker) { choices }
        .labelsHidden()
        .pickerStyle(.segmented)
        .fixedSize()
        .accessibilityIdentifier("home.view")
    }

    @ViewBuilder
    private func atWork(_ working: Int) -> some View {
        if working > 0 { NotionStatus(HomeOverviewData.atWork(working), tone: .blue, busy: true) }
    }
}

/// The parts under the top lines. Wide: "Needs you" over "Workspaces" and "Limits" side by side, and "Running" at the
/// right from the top; narrow, one under the other.
private struct HomeOverviewParts: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var work: NeedsYouWork
    @ObservedObject var usage: DashboardUsage
    let column: CGFloat
    let wide: Bool

    var body: some View {
        // Each workspace of the hosts, read once for both parts that show them.
        let workspaces = HomeOverviewData.workspaces(hosts: work.source.hosts(), agents: model.state.all, ports: work.source.ports)
        if Quiet.on {
            // One under the other, in the one column. What runs shows only while something does.
            VStack(alignment: .leading, spacing: QuietHomeMetrics.partGap) {
                HomeNeeds(model: model, work: work)
                HomeAgendaView(model: model)
                HomeWorkspaces(model: model, work: work, workspaces: workspaces)
                if !HomeOverviewData.running(workspaces).isEmpty {
                    HomeRunning(model: model, work: work, workspaces: workspaces).padding(.horizontal, QuietHomeMetrics.inset)
                }
                HomeLimits(usage: usage).padding(.horizontal, QuietHomeMetrics.inset)
            }
        } else if wide {
            let running = min(M.runningMax, max(M.runningMin, (column - 2 * M.columnGap) * M.runningShare))
            let left = max(0, column - M.columnGap - running)
            let shared = max(0, left - M.columnGap)
            HStack(alignment: .top, spacing: M.columnGap) {
                VStack(alignment: .leading, spacing: M.partGap) {
                    HomeNeeds(model: model, work: work)
                    HomeAgendaView(model: model)
                    HStack(alignment: .top, spacing: M.columnGap) {
                        HomeWorkspaces(model: model, work: work, workspaces: workspaces).frame(width: shared * M.workspacesShare)
                        HomeLimits(usage: usage).frame(width: shared * (1 - M.workspacesShare))
                    }
                }
                .frame(width: left, alignment: .leading)
                HomeRunning(model: model, work: work, workspaces: workspaces).frame(width: running)
            }
        } else {
            VStack(alignment: .leading, spacing: M.partGap) {
                HomeNeeds(model: model, work: work)
                HomeAgendaView(model: model)
                HomeWorkspaces(model: model, work: work, workspaces: workspaces)
                HomeRunning(model: model, work: work, workspaces: workspaces)
                HomeLimits(usage: usage)
            }
        }
    }
}

// MARK: - Shared parts

/// The head of a part: its heading with its count, what follows it, and a quiet button at the right.
struct HomeOverviewHead<Extra: View>: View {
    let title: String
    let count: Int?
    let button: (title: String, id: String, action: () -> Void)?
    @ViewBuilder let extra: Extra

    var body: some View {
        if Quiet.on {
            // A quiet label and its count, over the rows' words; the kinds are the rows' own marks.
            HStack(alignment: .firstTextBaseline, spacing: M.headGap) {
                heading
                Spacer(minLength: 0)
                action
            }
            .padding(.leading, QuietHomeMetrics.inset)
            .padding(.trailing, QuietHomeMetrics.inset - M.quietInsetX)
        } else {
            classic
        }
    }

    private var classic: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: M.headGap) {
                heading
                extra.fixedSize()
                Spacer(minLength: 0)
                action
            }
            VStack(alignment: .leading, spacing: M.lineGap) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: M.headGap) {
                        heading
                        Spacer(minLength: 0)
                        action
                    }
                    VStack(alignment: .leading, spacing: M.lineGap) { heading; action }
                }
                extra
            }
        }
    }

    private var heading: some View { NotionHeading(title, count: count).fixedSize() }

    @ViewBuilder private var action: some View {
        if let button {
            HomeOverviewQuietButton(title: button.title, id: button.id, action: button.action)
        }
    }
}

/// A quiet button of words at the right of a head: "Open Needs you", "All 14". A wash under the pointer.
struct HomeOverviewQuietButton: View {
    let title: String
    let id: String
    let action: () -> Void
    @Environment(\.notionTokens) private var tokens
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(tokens.ui(M.quietFont))
                .foregroundStyle(Color(tokens.soft))
                .lineLimit(1)
                .padding(.horizontal, M.quietInsetX)
                .padding(.vertical, M.quietInsetY)
                .background(RoundedRectangle(cornerRadius: M.quietRadius).fill(hovering ? tokens.tintShade : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .onHover { hovering = $0 }
        .animation(Motion.moves ? .easeOut(duration: M.hoverTime) : nil, value: hovering)
        .accessibilityLabel(title)
        .accessibilityIdentifier(id)
    }
}

/// A list of rows in a ring, a hairline between them (the web's `ul` with `rounded-[10px]` and an inset ring).
struct HomeOverviewList<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.notionTokens) private var tokens

    var body: some View {
        if Quiet.on {
            // No ring and no hairline: rows on the page, a little air between them.
            VStack(alignment: .leading, spacing: 1) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, -M.listTop / 2)
        } else {
            VStack(alignment: .leading, spacing: 0) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .clipShape(RoundedRectangle(cornerRadius: M.listRadius))
                .overlay(RoundedRectangle(cornerRadius: M.listRadius).strokeBorder(tokens.lineShade, lineWidth: 1))
        }
    }
}

extension View {
    /// A hairline over a row of a list, except the first.
    func homeOverviewDivider(_ tokens: StyleTokens, first: Bool) -> some View {
        overlay(alignment: .top) {
            if !first, !Quiet.on { Rectangle().fill(tokens.lineShade).frame(height: 1) }
        }
    }
}
