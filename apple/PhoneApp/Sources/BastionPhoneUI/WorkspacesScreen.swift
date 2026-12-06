import BastionKit
import SwiftUI

// Screen 1 (card A701): the workspaces, the open rail of design 15 as a full
// screen.

private typealias C = PhoneTheme.Color
private typealias W = PhoneTheme.Workspaces

struct WorkspacesScreen: View {
    var organization = PhoneSample.organization
    var account: String? = PhoneSample.account
    /// The machine of the pill. A workspace on another machine says so.
    var host = PhoneSample.host
    var workspaces: [PhoneWorkspace] = PhoneSample.workspaces
    var onOpen: (PhoneWorkspace) -> Void = { _ in }
    /// The bars and rows under the head (card A708): none in the sample.
    var catchingUp = false
    var hostRows: [PairedHostRow] = []
    /// Card A725. Under the rows of the hosts.
    var newerHosts: [NewerHostBanner] = []
    var notificationsOff = false
    var actions = WorkspacesActions.none
    /// The record of each of `workspaces`, in order; empty for the sample.
    /// With it the list is one list in the order given and has no group head
    /// (the Mac app has no group of this kind from data).
    var recordIDs: [String] = []
    /// The pill has no color of its machine: its host shows a row.
    var hostMuted = false
    /// What "New workspace" offers (`WorkspacesValues.projects`).
    var projects: [PhoneProject] = []
    /// Nil in the sample: "New workspace" only shows.
    var live = false
    /// Card A3101. Every paired host; empty: the pill only shows.
    var machines: [PhoneMachineRow] = []

    @State private var moved = false
    @State private var choosing = false
    @State private var showingMachines = false

    /// The rows of a list of records: a workspace is known by its record and
    /// its ID, which two records may share.
    private struct Entry: Identifiable {
        var recordID: String
        var workspace: PhoneWorkspace
        var id: String { recordID + "/" + workspace.id }
    }

    private var entries: [Entry] {
        zip(workspaces, recordIDs).map { Entry(recordID: $1, workspace: $0) }
    }

    /// Card A1713: the stage of each row of a record (`PhoneRoot.stages`).
    @Environment(\.phoneStages) private var stages

    private func rowButton(_ row: PhoneWorkspace, recordID: String, first: Bool, last: Bool) -> some View {
        let stage = stages[PhoneStageChip.key(recordID: recordID, workspaceID: row.id)]
        return Button {
            onOpen(row)
            if !recordID.isEmpty { actions.openOnRecord(recordID, row) }
        } label: {
            WorkspaceRow(workspace: row, host: host, stage: stage)
        }
        .buttonStyle(PhoneCardRowStyle(first: first, last: last, inset: W.rowDot + W.rowDotGap))
        .accessibilityLabel(row.spoken(host: host, stage: stage))
        .accessibilityIdentifier(recordID.isEmpty ? "workspace.\(row.id)" : "workspace.\(recordID).\(row.id)")
    }

    var body: some View {
        VStack(spacing: 0) {
            WorkspacesHead(
                organization: organization, account: account, host: host, muted: hostMuted, machines: machines,
                open: { showingMachines = true }
            )
                .overlay(alignment: .bottom) {
                    // Only while the list has moved under the head.
                    PhoneHairline().opacity(moved ? 1 : 0)
                }
            if catchingUp { CatchingUpBar() }
            ScrollView {
                VStack(spacing: 0) {
                    // The rows scroll with the list, so that a large text size
                    // never takes the whole screen from the workspaces.
                    ForEach(hostRows) { PairedHostRowView(row: $0, actions: actions) }
                    ForEach(newerHosts) { NewerHostBar(banner: $0, close: actions.closeNewer) }
                    if notificationsOff { NotificationsOffBar(actions: actions) }
                    if workspaces.isEmpty && !catchingUp && hostRows.isEmpty { EmptyWorkspaces() }
                    if recordIDs.isEmpty {
                        let groups = PhoneWorkspaceOrder.groups(workspaces)
                        ForEach(Array(groups.enumerated()), id: \.element.group) { index, entry in
                            WorkspaceGroupHead(title: entry.group.title, count: entry.rows.count, first: index == 0)
                            ForEach(Array(entry.rows.enumerated()), id: \.element.id) { place, row in
                                rowButton(row, recordID: "", first: place == 0, last: place == entry.rows.count - 1)
                            }
                        }
                    } else {
                        Color.clear.frame(height: W.groupTopFirst)
                        ForEach(Array(entries.enumerated()), id: \.element.id) { place, entry in
                            rowButton(entry.workspace, recordID: entry.recordID, first: place == 0, last: place == entries.count - 1)
                        }
                    }
                }
                .background(
                    GeometryReader { proxy in
                        Color.clear.preference(
                            key: ListOffsetKey.self, value: proxy.frame(in: .named(ListOffsetKey.space)).minY)
                    }
                )
            }
            // 24 points under the last row, on top of the safe area, so the
            // last row clears the home indicator at the end of the list.
            .contentMargins(.bottom, W.listBottom, for: .scrollContent)
            .coordinateSpace(name: ListOffsetKey.space)
            .onPreferenceChange(ListOffsetKey.self) { moved = $0 < -PhoneTheme.Metric.moved }
            NewWorkspaceFoot { if live { choosing = true } }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(C.bg.ignoresSafeArea())
        .sheet(isPresented: $choosing) {
            NewWorkspaceSheet(
                projects: projects, hostsAway: hostRows.map(\.name), hosts: machines.map(\.machine.name),
                make: { [actions] in try await actions.makeWorkspace($0) })
        }
        .background {
            // A second sheet on its own view: one view with two sheets shows only one.
            Color.clear.sheet(isPresented: $showingMachines) { MachinesSheet(machines: machines, actions: actions) }
        }
        .phoneKeepsSwipeBack()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.workspaces")
    }
}

// MARK: The workspaces of the hosts (card A708)

extension WorkspacesScreen {
    /// The workspaces of every paired host (9.1, 9.3): the same views as the
    /// sample, from `values`, with `actions`. Under the head, in this order:
    /// `CatchingUpBar` while `values.catchingUp`, one `PairedHostRowView` for
    /// each of `values.hostRows`, and `NotificationsOffBar` when
    /// `values.notificationsOff`. A tap on a row calls `actions.open`. The
    /// line under the organization is `values.account`, and is left out
    /// when it is nil. The init of card A701 above stays for the
    /// pictures. Simulator test of card A718: `a718_simWorkspaceRowOpensChat`.
    init(values: WorkspacesValues, actions: WorkspacesActions) {
        self.init(
            organization: values.organization, account: values.account, host: values.host, workspaces: values.workspaces,
            onOpen: { actions.open($0) }, catchingUp: values.catchingUp, hostRows: values.hostRows, newerHosts: values.newerHosts,
            notificationsOff: values.notificationsOff, actions: actions, recordIDs: values.recordIDs, hostMuted: values.hostMuted,
            projects: values.projects, live: true, machines: values.machines)
    }
}

/// What the list says when a host has no workspace yet.
private struct EmptyWorkspaces: View {
    static let text = "No workspaces yet. Tap New workspace to start one."

    var body: some View {
        Text(Self.text)
            .phoneFont(W.detailSize)
            .foregroundStyle(C.mute)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, PhoneTheme.Metric.side)
            .padding(.top, W.groupTopFirst)
            .accessibilityIdentifier("workspaces.empty")
    }
}

/// "New workspace" at the foot of the list, as at the foot of the rail of
/// design 15: under a hairline, over the home indicator.
private struct NewWorkspaceFoot: View {
    var action: () -> Void

    private typealias N = PhoneTheme.NewWorkspace

    var body: some View {
        Button(action: action) {
            HStack(spacing: N.footGap) {
                Image(systemName: "plus")
                    .phoneFont(N.footIcon, .medium)
                    .accessibilityHidden(true)
                Text("New workspace")
                    .phoneFont(N.footSize, .medium)
                Spacer(minLength: 0)
            }
            .foregroundStyle(C.soft)
            .padding(.horizontal, PhoneTheme.Metric.side)
            .phoneMinHeight(N.footHeight, text: N.footSize)
            .contentShape(Rectangle())
        }
        .buttonStyle(PhonePlainStyle())
        .background(C.bg)
        .overlay(alignment: .top) { PhoneHairline() }
        .accessibilityIdentifier("workspaces.new")
    }
}

struct ListOffsetKey: PreferenceKey {
    static let space = "workspaces.list"
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

// MARK: Head

private struct WorkspacesHead: View {
    var organization: String
    var account: String?
    var host: PhoneMachine
    var muted = false
    var machines: [PhoneMachineRow] = []
    var open: () -> Void = {}

    @Environment(\.dynamicTypeSize) private var setting

    var body: some View {
        // The square grows with the text.
        let factor = PhoneTheme.factor(setting)
        HStack(spacing: 0) {
            RoundedRectangle(cornerRadius: W.orgRadius * factor, style: .continuous)
                .fill(C.accent)
                .frame(width: W.orgSquare * factor, height: W.orgSquare * factor)
                .overlay {
                    Text(String(organization.prefix(1)))
                        .phoneFont(W.orgLetterSize, .semibold)
                        .foregroundStyle(C.bg)
                }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(organization)
                    .phoneFont(W.orgNameSize, .semibold)
                    .foregroundStyle(C.text)
                    .lineLimit(1)
                if let account {
                    Text(account)
                        .phoneFont(W.orgMetaSize)
                        .foregroundStyle(C.mute)
                        // One line at the standard size; it wraps when the text is
                        // large, and is not cut.
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.leading, W.orgGap)
            Spacer(minLength: W.orgGap)
            if machines.isEmpty {
                HostPill(machine: host, muted: muted)
            } else {
                Button(action: open) {
                    HostPill(
                        machine: host, muted: muted, connecting: machines.first?.link == .connecting, others: machines.count - 1, opens: true)
                }
                .buttonStyle(PhonePlainStyle())
                .tapTarget(height: W.pillHeight)
                .accessibilityLabel(HostPill.spoken(machines))
                .accessibilityHint("Shows your machines")
                .accessibilityIdentifier("workspaces.hostPill")
            }
        }
        .padding(.horizontal, PhoneTheme.Metric.side)
        .frame(minHeight: W.headHeight)
    }
}

struct HostPill: View {
    var machine: PhoneMachine
    var muted = false
    /// Card A3101: the host dials now; its dot pulses.
    var connecting = false
    /// The other paired hosts: "+1" after the name.
    var others = 0
    /// A tap opens the machines sheet: a chevron says so.
    var opens = false

    var body: some View {
        HStack(spacing: W.pillGap) {
            PhoneDot(color: muted ? C.mute : machine.color, size: PhoneTheme.Metric.hostDot, pulses: connecting && !muted)
            Text(machine.name)
                .phoneFont(W.pillSize, .medium)
                .foregroundStyle(C.text)
                .lineLimit(1)
            if others > 0 {
                Text("+\(others)")
                    .phoneFont(W.pillSize, .medium)
                    .foregroundStyle(C.mute)
            }
            if opens {
                Image(systemName: "chevron.down")
                    .phoneFont(PhoneTheme.Machines.pillChevron, .bold)
                    .foregroundStyle(C.mute)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, W.pillSide)
        .phoneMinHeight(W.pillHeight, text: W.pillSize)
        .background(Capsule().fill(C.raised))
        .fixedSize()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Host \(machine.name)")
    }

    /// "Host Home Mac, connected, and 1 more machine".
    static func spoken(_ machines: [PhoneMachineRow]) -> String {
        guard let first = machines.first else { return "" }
        let more = machines.count - 1
        let tail = more == 0 ? "" : more == 1 ? ", and 1 more machine" : ", and \(more) more machines"
        return "Host \(first.machine.name), \(first.stateWord.lowercased())\(tail)"
    }
}

// MARK: Groups and rows

struct WorkspaceGroupHead: View {
    var title: String
    var count: Int
    var first: Bool
    /// Over a card of rows: in line with the content of the card. False
    /// over rows with no card (a sheet), in line with their text.
    var overCard = true

    var body: some View {
        HStack {
            Text(title)
                .phoneFont(W.groupSize, .medium)
                .foregroundStyle(C.mute)
            Spacer()
            Text("\(count)")
                .phoneFont(W.groupSize)
                .foregroundStyle(C.faint)
        }
        // In line with the content of the card under it.
        .padding(.horizontal, PhoneTheme.Metric.side + (overCard ? PhoneTheme.Metric.cardInside : 0))
        .padding(.top, first ? W.groupTopFirst : W.groupTop)
        .padding(.bottom, W.groupBottom)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// The wash under the finger: `hover`, radius 12, 8 from each side.
struct WorkspaceRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, PhoneTheme.Metric.side - W.washInset)
            .background(
                RoundedRectangle(cornerRadius: W.washRadius, style: .continuous)
                    .fill(configuration.isPressed ? C.hover : .clear)
            )
            .padding(.horizontal, W.washInset)
            .contentShape(Rectangle())
    }
}

private struct WorkspaceRow: View {
    var workspace: PhoneWorkspace
    var host: PhoneMachine
    /// Card A1713: the chip after the name, once the host sent the progress.
    var stage: PhoneStageChip?

    @Environment(\.dynamicTypeSize) private var setting

    private var strong: Bool {
        workspace.state == .needsYou || workspace.state == .failed || workspace.state == .unread
    }

    private var nameColor: Color {
        if strong { return C.text }
        return workspace.state == .working ? C.body : C.soft
    }

    private var detailColor: Color {
        switch workspace.state {
        case .needsYou: C.orange
        case .failed: C.del
        case .working, .unread: C.soft
        case .idle: C.mute
        }
    }

    private var hasCounts: Bool { workspace.added > 0 || workspace.removed > 0 }

    var body: some View {
        HStack(alignment: .top, spacing: W.rowDotGap) {
            PhoneDot(color: workspace.state.color, size: W.rowDot, pulses: workspace.state == .working)
                .frame(height: W.nameLine * PhoneTheme.factor(setting))
            VStack(alignment: .leading, spacing: W.rowLineGap) {
                HStack(spacing: W.detailGap) {
                    Text(workspace.name)
                        .phoneFont(W.nameSize, strong ? .semibold : .regular)
                        .foregroundStyle(nameColor)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    // The name gives way first: the chip is never cut.
                    if let stage { StageChipView(chip: stage) }
                    // Card A3011 (CONTRACTS-30.md 11.1 rule 5): Chief's mark where Chief steers, outlined where it drafts.
                    if WorkspaceLevels.showsMark(workspace.level) {
                        LevelMark(level: workspace.level, size: PhoneTheme.Level.rowMark)
                            .offset(y: PhoneTheme.Level.rowMark * PhoneTheme.Level.rowMarkDrop * PhoneTheme.factor(setting))
                            .padding(.leading, PhoneTheme.Level.rowMarkGap - W.detailGap)
                            .accessibilityIdentifier("workspace.chief")
                    }
                    Spacer(minLength: 0)
                    Text(workspace.age)
                        .phoneFont(W.ageSize)
                        .foregroundStyle(C.mute)
                        .lineLimit(1)
                        .fixedSize()
                }
                HStack(spacing: W.detailGap) {
                    Text(workspace.detail)
                        .phoneFont(W.detailSize)
                        .foregroundStyle(detailColor)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                    if workspace.machine != host {
                        MachineTag(machine: workspace.machine)
                    }
                    if hasCounts {
                        Counts(added: workspace.added, removed: workspace.removed)
                    }
                }
            }
        }
        .padding(.vertical, W.rowVertical)
        .frame(maxWidth: .infinity, minHeight: W.rowMinHeight, alignment: .topLeading)
    }
}

extension PhoneWorkspace {
    /// What VoiceOver says for the row: the state first, then the counts as
    /// words. Card A1713: the stage after the name.
    func spoken(host: PhoneMachine, stage: PhoneStageChip? = nil) -> String {
        var parts = [state.spoken, name]
        if let stage { parts.append(stage.spoken) }
        // Card A3011: the level, where Chief does something.
        if WorkspaceLevels.showsMark(level) { parts.append(WorkspaceLevels.name(level)) }
        parts += [detail, age]
        if machine != host { parts.append(machine.name) }
        if added > 0 || removed > 0 { parts.append(PhoneFormat.spokenCounts(added: added, removed: removed)) }
        return parts.joined(separator: ", ")
    }
}

private struct MachineTag: View {
    var machine: PhoneMachine

    var body: some View {
        HStack(spacing: W.machineGap) {
            PhoneDot(color: machine.color, size: W.machineDot)
            Text(machine.shortName)
                .phoneFont(W.machineSize)
                .foregroundStyle(machine.color)
                .lineLimit(1)
        }
        .fixedSize()
    }
}

/// "+32 -4": the plus part in `add`, the minus part in `del`.
private struct Counts: View {
    var added: Int
    var removed: Int

    var body: some View {
        (Text("+\(PhoneFormat.count(added))").foregroundStyle(C.add)
            + Text(" ")
            + Text("-\(PhoneFormat.count(removed))").foregroundStyle(C.del))
            .phoneFont(W.countsSize, mono: true)
            .lineLimit(1)
            .fixedSize()
    }
}

// MARK: The stage of a row (card A1713, CONTRACTS-17.md 11.1)

extension PhoneTheme {
    /// The chip of the stage after the name of a row.
    enum Stage {
        static let size: CGFloat = 11
        static let side: CGFloat = 6
        static let height: CGFloat = 18
        static let radius: CGFloat = 5
        /// The color of the word under it.
        static let wash: Double = 0.14
    }
}

/// The stage of a workspace as its row shows it (CONTRACTS-17.md 9.1, which
/// the phone follows): the word in the tertiary text, the accent for "Ready
/// to merge", amber for a workspace that nobody moved for
/// `IDLE_AMBER_AFTER`.
struct PhoneStageChip: Equatable, Sendable {
    enum Tone: Equatable, Sendable {
        case plain, ready, idle
    }

    var word: String
    var tone: Tone

    /// What VoiceOver says: "In review", or "Ready for PR, idle".
    var spoken: String { tone == .idle ? "\(word), idle" : word }

    /// The key of a row in `phoneStages`.
    static func key(recordID: String, workspaceID: String) -> String { recordID + "/" + workspaceID }

    /// The chip of `progress` at `now`, or nil for a stage this build does
    /// not know (an engine newer than the app).
    static func of(_ progress: BNWorkspaceProgress, now: Date) -> PhoneStageChip? {
        guard let word = word(progress.stage) else { return nil }
        let nowMs = UInt64(max(0, now.timeIntervalSince1970 * 1000))
        let idleMs = progress.waitsOn == .idle && progress.idleSinceMs > 0 && nowMs > progress.idleSinceMs ? nowMs - progress.idleSinceMs : 0
        if Double(idleMs) / 1000 >= Limits.idleAmberAfter { return PhoneStageChip(word: word, tone: .idle) }
        return PhoneStageChip(word: word, tone: progress.stage == .readyToMerge ? .ready : .plain)
    }

    /// The names of the stages (`docs/TODO.md` 35.2).
    static func word(_ stage: BNWorkspaceStage) -> String? {
        switch stage {
        case .idea: "Idea"
        case .building: "Building"
        case .readyForPr: "Ready for PR"
        case .inReview: "In review"
        case .readyToMerge: "Ready to merge"
        case .merged: "Merged"
        case .closed: "Closed"
        case .unspecified, .UNRECOGNIZED: nil
        }
    }
}

private struct PhoneStagesKey: EnvironmentKey {
    static let defaultValue: [String: PhoneStageChip] = [:]
}

extension EnvironmentValues {
    /// Card A1713. The chip of each row of the live list, by
    /// `PhoneStageChip.key`; a row with none shows no chip.
    var phoneStages: [String: PhoneStageChip] {
        get { self[PhoneStagesKey.self] }
        set { self[PhoneStagesKey.self] = newValue }
    }
}

struct StageChipView: View {
    var chip: PhoneStageChip

    private typealias S = PhoneTheme.Stage

    private var color: Color {
        switch chip.tone {
        case .plain: C.mute
        case .ready: C.accent
        case .idle: C.amber
        }
    }

    var body: some View {
        Text(chip.word)
            .phoneFont(S.size, .medium)
            .foregroundStyle(color)
            .lineLimit(1)
            .padding(.horizontal, S.side)
            .phoneMinHeight(S.height, text: S.size)
            .background(RoundedRectangle(cornerRadius: S.radius, style: .continuous).fill(color.opacity(S.wash)))
            .fixedSize()
            // The label of the row says the stage.
            .accessibilityHidden(true)
    }
}

// Card A807 (CONTRACTS-8.md section 9): the phone shows a workspace that
// moves or moved, and sends no command of a move (3.2: a keyed device gets
// "Move a workspace from a Mac.").
enum PhoneMoveRows {
    /// The line of a row: "Moving" for `MOVING`, "Moved" for `MOVED`, `nil`
    /// for any other state (the line of the dot stays). `PhoneRoot.workspace`
    /// uses it before the line of the dot; both rows stay in the list
    /// (`PhoneRoot.isListed`).
    static func detail(of state: BNWorkspaceState) -> String? {
        switch state {
        case .moving: return "Moving"
        case .moved: return "Moved"
        default: return nil
        }
    }
}
