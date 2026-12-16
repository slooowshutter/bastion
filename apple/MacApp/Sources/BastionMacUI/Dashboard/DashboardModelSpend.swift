import BastionKit
import SwiftUI

struct DashboardModelSpend: View {
    @ObservedObject var usage: DashboardUsage
    let look: DashboardLook
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack { heading; Spacer(); toggle }
                VStack(alignment: .leading) { heading; toggle }
            }
            if let request = usage.spendRequest {
                if expanded {
                    ModelBreakdown(usage: usage, look: look, request: request)
                        .id(request.revision)
                } else if let amount = usage.data.spend.total {
                    Text(verbatim: "\(WorkspaceSpend.reportedDollars(amount)) reported across workspaces")
                } else {
                    Text("No prices reported across workspaces.")
                }
            } else if usage.data.loadingRows && !usage.hostChanged {
                Text("Reading usage…")
            } else {
                Text("Model prices are unavailable for this Mac.")
            }
        }
        .font(look.ui(DashboardMetrics.bodyFont))
        .foregroundStyle(look.soft)
        .fixedSize(horizontal: false, vertical: true)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dashboardCard(look)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("usage.models")
    }

    private var heading: some View {
        HStack {
            Text("Spend by model")
                .font(look.ui(DashboardMetrics.blockTitleFont, .medium))
                .foregroundStyle(look.strong)
            Text(usage.data.period.rawValue)
        }
        .fixedSize()
    }

    private var toggle: some View {
        DashboardSmallButton(title: expanded ? "Hide models" : "Show by model", look: look) {
            expanded.toggle()
        }
        .fixedSize()
        .disabled(!expanded && usage.spendRequest == nil)
        .accessibilityIdentifier("usage.models.toggle")
    }
}

private struct ModelBreakdown: View {
    @ObservedObject var usage: DashboardUsage
    let look: DashboardLook
    let request: DashboardUsage.SpendRequest
    @State private var report: DashboardUsage.ModelReport?
    @State private var comparison: DashboardUsage.ModelComparison?
    @State private var loadedVisit: UUID?
    @State private var beside = false
    @State private var hovered: String?
    @FocusState private var focused: String?
    @State private var selected: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            switch report {
            case .reported(let spend):
                if let total = spend.total {
                    breakdown(spend, total: total)
                } else {
                    Text(spend.partial ? "No usable prices in this report." : "No model costs reported for this period.")
                }
                if request.period == .today, selected == nil, hovered == nil, focused == nil,
                   let visit = loadedVisit, visit == usage.modelVisit,
                   let target = usage.displayedDaily?.target, target.spend == request,
                   let breakdown = usage.data.breakdown {
                    SpendFooter(breakdown) {
                        guard selected == nil, hovered == nil, focused == nil else { throw CancellationError() }
                        return try await usage.spendToolCalls(target, visit: visit)
                    }
                    .id(visit)
                }
            case .failed(let reason):
                Text(verbatim: reason)
                Text("Hide models and reopen to try again.")
            case nil:
                Text("Reading reported model costs…")
            }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width >= DashboardUsageMetrics.twoFrom } action: { beside = $0 }
        .task {
            let visit = usage.modelVisit
            let response = await usage.modelSpend(request)
            guard !Task.isCancelled, request == usage.spendRequest else { return }
            if visit == usage.modelVisit, case .reported(let spend) = response {
                loadedVisit = visit
                comparison = usage.comparison(for: spend, period: request)
            }
            report = response
        }
    }

    private func detail(_ part: ModelSpend.Part) -> String {
        let amount = WorkspaceSpend.reportedDollars(part.amount)
        guard let share = part.share else { return amount }
        return amount + " · " + share.formatted(.percent.precision(.fractionLength(0...1)))
    }

    private func breakdown(_ spend: ModelSpend, total: Double) -> some View {
        let active = hovered ?? focused ?? selected
        let part = spend.parts.first { $0.id == active }
        let items = Array(spend.parts.enumerated())
        func tone(_ index: Int) -> Color {
            look.accent.opacity(1 - 0.7 * Double(index) / Double(items.count))
        }
        let amount = WorkspaceSpend.reportedDollars(total)
        let layout = beside ? AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: DashboardMetrics.gap))
            : AnyLayout(VStackLayout(alignment: .leading))
        return VStack(alignment: .leading, spacing: 6) {
            layout {
                Text(verbatim: part.map { "\($0.title) · \(detail($0))" } ?? "\(amount) reported")
                    .font(look.ui(DashboardMetrics.blockTitleFont, .medium))
                    .foregroundStyle(look.strong)
                    .lineLimit(1).truncationMode(.middle)
                if let comparison, comparison == usage.comparison(for: spend, period: request) {
                    // Keep the rows under the pointer still while highlighting a single model.
                    ModelSpendComparison(comparison.request, increase: look.red, decrease: look.green) { query in
                        guard hovered == nil, focused == nil, selected == nil, query == comparison.request
                        else { throw CancellationError() }
                        return try await usage.compareModels(comparison)
                    }
                    .id(comparison.visit)
                    .disabled(part != nil)
                    .allowsHitTesting(part == nil)
                    .opacity(part == nil ? 1 : 0)
                    .accessibilityHidden(part != nil)
                }
            }
            if !spend.cut {
                GeometryReader { proxy in
                    HStack(spacing: 0) {
                        ForEach(items, id: \.element.id) { index, item in
                            Rectangle().fill(tone(index))
                                .frame(width: proxy.size.width * (item.share ?? 0))
                                .opacity(active == nil || active == item.id ? 1 : 0.45)
                                .onHover { hover($0, over: item.id) }
                                .help(item.title + " · " + detail(item))
                        }
                    }
                    .clipShape(Capsule())
                }
                .frame(height: 8)
                .accessibilityHidden(true)
            }
            ForEach(items, id: \.element.id) { index, item in
                Button {
                    selected = selected == item.id ? nil : item.id
                } label: {
                    HStack {
                        Circle().fill(tone(index)).frame(width: 8, height: 8)
                        Text(verbatim: item.title).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 0)
                        Text(verbatim: detail(item)).monospacedDigit().fixedSize()
                    }
                    .foregroundStyle(active == item.id ? look.strong : look.body)
                    .padding(4)
                    .background(active == item.id ? look.wash : Color.clear, in: RoundedRectangle(cornerRadius: 4))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focused($focused, equals: item.id)
                .onHover { hover($0, over: item.id) }
                .help(item.title + " · " + detail(item))
                .accessibilityLabel(Text(verbatim: item.title + " · " + detail(item)))
                .accessibilityAddTraits(selected == item.id ? .isSelected : [])
                .accessibilityIdentifier("usage.models.part.\(index)")
            }
            if spend.cut {
                Text("Partial report. Some models are missing, so shares are unavailable.")
            } else if spend.partial {
                Text(total > 0 ? "Some prices are missing. Shares use reported prices only." : "Some prices are missing.")
            } else {
                Text("Only prices reported by agents are included.")
            }
        }
    }

    private func hover(_ hovering: Bool, over id: String) {
        if hovering { hovered = id }
        else if hovered == id { hovered = nil }
    }
}
