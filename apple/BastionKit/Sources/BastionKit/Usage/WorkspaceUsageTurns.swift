import SwiftUI

/// One expanded workspace. The caller supplies the current verified chats and
/// checks the live connection, page, workspace and chat at each read boundary.
public struct WorkspaceUsageTurns<Visit: Equatable>: View {
    private typealias Reader = WorkspaceUsageTurnsReader<Visit>
    private let scope: Reader.Scope
    private let rows: [WorkspaceUsageTask]
    private let branches: WorkspaceUsageBranches
    private let family: WorkspaceFamilyRead?
    @StateObject private var familyReader = WorkspaceFamilyReader<Visit>()
    @State private var folds: Set<String>?
    @FocusState private var focusedTask: String?
    private var folded: Set<String> { folds ?? branches.initiallyFolded }
    private let observed = ContinuousClock.now
    private let current: @MainActor (AgentTurnReport.Request) -> Bool
    private let readTurns: @MainActor (AgentTurnReport.Request) async throws -> AgentTurnReport
    private let readCalls: @MainActor (AgentTurnCalls.Request) async throws -> AgentTurnCalls
    private let readPreview: @MainActor (AgentTurnCalls.Request) async throws -> AgentTurnPreview
    @StateObject private var reader = Reader()

    /// Change visit when the verified host, project or workspace incarnation,
    /// connection generation or report changes. Supply every chat on this Mac.
    public init?(
        visit: Visit, hostID: String, workspaceID: String, interval: Range<UInt64>,
        chats: [BNChat], running: Set<String> = [], hostNow: Date? = nil,
        family: WorkspaceFamilyRead? = nil,
        current: @escaping @MainActor (AgentTurnReport.Request) -> Bool,
        readTurns: @escaping @MainActor (AgentTurnReport.Request) async throws -> AgentTurnReport,
        readCalls: @escaping @MainActor (AgentTurnCalls.Request) async throws -> AgentTurnCalls,
        readPreview: @escaping @MainActor (AgentTurnCalls.Request) async throws -> AgentTurnPreview
    ) {
        guard ChatToolAccess.validID(hostID) else { return nil }
        let rows = WorkspaceUsageTask.rows(workspaceID: workspaceID, interval: interval, chats: chats, running: running, hostNow: hostNow)
        guard !rows.isEmpty else { return nil }
        self.rows = rows
        self.family = family
        branches = WorkspaceUsageBranches(rows: rows, chats: chats)
        scope = Reader.Scope(visit: visit, host: Data(hostID.utf8), interval: interval, workspace: workspaceID)
        self.current = current
        self.readTurns = readTurns
        self.readCalls = readCalls
        self.readPreview = readPreview
    }

    public var body: some View {
        let active = familyReader.shown(in: scope, branches: branches, folded: folded, source: family)
        VStack(alignment: .leading, spacing: 8) {
            Text("Current chats").font(.subheadline.weight(.semibold))
            Text("Each chat shows its own recorded turns for this period.")
                .foregroundStyle(.secondary)
            ForEach(branches.visible(folded: folded)) { member in
                let row = member.task
                VStack(alignment: .leading, spacing: 5) {
                    heading(member, active: active)
                    if let total = active?.summary(for: member) {
                        Text(verbatim: total)
                            .monospacedDigit()
                            .accessibilityLabel(Text(verbatim: "\(row.title) · \(total)"))
                            .accessibilityIdentifier("usage.turns.family.total." + row.id)
                    }
                    if row.running {
                        WorkspaceRunningLabel(row: row, observed: observed)
                            .accessibilityIdentifier("usage.turns.running." + row.id)
                    }
                    let shown = reader.selection.flatMap { $0.scope == scope && $0.matches(row) ? $0 : nil }
                    disclosures(row, shown: shown)
                    if let shown { details(shown, row: row) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, member.parentTitle == nil ? 0 : 8)
                .accessibilityElement(children: .contain)
            }
        }
        .font(.subheadline)
        .fixedSize(horizontal: false, vertical: true)
        .privacySensitive()
        .onChange(of: scope) { reset() }
        .onChange(of: branches.links) { reset() }
        .onChange(of: familyReader.selection != nil && active == nil) { _, stale in
            if stale { familyReader.close() }
        }
        .onChange(of: rows) {
            if let shown = reader.selection, !rows.contains(where: shown.matches) { reader.close() }
        }
        .onDisappear { reset() }
        .onKeyPress(.escape) {
            if reader.selection != nil { reader.close() }
            else if familyReader.selection != nil { familyReader.close() }
            else { return .ignored }
            return .handled
        }
    }

    private func reset() {
        reader.close()
        familyReader.close()
        focusedTask = nil
        folds = nil
    }

    private func fold(_ id: String, _ close: Bool) {
        var next = folded
        if close { next.insert(id) } else { next.remove(id) }
        folds = next
        if close, familyReader.selection?.root == id { familyReader.close() }
        let visible = branches.visible(folded: next)
        reader.retainSelection(in: visible)
        if let focusedTask, !visible.contains(where: { $0.id == focusedTask }) { self.focusedTask = id }
    }

    @ViewBuilder private func heading(
        _ member: WorkspaceUsageBranches.Member, active: WorkspaceFamilyReader<Visit>.Selection?
    ) -> some View {
        if let parent = member.parentTitle {
            Label {
                Text(verbatim: "Sub-agent · \(member.task.title)").fontWeight(.medium)
            } icon: { Image(systemName: "arrow.turn.down.right") }
            Text(verbatim: "Started by \(parent)").foregroundStyle(.secondary)
        } else {
            Text(verbatim: "Task · \(member.task.title)").fontWeight(.medium)
        }
        if let model = member.model {
            Text(verbatim: "Current model · \(model)").foregroundStyle(.secondary)
        }
        if member.descendants > 0 {
            let closed = folded.contains(member.id)
            let count = member.descendants.formatted()
            let name = member.descendants == 1 ? "sub-agent" : "sub-agents"
            let title = closed ? "Show +\(count) \(name)" : "Hide \(count) \(name)"
            Button { fold(member.id, !closed) } label: {
                Label(title, systemImage: closed ? "chevron.right" : "chevron.down")
            }
            .accessibilityLabel(Text(verbatim: "\(title) for \(member.task.title)"))
            .accessibilityIdentifier("usage.turns.branch." + member.id)
            if !closed, let family {
                familyButton(member, source: family, phase: active?.root == member.id ? active?.phase : nil)
            }
        }
    }

    @ViewBuilder private func familyButton(
        _ member: WorkspaceUsageBranches.Member, source: WorkspaceFamilyRead, phase: WorkspaceFamilyReader<Visit>.Phase?
    ) -> some View {
        let revision = familyReader.revision
        let hide = switch phase {
        case .reading, .ready: true
        case .unavailable, nil: false
        }
        let title = hide ? "Hide family usage" : "Show family usage"
        Button(title) {
            guard revision == familyReader.revision, !folded.contains(member.id) else { return }
            if hide { familyReader.close() }
            else { familyReader.open(member.id, in: scope, branches: branches, source: source, revision: revision) }
        }
        .accessibilityLabel(Text(verbatim: "\(title) for \(member.task.title)"))
        .accessibilityIdentifier("usage.turns.family." + (hide ? "hide." : "read.") + member.id)
        if case .reading = phase {
            Text("Reading family usage…").foregroundStyle(.secondary)
        } else if case .unavailable = phase {
            Text("Couldn’t verify usage for this family. Try again.")
                .accessibilityIdentifier("usage.turns.family.error." + member.id)
        }
    }

    @ViewBuilder private func disclosures(_ row: WorkspaceUsageTask, shown: Reader.Selection?) -> some View {
        let result = shown?.resultSequence != nil
        let turns = shown != nil && !result
        let title = turns ? "Hide recorded turns" : "Recorded turns"
        Button(title) {
            if turns { reader.close() } else { open(row, result: false) }
        }
        .accessibilityLabel(Text(verbatim: "\(title) for \(row.title)"))
        .accessibilityIdentifier(turns ? "usage.turns.hide" : "usage.turns.read." + row.id)
        .focused($focusedTask, equals: row.id)
        .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow], phases: .down) { event in
            guard event.modifiers.isEmpty, focusedTask == row.id,
                  let move = branches.move(event.key, from: row.id, folded: folded) else { return .ignored }
            switch move {
            case .focus(let id): focusedTask = id
            case .fold(let id, let close): fold(id, close)
            }
            return .handled
        }
        if row.resultSequence != nil {
            let label = result ? "Hide result" : "Latest result"
            let toggle = {
                if result { reader.close() } else { open(row, result: true) }
            }
            Button(label, action: toggle)
                .accessibilityLabel(Text(verbatim: "\(label) for \(row.title)"))
                .accessibilityHint("Most recent recorded turn in this period")
                .accessibilityIdentifier("usage.turns.result." + row.id)
                .onKeyPress(.return) { toggle(); return .handled }
        } else if !row.running {
            Text("Result unavailable").foregroundStyle(.secondary)
        }
    }

    private func open(_ row: WorkspaceUsageTask, result: Bool) {
        if result {
            reader.openResult(row, in: scope, current: current, read: readTurns, preview: readPreview)
        } else {
            reader.open(row.request, in: scope, current: current, read: readTurns)
        }
    }

    @ViewBuilder private func details(_ shown: Reader.Selection, row: WorkspaceUsageTask) -> some View {
        switch shown.phase {
        case .reading:
            Text("Reading recorded turns…")
        case .unavailable(let reason):
            Text(verbatim: reason)
                .accessibilityIdentifier("usage.turns.error")
            Button("Try again") {
                open(row, result: shown.resultSequence != nil)
            }
            .accessibilityIdentifier("usage.turns.retry")
        case .missing(let reason):
            Text(verbatim: reason).foregroundStyle(.secondary)
        case .result(let value):
            WorkspaceUsageResultView(value: value)
        case .ready where shown.resultSequence != nil:
            Text("Reading the latest result…")
        case .ready(let report):
            AgentTurnChart(report: report, readCalls: { item in
                try await reader.inspect(item, in: shown.id, current: current, read: readCalls)
            }, readPreview: { item in
                try await reader.inspect(item, in: shown.id, current: current, read: readPreview)
            })
            .id(shown.id)
        }
    }
}

private struct WorkspaceRunningLabel: View {
    let row: WorkspaceUsageTask
    let observed: ContinuousClock.Instant
    @Environment(\.scenePhase) private var phase
    @State private var visible = false

    var body: some View {
        VStack(alignment: .leading) {
            if row.advances(visible: visible, phase: phase) {
                // The timeline schedules redraws. Only monotonic time advances this host observation.
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    label(row.elapsed(after: observed.duration(to: .now)))
                }
            } else {
                label(row.elapsed)
            }
        }
        .foregroundStyle(.secondary)
        .onGeometryChange(for: Bool.self) { proxy in
            guard let page = proxy.bounds(of: .scrollView) else { return false }
            return page.intersects(CGRect(origin: .zero, size: proxy.size))
        } action: { visible = $0 }
    }

    private func label(_ elapsed: String?) -> Text {
        let time = elapsed.map { " · \($0) since turn start, including waits" } ?? ""
        return Text(verbatim: "Still running now" + time)
    }
}

struct WorkspaceUsageResultView: View {
    let value: WorkspaceUsageResult
    @Environment(\.timeZone) private var zone

    var body: some View {
        let day = AgentTurnChartState.stamp(value.recordedMs, zone: zone, dateOnly: true)
        let time = AgentTurnChartState.stamp(value.recordedMs, zone: zone)
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: "\(value.title) · \(day) \(time)").font(.caption.weight(.semibold))
            Text(verbatim: value.text)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("usage.turns.result.detail")
    }
}
