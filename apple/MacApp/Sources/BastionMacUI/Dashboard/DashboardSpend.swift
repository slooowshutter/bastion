import BastionKit
import SwiftUI

struct DashboardSpend: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var usage: DashboardUsage
    @State private var asked = false
    @State private var compared: DashboardUsage.SpendRequest?
    @State private var comparison: DashboardUsage.Comparison?

    private var look: DashboardLook { model.look }

    private var machine: String {
        let hosts = NeedsYouWork.of(model)?.source.hosts().filter { $0.chip.id == usage.data.hostID } ?? []
        guard hosts.count == 1, let host = hosts.first else { return "Selected Mac" }
        return host.chip.name
    }

    var body: some View {
        let data = usage.data
        let spend = data.spend
        let request = asked ? usage.spendRequest : nil
        VStack(alignment: .leading, spacing: 8) {
            Text("Spend by workspace").font(look.ui(DashboardMetrics.blockTitleFont, .medium)).foregroundStyle(look.strong)
            if usage.hostChanged || !data.asked || data.notConnected {
                Text(data.notConnected ? "Not connected yet." : "Read reported costs on the selected Mac.")
            } else {
                Text(verbatim: "\(machine) · \(data.period.rawValue)")
                    .font(look.ui(DashboardMetrics.smallFont))
                if data.loadingRows {
                    Text("Reading reported costs…")
                } else if !data.dayError.isEmpty {
                    Text(verbatim: data.dayError)
                } else if let amount = spend.total {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: "\(WorkspaceSpend.reportedDollars(amount)) reported")
                            .font(look.ui(DashboardMetrics.titleFont, .medium))
                            .foregroundStyle(look.strong)
                        if let request, compared == request, let comparison {
                            change(comparison, period: data.period)
                        }
                    }
                    breakdown(spend, total: amount)
                    Text(spend.partial ? "Partial report. Some costs are unavailable." : "Only prices reported by agents are included.")
                        .font(look.ui(DashboardMetrics.badgeFont))
                } else {
                    Text("No costs reported for this period.")
                }
                if data.sections.count == 1, let account = data.sections.first, let meter = account.meters.first,
                   meter.percent != nil {
                    Text(verbatim: "\(account.title) · 5 hours · \(meter.valueText)").help(meter.detail)
                }
            }

            if asked && !usage.hostChanged && data.asked && !data.notConnected {
                NotionSegmented(
                    "Spend period", options: DashboardUsagePeriod.allCases.map { .init($0, $0.rawValue) },
                    value: data.period, keyboard: model.spendKeys(usage), onChange: usage.selectPeriod)
                    .environment(\.notionTokens, look.tokens)
            }
            HStack {
                DashboardSmallButton(title: asked ? "Refresh" : "Show spend", look: look) {
                    asked = true
                    usage.show()
                }
                .disabled(data.isLoading && !usage.hostChanged)
                .accessibilityLabel(asked ? "Refresh spend" : "Show spend")
                .accessibilityIdentifier("overview.spend.load")
                if let openUsage = model.openUsage {
                    DashboardSmallButton(title: "Show the usage", look: look) { openUsage() }
                }
            }
        }
        .font(look.ui(DashboardMetrics.bodyFont))
        .foregroundStyle(look.soft)
        .fixedSize(horizontal: false, vertical: true)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dashboardCard(look)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(DashboardOverviewID.spend)
        .task(id: request) {
            compared = nil
            guard let request else { return }
            let value = await usage.compare(request)
            guard !Task.isCancelled, usage.spendRequest == request else { return }
            comparison = value
            compared = request
        }
    }

    @ViewBuilder private func change(_ result: DashboardUsage.Comparison, period: DashboardUsagePeriod) -> some View {
        switch result {
        case .failed(let reason):
            Text(verbatim: reason)
        case .change(let fraction):
            let amount = fraction.formatted(.percent.precision(.fractionLength(1)).sign(strategy: .always(includingZero: false)))
            let color = fraction > 0 ? look.red : fraction < 0 ? look.green : look.muted
            let reference = period == .today ? "vs. yesterday at this time" : "vs. the previous 7 days"
            Text(verbatim: "\(amount) \(reference)")
                .font(look.ui(DashboardMetrics.badgeFont, .medium)).foregroundStyle(color)
                .padding(.horizontal, 6).padding(.vertical, 3)
                .background(color.opacity(0.1), in: Capsule())
                .accessibilityLabel(Text(verbatim: "\(amount) \(reference)"))
        }
    }

    private func title(_ part: WorkspaceSpend.Part) -> String {
        guard let id = part.workspaceID else { return "\(part.count) others" }
        if id.isEmpty || id == "unknown" { return "Unknown workspace" }
        return usage.data.summary.names[id] ?? "Deleted workspace"
    }

    private func breakdown(_ spend: WorkspaceSpend, total: Double) -> some View {
        let parts = Array(spend.parts.enumerated())
        func tone(_ index: Int) -> Color {
            look.accent.opacity(1 - 0.7 * Double(index) / Double(parts.count))
        }
        return VStack(alignment: .leading, spacing: 6) {
            GeometryReader { proxy in
                HStack(spacing: 0) {
                    ForEach(parts, id: \.offset) { index, part in
                        Rectangle().fill(tone(index))
                            .frame(width: total > 0 ? proxy.size.width * (part.amount / total) : 0)
                            .help(title(part) + " · " + WorkspaceSpend.reportedDollars(part.amount))
                    }
                }
                .clipShape(Capsule())
                .accessibilityHidden(true)
            }
            .frame(height: 8)
            ForEach(parts, id: \.offset) { index, part in
                HStack {
                    Circle().fill(tone(index)).frame(width: 8, height: 8)
                    Text(verbatim: title(part)).foregroundStyle(look.body).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    Text(verbatim: WorkspaceSpend.reportedDollars(part.amount)).monospacedDigit().fixedSize()
                }
                .help(title(part) + " · " + WorkspaceSpend.reportedDollars(part.amount))
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Text(verbatim: title(part) + " · " + WorkspaceSpend.reportedDollars(part.amount)))
                .accessibilityIdentifier("overview.spend.part.\(index)")
            }
        }
    }
}
