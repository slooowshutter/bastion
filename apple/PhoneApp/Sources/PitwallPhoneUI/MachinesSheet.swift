import PitwallKit
import SwiftUI

// Card A3101 (docs/TODO.md 3.1, "Where the list opens"; owner, 25 Nov 2026):
// a tap on the host pill of the workspaces opens every machine this phone
// knows: each paired Mac with its state now, and this iPhone. A Mac that does
// not answer shows its row of 5.3 with "Try again" under it.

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

    /// The Mac shows its row of 5.3 under it.
    var isDown: Bool {
        if case .problem = link { return true }
        return false
    }

    /// "Connected", "Connecting…" or "Not connected".
    var stateWord: String {
        switch link {
        case .connected: "Connected"
        case .connecting: "Connecting…"
        case .problem: "Not connected"
        }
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
        [machine.name, stateWord, address, workLine].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

/// The sheet of the machines.
struct MachinesSheet: View {
    var machines: [PhoneMachineRow]
    var actions = WorkspacesActions.none

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            MachinesSheetHead { dismiss() }
            ScrollView {
                MachinesSheetList(machines: machines, actions: actions)
            }
            .contentMargins(.bottom, W.listBottom, for: .scrollContent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(C.surface.ignoresSafeArea())
        // Card A1903: each connected Mac's health, read as the sheet opens.
        .task { actions.machineHealth?.readAll(machines) }
        // A Mac that does not answer adds its card, and each Mac its health (card A1903): the half sheet would cut the list.
        .presentationDetents(machines.contains(where: \.isDown) || actions.machineHealth != nil ? [.large] : [.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(C.surface)
        .presentationCornerRadius(N.radius)
        .preferredColorScheme(.dark)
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

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            WorkspaceGroupHead(title: "Macs", count: machines.count, first: true)
            ForEach(machines) { mac in
                // Card A1903: a Mac gone while it restarts says so, not "Not connected".
                let track = actions.machineHealth?.entry(mac.recordID).track
                let restarting = track?.leftAt != nil && track?.backHealth == nil
                MachineRowView(
                    glyph: "desktopcomputer", tint: mac.machine.color, name: mac.machine.name, stateWord: restarting ? "Restarting…" : mac.stateWord,
                    stateColor: restarting ? C.blue : mac.stateColor, pulses: restarting || mac.link == .connecting, address: mac.address,
                    workLine: mac.workLine
                )
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(mac.spoken)
                .accessibilityIdentifier("machines.row.\(mac.recordID)")
                // Card A1903: a Mac that went away while it restarts shows its restart, not "Can't reach".
                if case .problem(let row) = mac.link, actions.machineHealth?.entry(mac.recordID).track.leftAt == nil {
                    PairedHostRowView(
                        row: PairedHostRow(recordID: mac.recordID, name: mac.machine.name, row: row), actions: actions, backdrop: C.surface)
                }
                if let health = actions.machineHealth {
                    MachineHealthPanel(store: health, mac: mac)
                }
            }
            WorkspaceGroupHead(title: "Phones", count: 1, first: false)
            MachineRowView(
                glyph: "iphone", tint: C.soft, name: "This iPhone", stateWord: "Screen only", stateColor: C.mute, pulses: false, address: "",
                workLine: "Work runs on your Macs"
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("This iPhone, screen only. Work runs on your Macs.")
            .accessibilityIdentifier("machines.thisPhone")
        }
    }
}

/// One machine: its glyph in a rounded square of its color, its name, its
/// state with a dot, its address, and what runs on it.
private struct MachineRowView: View {
    var glyph: String
    var tint: Color
    var name: String
    var stateWord: String
    var stateColor: Color
    var pulses: Bool
    var address: String
    var workLine: String?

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
                    Text(stateWord)
                        .foregroundStyle(stateColor)
                    if !address.isEmpty {
                        Text(verbatim: "· \(address)")
                            .foregroundStyle(C.mute)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .phoneFont(W.detailSize)
                if let workLine {
                    Text(workLine)
                        .phoneFont(W.detailSize)
                        .foregroundStyle(C.mute)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, PhoneTheme.Metric.side)
        .padding(.vertical, W.rowVertical)
        .frame(maxWidth: .infinity, minHeight: W.rowMinHeight, alignment: .leading)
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
