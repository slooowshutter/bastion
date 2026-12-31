import BastionKit
import SwiftUI

enum QuietHomeMetrics {
    static let column: CGFloat = 1220
    static let side: CGFloat = 28
    static let top: CGFloat = 16
    static let partGap: CGFloat = 28
    static let inset: CGFloat = 8
    static let headline: CGFloat = 26
    static let gap: CGFloat = 14
    static let radius: CGFloat = 14
    static let chart: CGFloat = 56
}

enum HomeDesign: String, CaseIterable {
    case briefing = "Briefing", planner = "Planner", panorama = "Panorama", focus = "Focus", console = "Console"

    static let key = "home.variant"
    static var initial: Self {
        #if DEBUG
        if let value = UserDefaults.standard.string(forKey: key), let selected = Self(rawValue: value) { return selected }
        #endif
        return .briefing
    }

    func step(_ delta: Int) -> Self {
        let options = Self.allCases
        let index = options.firstIndex(of: self) ?? options.startIndex
        return options[(index + delta + options.count) % options.count]
    }
}

private typealias Q = QuietHomeMetrics

/// All five arrangements share the same data, links, approval controls and source permissions.
struct HomeDashboard: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var work: NeedsYouWork
    @ObservedObject var usage: DashboardUsage
    let workspaces: [HomeWorkspace]
    let width: CGFloat
    let design: HomeDesign
    @ObservedObject private var access = HomeAccess.shared
    @Environment(\.notionTokens) var tokens
    @State private var revision = UUID()

    var gap: CGFloat { design == .briefing ? Q.partGap : design == .console ? Q.inset : Q.gap }
    var wide: Bool { width >= 2 * HomeOverviewMetrics.runningMin + HomeOverviewMetrics.columnGap }
    var sources: [HomeSource] { HomeSource.allCases.filter { model.isFixture || access.enabled.contains($0) } }

    var body: some View {
        VStack(alignment: .leading, spacing: gap) {
            header
            if design == .briefing {
                briefing
            } else if !wide {
                summary
                if design == .planner || design == .panorama {
                    agenda
                    decisions
                } else {
                    decisions
                    agenda
                }
                projects
                operations
            } else {
                switch design {
                case .briefing: briefing
                case .planner: planner
                case .panorama: panorama
                case .focus: focus
                case .console: console
                }
            }
        }
        .frame(width: width, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.dashboard")
    }

    private var header: some View {
        HStack(spacing: Q.inset) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: Q.gap) {
                    title
                    date
                }.fixedSize()
                VStack(alignment: .leading, spacing: 0) { title; date }
            }
            Spacer(minLength: 0)
            if wide, design == .briefing {
                Button { [visit = model.overviewVisit] in
                    guard model.acceptsOverviewAction(visit),
                          let panel = model.owner?.workShell?.view.list as? WorkPanelView else { return }
                    panel.sidebar.showNewWorkspaceMenu(at: NSEvent.mouseLocation)
                } label: {
                    Label("New workspace", systemImage: "plus")
                        .font(tokens.ui(14, .medium))
                        .padding(.horizontal, HomeOverviewMetrics.topGap)
                        .frame(height: SidebarMetrics.rowHeight)
                        .background(tokens.tintShade, in: RoundedRectangle(cornerRadius: Quiet.radius))
                        .overlay(RoundedRectangle(cornerRadius: Quiet.radius).strokeBorder(tokens.lineShade))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("home.newWorkspace")
            }
            if !sources.isEmpty {
                Button { revision = UUID() } label: {
                    Image(systemName: "arrow.clockwise").frame(width: Quiet.button, height: Quiet.button)
                }
                .buttonStyle(.plain)
                .help("Refresh Home")
                .accessibilityLabel("Refresh Home")
            }
            Button(action: settings) {
                Label("Customize", systemImage: "slider.horizontal.3")
                    .font(tokens.ui(Quiet.text, .medium))
                    .padding(.horizontal, HomeOverviewMetrics.topGap)
                    .frame(height: SidebarMetrics.rowHeight)
                    .background(tokens.tintShade, in: RoundedRectangle(cornerRadius: Quiet.radius))
                    .overlay(RoundedRectangle(cornerRadius: Quiet.radius).strokeBorder(tokens.lineShade))
            }
            .accessibilityIdentifier("home.agenda.settings")
            .buttonStyle(.plain)
        }
        .foregroundStyle(Color(tokens.text))
        .padding(.horizontal, design == .briefing ? Q.inset : 0)
        .accessibilityIdentifier(HomeOverviewID.top)
    }

    private var title: some View {
        Text("Today").font(tokens.ui(Q.headline, .bold)).accessibilityAddTraits(.isHeader)
    }

    private var date: some View {
        Text(model.now.formatted(Date.FormatStyle(timeZone: model.timeZone).weekday(.wide).month(.wide).day()))
            .font(tokens.ui(HomeOverviewMetrics.sinceFont)).foregroundStyle(Color(tokens.soft))
    }

    private func settings() {
        guard !model.isFixture, DashboardPageKeys(model).canPress else { return }
        SettingsWindowController.open(page: .appearance, row: HomeConnections.row.id)
    }

    var decisions: some View {
        HomeNeeds(model: model, work: work).boardPanel(design, tone: .orange)
    }

    var projects: some View {
        HomeWorkspaces(model: model, work: work, workspaces: workspaces).boardPanel(design, tone: .blue)
    }

    @ViewBuilder var servers: some View {
        if workspaces.contains(where: { !$0.ports.isEmpty }) {
            HomeRunning(model: model, work: work, workspaces: workspaces)
                .padding(.horizontal, Q.inset).boardPanel(design, tone: .green)
        }
    }

    var limits: some View {
        HomeLimits(usage: usage).padding(.horizontal, Q.inset).boardPanel(design, tone: .purple)
    }

    var operations: some View {
        Group { servers; limits }
    }

    @ViewBuilder func source(_ source: HomeSource) -> some View {
        if sources.contains(source) {
            HomeAgendaView(model: model, only: source, revision: revision)
                .boardPanel(design, tone: source.tone)
        }
    }

    @ViewBuilder var connect: some View {
        if sources.isEmpty {
            VStack(alignment: .leading, spacing: Q.gap) {
                HStack(spacing: Q.inset) {
                    ForEach(HomeSource.allCases) { source in
                        Image(systemName: source.symbol)
                            .foregroundStyle(source.tone.quietDot)
                            .frame(width: Quiet.bar, height: Quiet.bar)
                            .background(source.tone.quietDot.opacity(0.12), in: RoundedRectangle(cornerRadius: Q.inset))
                    }
                }
                Text("Personalize your day").font(tokens.ui(Q.top, .semibold)).foregroundStyle(Color(tokens.text))
                Text("See your calendar, unanswered mail and reminders alongside your work.")
                    .font(tokens.ui(Quiet.text)).foregroundStyle(Color(tokens.soft)).fixedSize(horizontal: false, vertical: true)
                Button("Connect apps…", action: settings)
                    .accessibilityIdentifier("home.agenda.connect")
            }
            .padding(Q.inset)
            .boardPanel(design, tone: .blue)
        }
    }

    var agenda: some View {
        Group { connect; source(.calendar); source(.mail); source(.reminders) }
    }

    var summary: some View {
        HomeSummary(model: model, work: work, workspaces: workspaces, design: design, width: width)
    }

    func columns<Left: View, Right: View>(_ share: CGFloat, @ViewBuilder left: () -> Left, @ViewBuilder right: () -> Right) -> some View {
        HStack(alignment: .top, spacing: gap) {
            VStack(alignment: .leading, spacing: gap) { left() }
                .frame(width: (width - gap) * share, alignment: .leading)
            VStack(alignment: .leading, spacing: gap) { right() }
                .frame(width: (width - gap) * (1 - share), alignment: .leading)
        }
    }
}

extension HomeSource {
    var tone: NotionTone {
        switch self {
        case .calendar: .blue
        case .mail: .orange
        case .reminders: .purple
        }
    }
}

extension View {
    func boardPanel(_ design: HomeDesign, tone: NotionTone) -> some View {
        modifier(HomePanelStyle(design: design, tone: tone))
    }
}

private struct HomePanelStyle: ViewModifier {
    let design: HomeDesign
    let tone: NotionTone
    @Environment(\.notionTokens) private var tokens

    func body(content: Content) -> some View {
        let radius = design == .console ? HomeOverviewMetrics.subTop : Q.radius
        let surface = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .frame(maxWidth: .infinity, maxHeight: design == .panorama ? .infinity : nil, alignment: .topLeading)
            .padding(.horizontal, design == .console ? Q.inset : HomeOverviewMetrics.topGap)
            .padding(.vertical, design == .console ? Q.inset : Q.top)
            .background {
                surface.fill(Color(tokens.text).opacity(design == .console ? 0.02 : 0.037))
                if design == .panorama || design == .focus && tone == .orange {
                    surface.fill(LinearGradient(colors: [tone.quietDot.opacity(0.12), .clear], startPoint: .topLeading, endPoint: .bottomTrailing))
                }
            }
            .overlay(surface.strokeBorder(tokens.lineShade))
    }
}

struct HomeBoardHeading: View {
    let title: String
    var count: Int? = nil
    @Environment(\.notionTokens) private var tokens

    var body: some View {
        HStack(spacing: Q.inset) {
            Text(title).font(tokens.ui(15, .semibold))
                .foregroundStyle(Color(tokens.text)).accessibilityAddTraits(.isHeader)
            if let count {
                Text(String(count))
                    .font(tokens.ui(SidebarMetrics.headingSize, .medium)).monospacedDigit()
                    .foregroundStyle(Color(tokens.soft))
                    .padding(.horizontal, HomeOverviewMetrics.tagGap)
                    .frame(minWidth: SidebarMetrics.iconBox, minHeight: SidebarMetrics.iconBox)
                    .background(tokens.tintShade, in: Capsule())
            }
        }
    }
}
