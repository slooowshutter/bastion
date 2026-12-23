import AppKit
import BastionKit
import SwiftUI

// Card A955. The Dashboard's page "Machines" (pages/machines.tsx in the web).
// Card A965: built, from the app's real data only (`DashboardMachinesData.swift`).
// On top, a card for each Mac the app knows (this Mac first): its state in the
// Settings Machines page's words and colors (A947), what runs on it (its
// workspaces and agents), the room this Mac reads of itself, and its chip menu
// ("…"). Under them, "Add a phone" and "Add a machine…". A click on a card
// shows that Mac in depth below: its facts, and its workspaces, a click on
// one opening it. Load history is read separately, only on request.
// Device approvals belong to this Mac, grouped by the requesting host record.

extension DashboardPage {
    static let machines = DashboardPage(id: .machines, title: "Machines") { model in AnyView(DashboardMachinesPage(model: model)) }
}

/// The ids that the tests and the pictures find the page's parts by (the web's `data-demo`).
enum DashboardMachinesID {
    static let page = "dashboard.page.machines"
    static func card(_ hostID: String) -> String { "dashboard.machines.card.\(hostID)" }
    static func menu(_ hostID: String) -> String { "dashboard.machines.menu.\(hostID)" }
    static let addPhone = "dashboard.machines.addPhone"
    static let facts = "machines-facts"
    static let work = "machines-work"
}

/// The page's words that tests and the eye check.
enum DashboardMachinesWords {
    /// What the page does not show, and why.
    static let leftOut =
        "A recent round trip includes processing at both ends and cannot identify the network route. Load history estimates processor use from matching processes. Memory size comes from this Mac. A paired Mac reports disk space on the volume where Bastion stores its work."
    static let usageUnavailable = "Usage unavailable"
    static let notKnown = "Not known until it connects"
    static let notReported = "Size unavailable"
    static let phone = "A phone holds no workspace: it is a screen for a Mac that stays on."

    static func count(_ n: Int, _ one: String, _ many: String? = nil) -> String { "\(n) \(n == 1 ? one : many ?? "\(one)s")" }

    /// "No agent at work", "2 agents at work"; of a Mac that is not connected now, what it had when it last was.
    static func atWork(_ machine: DashboardMachine) -> String {
        let now = machine.atWork == 0 ? "No agent at work" : "\(count(machine.atWork, "agent")) at work"
        guard machine.state.tone == .error, machine.workspaces != nil else { return now }
        return machine.atWork == 0 ? "No agent at work when last seen" : "\(count(machine.atWork, "agent")) at work when last seen"
    }

    /// "3 workspaces, 1 needs you, 1 failed"; before the first snapshot, what is not known. Card A974: a failed
    /// agent is named apart, not counted as one that needs you.
    static func workspaces(_ machine: DashboardMachine) -> String {
        guard let workspaces = machine.workspaces else { return "Workspaces not known until it connects" }
        let some = workspaces.isEmpty ? "No workspace yet" : count(workspaces.count, "workspace")
        return ([some] + waiting(machine)).joined(separator: ", ")
    }

    /// "1 needs you", "2 failed": each only when there is one.
    static func waiting(_ machine: DashboardMachine) -> [String] {
        var parts: [String] = []
        if machine.waiting > 0 { parts.append("\(machine.waiting) \(machine.waiting == 1 ? "needs" : "need") you") }
        if machine.failed > 0 { parts.append("\(machine.failed) failed") }
        return parts
    }

    /// Under the name: its model, else its system, else what is not known.
    static func description(_ machine: DashboardMachine) -> String {
        machine.kind ?? machine.system ?? "Its system is not known yet"
    }
}

/// The page: a card for each Mac, the two actions of the app, and the Mac in depth.
struct DashboardMachinesPage: View {
    @ObservedObject var model: DashboardModel

    var body: some View {
        Group {
            if let source = DashboardMachinesSource.of(model) {
                DashboardMachinesBody(model: model, source: source, load: source.load).id(ObjectIdentifier(source))
            } else {
                // Card A974: no app yet, and not the fixture: nothing made up.
                DashboardNotConnected(look: model.look)
            }
        }
        .accessibilityIdentifier(DashboardMachinesID.page)
    }
}

/// What a click on the page does, each bound to the host or the workspace it was drawn for.
@MainActor
enum DashboardMachinesActions {
    /// A workspace of the list: its first chat in front, as a click on it in the workspaces list shows it; a
    /// workspace with no chat yet is selected alone.
    /// The Mac in depth before any click: the first where agents work or wait, else the first with a workspace,
    /// else the first.
    static func firstShown(_ machines: [DashboardMachine]) -> DashboardMachine? {
        machines.first { !$0.alive.isEmpty } ?? machines.first { !($0.workspaces ?? []).isEmpty } ?? machines.first
    }

    static func open(_ workspace: DashboardMachine.Workspace, on machine: DashboardMachine, model: DashboardModel, source: DashboardMachinesSource) {
        if let lead = workspace.lead, lead.hostID == machine.id {
            model.openChat(lead)
        } else {
            source.openWorkspace(machine.id, workspace.id)
        }
    }
}

private struct DashboardMachinesBody: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var source: DashboardMachinesSource
    @ObservedObject var load: DashboardMachineLoad
    /// The Mac shown in depth; nil: the first.
    @State private var chosen: String?

    private func selectMachine(_ id: String) {
        source.load.show(id, from: source)
        chosen = id
    }

    var body: some View {
        let look = model.look
        let machines = DashboardMachine.make(
            facts: source.facts(), hosts: source.hosts(), state: model.state, thisMac: source.thisMac,
            roundTrip: { source.roundTrip($0) }, terminalReport: { source.terminalReport($0) })
        // Card A974: read on appearing and on the minute's tick (below), never at each draw.
        let room = machines.contains(where: \.isLocal) ? source.cachedRoom : nil
        let shown = machines.first { $0.id == chosen } ?? DashboardMachinesActions.firstShown(machines)
        let power = shown.flatMap { load.powerReport(for: $0.id) }
        let preference = source.app.map { WorkspaceMachineDefault($0) }
        let preferred = DashboardWorkspaceChoice.preferredID(preference, in: source)
        let choice = shown.flatMap { DashboardWorkspaceChoice($0.id, preference: preference, source: source) }
        let phones = DashboardMachinePhones(in: source, preference: preference)
        GeometryReader { proxy in
            let inner = min(proxy.size.width, DashboardMetrics.column) - 2 * DashboardMetrics.columnInset
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    if machines.isEmpty {
                        DashboardMachinesNone(look: look, source: source)
                    } else {
                        if model.layout() == .notion, let summary = phones.summary(machines, preferred: preferred) {
                            Text(verbatim: summary)
                                .font(look.ui(DashboardMetrics.bodyFont)).foregroundStyle(look.ink)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("dashboard.machines.summary")
                                .padding(.bottom, DashboardMetrics.gap)
                        }
                        DashboardMachinesGrid(machines: machines, room: room, chosen: shown?.id, power: power, preferred: preferred,
                                              columns: Self.columns(inner), width: inner, look: look, source: source, choose: selectMachine)
                        DashboardMachinesActionsLine(look: look, source: source)
                            .padding(.top, 12)
                        if !phones.rows.isEmpty {
                            DashboardPhoneBridges(phones: phones, source: source, visit: source.phoneVisit,
                                                  choice: choice, look: look, select: selectMachine)
                                .id(source.phoneVisit)
                                .padding(.top, DashboardMetrics.gap)
                        }
                        if let shown {
                            let activity = DashboardMachineActivity(shown.id, model: model, source: source) { chosen }
                            Group {
                                if inner >= DashboardMachinesMetrics.depthRowFrom {
                                    HStack(alignment: .top, spacing: DashboardMetrics.gap) {
                                        DashboardMachinesWork(machine: shown, look: look, model: model, source: source, activity: activity)
                                        DashboardMachinesFacts(machine: shown, room: shown.isLocal ? room : nil, look: look, source: source, choice: choice)
                                            .frame(width: DashboardMachinesMetrics.factsWidth)
                                    }
                                } else {
                                    VStack(alignment: .leading, spacing: DashboardMetrics.gap) {
                                        DashboardMachinesFacts(machine: shown, room: shown.isLocal ? room : nil, look: look, source: source, choice: choice)
                                        DashboardMachinesWork(machine: shown, look: look, model: model, source: source, activity: activity)
                                    }
                                }
                            }
                            .padding(.top, 20)
                            DashboardMachineLoadPanel(machine: shown, look: look, load: source.load)
                                .padding(.top, DashboardMetrics.gap)
                            if !shown.isLocal, let choice, let app = source.app {
                                DashboardMachineAllowed(choice: choice, source: source, feed: ApprovalsFeed.of(app), look: look)
                                    .id(choice.visit)
                                    .padding(.top, DashboardMetrics.gap)
                            }
                        }
                        if !source.sleepRows.isEmpty {
                            Text("Keep awake prevents idle sleep during chat turns and terminal commands. The display can still turn off and lock.")
                                .font(look.ui(DashboardMetrics.smallFont))
                                .foregroundStyle(look.soft)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.top, DashboardMetrics.gap)
                                .padding(.horizontal, 4)
                        }
                        Text(DashboardMachinesWords.leftOut)
                            .font(look.ui(DashboardMetrics.smallFont))
                            .foregroundStyle(look.muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, DashboardMetrics.gap)
                            .padding(.horizontal, 4)
                    }
                }
                .frame(width: max(0, inner), alignment: .leading)
                .padding(.top, DashboardMetrics.pageTop + 4)
                .padding(.bottom, DashboardMetrics.pageBottom)
                .dashboardColumn()
            }
            .scrollIndicators(.automatic)
        }
        .onAppear {
            source.watch(true)
            source.readRoom()
            load.show(shown?.id, from: source)
        }
        .onChange(of: shown?.id) { _, id in source.load.show(id, from: source) }
        // This Mac's room, again with the page's minute.
        .onChange(of: model.now) { _, _ in source.readRoom() }
        .onChange(of: model.forward) { _, _ in
            source.refreshSleep()
            source.load.refresh()
        }
        .onChange(of: model.appGeneration) { _, _ in
            source.refreshSleep()
            source.load.refresh()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)) { _ in
            source.load.close(source.load.visit)
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.sessionDidResignActiveNotification)) { _ in
            source.load.close(source.load.visit)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didHideNotification)) { _ in
            source.load.close(source.load.visit)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didMiniaturizeNotification)) { note in
            if let window = note.object as? NSWindow, window === model.owner?.dashboard?.presentationWindow {
                source.load.close(source.load.visit)
            }
        }
        .onDisappear {
            source.load.show(nil, from: source)
            source.watch(false)
        }
    }

    /// The web's grid: one card in a row, two from 600 wide, three from 860.
    static func columns(_ width: CGFloat) -> Int {
        width >= DashboardMachinesMetrics.threeFrom ? 3 : width >= DashboardMachinesMetrics.twoFrom ? 2 : 1
    }
}

/// The page's own lengths, the web's (machines.tsx, machines.css, the Clean Card).
enum DashboardMachinesMetrics {
    static let twoFrom: CGFloat = 600
    static let threeFrom: CGFloat = 860
    static let depthRowFrom: CGFloat = 1040
    static let factsWidth: CGFloat = 420
    /// A card: padding 16, 12 between its header, its content and its foot; 14 between the parts of its content.
    static let pad: CGFloat = 16
    static let cardGap: CGFloat = 12
    static let contentGap: CGFloat = 14
    static let tile: CGFloat = 32
    static let glyph: CGFloat = 16
    static let dot: CGFloat = 7
    static let workHeight: CGFloat = 44
    static let mark = AgentMark.machineSize
    static let marks = AgentMark.machineLimit
    /// A card narrower than this shows three marks and the rest as a number (the web's `@[300px]`).
    static let narrowCard: CGFloat = 300
    static let loadLabel: CGFloat = 62
    static let loadValue: CGFloat = 74
    static let bar: CGFloat = 5
    static let footTop: CGFloat = 10
    static let footBottom: CGFloat = 12
    static let more: CGFloat = 24
    static let factLabel: CGFloat = 132
    static let factPad: CGFloat = 5
    static let rowHeight: CGFloat = 36
    static let selectedRing: CGFloat = 1.5
}

// MARK: - The cards

private struct DashboardMachinesGrid: View {
    let machines: [DashboardMachine]
    let room: DashboardMachinesRoom?
    let chosen: String?
    let power: MachineFacts?
    let preferred: String?
    let columns: Int
    /// The width of the grid: a narrow card keeps the room of its words, as the web's.
    let width: CGFloat
    let look: DashboardLook
    let source: DashboardMachinesSource
    let choose: (String) -> Void

    /// A cell of the grid: a Mac, or the card that adds one.
    private enum Cell: Identifiable {
        case machine(DashboardMachine)
        case add

        var id: String {
            switch self {
            case .machine(let machine): machine.id
            case .add: "add"
            }
        }
    }

    var body: some View {
        let cells = machines.map(Cell.machine) + (source.addMachine == nil ? [] : [.add])
        let rows = stride(from: 0, to: cells.count, by: columns).map { Array(cells[$0..<min($0 + columns, cells.count)]) }
        VStack(alignment: .leading, spacing: DashboardMetrics.gap) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .top, spacing: DashboardMetrics.gap) {
                    ForEach(row) { cell in
                        switch cell {
                        case .machine(let machine):
                            DashboardMachineCard(
                                machine: machine, room: machine.isLocal ? room : nil, selected: machine.id == chosen,
                                power: chosen?.utf8.elementsEqual(machine.id.utf8) == true ? power : nil,
                                preferred: preferred?.utf8.elementsEqual(machine.id.utf8) == true,
                                marks: (width - CGFloat(columns - 1) * DashboardMetrics.gap) / CGFloat(columns) < DashboardMachinesMetrics.narrowCard ? 3 : DashboardMachinesMetrics.marks,
                                look: look, source: source
                            ) {
                                choose(machine.id)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        case .add:
                            DashboardMachinesAddCard(look: look, action: source.addMachine ?? {})
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        }
                    }
                    ForEach(row.count..<columns, id: \.self) { _ in
                        Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
                    }
                }
                // The cards of a row as tall as the tallest, as the web's grid.
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// The card that adds a Mac, in the grid after the Macs: the chip menu's "Add a machine…".
private struct DashboardMachinesAddCard: View {
    let look: DashboardLook
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: "plus")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(look.strong)
                    .frame(width: DashboardMachinesMetrics.tile, height: DashboardMachinesMetrics.tile)
                    .background(RoundedRectangle(cornerRadius: look.innerRadius - 2, style: .continuous).fill(look.tint))
                VStack(spacing: 2) {
                    Text("Add a machine…").font(look.ui(DashboardMetrics.bodyFont, .medium)).foregroundStyle(look.strong)
                    Text("Another Mac on your tailnet runs workspaces too.").font(look.ui(DashboardMetrics.smallFont)).foregroundStyle(look.soft)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, DashboardMachinesMetrics.pad)
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: look.cardRadius, style: .continuous).fill(hovering ? look.tint : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: look.cardRadius, style: .continuous)
                    .strokeBorder(look.hairlineStrong, style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
            )
            .contentShape(RoundedRectangle(cornerRadius: look.cardRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel("Add a machine")
    }
}

/// The glyph of a Mac on its tile (the web's `Tile`).
private struct DashboardMachinesTile: View {
    let glyph: MachineGlyph
    let look: DashboardLook

    var body: some View {
        // The quiet design: the glyph alone, as a line icon of a row.
        glyph.view(size: DashboardMachinesMetrics.glyph, color: Quiet.on ? look.soft : look.strong)
            .frame(width: DashboardMachinesMetrics.tile, height: DashboardMachinesMetrics.tile)
            .background(RoundedRectangle(cornerRadius: look.innerRadius - 2, style: .continuous).fill(Quiet.on ? .clear : look.tint))
            .accessibilityHidden(true)
    }
}

/// The dot and the words of a Mac's state, in A947's colors: the dot always, the words too when it is not connected.
private struct DashboardMachinesState: View {
    let state: MachineEntry.State
    let look: DashboardLook
    var size: CGFloat = DashboardMetrics.smallFont
    var quiet: Color

    /// The full sentence ("Running here, on this Mac"), else the word, and the reason of a Mac not connected.
    var full = false

    var body: some View {
        let tone = Color(nsColor: StatusBarLook.toneColor(state.tone))
        HStack(spacing: 8) {
            Circle().fill(tone).frame(width: DashboardMachinesMetrics.dot, height: DashboardMachinesMetrics.dot)
            Text(full || state.tone == .error ? state.sentence : state.word)
                .font(look.ui(size))
                .foregroundStyle(state.tone == .error ? tone : quiet)
                .lineLimit(full ? 2 : 1)
                .fixedSize(horizontal: false, vertical: full)
                .truncationMode(.tail)
        }
        .accessibilityElement(children: .combine)
    }
}

/// One Mac (the web's `mac-card`): what it is, its state, what works on it, its room, and its chip menu.
private struct DashboardMachineCard: View {
    let machine: DashboardMachine
    let room: DashboardMachinesRoom?
    let selected: Bool
    let power: MachineFacts?
    let preferred: Bool
    /// The marks it has room for.
    let marks: Int
    let look: DashboardLook
    let source: DashboardMachinesSource
    let choose: () -> Void
    @State private var hovering = false

    private var summary: some View {
        VStack(alignment: .leading, spacing: DashboardMachinesMetrics.cardGap) {
            HStack(alignment: .top, spacing: 12) {
                DashboardMachinesTile(glyph: machine.glyph, look: look)
                VStack(alignment: .leading, spacing: 2) {
                    Text(machine.name).font(look.ui(DashboardMetrics.bodyFont, .medium)).foregroundStyle(look.strong).lineLimit(1)
                    Text(DashboardMachinesWords.description(machine)).font(look.ui(DashboardMetrics.bodyFont)).foregroundStyle(look.muted).lineLimit(1)
                }
                Spacer(minLength: 8)
                ViewThatFits(in: .horizontal) {
                    Text(machine.timedLink).fixedSize()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(machine.link)
                        if let latency = machine.latency { Text(latency) }
                    }
                }
                .font(look.ui(DashboardMetrics.smallFont))
                .foregroundStyle(look.soft)
                .lineLimit(1)
                .frame(minHeight: 20)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(machine.timedLink)
            }
            VStack(alignment: .leading, spacing: DashboardMachinesMetrics.contentGap) {
                HStack {
                    DashboardMachinesState(state: machine.state, look: look, quiet: look.soft)
                    if preferred {
                        Spacer(minLength: 0)
                        Text("New workspaces")
                            .font(look.ui(DashboardMetrics.badgeFont, .medium))
                            .foregroundStyle(look.accent)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityLabel("New workspaces")
                            .accessibilityIdentifier("dashboard.machines.newWorkspaces.\(machine.id)")
                    }
                }
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(DashboardMachinesWords.atWork(machine)).font(look.ui(DashboardMetrics.bodyFont)).foregroundStyle(look.ink)
                        Text(DashboardMachinesWords.workspaces(machine)).font(look.ui(DashboardMetrics.smallFont)).foregroundStyle(look.soft).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    DashboardMachinesMarks(agents: machine.alive, limit: marks, look: look)
                }
                .frame(minHeight: DashboardMachinesMetrics.workHeight)
                if let terminals = machine.terminals {
                    Text(verbatim: terminals.summary)
                        .font(look.ui(DashboardMetrics.smallFont))
                        .foregroundStyle(look.soft)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !machine.isLocal, let row = source.sleepRows[machine.id] {
                    DashboardReportedDisk(row: row, look: look, summary: true)
                } else {
                    DashboardMachinesRoomView(room: room, look: look)
                }
                if let power {
                    let source = power.onBattery == nil ? "Power source unknown" : nil
                    let measured = power.measured.formatted(date: .abbreviated, time: .shortened)
                    let line = [source, power.power, "Measured \(measured)"].compactMap { $0 }.joined(separator: " · ")
                    Text(verbatim: line)
                        .font(look.ui(DashboardMetrics.smallFont)).monospacedDigit()
                        .foregroundStyle(power.onBattery == true ? look.amber : look.soft)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text(verbatim: "\(machine.name), \(line)"))
                        .accessibilityIdentifier("dashboard.machines.power.\(machine.id)")
                }
                if selected { DashboardMachineMeters(machine: machine, look: look, load: source.load) }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DashboardMachinesMetrics.cardGap) {
            summary.contentShape(Rectangle()).onTapGesture(perform: choose)
            if let row = source.sleepRows[machine.id] {
                DashboardMachineSleepView(row: row, look: look)
                    .id(ObjectIdentifier(row))
            } else if source.owner != nil {
                Text(machine.system == "Linux" ? "Keep awake requires macOS." : "Sleep settings unavailable.")
                    .font(look.ui(DashboardMetrics.smallFont))
                    .foregroundStyle(look.soft)
            }
            HStack(spacing: 8) {
                Text(machine.engine.map { "Engine \($0)" } ?? "Engine not known yet")
                    .font(look.ui(DashboardMetrics.badgeFont))
                    .foregroundStyle(look.muted)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
                DashboardMachinesMore(hostID: machine.id, name: machine.name, look: look, source: source)
                    .frame(width: DashboardMachinesMetrics.more, height: DashboardMachinesMetrics.more)
            }
            .padding(.horizontal, DashboardMachinesMetrics.pad)
            .padding(.top, DashboardMachinesMetrics.footTop)
            .padding(.bottom, DashboardMachinesMetrics.footBottom)
            .overlay(alignment: .top) { Rectangle().fill(look.line).frame(height: 0.5) }
            .padding(.horizontal, -DashboardMachinesMetrics.pad)
            .padding(.bottom, -DashboardMachinesMetrics.pad)
            .padding(.top, 2)
        }
        .padding(DashboardMachinesMetrics.pad)
        .dashboardCard(look, lifted: hovering && !selected)
        .overlay {
            if selected {
                RoundedRectangle(cornerRadius: look.cardRadius, style: .continuous).strokeBorder(look.ring, lineWidth: DashboardMachinesMetrics.selectedRing)
            }
        }
        .onHover { hovering = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(machine.name)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
        .accessibilityAction(named: "Show in depth", choose)
        .accessibilityIdentifier(DashboardMachinesID.card(machine.id))
    }
}

/// The marks of the agents that work or wait on a Mac (the web's, five at most and the rest as a number).
private struct DashboardMachinesMarks: View {
    let agents: [DashboardAgent]
    let limit: Int
    let look: DashboardLook

    var body: some View {
        if !agents.isEmpty {
            HStack(spacing: 4) {
                ForEach(agents.prefix(limit)) { agent in
                    DashboardAgentMark(id: agent.id, look: look, size: DashboardMachinesMetrics.mark)
                }
                if agents.count > limit {
                    Text("+\(agents.count - limit)")
                        .font(look.ui(DashboardMetrics.badgeFont)).monospacedDigit().foregroundStyle(look.soft).padding(.leading, 2)
                }
            }
            .accessibilityHidden(true)
        }
    }
}

/// A paired Mac measures the volume containing its Bastion root.
private struct DashboardReportedDisk: View {
    @ObservedObject var row: DashboardMachineSleep
    let look: DashboardLook
    let summary: Bool

    var body: some View {
        if let disk = row.disk {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: (summary ? "Disk · " : "") + disk.space)
                    .font(look.ui(summary ? DashboardMetrics.smallFont : DashboardMetrics.bodyFont))
                    .foregroundStyle(look.ink)
                Text(verbatim: "Measured \(disk.measured.formatted(date: .abbreviated, time: .standard))")
                    .font(look.ui(DashboardMetrics.smallFont))
                    .foregroundStyle(look.soft)
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
        } else if summary {
            DashboardMachinesRoomView(room: nil, look: look)
        } else {
            Text(DashboardMachinesWords.notReported).font(look.ui(DashboardMetrics.bodyFont)).foregroundStyle(look.faint)
        }
    }
}

/// This Mac's memory and disk, measured locally, separate from the history of percentages.
private struct DashboardMachinesRoomView: View {
    let room: DashboardMachinesRoom?
    let look: DashboardLook

    var body: some View {
        if let room {
            VStack(spacing: 6) {
                DashboardMachinesLoad(label: "Memory", value: room.memoryText, share: room.memoryShare, look: look)
                DashboardMachinesLoad(label: "Disk", value: room.diskText, share: room.diskShare, look: look)
            }
        } else {
            Text("Memory and disk sizes are unavailable.")
                .font(look.ui(DashboardMetrics.smallFont))
                .foregroundStyle(look.faint)
                .frame(maxWidth: .infinity, minHeight: 46, alignment: .topLeading)
        }
    }
}

/// One measure: its name, a bar, its value.
private struct DashboardMachinesLoad: View {
    let label: String
    let value: String
    let share: Double
    let look: DashboardLook

    var body: some View {
        HStack(spacing: 12) {
            Text(label).font(look.ui(DashboardMetrics.smallFont)).foregroundStyle(look.soft).frame(width: DashboardMachinesMetrics.loadLabel, alignment: .leading)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(look.tokens.text, alpha: look.tokens.pressAlpha))
                    Capsule()
                        .fill(share >= 0.9 ? look.amber : DashboardLook.mix(look.tokens.text, 0.58, look.tokens.raised))
                        .frame(width: proxy.size.width * min(1, max(0, share)))
                }
            }
            .frame(height: DashboardMachinesMetrics.bar)
            Text(value).font(look.ui(DashboardMetrics.smallFont)).monospacedDigit().foregroundStyle(look.ink)
                .lineLimit(1).fixedSize().frame(minWidth: DashboardMachinesMetrics.loadValue, alignment: .trailing)
        }
        .frame(height: 20)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - The two actions of the app

private struct DashboardMachinesActionsLine: View {
    let look: DashboardLook
    let source: DashboardMachinesSource
    @State private var phoneAnchor = DashboardMachinesAnchorBox()

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "iphone").font(.system(size: 12)).foregroundStyle(look.soft).frame(width: 14)
            Text(DashboardMachinesWords.phone).font(look.ui(DashboardMetrics.smallFont)).foregroundStyle(look.soft).lineLimit(1)
            Spacer(minLength: 12)
            if source.canAddPhone() {
                DashboardSmallButton(title: "Add a phone", look: look) { source.addPhone(phoneAnchor.view) }
                    .background(DashboardMachinesAnchor(box: phoneAnchor, id: DashboardMachinesID.addPhone))
            }
        }
        .padding(.horizontal, 4)
    }
}

/// No host at all: what adds one.
private struct DashboardMachinesNone: View {
    let look: DashboardLook
    let source: DashboardMachinesSource

    var body: some View {
        VStack(spacing: 10) {
            Text("No Mac yet").font(look.ui(DashboardMetrics.nameFont, .medium)).foregroundStyle(look.strong)
            Text("Bastion starts this Mac's engine at launch; another Mac joins with Add a machine.")
                .font(look.ui(DashboardMetrics.bodyFont)).foregroundStyle(look.muted).multilineTextAlignment(.center)
                .frame(maxWidth: DashboardMetrics.emptyText)
            if let addMachine = source.addMachine {
                DashboardSmallButton(title: "Add a machine…", look: look, action: addMachine)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }
}

// MARK: - The Mac in depth

/// The details panel already tracks the selected machine across page visits and
/// reconnects. Reuse its ticket without starting a load or details request.
@MainActor
struct DashboardWorkspaceChoice {
    private let preference: WorkspaceMachineDefault
    private let machine: WorkspaceMachineDefault.Machine
    private let placement: UUID
    let visit: UUID
    var label: String { machine.choice.label }
    var isPreferred: Bool { machine == preference.selected }
    var canClear: Bool { preference.saved != nil }

    static func verified(_ machine: WorkspaceMachineDefault.Machine, in source: DashboardMachinesSource) -> Bool {
        let target = machine.target
        guard let app = source.app, let host = source.verifiedHost(target.record.id),
              host.connection === target.connection, host.record == target.record,
              host.welcomeHostID.utf8.elementsEqual(target.welcome.utf8),
              host.state.epoch == machine.epoch, app.dashboardGeneration(target.record.id) == machine.generation
        else { return false }
        return app.hosts.values.count(where: { $0.welcomeHostID == target.welcome }) == 1
    }

    static func preferredID(_ preference: WorkspaceMachineDefault?, in source: DashboardMachinesSource) -> String? {
        guard let machine = preference?.selected, verified(machine, in: source) else { return nil }
        return machine.target.record.id
    }

    init?(_ id: String, preference: WorkspaceMachineDefault?, source: DashboardMachinesSource) {
        guard let preference, let machine = preference.machine(for: id), Self.verified(machine, in: source),
              source.load.state(for: id) != .unavailable,
              let board = source.owner?.owner?.dashboard, board.model === source.owner else { return nil }
        self.preference = preference
        self.machine = machine
        placement = board.placement
        visit = source.load.visit
    }

    var record: HostRecord { machine.target.record }

    func currentApp(in source: DashboardMachinesSource) -> AppModel? {
        guard let app = source.app, let model = source.owner, !model.needsYou.windowHidden,
              let board = model.owner?.dashboard, board.model === model, board.placement == placement,
              board.canOpenWindow, board.allowsPresentationAction, board.presentationWindow != nil,
              !board.view.isHiddenOrHasHiddenAncestor, source.load.visit == visit,
              source.load.state(for: record.id) != .unavailable,
              Self.verified(machine, in: source), LiveMachineTarget.resolve(record.id, in: app) == machine.target else { return nil }
        return app
    }

    func apply(in source: DashboardMachinesSource, automatic: Bool) -> Bool {
        guard automatic ? canClear : !isPreferred, let app = currentApp(in: source) else { return false }
        return preference.choose(automatic ? "" : machine.choice.value, in: app)
    }
}

/// Its facts (the web's `machines-facts`): only what the app knows, and the chip menu.
private struct DashboardMachinesFacts: View {
    let machine: DashboardMachine
    let room: DashboardMachinesRoom?
    let look: DashboardLook
    let source: DashboardMachinesSource
    let choice: DashboardWorkspaceChoice?

    var body: some View {
        VStack(alignment: .leading, spacing: DashboardMachinesMetrics.cardGap) {
            HStack(alignment: .top, spacing: 12) {
                DashboardMachinesTile(glyph: machine.glyph, look: look)
                VStack(alignment: .leading, spacing: 2) {
                    Text(machine.name).font(look.ui(DashboardMetrics.bodyFont, .medium)).foregroundStyle(look.strong).lineLimit(1)
                        .accessibilityAddTraits(.isHeader)
                    Text([machine.kind, machine.system].compactMap { $0 }.joined(separator: ", ").nonEmpty ?? "Its system is not known yet")
                        .font(look.ui(DashboardMetrics.bodyFont)).foregroundStyle(look.muted).lineLimit(1)
                }
                Spacer(minLength: 8)
                DashboardMachinesStateBadge(state: machine.state, look: look)
            }
            VStack(alignment: .leading, spacing: 0) {
                // The badge says the state; a Mac that is not connected says why too.
                if machine.state.tone != .ok {
                    fact("State") { DashboardMachinesState(state: machine.state, look: look, size: DashboardMetrics.bodyFont, quiet: look.ink, full: true) }
                }
                fact("Link", machine.timedLink)
                fact("System", machine.system ?? DashboardMachinesWords.notKnown, known: machine.system != nil)
                fact("Engine", machine.engine ?? DashboardMachinesWords.notKnown, known: machine.engine != nil)
                fact("Workspaces", workspaces, known: machine.workspaces != nil)
                fact("Agents", agents)
                fact("Memory", room.map { "\($0.memoryText) in use" } ?? DashboardMachinesWords.usageUnavailable, known: room != nil)
                if !machine.isLocal, let row = source.sleepRows[machine.id] {
                    fact("Disk") { DashboardReportedDisk(row: row, look: look, summary: false) }
                } else {
                    fact(
                        "Disk", room.map { "\(Int((Double($0.diskFree) / DashboardMachinesRoom.gigabyte).rounded())) of \(Int((Double($0.diskTotal) / DashboardMachinesRoom.gigabyte).rounded())) GB free" }
                            ?? DashboardMachinesWords.notReported, known: room != nil)
                }
                fact(
                    "Round trip", machine.isLocal ? "None: it runs here" : (machine.latency ?? "No recent measurement"),
                    known: machine.isLocal || machine.latency != nil)
            }
            HStack(alignment: .top, spacing: 8) {
                DashboardMachinesMenuButton(hostID: machine.id, name: machine.name, look: look, source: source)
                if let action = source.app?.work.machineTerminal {
                    DashboardMachineTerminalButton(machine: machine, look: look, source: source, action: action)
                } else {
                    DashboardSmallButton(title: "Open a terminal", look: look, action: {})
                        .disabled(true).opacity(0.6)
                        .help("The sample cannot open terminals.")
                }
                Spacer(minLength: 0)
            }
            if let choice {
                VStack(alignment: .leading, spacing: 6) {
                    Text("New workspaces").font(look.ui(DashboardMetrics.bodyFont, .medium)).foregroundStyle(look.strong)
                    HStack {
                        if choice.isPreferred {
                            Text("Run here").font(look.ui(DashboardMetrics.bodyFont)).foregroundStyle(look.ink)
                                .accessibilityIdentifier("dashboard.machines.runHere.\(machine.id)")
                        } else {
                            DashboardSmallButton(title: "Run them here", look: look) {
                                _ = choice.apply(in: source, automatic: false)
                            }
                            .accessibilityLabel("Run new workspaces on \(choice.label)")
                            .accessibilityIdentifier("dashboard.machines.prefer.\(machine.id)")
                        }
                        if choice.canClear {
                            DashboardSmallButton(title: "Automatic", look: look) {
                                _ = choice.apply(in: source, automatic: true)
                            }
                            .accessibilityLabel("Automatic")
                            .accessibilityIdentifier("dashboard.machines.automatic")
                        }
                    }
                    Text("Saved in this app on this Mac. Home uses this preference only when no project is selected.")
                        .font(look.ui(DashboardMetrics.smallFont)).foregroundStyle(look.soft)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .id(choice.visit)
            }
            DashboardMachineFactsPanel(machine: machine, look: look, load: source.load)
        }
        .padding(DashboardMachinesMetrics.pad)
        .dashboardCard(look)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(machine.name), in depth")
        .accessibilityIdentifier(DashboardMachinesID.facts)
    }

    private var workspaces: String {
        guard let list = machine.workspaces else { return DashboardMachinesWords.notKnown }
        return list.isEmpty ? "None yet" : "\(list.count)"
    }

    private var agents: String {
        var parts: [String] = []
        if machine.atWork > 0 { parts.append("\(machine.atWork) at work") }
        parts += DashboardMachinesWords.waiting(machine)
        return parts.isEmpty ? "None at work" : parts.joined(separator: ", ")
    }

    private func fact(_ label: String, _ value: String, known: Bool = true) -> some View {
        fact(label) {
            Text(value).font(look.ui(DashboardMetrics.bodyFont)).foregroundStyle(known ? look.ink : look.faint).lineLimit(2)
        }
    }

    private func fact<Value: View>(_ label: String, @ViewBuilder value: () -> Value) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label).font(look.ui(DashboardMetrics.bodyFont)).foregroundStyle(look.soft).frame(width: DashboardMachinesMetrics.factLabel, alignment: .leading)
            value().frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, DashboardMachinesMetrics.factPad)
        .accessibilityElement(children: .combine)
    }
}

/// A Mac's state as a badge (the web's "Server" badge's place): its word on its tone's wash.
private struct DashboardMachinesStateBadge: View {
    let state: MachineEntry.State
    let look: DashboardLook

    var body: some View {
        let tone = Color(nsColor: StatusBarLook.toneColor(state.tone))
        HStack(spacing: 6) {
            // The quiet design: the tone is a dot, and the word is quiet.
            if Quiet.on { Circle().fill(tone).frame(width: Quiet.dot, height: Quiet.dot) }
            Text(state.word)
                .font(look.ui(DashboardMetrics.badgeFont))
                .foregroundStyle(Quiet.on ? look.soft : tone)
        }
        .padding(.horizontal, Quiet.on ? 0 : 7)
        .frame(height: DashboardMetrics.badgeHeight)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(tone.opacity(Quiet.on ? 0 : 0.15)))
        .fixedSize()
    }
}

/// What runs on the Mac (the web's `machines-work`): each workspace, its first chat's model and its state; a click
/// opens it.
private struct DashboardMachinesWork: View {
    let machine: DashboardMachine
    let look: DashboardLook
    let model: DashboardModel
    let source: DashboardMachinesSource
    let activity: DashboardMachineActivity

    var body: some View {
        VStack(alignment: .leading, spacing: DashboardMachinesMetrics.cardGap) {
            HStack(alignment: .firstTextBaseline) {
                Text("At work on \(machine.name)").font(look.ui(DashboardMetrics.bodyFont, .medium)).foregroundStyle(look.strong).lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if let list = machine.workspaces {
                    Text(DashboardMachinesWords.count(list.count, "workspace")).font(look.ui(DashboardMetrics.smallFont)).foregroundStyle(look.soft)
                }
            }
            if let list = machine.workspaces, !list.isEmpty {
                let turns = DashboardRunningTurn.readings(machine.alive, in: model)
                VStack(spacing: 0) {
                    ForEach(list) { workspace in
                        HStack(spacing: 0) {
                            DashboardMachinesWorkspaceRow(workspace: workspace, look: look) {
                                DashboardMachinesActions.open(workspace, on: machine, model: model, source: source)
                            }
                            if let lead = workspace.lead, lead.hostID == machine.id, lead.workspaceID == workspace.id {
                                DashboardOpenAgent(model: model, agent: lead, machine: source)
                            }
                        }
                        ForEach(machine.siblings(in: workspace)) { agent in
                            sibling(agent, turn: turns[agent.id])
                        }
                    }
                }
                .padding(.horizontal, -8)
            } else {
                Text(
                    machine.workspaces == nil
                        ? "\(machine.name) has not sent its workspaces yet: they show once it connects."
                        : "No workspace on \(machine.name) yet. A new workspace goes to the Mac its project is on."
                )
                .font(look.ui(DashboardMetrics.bodyFont))
                .foregroundStyle(look.soft)
                .fixedSize(horizontal: false, vertical: true)
            }
            if let terminals = machine.terminals, !terminals.rows.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Text(terminals.complete ? "Terminals at last check" : "Terminals at last check (partial)")
                        .font(look.ui(DashboardMetrics.bodyFont, .medium)).foregroundStyle(look.strong)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(terminals.rows) { row in
                        HStack(spacing: 8) {
                            Image(systemName: "terminal").foregroundStyle(look.soft).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Terminal \(row.number)").foregroundStyle(look.ink)
                                if let name = row.workspace { Text(verbatim: name).foregroundStyle(look.soft) }
                            }
                            .lineLimit(1)
                            Spacer(minLength: 0)
                            Text("Running").foregroundStyle(look.soft).fixedSize()
                        }
                        .font(look.ui(DashboardMetrics.smallFont))
                        .frame(minHeight: DashboardMachinesMetrics.rowHeight)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("dashboard.machines.terminal.\(machine.id).\(row.id)")
                    }
                }
            }
        }
        .padding(DashboardMachinesMetrics.pad)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dashboardCard(look)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(DashboardMachinesID.work)
    }

    private func sibling(_ agent: DashboardAgent, turn: DashboardRunningTurn?) -> some View {
        HStack(spacing: 0) {
            HStack(spacing: 8) {
                DashboardAgentMark(id: agent.id, look: look, size: DashboardMachinesMetrics.mark)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: agent.name).font(look.ui(DashboardMetrics.bodyFont)).foregroundStyle(look.ink)
                    if !agent.model.isEmpty { Text(verbatim: agent.model).foregroundStyle(look.soft) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(verbatim: agent.status.word).foregroundStyle(Quiet.on ? look.soft : look.tone(agent.status).text)
                    if let turn {
                        Text(verbatim: "Turn \(turn.elapsed)").foregroundStyle(look.soft)
                            .accessibilityLabel(turn.label).help(turn.label)
                    }
                }
                .fixedSize()
            }
            .font(look.ui(DashboardMetrics.smallFont))
            .lineLimit(1)
            .padding(.leading, DashboardMachinesMetrics.mark)
            .padding(.trailing, 8)
            .padding(.vertical, 4)
            .frame(minHeight: DashboardMachinesMetrics.rowHeight)
            .accessibilityElement(children: .combine)
            DashboardOpenAgent(model: model, agent: agent, machine: source, activity: activity)
        }
    }
}

/// One workspace (the web's `mac-row`): its first chat's mark, its name and model, its state at the right.
private struct DashboardMachinesWorkspaceRow: View {
    let workspace: DashboardMachine.Workspace
    let look: DashboardLook
    let open: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: open) {
            HStack(spacing: 10) {
                if let lead = workspace.lead {
                    DashboardAgentMark(id: lead.id, look: look, size: DashboardMachinesMetrics.mark)
                } else {
                    Image(systemName: "folder").font(.system(size: 12)).foregroundStyle(look.soft).frame(width: DashboardMachinesMetrics.mark, height: DashboardMachinesMetrics.mark)
                }
                HStack(spacing: 8) {
                    Text(workspace.name).foregroundStyle(look.ink).lineLimit(1)
                    if let lead = workspace.lead {
                        Text(lead.model).foregroundStyle(look.soft).lineLimit(1)
                    } else if !workspace.branch.isEmpty {
                        Text(workspace.branch).font(look.mono(DashboardMetrics.smallFont)).foregroundStyle(look.soft).lineLimit(1)
                    }
                }
                .font(look.ui(DashboardMetrics.bodyFont))
                .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 6) {
                    // The quiet design: a dot for a state that asks or runs, and the word quiet.
                    if Quiet.on, let dot = workspace.status.flatMap(look.dot), workspace.status != .done {
                        Circle().fill(dot).frame(width: Quiet.dot, height: Quiet.dot)
                    }
                    Text(word).font(look.ui(DashboardMetrics.smallFont)).foregroundStyle(Quiet.on ? look.soft : tone).lineLimit(1).fixedSize()
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .frame(minHeight: DashboardMachinesMetrics.rowHeight)
            .background(RoundedRectangle(cornerRadius: look.innerRadius - 2, style: .continuous).fill(hovering ? look.tint : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel("\(workspace.name), \(word)")
    }

    private var word: String {
        switch workspace.status {
        case .running?: "At work"
        case .needsYou?: "Needs you"
        case .failed?: "Failed"
        case .done?: "Done"
        case .idle?: "Idle"
        case nil: "No chat yet"
        }
    }

    private var tone: Color {
        switch workspace.status {
        case .running?: look.accent
        case .needsYou?: look.amber
        case .failed?: look.red
        default: look.soft
        }
    }
}

// MARK: - The chip menu

/// The "…" of a card: an AppKit button with the card's identifier (a test presses it), drawn as the web's
/// icon button. It opens the chip menu of the host it was drawn for, under it.
private struct DashboardMachinesMore: NSViewRepresentable {
    let hostID: String
    let name: String
    let look: DashboardLook
    let source: DashboardMachinesSource

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> DashboardMachinesMoreButton {
        let button = DashboardMachinesMoreButton(color: NSColor(look.muted))
        button.target = context.coordinator
        button.action = #selector(Coordinator.pressed(_:))
        updateNSView(button, context: context)
        return button
    }

    func updateNSView(_ button: DashboardMachinesMoreButton, context: Context) {
        // Bound to the host it is drawn for: a later redraw for another host moves it with the card.
        let hostID = hostID
        context.coordinator.press = { [source] anchor in source.openMenu(hostID, anchor) }
        button.identifier = NSUserInterfaceItemIdentifier(DashboardMachinesID.menu(hostID))
        button.setAccessibilityLabel("Actions of \(name)")
        button.toolTip = "Actions of \(name)"
        button.color = NSColor(look.soft)
        button.hover = NSColor(look.tint)
        button.needsDisplay = true
    }

    @MainActor
    final class Coordinator: NSObject {
        var press: (NSView) -> Void = { _ in }

        @objc func pressed(_ sender: NSButton) {
            press(sender)
        }
    }
}

/// The button of `DashboardMachinesMore`: Lucide's "ellipsis", and the tint under the pointer.
final class DashboardMachinesMoreButton: NSButton {
    /// The glyph's color: the theme's (card A974: a token of the page's look, never a system color).
    var color: NSColor
    var hover = NSColor.clear
    private var inside = false

    init(color: NSColor) {
        self.color = color
        super.init(frame: NSRect(x: 0, y: 0, width: DashboardMachinesMetrics.more, height: DashboardMachinesMetrics.more))
        title = ""
        isBordered = false
        setButtonType(.momentaryChange)
        focusRingType = .none
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func mouseEntered(with event: NSEvent) {
        inside = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        inside = false
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        if inside {
            hover.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
        }
        color.setFill()
        let side: CGFloat = 16
        let square = NSRect(x: (bounds.width - side) / 2, y: (bounds.height - side) / 2, width: side, height: side)
        for x in [5.0, 12.0, 19.0] {
            let center = NSPoint(x: square.minX + CGFloat(x) * side / 24, y: square.midY)
            let r: CGFloat = 1.6 * side / 24
            NSBezierPath(ovalIn: NSRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r)).fill()
        }
    }
}

/// The facts card's "Actions": the same chip menu, under the button.
private struct DashboardMachinesMenuButton: View {
    let hostID: String
    let name: String
    let look: DashboardLook
    let source: DashboardMachinesSource
    @State private var anchor = DashboardMachinesAnchorBox()

    var body: some View {
        let hostID = hostID
        DashboardSmallButton(title: "Actions…", look: look) { source.openMenu(hostID, anchor.view) }
            .background(DashboardMachinesAnchor(box: anchor, id: nil))
            .help("The menu of \(name)'s chip")
    }
}

/// The view that a menu of the page opens under, once it is made.
@MainActor
final class DashboardMachinesAnchorBox {
    weak var view: NSView?
}

private struct DashboardMachinesAnchor: NSViewRepresentable {
    let box: DashboardMachinesAnchorBox
    let id: String?

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        if let id { view.identifier = NSUserInterfaceItemIdentifier(id) }
        box.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        box.view = view
    }
}

extension String {
    /// Nil for an empty string.
    fileprivate var nonEmpty: String? { isEmpty ? nil : self }
}
