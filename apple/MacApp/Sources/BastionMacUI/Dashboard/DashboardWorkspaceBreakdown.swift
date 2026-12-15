import BastionKit
import SwiftUI

/// A different view of the same workspace report as the token preview.
struct DashboardWorkspaceBreakdown: View {
    private let usage: DashboardUsage
    private let request: DashboardUsage.SpendRequest
    private let report: WorkspaceBreakdown
    private let labels: [String: DashboardUsageShare]
    private let look: DashboardLook
    private let reader: ScrollViewProxy
    @Binding private var measure: WorkspaceBreakdown.Measure?
    @State private var expanded: String?
    @State private var activity: [String: WorkspaceUsageActivity] = [:]
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var reveal: String?
    @FocusState private var focused: String?
    @AccessibilityFocusState private var spoken: String?

    var revision: Int { request.revision }
    var isOpen: Bool { measure != nil }

    init?(usage: DashboardUsage, rows: [DashboardUsageShare], look: DashboardLook,
          measure: Binding<WorkspaceBreakdown.Measure?>, reader: ScrollViewProxy) {
        guard let request = usage.workspaceRequest, let report = usage.data.breakdown else { return nil }
        self.usage = usage
        self.request = request
        self.report = report
        self.look = look
        self.reader = reader
        self._measure = measure
        labels = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button(isOpen ? "Back to token summary" : "Explore cost and tokens") {
                guard request == usage.workspaceRequest else { return }
                expanded = nil
                reveal = nil
                measure = isOpen ? nil : .cost
            }
            .buttonStyle(.plain)
            .foregroundStyle(look.accent)
            .accessibilityIdentifier("usage.workspace.explore")
            if let measure {
                let titles = usage.workspaceModelTitles(in: request)
                let current = activity.filter { id, _ in
                    guard let label = labels[id], label.opens, label.hostID == request.host else { return false }
                    return titles[id]?.utf8.elementsEqual(label.title.utf8) == true
                }
                heading(measure, live: current.values.contains { $0.running > 0 })
                    .onChange(of: request, initial: true) { refreshActivity() }
                    .onReceive(usage.turnsChanged) { refreshActivity() }
                    .onDisappear { activity = [:] }
                totals
                LazyVStack(spacing: 6) {
                    ForEach(report.rows(by: measure)) { row in
                        if let label = labels[row.id] {
                            let verified = label.opens && label.hostID == request.host && titles[row.id] == label.title
                            step(row, label: label, measure: measure, model: verified ? row.modelSummary : nil,
                                 signal: current[row.id])
                                .id("usage.workspace.step.\(row.id)")
                        }
                    }
                }
            }
        }
        .font(look.ui(DashboardMetrics.bodyFont))
        .foregroundStyle(look.body)
    }

    private func refreshActivity() {
        let next = usage.workspaceActivity(in: request)
        if activity != next { activity = next }
    }

    private func heading(_ mode: WorkspaceBreakdown.Measure, live: Bool) -> some View {
        let period = HStack {
            Text(verbatim: request.period.rawValue).fixedSize()
            if live {
                Text("Live activity")
                    .font(look.ui(DashboardMetrics.badgeFont, .medium))
                    .foregroundStyle(look.accent)
                    .accessibilityIdentifier("usage.workspace.live")
            }
        }
        .fixedSize()
        let picker = NotionSegmented(
            "Workspace measure", options: WorkspaceBreakdown.Measure.allCases.map { .init($0, $0.rawValue) },
            value: mode, onChange: { if request == usage.workspaceRequest { measure = $0 } })
            .environment(\.notionTokens, look.tokens)
        return ViewThatFits(in: .horizontal) {
            HStack { period; Spacer(); picker }
            VStack(alignment: .leading) { period; picker }
        }
    }

    private var totals: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: "Reported cost · \(cost(report.totalCost))")
                .font(look.ui(DashboardMetrics.nameFont, .medium)).foregroundStyle(look.strong)
            Text(verbatim: "Reported tokens · \(UsageBoard.tokensText(report.totalTokens))")
            split(input: report.input, output: report.output)
            if report.cut {
                Text("Partial report. Totals and bars cover returned values only.")
            } else if report.costPartial || report.tokensPartial {
                Text("Some amounts are missing. Totals and bars cover reported values only.")
            }
            if let id = report.topID, let label = labels[id], label.opens, let amount = label.value.reportedCost, amount > 0 {
                Button {
                    guard request == usage.workspaceRequest else { return }
                    expanded = id
                    reveal = id
                    reader.scrollTo("usage.workspace.step.\(id)", anchor: .center)
                } label: {
                    Text(verbatim: "Most expensive · \(label.title) · \(WorkspaceSpend.reportedDollars(amount))")
                        .multilineTextAlignment(.leading)
                }
                .buttonStyle(.plain)
                .foregroundStyle(look.accent)
                .accessibilityIdentifier("usage.workspace.top")
            }
        }
        .monospacedDigit()
        .fixedSize(horizontal: false, vertical: true)
    }

    private func step(_ row: WorkspaceBreakdown.Row, label: DashboardUsageShare, measure: WorkspaceBreakdown.Measure,
                      model: String?, signal: WorkspaceUsageActivity?) -> some View {
        let open = expanded == row.id
        return VStack(alignment: .leading, spacing: 6) {
            Button {
                guard request == usage.workspaceRequest else { return }
                expanded = open ? nil : row.id
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(verbatim: label.title).font(look.ui(DashboardMetrics.bodyFont, .medium))
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        if report.topID == row.id, label.opens {
                            Text("Top cost")
                                .font(look.ui(DashboardMetrics.badgeFont, .medium))
                                .foregroundStyle(look.accent)
                                .fixedSize()
                        }
                        Image(systemName: open ? "chevron.down" : "chevron.right").accessibilityHidden(true)
                    }
                    .foregroundStyle(look.strong)
                    if let signal { currentChats(signal) }
                    if let model {
                        Text(verbatim: model).multilineTextAlignment(.leading)
                    }
                    Text(verbatim: "Cost \(cost(row.cost)) · Tokens \(UsageBoard.tokensText(row.tokens)) · \(WorkspaceBreakdown.groupedDuration(row.durationMs, exact: false) ?? "Duration unavailable")")
                        .monospacedDigit().multilineTextAlignment(.leading)
                    split(input: row.input, output: row.output)
                    bar(row, measure: measure)
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(6)
                .background(focused == row.id || open ? look.wash : .clear, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusable()
            .focused($focused, equals: row.id)
            .onKeyPress(.return) {
                guard request == usage.workspaceRequest else { return .ignored }
                expanded = open ? nil : row.id
                return .handled
            }
            .accessibilityFocused($spoken, equals: row.id)
            .accessibilityValue(open ? "Expanded" : "Collapsed")
            .accessibilityIdentifier("usage.workspace.toggle.\(row.id)")
            // The most expensive row may not exist until the scroll reveals it.
            .task(id: reveal == row.id) {
                guard reveal == row.id, request == usage.workspaceRequest, !Task.isCancelled else { return }
                focused = row.id
                spoken = row.id
                reveal = nil
            }
            if open {
                DashboardUsageDetails(row: label.value, look: look)
                if label.opens {
                    Button("Open workspace") {
                        guard request == usage.workspaceRequest else { return }
                        usage.open(label, isChat: false)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(look.accent)
                    .accessibilityLabel("Open workspace \(label.title)")
                    DashboardWorkspaceTurns(usage: usage, row: label, period: request) {
                        expanded == row.id && self.measure == measure
                    }
                }
            }
        }
        .onKeyPress(.escape) {
            guard expanded == row.id else { return .ignored }
            expanded = nil
            focused = row.id
            return .handled
        }
    }

    private func currentChats(_ signal: WorkspaceUsageActivity) -> some View {
        var facts: [String] = []
        if signal.running > 0 { facts.append("\(signal.running) running") }
        if signal.failed > 0 { facts.append("\(signal.failed) with a failed last turn") }
        return HStack {
            if signal.running > 0 {
                if reduced || !Motion.moves {
                    Image(systemName: "play.circle").foregroundStyle(look.accent).accessibilityHidden(true)
                } else {
                    ProgressView().controlSize(.mini).accessibilityHidden(true)
                }
            }
            if signal.failed > 0 {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(look.amber).accessibilityHidden(true)
            }
            Text(verbatim: "Chats now · " + facts.joined(separator: " · ")).multilineTextAlignment(.leading)
        }
        .font(look.ui(DashboardMetrics.smallFont))
    }

    private func cost(_ amount: Double?) -> String {
        amount.map(WorkspaceSpend.reportedDollars) ?? "not reported"
    }

    private func split(input: UInt64?, output: UInt64?) -> some View {
        Text(verbatim: "In \(UsageBoard.tokensText(input)) · Out \(UsageBoard.tokensText(output))")
            .font(look.ui(DashboardMetrics.smallFont))
            .foregroundStyle(look.soft)
            .multilineTextAlignment(.leading)
    }

    private func bar(_ row: WorkspaceBreakdown.Row, measure: WorkspaceBreakdown.Measure) -> some View {
        GeometryReader { room in
            let width = room.size.width * row.width
            ZStack(alignment: .leading) {
                Capsule().fill(look.wash)
                HStack(spacing: 0) {
                    if measure == .tokens, let share = row.inputShare {
                        Rectangle().fill(look.accent).frame(width: width * share)
                        Rectangle().fill(look.accent.opacity(0.55)).frame(width: width * (1 - share))
                    } else {
                        Rectangle().fill(look.accent).frame(width: width)
                    }
                }
                .offset(x: room.size.width * row.offset)
            }
            .clipShape(Capsule())
        }
        .frame(height: DashboardUsageMetrics.thinBar)
        .accessibilityHidden(true)
    }
}
