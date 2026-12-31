import BastionKit
import Combine
import SwiftUI

// Card A3101 (docs/TODO.md 3.1, "Where the list opens"; owner, 25 Nov 2026):
// a tap on the host pill of the workspaces opens every machine this phone
// knows: each paired Mac with its state now, and this iPhone. A Mac that does
// not answer shows its row of 5.3 with "Try again" under it.
// Card A1702 (CONTRACTS-17.md 2.4 rule 3): a Mac whose engine is too old
// for this phone (row 24) needs an update, which only its Mac can make: its
// row says so, with the line of what to do and its "Try again", in place of
// the row of 5.3 that would say the same once more.

private typealias C = PhoneTheme.Color
private typealias N = PhoneTheme.NewWorkspace
private typealias W = PhoneTheme.Workspaces
private typealias M = PhoneTheme.Machines

/// One paired Mac of the sheet: what the phone knows of it now.
struct PhoneMachineRow: Identifiable, Equatable, Sendable {
    enum Link: Equatable, Sendable {
        case connected
        /// Dialing, or saying hello: no row of 5.3 yet.
        case connecting
        /// The connection shows this row of 5.3 (can't reach, revoked…).
        case problem(HostRow)
    }

    var recordID: String
    var machine: PhoneMachine
    /// The address of the record: "charlot", or "100.64.0.5:7778".
    var address: String
    var link: Link
    /// The listed workspaces of this Mac, and how many of them work or wait
    /// for the owner now.
    var workspaces = 0
    var working = 0
    var needsYou = 0

    var id: String { recordID }

    /// The state of `host`: its row of 5.3 first, else ready or not.
    static func link(of host: PhoneHost) -> Link {
        if let row = host.row { return .problem(row) }
        return host.state == .ready ? .connected : .connecting
    }

    /// The Mac shows its row of 5.3 under it, or its line of an update.
    var isDown: Bool {
        if case .problem = link { return true }
        return false
    }

    /// Card A1702. Its engine is older than this phone (row 24): an update that only its Mac can make.
    var needsUpdate: Bool { link == .problem(.updateHost) }

    /// "Connected", "Connecting…", "Not connected" or "Needs an update".
    var stateWord: String {
        switch link {
        case .connected: "Connected"
        case .connecting: "Connecting…"
        case .problem(.updateHost): "Needs an update"
        case .problem: "Not connected"
        }
    }

    /// Card A1702. What to do for a Mac that needs an update, under its state; nil for any other.
    var updateLine: String? {
        needsUpdate ? "Update Bastion on \(machine.name) from your Mac." : nil
    }

    var stateColor: Color {
        switch link {
        case .connected: C.add
        case .connecting: C.amber
        case .problem: C.del
        }
    }

    /// "3 workspaces · 1 working · 1 needs you", only while connected.
    var workLine: String? {
        guard link == .connected else { return nil }
        guard workspaces > 0 else { return "No workspace yet" }
        var parts = [workspaces == 1 ? "1 workspace" : "\(workspaces) workspaces"]
        if working > 0 { parts.append("\(working) working") }
        if needsYou > 0 { parts.append("\(needsYou) \(needsYou == 1 ? "needs" : "need") you") }
        return parts.joined(separator: " · ")
    }

    /// What VoiceOver reads for the row.
    var spoken: String {
        [machine.name, stateWord, address, workLine, updateLine].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

/// The sheet of the machines.
struct MachinesSheet: View {
    var machines: [PhoneMachineRow]
    var actions = WorkspacesActions.none
    var terminalModel: PhoneModel?
    var terminalVisible: @MainActor () -> Bool = { false }
    @Environment(\.scenePhase) private var phase
    @State private var terminalOwner = PhoneMachineTerminalOwner()

    @Environment(\.dismiss) private var dismiss
    /// Part 20: the Network sheet is open over this one.
    @State private var showingNetwork = false
    /// Part 26: the Phone Bridge sheet is open over this one.
    @State private var showingPhoneBridge = false

    private var present: Bool {
        phase == .active && !showingNetwork && !showingPhoneBridge && terminalVisible()
    }

    var body: some View {
        // Keep the sheet's lifecycle outside the list-to-terminal switch.
        VStack(spacing: 0) {
            if let terminal = terminalOwner.session {
                PhoneMachineTerminalScreen(session: terminal) { terminalOwner.back(from: terminal) }
            } else {
                VStack(spacing: 0) {
                    MachinesSheetHead { terminalOwner.setActive(false); dismiss() }
                    ScrollView {
                        MachinesSheetList(
                            machines: machines, actions: actions,
                            openNetwork: { terminalOwner.setActive(false); showingNetwork = true },
                            openPhoneBridge: { terminalOwner.setActive(false); showingPhoneBridge = true },
                            terminalModel: terminalModel,
                            openTerminal: { [ticket = terminalOwner.ticket] mac, target in
                                guard let terminalModel, let health = actions.machineHealth else { return }
                                terminalOwner.open(mac, in: terminalModel, health: health, target: target, ticket: ticket)
                            }, visible: { present && terminalOwner.session == nil })
                    }
                    .contentMargins(.bottom, W.listBottom, for: .scrollContent)
                }
            }
        }
        .onAppear { terminalOwner.setActive(present) }
        .onChange(of: present) { terminalOwner.setActive(present) }
        .onDisappear { terminalOwner.setActive(false) }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(C.surface.ignoresSafeArea())
        // Card A1903: each connected Mac's health, read as the sheet opens.
        .task { actions.machineHealth?.readAll(machines) }
        // A Mac that does not answer adds its card, and each Mac its health (card A1903): the half sheet would cut the list.
        .presentationDetents(machines.contains(where: \.isDown) || actions.machineHealth != nil ? [.large] : [.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(C.surface)
        .presentationCornerRadius(N.radius)
        .sheet(isPresented: $showingNetwork) {
            if let network = actions.network { NetworkSheet(machines: machines, network: network) }
        }
        .sheet(isPresented: $showingPhoneBridge) {
            if let bridge = actions.phoneBridge { PhoneBridgeSheet(bridge: bridge) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sheet.machines")
    }
}

/// The title of the sheet and its "Done".
struct MachinesSheetHead: View {
    var done: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Text("Machines")
                .phoneFont(N.titleSize, .semibold)
                .foregroundStyle(C.text)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: N.gap)
            Button("Done", action: done)
                .phoneFont(N.cancelSize, .medium)
                .foregroundStyle(C.soft)
                .frame(minHeight: PhoneTheme.Metric.tap)
                .buttonStyle(PhonePlainStyle())
                .accessibilityIdentifier("machines.done")
        }
        .padding(.horizontal, PhoneTheme.Metric.side)
        .padding(.top, N.headTop)
        .frame(minHeight: N.headHeight)
    }
}

/// The list of the sheet: the Macs, each with its row of 5.3 when it does not answer and its health (card A1903),
/// then this iPhone. Its own view, so a picture draws it with no scroll view (card A1903).
struct MachinesSheetList: View {
    var machines: [PhoneMachineRow]
    var actions: WorkspacesActions
    /// Part 20: "Network speed", under the Macs; shown when `actions.network` is there.
    var openNetwork: @MainActor () -> Void = {}
    /// Part 26: "This iPhone" opens Phone Bridge when `actions.phoneBridge` is there.
    var openPhoneBridge: @MainActor () -> Void = {}
    var terminalModel: PhoneModel?
    var openTerminal: @MainActor (PhoneMachineRow, PhoneMachineHealth.LoadTarget) -> Void = { _, _ in }
    var visible: @MainActor () -> Bool = { false }

    @Environment(\.scenePhase) private var phase
    @Environment(\.phoneMachineAgents) private var agents
    @State private var selected: PhoneMachineDetails.Selection?
    @State private var inspecting: Inspection?
    @State private var artifacts: PhoneMachineArtifacts?
    @State private var machineVisit = UUID()

    private struct Inspection: Identifiable {
        let id = UUID()
        let selection: PhoneMachineDetails.Selection
        let activity: PhoneMachineDetails.Activity
    }

    private func choice(_ mac: PhoneMachineRow) -> PhoneMachineDetails.Selection? {
        guard phase == .active, machines.count(where: { $0.id == mac.id }) == 1,
              let store = actions.machineHealth else { return nil }
        return PhoneMachineDetails.Selection(mac, store: store)
    }

    private var current: PhoneMachineDetails.Selection? {
        guard let selected, let mac = machines.first(where: { $0.id == selected.link.source.recordID }),
              choice(mac) == selected else { return nil }
        return selected
    }

    private var libraryVisible: Bool {
        phase == .active && visible() && inspecting == nil && (agents?.approval.visible() ?? true)
    }

    private var workspaceVisit: UUID? {
        libraryVisible && artifacts == nil && terminalModel?.presence.active == true ? machineVisit : nil
    }

    /// A workspace can have several running chats. A partial set of cards cannot prove a total.
    func connectedSummary(_ preference: PhoneWorkspaceMachineDefault?) -> String? {
        guard let model = terminalModel, let health = actions.machineHealth,
              machines.count == model.hosts.count, Set(machines.map(\.id)).count == machines.count else { return nil }
        var connections = Set<ObjectIdentifier>()
        var running = 0
        var preferred: String?
        for (row, host) in zip(machines, model.hosts) {
            guard row.id.utf8.elementsEqual(host.id.utf8), row.link == PhoneMachineRow.link(of: host) else { return nil }
            guard row.link == .connected else { continue }
            guard let live = health.detailsLink(row), live.connection === model.connection(ofRecord: row.id),
                  live.id == health.loadTarget(row)?.link, connections.insert(live.id.source.connection).inserted,
                  let agents = live.cardAgents else { return nil }
            running += agents.running
            let name = host.record.name
            if let selected = preference?.selected, selected.link == live.id, selected.label.utf8.elementsEqual(name.utf8),
               name != host.id, name != host.record.deviceID, !BastionID.isValid(name), !ToolCallText.sensitive(name),
               model.hosts.count(where: { $0.record.name.lowercased() == name.lowercased() }) == 1 {
                preferred = name
            }
        }
        let count = connections.count
        guard count > 0 else { return nil }
        let macs = count == 1 ? "1 Mac" : "\(count) Macs"
        let work = running == 1 ? "1 agent" : "\(running) agents"
        var text = "\(macs) connected to this iPhone · \(work) at work"
        if let preferred { text += " · \(preferred) preferred for new workspaces" }
        return text
    }

    private func workspaceRow(_ preference: PhoneWorkspaceMachineDefault, mac: PhoneWorkspaceMachineDefault.Mac?,
                              model: PhoneModel, visit: UUID) -> some View {
        let selected = mac != nil && mac == preference.selected
        let automatic = selected || mac == nil
        let title = automatic ? "Automatic" : "Run here"
        let name = mac?.label ?? "Preferred Mac unavailable"
        return HStack(spacing: N.gap) {
            if selected {
                Label("New workspaces", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(C.accent)
                    .accessibilityLabel(Text(verbatim: "Preferred for new workspaces, " + name))
                    .accessibilityIdentifier("machines.newOn.preferred")
            } else {
                Text(mac == nil ? "Preferred Mac unavailable" : "New workspaces").foregroundStyle(C.soft)
            }
            Spacer(minLength: 0)
            Button(title) {
                if let mac, !machines.contains(where: { choice($0)?.link == mac.link }) { return }
                guard preference.choose(automatic ? nil : mac, in: model, visit: visit, current: workspaceVisit)
                else { return }
                machineVisit = UUID()
            }
            .buttonStyle(PhonePlainStyle())
            .foregroundStyle(C.accent)
            .frame(minHeight: PhoneTheme.Metric.tap)
            .accessibilityLabel(Text(verbatim: automatic ? "Automatic, show projects on all Macs" : "Run new workspaces here, " + name))
            .accessibilityHint("Only changes the initial project filter on this iPhone.")
            .accessibilityIdentifier(automatic ? "machines.newOn.automatic" : "machines.newOn." + (mac?.link.source.recordID ?? ""))
        }
        .phoneFont(N.footSize, .medium)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, PhoneTheme.Metric.side)
    }

    private func details(for selection: PhoneMachineDetails.Selection) -> PhoneMachineDetails? {
        guard selection == current, let store = actions.machineHealth,
              let mac = machines.first(where: { $0.id == selection.link.source.recordID }) else { return nil }
        let controls = visible() && agents?.approval.visible() == true ? agents?.controls : nil
        var details = PhoneMachineDetails(mac, selection: selection, store: store, controls: controls)
        if let terminalModel, libraryVisible, terminalModel.presence.active {
            details?.artifacts = { [visit = machineVisit] in
                guard libraryVisible, visit == machineVisit, selection == current, artifacts == nil else { return }
                artifacts = PhoneMachineArtifacts(selection, model: terminalModel)
            }
        }
        details?.inspect = { item in
            guard artifacts == nil, inspecting == nil, item.target != nil,
                  self.details(for: selection)?.activity.contains(item) == true else { return }
            inspecting = Inspection(selection: selection, activity: item)
        }
        return details
    }

    // A replacement session can reuse both the workspace and the chat ID.
    private func currentVisit(_ visit: Inspection) -> PhoneMachineDetails? {
        guard inspecting?.id == visit.id, let live = details(for: visit.selection),
              live.activity.contains(visit.activity) else { return nil }
        return live
    }

    @ViewBuilder private func browser(_ visit: Inspection) -> some View {
        if let agents, let target = visit.activity.target, let live = currentVisit(visit) {
            NeedsYouStepsBrowser(target: target, home: live.home) { row, chatID in
                guard let chatID, chatID.utf8.elementsEqual(target.id.chatID.utf8),
                      row.recordID.utf8.elementsEqual(target.id.recordID.utf8),
                      row.workspace.id.utf8.elementsEqual(target.id.workspaceID.utf8),
                      currentVisit(visit) != nil else { return false }
                return agents.open(row, chatID)
            }
            .environment(agents.controls)
            .environment(\.phoneAgentApproval, PhoneAgentApproval.Route(notifier: agents.approval.notifier) {
                currentVisit(visit) != nil
            })
        } else {
            ContentUnavailableView {
                Label("Agent unavailable", systemImage: "person.crop.circle.badge.exclamationmark")
            } description: {
                Text("Check the current activity on this Mac.")
            } actions: {
                Button("Done") { inspecting = nil }
            }
        }
    }

    var body: some View {
        let current = self.current
        let preference = terminalModel.flatMap { PhoneWorkspaceMachineDefault($0) }
        VStack(alignment: .leading, spacing: 0) {
            if workspaceVisit != nil, let summary = connectedSummary(preference) {
                Text(verbatim: summary)
                    .phoneFont(W.detailSize, .medium)
                    .foregroundStyle(C.soft)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, PhoneTheme.Metric.side)
                    .padding(.top, W.detailGap)
                    .accessibilityLabel(Text(verbatim: summary))
                    .accessibilityIdentifier("machines.summary")
            }
            WorkspaceGroupHead(title: "Macs", count: machines.count, first: true)
            if let terminalModel, let visit = workspaceVisit, let preference, preference.saved != nil,
               !machines.contains(where: { mac in
                   guard let selected = preference.selected else { return false }
                   return choice(mac)?.link == selected.link
               }) {
                workspaceRow(preference, mac: nil, model: terminalModel, visit: visit)
            }
            ForEach(machines) { mac in
                // Card A1903: a Mac gone while it restarts says so, not "Not connected".
                let track = actions.machineHealth?.entry(mac.recordID).track
                let restarting = track?.leftAt != nil && track?.backHealth == nil
                let target = choice(mac)
                MachineHostRow(mac: mac, restarting: restarting, health: actions.machineHealth,
                               expanded: target.map { $0 == current }) {
                    guard inspecting == nil, artifacts == nil, let target, choice(mac) == target else { return }
                    machineVisit = UUID()
                    selected = selected == target ? nil : target
                }
                if let target, let health = actions.machineHealth, let terminalModel {
                    PhoneScreenButton(mac: mac, health: health, model: terminalModel, selection: target) {
                        visible() && inspecting == nil && artifacts == nil && choice(mac) == target
                    }
                }
                if let terminalModel, let visit = workspaceVisit, let target, let preference,
                   let option = preference.machines.first(where: { $0.link == target.link }),
                   machines.count > 1 || option == preference.selected {
                    workspaceRow(preference, mac: option, model: terminalModel, visit: visit)
                }
                if let target, target == current, let details = details(for: target) {
                    details
                }
                // Card A1702: a Mac that needs an update can be tried again, in the place of the row of its problem.
                // Card A1903: a Mac that went away while it restarts shows its restart, not "Can't reach".
                if mac.needsUpdate {
                    MachineTryAgain(recordID: mac.recordID) { actions.tryAgain(mac.recordID) }
                } else if case .problem(let row) = mac.link, actions.machineHealth?.entry(mac.recordID).track.leftAt == nil {
                    PairedHostRowView(
                        row: PairedHostRow(recordID: mac.recordID, name: mac.machine.name, row: row), actions: actions, backdrop: C.surface)
                }
                if let health = actions.machineHealth {
                    PhoneMachineMeters(mac: mac, store: health)
                        .padding(.horizontal, PhoneTheme.Metric.side)
                    if health.showsHealth(mac) {
                        MachineHealthPanel(store: health, mac: mac)
                    }
                    if let terminalModel, mac.link == .connected {
                        PhoneMachineTerminalButton(mac: mac, model: terminalModel, health: health, open: openTerminal)
                    }
                }
                if let terminalModel, mac.link == .connected, machines.count(where: { $0.id == mac.recordID }) == 1 {
                    PhoneRunningPanel(mac: mac, model: terminalModel)
                }
            }
            if actions.network != nil, !machines.isEmpty {
                NetworkEntryRow(tap: openNetwork)
            }
            WorkspaceGroupHead(title: "Phones", count: 1, first: false)
            if let bridge = actions.phoneBridge {
                let on = bridge.config.enabled
                let count = bridge.config.enabledSources.count
                let apps = "\(count) \(count == 1 ? "app" : "apps")"
                Button(action: openPhoneBridge) {
                    MachineRowView(
                        glyph: "iphone",
                        tint: on ? C.add : C.soft,
                        name: "This iPhone",
                        stateWord: on ? "Bridge on" : "Screen only",
                        stateColor: on ? C.add : C.mute,
                        pulses: on && !bridge.activeHostIDs.isEmpty,
                        address: on ? apps : "",
                        workLine: on ? "Mac agents can query enabled apps · Tap to configure" : "Work runs on your Macs · Tap to connect iPhone apps"
                    )
                }
                .buttonStyle(PhonePlainStyle())
                .accessibilityLabel(
                    on
                        ? "This iPhone, bridge on, \(apps) enabled. Tap to configure."
                        : "This iPhone, screen only. Work runs on your Macs. Tap to connect iPhone apps.")
                .accessibilityIdentifier("machines.thisPhone")
            } else {
                MachineRowView(
                    glyph: "iphone", tint: C.soft, name: "This iPhone", stateWord: "Screen only", stateColor: C.mute, pulses: false, address: "",
                    workLine: "Work runs on your Macs"
                )
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("This iPhone, screen only. Work runs on your Macs.")
                .accessibilityIdentifier("machines.thisPhone")
            }
        }
        .accessibilityHidden(inspecting != nil || artifacts != nil)
        .sheet(item: $inspecting) { browser($0) }
        .sheet(item: $artifacts) { visit in
            PhoneMachineArtifactsSheet(visit: visit, presented: $artifacts) {
                libraryVisible && self.current == visit.selection && terminalModel === visit.model
            }
        }
        .onChange(of: current) { _, selection in
            if selection != artifacts?.selection { artifacts = nil }
            if selection == nil { inspecting = nil; selected = nil }
        }
        .onChange(of: libraryVisible) { if !libraryVisible { artifacts = nil } }
        .onChange(of: workspaceVisit == nil) { machineVisit = UUID() }
        .onDisappear {
            machineVisit = UUID()
            if inspecting == nil && artifacts == nil { selected = nil }
        }
    }
}

private struct MachineHostRow: View {
    let mac: PhoneMachineRow
    let restarting: Bool
    let health: PhoneMachineHealth?
    let expanded: Bool?
    let toggle: @MainActor () -> Void
    @State private var measured: PhoneMachineLatency?

    private var current: PhoneMachineLatency? { restarting ? nil : health?.latency?(mac) }

    var body: some View {
        // The connection owns freshness. Never display a value merely because the view remembers it.
        let fresh = current
        let reading = fresh == measured ? fresh : nil
        let link = restarting || expanded == nil ? nil : health?.detailsLink(mac)
        let commands = link?.host.host.terminalActivity()?.machinesLine
        let agents = link?.cardAgents
        let work = [mac.workLine, commands].compactMap { $0 }.joined(separator: "\n")
        let row = MachineRowView(
            glyph: "desktopcomputer", tint: mac.machine.color, name: mac.machine.name, stateWord: restarting ? "Restarting…" : mac.stateWord,
            stateColor: restarting ? C.blue : mac.stateColor, pulses: restarting || mac.link == .connecting, address: mac.address,
            workLine: work.isEmpty ? nil : work, note: mac.updateLine ?? reading?.title, expanded: expanded, agents: agents
        )
        Group {
            if let expanded {
                Button(action: toggle) {
                    row.contentShape(Rectangle())
                        .background {
                            if expanded {
                                let shape = RoundedRectangle(cornerRadius: M.glyphRadius, style: .continuous)
                                shape.fill(C.accent.opacity(M.glyphWash))
                                    .overlay(shape.strokeBorder(C.accent, lineWidth: PhoneTheme.Metric.hairline))
                                    .padding(.horizontal, M.glyphGap)
                            }
                        }
                }
                .buttonStyle(PhonePlainStyle())
                .accessibilityValue(expanded ? "Expanded" : "Collapsed")
                .accessibilityAddTraits(expanded ? .isSelected : [])
                .accessibilityHint(expanded ? "Hides activity and storage" : "Shows activity and available storage details")
            } else {
                row.accessibilityElement(children: .ignore)
            }
        }
        .accessibilityLabel(Text(verbatim: [mac.spoken, agents?.line, commands, reading?.spoken].compactMap { $0 }.joined(separator: ", ")))
        .accessibilityIdentifier("machines.row.\(mac.recordID)")
        .onAppear { measured = current }
        .onChange(of: fresh) { if fresh == nil { measured = nil } }
        .onReceive(NotificationCenter.default.publisher(for: Connection.roundTripChanged)) { event in
            guard let link = event.object as? Connection else { return }
            let id = ObjectIdentifier(link)
            if let value = current, value.source.connection == id { measured = value }
            else if measured?.source.connection == id { measured = nil }
        }
    }
}

extension AgentMark {
    static func machine(_ chatID: String) -> Self {
        Self(id: chatID, size: machineSize, ink: C.body, top: C.surface, bottom: C.sunk, border: C.lineStrong)
    }
}

/// One machine: its glyph in a rounded square of its color, its name, its
/// state with a dot, its address, and what runs on it. Card A1702: or what
/// to do for it (`note`), a step brighter.
private struct MachineRowView: View {
    var glyph: String
    var tint: Color
    var name: String
    var stateWord: String
    var stateColor: Color
    var pulses: Bool
    var address: String
    var workLine: String?
    var note: String? = nil
    var expanded: Bool? = nil
    var agents: PhoneMachineLink.Agents? = nil

    @Environment(\.dynamicTypeSize) private var setting

    var body: some View {
        let factor = PhoneTheme.factor(setting)
        HStack(alignment: .top, spacing: M.glyphGap) {
            RoundedRectangle(cornerRadius: M.glyphRadius * factor, style: .continuous)
                .fill(tint.opacity(M.glyphWash))
                .overlay(
                    RoundedRectangle(cornerRadius: M.glyphRadius * factor, style: .continuous)
                        .strokeBorder(tint.opacity(M.glyphEdge), lineWidth: PhoneTheme.Metric.hairline)
                )
                .frame(width: M.glyph * factor, height: M.glyph * factor)
                .overlay {
                    Image(systemName: glyph)
                        .phoneFont(M.glyphIcon, .medium)
                        .foregroundStyle(tint)
                }
            VStack(alignment: .leading, spacing: W.rowLineGap) {
                Text(verbatim: name)
                    .phoneFont(W.nameSize, .medium)
                    .foregroundStyle(C.text)
                    .lineLimit(1)
                HStack(spacing: W.machineGap) {
                    PhoneDot(color: stateColor, size: W.machineDot, pulses: pulses)
                    // Card A1702: the state stays on one line ("Needs an update" is the longest); the address gives way.
                    Text(stateWord)
                        .foregroundStyle(stateColor)
                        .lineLimit(1)
                        .layoutPriority(1)
                    if !address.isEmpty {
                        Text(verbatim: "· \(address)")
                            .foregroundStyle(C.mute)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .phoneFont(W.detailSize)
                if let agents {
                    let count = Text(verbatim: agents.line)
                        .phoneFont(W.detailSize, .medium)
                        .foregroundStyle(C.body)
                        .fixedSize(horizontal: false, vertical: true)
                    let marks = HStack(spacing: W.machineGap) {
                        ForEach(agents.marks, id: \.self) { AgentMark.machine($0) }
                        if agents.overflow > 0 {
                            Text("+\(agents.overflow)").phoneFont(W.detailSize).monospacedDigit().foregroundStyle(C.soft)
                        }
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: W.detailGap) { count; marks }.fixedSize()
                        VStack(alignment: .leading, spacing: W.rowLineGap) { count; marks }
                    }
                }
                if let workLine {
                    Text(workLine)
                        .phoneFont(W.detailSize)
                        .foregroundStyle(C.mute)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let note {
                    // The name of a host: shown as text, never read as Markdown (9.4).
                    Text(verbatim: note)
                        .phoneFont(W.detailSize)
                        .foregroundStyle(C.soft)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            if let expanded {
                Image(systemName: expanded ? "chevron.up" : "chevron.down")
                    .phoneFont(W.detailSize, .medium)
                    .foregroundStyle(expanded ? C.accent : C.soft)
            }
        }
        .padding(.horizontal, PhoneTheme.Metric.side)
        .padding(.vertical, W.rowVertical)
        .frame(maxWidth: .infinity, minHeight: W.rowMinHeight, alignment: .leading)
    }
}

/// Card A1702. "Try again" of a Mac that needs an update, under its line and in line with its name: the first
/// button of a row of 5.3 (`PairedHostRowView`), which calls `actions.tryAgain` as that one does, under the same
/// identifier. A new try finds the Mac updated, or the same row again.
private struct MachineTryAgain: View {
    var recordID: String
    var tap: @MainActor () -> Void

    @Environment(\.dynamicTypeSize) private var setting

    private typealias A = PhoneTheme.Approval

    var body: some View {
        let factor = PhoneTheme.factor(setting)
        Button(action: tap) {
            Text(PairingTexts.tryAgain)
                .phoneFont(W.pillSize, .semibold)
                .foregroundStyle(C.bg)
                .lineLimit(1)
                .padding(.horizontal, A.inside)
                .phoneMinHeight(W.pillHeight * max(1, factor), text: W.pillSize)
                .background(Capsule().fill(C.text))
                .clipShape(Capsule())
                .tapTarget(height: W.pillHeight)
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityLabel(PairingTexts.tryAgain)
        .accessibilityIdentifier("host-row.\(recordID).\(PairedHostRowView.identifier(PairingTexts.tryAgain))")
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, PhoneTheme.Metric.side + (M.glyph * factor) + M.glyphGap)
        .padding(.trailing, PhoneTheme.Metric.side)
        .padding(.bottom, W.rowVertical)
    }
}

extension PhoneSample {
    /// The machines of the pictures: the Home Mac connected, the Work Mac
    /// that does not answer.
    static let machines = [
        PhoneMachineRow(
            recordID: "home", machine: .home, address: "home-mac", link: .connected, workspaces: 6, working: 2, needsYou: 1),
        PhoneMachineRow(recordID: "work", machine: .work, address: "work-mac", link: .problem(.unreachable)),
    ]
}
