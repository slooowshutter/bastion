import BastionKit
import SwiftUI

/// The period is the iPhone's local calendar day or week, as in Usage.
struct PhoneSpendRequest: Equatable {
    let identity: PhoneToolActivity.Identity
    let period: PhoneUsagePeriod
    let account: String?
    let from: UInt64
    let refresh: UUID?
    let zone: TimeZone

    init?(_ source: PhoneUsageSource, recordID: String, period: PhoneUsagePeriod, refresh: UUID?, zone: TimeZone) {
        guard let id = source.tools?.identity, id.recordID == recordID, source.connectionID == id.connection,
              !id.hostID.isEmpty, source.now.timeIntervalSince1970 > 0, source.now < Date.distantFuture else { return nil }
        self.identity = id
        self.period = period
        self.account = source.activeClaude
        self.refresh = refresh
        self.zone = zone
        self.from = PhoneUsageRange(period, now: source.now, timeZone: zone).tokensFromMs
    }

    struct Result {
        let request: PhoneSpendRequest
        var current: WorkspaceSpend?
        var delta: Double?
        var error: String?
    }

    func read(from source: PhoneUsageSource) async -> Result? {
        guard !Task.isCancelled,
              self == Self(source, recordID: identity.recordID, period: period, refresh: refresh, zone: zone) else { return nil }
        let range = PhoneUsageRange(period, now: source.now, timeZone: zone)
        guard range.tokensFromMs < range.toMs else { return Result(request: self) }
        var result = Result(request: self)
        do {
            let spend = WorkspaceSpend(try await source.tokens(range))
            guard !Task.isCancelled else { return nil }
            result.current = spend
            if !spend.partial, let total = spend.total, total > 0,
               let prior = WorkspaceSpend.previous(from..<range.toMs, relativeTo: period == .today ? .previousDay : .previousWeek, in: zone) {
                let report = try await source.tokens(PhoneUsageRange(previous: prior, timeZone: zone))
                result.delta = spend.change(from: WorkspaceSpend(report))
            }
        } catch {
            let prefix = result.current == nil ? "Spend unavailable. " : "Comparison unavailable. "
            result.error = prefix + PhoneCreateError.of(error).message
        }
        return Task.isCancelled ? nil : result
    }
}

struct PhoneWorkspaceSpend: View {
    private typealias C = PhoneTheme.Color
    private typealias H = PhoneTheme.Home

    let source: PhoneUsageSource
    let recordID: String
    let refresh: UUID?
    @Environment(\.timeZone) private var zone
    @State private var period = PhoneUsagePeriod.today
    @State private var expanded = false
    @State private var result: PhoneSpendRequest.Result?

    var body: some View {
        let request = PhoneSpendRequest(source, recordID: recordID, period: period, refresh: refresh, zone: zone)
        if let request {
            VStack(alignment: .leading, spacing: H.gap) {
                Button {
                    expanded.toggle()
                    if !expanded { result = nil }
                } label: {
                    HStack {
                        Text("Spend by workspace").phoneFont(H.rowSize, .medium)
                        Spacer(minLength: 0)
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                    }
                    .frame(minHeight: PhoneTheme.Metric.tap)
                    .contentShape(Rectangle())
                }
                .foregroundStyle(C.accent)
                .accessibilityValue(expanded ? "Expanded" : "Collapsed")
                .accessibilityIdentifier("home.spend")
                if expanded {
                    Picker("Spend period", selection: $period) {
                        ForEach(PhoneUsagePeriod.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("home.spend.period")
                    if let result, result.request == request {
                        content(result)
                    } else {
                        ProgressView("Reading reported costs…")
                    }
                }
            }
            .task(id: expanded ? request : nil) {
                guard expanded else { return }
                let next = await request.read(from: source)
                if !Task.isCancelled { result = next }
            }
        }
    }

    private func content(_ reading: PhoneSpendRequest.Result) -> some View {
        VStack(alignment: .leading, spacing: H.gap) {
            if let current = reading.current, let total = current.total {
                Text(verbatim: "\(WorkspaceSpend.reportedDollars(total)) reported")
                    .phoneFont(H.sectionSize, .semibold).foregroundStyle(C.text)
                if let fraction = reading.delta {
                    let change = fraction.formatted(.percent.precision(.fractionLength(1)).sign(strategy: .always(includingZero: false)))
                    let label = period == .today ? "vs. yesterday at this time" : "vs. last week at this time"
                    Text(verbatim: "\(change) \(label)")
                        .foregroundStyle(fraction > 0 ? C.del : fraction < 0 ? C.add : C.soft)
                }
                let names = Dictionary(grouping: source.workspaces, by: \.workspaceID)
                let parts = Array(current.parts.enumerated())
                GeometryReader { proxy in
                    HStack(spacing: 0) {
                        ForEach(parts, id: \.offset) { index, part in
                            Rectangle().fill(tone(index, count: parts.count))
                                .frame(width: total > 0 ? proxy.size.width * (part.amount / total) : 0)
                        }
                    }
                    .clipShape(Capsule())
                }
                .frame(height: PhoneTheme.Workspaces.rowDot)
                .accessibilityHidden(true)
                ForEach(parts, id: \.offset) { index, part in
                    HStack {
                        Circle().fill(tone(index, count: parts.count))
                            .frame(width: PhoneTheme.Workspaces.rowDot, height: PhoneTheme.Workspaces.rowDot)
                        Text(verbatim: Self.title(part, names: names)).foregroundStyle(C.text)
                        Spacer(minLength: 0)
                        Text(verbatim: WorkspaceSpend.reportedDollars(part.amount)).monospacedDigit().layoutPriority(1)
                    }
                    .accessibilityElement(children: .combine)
                }
                Text(current.partial ? "Partial report. Some costs are unavailable." : "Only prices reported by agents are included.")
            } else if reading.error == nil {
                Text("No costs reported for this period.")
            }
            if let error = reading.error { Text(verbatim: error) }
        }
        .phoneFont(H.detailSize)
        .foregroundStyle(C.soft)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.spend.amounts")
    }

    private func tone(_ index: Int, count: Int) -> Color {
        C.accent.opacity(1 - 0.7 * Double(index) / Double(count))
    }

    static func title(_ part: WorkspaceSpend.Part, names: [String: [BNWorkspace]]) -> String {
        guard let id = part.workspaceID else { return "\(part.count) others" }
        guard !id.isEmpty, id != "unknown", let peers = names[id], peers.count == 1, let space = peers.first,
              !space.label.isEmpty else { return "Unknown workspace" }
        return space.label
    }
}
