import BastionKit
import SwiftUI

// Part 22, card A2207 (CONTRACTS-22.md 7 rules 3 to 5). The three parts of Home's Overview under "Needs you",
// after the web's home.tsx: the workspaces touched last (`WorkspaceList`), what runs on the Macs (`RunningList`)
// and the accounts' limits (`Limits`). Left out, as no host reports them yet (`docs/TODO.md` 41): the browsers and
// the containers, the memory, who started a server, "Keep yours", "Left behind" and "Stop all"; and the spend of
// the day, as the app keeps no cost of a turn (card A955).

private typealias M = HomeOverviewMetrics

// MARK: - Workspaces

/// The workspaces touched last, most recent first: each with its project's icon and its agents' mark, its stage as
/// a tag and its next step, how long ago, and what runs in it. A click opens it, and leaves Home.
struct HomeWorkspaces: View {
    @ObservedObject var model: DashboardModel
    let work: NeedsYouWork
    let workspaces: [HomeWorkspace]
    @Environment(\.notionTokens) private var tokens

    static let empty = "No workspace yet. A workspace you start shows here."

    var body: some View {
        let shown = Array(workspaces.prefix(M.workspaceRows))
        VStack(alignment: .leading, spacing: 0) {
            HomeOverviewHead(
                title: "Workspaces", count: workspaces.count,
                button: workspaces.isEmpty ? nil : ("All \(workspaces.count)", HomeOverviewID.allWorkspaces, { model.showWorkspaces() })
            ) { EmptyView() }
            if shown.isEmpty {
                Text(Self.empty)
                    .font(tokens.ui(NotionMetrics.bodyFont))
                    .foregroundStyle(Color(tokens.soft))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, M.listTop)
                    .accessibilityIdentifier(HomeOverviewID.workspacesEmpty)
            } else {
                HomeOverviewList {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { index, workspace in
                        HomeWorkspaceRow(model: model, work: work, workspace: workspace)
                            .homeOverviewDivider(tokens, first: index == 0)
                    }
                }
                .padding(.top, M.listTop)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(HomeOverviewID.workspaces)
    }
}

private struct HomeWorkspaceRow: View {
    @ObservedObject var model: DashboardModel
    let work: NeedsYouWork
    let workspace: HomeWorkspace
    @Environment(\.notionTokens) private var tokens
    @State private var hovering = false

    var body: some View {
        let stage = HomeOverviewData.stage(workspace)
        let next = HomeOverviewData.next(workspace)
        Button {
            // As a pick in the Sidebar: Home goes first, then the workspace shows.
            model.leaveHome()
            work.openWorkspace(workspace.hostID, workspace.workspaceID)
        } label: {
            if Quiet.on { quiet(stage.words, next) } else { classic(stage, next) }
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(Motion.moves ? .easeOut(duration: M.hoverTime) : nil, value: hovering)
        .help(workspace.project.isEmpty ? "On \(workspace.hostName)" : "\(workspace.project), on \(workspace.hostName)")
        .accessibilityLabel("\(workspace.name), \(stage.words)")
        .accessibilityIdentifier(HomeOverviewID.workspace(workspace.id))
    }

    /// The quiet design: one line. The state's dot, the name, its stage and next step, what runs, how long ago.
    private func quiet(_ stage: String, _ next: String) -> some View {
        HStack(alignment: .center, spacing: SidebarMetrics.rowInnerGap) {
            HomeProjectIcon(projectID: nil, state: workspace.mark)
                .frame(width: SidebarMetrics.iconBox, height: SidebarMetrics.iconBox)
            Text(workspace.name).foregroundStyle(Color(tokens.text)).lineLimit(1).truncationMode(.tail).layoutPriority(1)
            Text([stage, next].filter { !$0.isEmpty }.joined(separator: ", "))
                .foregroundStyle(Color(tokens.soft)).lineLimit(1).truncationMode(.tail)
                .padding(.leading, M.sideGap)
            Spacer(minLength: M.rowGap)
            if !workspace.ports.isEmpty {
                HStack(spacing: M.sideGap) {
                    Circle().fill(NotionTone.green.quietDot).frame(width: Quiet.dot, height: Quiet.dot)
                    Text(HomeOverviewData.runs(workspace.ports.count)).foregroundStyle(Color(tokens.soft))
                }
                .fixedSize()
            }
            Text(HomeOverviewData.ago(workspace.touchedMs, nowMs: model.nowMs, timeZone: model.timeZone))
                .foregroundStyle(Color(tokens.faint)).monospacedDigit().fixedSize()
        }
        .font(tokens.ui(Quiet.text))
        .padding(.horizontal, QuietHomeMetrics.inset)
        .frame(maxWidth: .infinity, minHeight: Quiet.row + 4, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Quiet.radius).fill(hovering ? tokens.tintShade : .clear))
        .contentShape(Rectangle())
    }

    private func classic(_ stage: (words: String, tone: NotionTone), _ next: String) -> some View {
            HStack(alignment: .center, spacing: M.rowGap) {
                HomeProjectIcon(projectID: workspace.projectID.isEmpty ? nil : workspace.projectID, state: workspace.mark)
                    .id(workspace.projectID)
                    .frame(width: M.workspaceIcon, height: M.workspaceIcon)
                VStack(alignment: .leading, spacing: M.lineTop) {
                    Text(workspace.name)
                        .font(tokens.ui(M.nameFont, .medium))
                        .foregroundStyle(Color(tokens.text))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    HStack(spacing: M.lineGap) {
                        NotionTag(stage.words, tone: stage.tone).fixedSize()
                        Text(next)
                            .font(tokens.ui(NotionMetrics.smallFont))
                            .foregroundStyle(Color(tokens.soft))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: M.sideGap) {
                    Text(HomeOverviewData.ago(workspace.touchedMs, nowMs: model.nowMs, timeZone: model.timeZone))
                        .foregroundStyle(Color(tokens.soft))
                    if workspace.ports.isEmpty {
                        Text(HomeOverviewData.projectName(workspace)).foregroundStyle(Color(tokens.faint))
                    } else {
                        HStack(spacing: M.sideGap) {
                            Circle().fill(NotionTone.green.dot.color).frame(width: M.runDot, height: M.runDot)
                            Text(HomeOverviewData.runs(workspace.ports.count)).foregroundStyle(Color(tokens.soft))
                        }
                    }
                }
                .font(tokens.ui(M.sideFont))
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
            }
            .padding(.horizontal, M.rowInsetX)
            .padding(.vertical, M.rowInsetY)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(hovering ? tokens.tintShade : .clear)
            .contentShape(Rectangle())
    }
}

/// A project's icon with its agents' mark: the Sidebar's (`ProjectIconView`, card A2205), with its project's face
/// (card A3202). The row is kept while its workspace shows, so its box takes a new icon when the face is another one
/// (an image came, the project was renamed).
struct HomeProjectIcon: NSViewRepresentable {
    let projectID: String?
    let state: AgentDot
    @ObservedObject private var observed = ProjectFaces.observed

    init(projectID: String?, state: AgentDot) {
        self.projectID = projectID
        self.state = state
    }

    func makeNSView(context: Context) -> Box {
        let box = Box(frame: NSRect(x: 0, y: 0, width: SidebarMetrics.iconBox, height: SidebarMetrics.iconBox))
        show(in: box)
        return box
    }

    func updateNSView(_ box: Box, context: Context) {
        _ = observed.revision
        let face = ProjectFaces.face(of: projectID)
        guard let icon = box.subviews.first as? ProjectIconView, icon.face == face else { return show(in: box) }
        icon.state = state
    }

    private func show(in box: Box) {
        box.subviews.forEach { $0.removeFromSuperview() }
        let icon = ProjectIconView(projectID: projectID, state: state, dotOnly: Quiet.on)
        icon.frame = box.bounds
        icon.autoresizingMask = [.width, .height]
        box.addSubview(icon)
    }

    /// As the icon, it never takes a click: the row does.
    final class Box: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

// MARK: - Running

/// The servers of each workspace, by project, from the ports the hosts report: a card a workspace, a row a port.
struct HomeRunning: View {
    @ObservedObject var model: DashboardModel
    let work: NeedsYouWork
    let workspaces: [HomeWorkspace]
    @Environment(\.notionTokens) private var tokens

    static let empty = "Nothing runs on your Macs."

    var body: some View {
        let projects = HomeOverviewData.running(workspaces)
        let ports = projects.flatMap(\.workspaces).reduce(0) { $0 + $1.ports.count }
        // With workspaces on several Macs, each card says which.
        let hosts = Set(projects.flatMap(\.workspaces).map(\.hostID)).count > 1
        VStack(alignment: .leading, spacing: 0) {
            NotionHeading(Quiet.on ? "Dev servers" : "Running", count: ports)
            if projects.isEmpty {
                Text(Self.empty)
                    .font(tokens.ui(NotionMetrics.bodyFont))
                    .foregroundStyle(Color(tokens.soft))
                    .padding(.top, M.listTop)
                    .accessibilityIdentifier(HomeOverviewID.runningEmpty)
            } else {
                Text(HomeOverviewData.macs(projects))
                    .font(tokens.ui(M.subFont))
                    .foregroundStyle(Color(tokens.soft))
                    .padding(.top, M.subTop)
                VStack(alignment: .leading, spacing: M.groupGap) {
                    ForEach(projects) { project in
                        VStack(alignment: .leading, spacing: M.cardTop) {
                            Text(project.name)
                                .font(tokens.ui(M.projectFont, .medium))
                                .foregroundStyle(Color(tokens.soft))
                            ForEach(project.workspaces) { workspace in
                                HomeRunningCard(work: work, workspace: workspace, showsHost: hosts)
                            }
                        }
                    }
                }
                .padding(.top, M.groupsTop)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(HomeOverviewID.running)
    }
}

/// One workspace that runs servers: its name (and its Mac), then a row for each port.
private struct HomeRunningCard: View {
    @ObservedObject var work: NeedsYouWork
    let workspace: HomeWorkspace
    let showsHost: Bool
    @Environment(\.notionTokens) private var tokens
    /// Why the last port clicked did not open.
    @State private var problem: String?

    var body: some View {
        let report = work.runningPorts(for: workspace)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: M.cardNameGap) {
                Text(workspace.name)
                    .font(tokens.ui(M.cardFont, .medium))
                    .foregroundStyle(Color(tokens.text))
                    .lineLimit(1)
                    .truncationMode(.tail)
                if showsHost {
                    Text(workspace.hostName).font(tokens.ui(M.hostFont)).foregroundStyle(Color(tokens.faint)).lineLimit(1).fixedSize()
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(workspace.ports, id: \.port) { port in
                    let tree = report?.treeLabel(workspaceID: workspace.workspaceID, listener: port)
                    HStack(spacing: M.portGap) {
                        Image(systemName: "server.rack")
                            .font(.system(size: M.portGlyph))
                            .foregroundStyle(NotionTone.green.dot.color)
                            .frame(width: M.portIcon, height: M.portIcon)
                            .accessibilityHidden(true)
                        Text(HomeOverviewData.portName(port))
                            .font(tokens.ui(M.portNameFont))
                            .foregroundStyle(Color(tokens.text))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        HomePortLink(port: port.port, tree: tree) { open(port.port) }
                            .accessibilityIdentifier(HomeOverviewID.port(workspace.workspaceID, port.port))
                        if let tree {
                            ViewThatFits(in: .horizontal) {
                                Text(verbatim: tree)
                                    .font(tokens.ui(M.hostFont))
                                    .foregroundStyle(Color(tokens.soft))
                                    .fixedSize()
                                Color.clear.frame(width: 0, height: 0)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .layoutPriority(-1)
                            .accessibilityHidden(true)
                        } else {
                            Spacer(minLength: 0)
                        }
                    }
                    .frame(height: M.portRow)
                }
            }
            .padding(.top, M.portsTop)
            if let problem {
                Text(problem)
                    .font(tokens.ui(M.projectFont))
                    .foregroundStyle(NotionTone.red.dot.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, M.cardInsetBottom)
            }
        }
        .padding(.horizontal, Quiet.on ? 0 : M.cardInsetX)
        .padding(.top, M.cardInsetTop)
        .padding(.bottom, M.cardInsetBottom)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: M.cardRadius).fill(Quiet.on ? Color.clear : NotionTone.default.wash.color))
        .overlay(RoundedRectangle(cornerRadius: M.cardRadius).strokeBorder(Quiet.on ? Color.clear : tokens.lineShade, lineWidth: 1))
    }

    /// The server's page in the browser, through the forward of its port, as a test item's link opens it.
    private func open(_ port: UInt32) {
        guard let number = UInt16(exactly: port) else {
            problem = "Not opened: :\(port) is not a port."
            return
        }
        problem = nil
        let source = work.source
        let workspace = workspace
        Task { @MainActor in
            if let error = await source.openPage(workspace.hostID, workspace.workspaceID, number, "/") { problem = "Not opened: \(error)" }
        }
    }
}

/// ":41020" in the code face, underlined under the pointer, as the web's link of a port.
private struct HomePortLink: View {
    let port: UInt32
    let tree: String?
    let action: () -> Void
    @Environment(\.notionTokens) private var tokens
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(":\(String(port))")
                .font(tokens.mono(M.portFont))
                .foregroundStyle(Color(tokens.soft))
                .underline(hovering, color: Color(tokens.soft))
                .padding(.horizontal, M.portInsetX)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .onHover { hovering = $0 }
        .help("Open localhost:\(String(port))\(tree.map { " · " + $0 } ?? "")")
        .accessibilityLabel("Open port \(String(port))\(tree.map { ", " + $0 } ?? "")")
    }
}

// MARK: - Limits

/// Each account's 5-hour and week windows as two meters, with its name, organization and plan; the line of the week
/// over them. Asked when the page shows (`DashboardUsage.show`).
struct HomeLimits: View {
    @ObservedObject var usage: DashboardUsage
    @Environment(\.notionTokens) private var tokens

    var body: some View {
        let data = usage.homeLimits
        let sections = data.sections
        VStack(alignment: .leading, spacing: 0) {
            NotionHeading("Limits")
            Text(line(data))
                .font(tokens.ui(M.subFont))
                .foregroundStyle(Color(tokens.soft))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, M.subTop)
            if !data.notConnected, !data.loadingRows, data.dayError.isEmpty, let amount = data.spend.total {
                let note = data.spend.partial ? " · Partial report" : ""
                Text(verbatim: "\(WorkspaceSpend.dollars(amount)) reported today\(note)")
                    .font(tokens.ui(M.accountFont, .medium))
                    .foregroundStyle(Color(tokens.text))
                    .padding(.top, M.subTop)
                    .accessibilityIdentifier("home-overview.spend")
            }
            if !data.notConnected, !sections.isEmpty {
                VStack(alignment: .leading, spacing: M.accountGap) {
                    ForEach(sections, id: \.account.name) { section in
                        VStack(alignment: .leading, spacing: M.metersTop) {
                            HStack(alignment: .firstTextBaseline, spacing: M.accountNoteGap) {
                                Text(section.title).font(tokens.ui(M.accountFont)).foregroundStyle(Color(tokens.text)).lineLimit(1).layoutPriority(1)
                                Text(HomeOverviewData.accountNote(section.account))
                                    .font(tokens.ui(M.accountNoteFont)).foregroundStyle(Color(tokens.faint)).lineLimit(1).truncationMode(.tail)
                            }
                            HStack(alignment: .top, spacing: M.metersGap) {
                                HomeMeter(label: "5 hours", meter: section.meters.first)
                                HomeMeter(label: "Week", meter: section.meters.dropFirst().first)
                            }
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier(HomeOverviewID.account(section.account.name))
                    }
                }
                .padding(.top, M.accountsTop)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(HomeOverviewID.limits)
    }

    /// How the week goes, or why nothing is known.
    private func line(_ data: DashboardUsageData) -> String {
        if data.notConnected { return "Not connected yet." }
        if data.isLoading, data.summary.points.isEmpty { return "Reading the limits…" }
        return data.weekLine
    }
}

/// A window of an account: its name and its percentage, then a thin bar; red from 80%, orange from 60%. Its reset
/// is its tooltip.
private struct HomeMeter: View {
    let label: String
    let meter: UsageMeter?
    @Environment(\.notionTokens) private var tokens

    var body: some View {
        let percent = meter?.percent
        let fill = percent.flatMap(HomeOverviewData.meterTone).map { $0.dot.color } ?? Color(tokens.text)
        VStack(alignment: .leading, spacing: M.barTop) {
            HStack(alignment: .firstTextBaseline) {
                Text(label).foregroundStyle(Color(tokens.soft))
                Spacer(minLength: M.sideGap)
                Text(percent.map { "\($0)%" } ?? "Not known").foregroundStyle(Color(tokens.text)).monospacedDigit()
            }
            .font(tokens.ui(M.meterFont))
            .lineLimit(1)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(tokens.pressShade)
                    if let percent {
                        Capsule().fill(fill).opacity(M.barAlpha)
                            .frame(width: proxy.size.width * max(M.barLeast, CGFloat(percent)) / 100)
                    }
                }
            }
            .frame(height: M.barHeight)
        }
        .frame(maxWidth: .infinity)
        .help(meter?.detail ?? "")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label): \(percent.map { "\($0)% used" } ?? "not known")")
    }
}
