import BastionKit
import SwiftUI

struct DashboardUsageSplit: View {
    @ObservedObject var usage: DashboardUsage
    let request: DashboardUsage.SplitRequest
    let look: DashboardLook

    var body: some View {
        let detail = usage.split.flatMap { $0.request == request ? $0 : nil }
        VStack(alignment: .leading, spacing: 8) {
            Button {
                guard request == usage.splitRequest(for: request.account) else { return }
                if detail == nil { usage.openSplit(request) }
                else if usage.split?.request == request { usage.closeSplit() }
            } label: {
                Label("By workspace", systemImage: detail == nil ? "chevron.right" : "chevron.down")
                    .foregroundStyle(look.accent)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: "By workspace, reported Claude costs for \(request.account), \(request.query.period)"))
            .accessibilityValue(detail == nil ? "Collapsed" : "Expanded")
            .accessibilityIdentifier("usage.split.toggle.\(request.account)")
            if let detail {
                let stamp = request.reading.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, timeZone: request.zone))
                Text(verbatim: "\(request.machine) · Through \(stamp)")
                    .foregroundStyle(look.soft)
                    .accessibilityIdentifier("usage.split.reading")
                switch detail.result {
                case .costs(let costs):
                    DashboardUsageSplitChart(costs: costs, look: look)
                case .unavailable(let reason):
                    Text(verbatim: reason)
                        .accessibilityIdentifier("usage.split.unavailable")
                case nil:
                    Text("Reading reported costs…")
                }
            }
        }
        .font(look.ui(DashboardMetrics.smallFont))
        .foregroundStyle(look.body)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain)
    }
}

struct DashboardUsageSplitChart: View {
    let costs: UsageSplitCosts
    let look: DashboardLook
    @State private var hovered: String?
    @State private var selected: String?
    @FocusState private var focused: String?
    @FocusState private var reading: Bool

    var body: some View {
        let parts = Array(costs.parts.enumerated())
        let active = hovered ?? focused ?? selected ?? costs.parts.first?.id
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: costs.summary)
                .font(look.ui(DashboardMetrics.bodyFont, .medium))
                .foregroundStyle(look.strong)
            Text("Workspace shares measure cost, independent of subscription limits.")
                .foregroundStyle(look.soft)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    ForEach(parts, id: \.element.id) { index, part in
                        Rectangle()
                            .fill(color(index))
                            .opacity(active == part.id ? 1 : 0.6)
                            .frame(width: proxy.size.width * part.width)
                            .contentShape(Rectangle())
                            .onHover { hover($0, part.id) }
                            .onTapGesture { select(part.id) }
                            .help(part.readout)
                            .offset(x: proxy.size.width * part.offset)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .clipShape(Capsule())
            }
            .frame(height: DashboardUsageMetrics.bar)
            .accessibilityHidden(true)
            if let part = costs.parts.first(where: { $0.id == active }) {
                Text(verbatim: part.readout)
                    .foregroundStyle(look.strong)
                    .font(look.ui(DashboardMetrics.bodyFont, .medium))
                    .monospacedDigit()
                    .focusable()
                    .focused($reading)
                    .accessibilityLabel("Workspace cost")
                    .accessibilityValue(Text(verbatim: part.readout))
                    .accessibilityHint("Use arrow keys to read each workspace.")
                    .accessibilityIdentifier("usage.split.readout")
            }
            ForEach(parts, id: \.element.id) { index, part in
                Button {
                    select(part.id)
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Circle().fill(color(index)).frame(width: 8, height: 8)
                        Text(verbatim: part.readout).monospacedDigit()
                    }
                    .padding(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(active == part.id ? look.wash : Color.clear, in: RoundedRectangle(cornerRadius: 4))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focused($focused, equals: part.id)
                .onHover { hover($0, part.id) }
                .accessibilityLabel(Text(verbatim: part.readout))
                .accessibilityAddTraits(active == part.id ? .isSelected : [])
                .accessibilityIdentifier("usage.split.part.\(part.id)")
            }
            Text(verbatim: costs.note).foregroundStyle(look.soft)
        }
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: focused) {
            if let focused { selected = focused; hovered = nil }
        }
        .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow]) { key in
            guard let next = neighbor(of: focused ?? selected, key: key.key, modifiers: key.modifiers) else { return .ignored }
            select(next)
            if !reading { focused = next }
            return .handled
        }
    }

    private func color(_ index: Int) -> Color {
        let colors = [look.accent, look.green, look.amber, look.body]
        return colors[index % colors.count]
    }

    private func select(_ id: String) {
        hovered = nil
        selected = id
        if focused != nil { focused = id }
    }

    private func hover(_ on: Bool, _ id: String) {
        if on { hovered = id }
        else if hovered == id { hovered = nil }
    }

    func neighbor(of id: String?, key: KeyEquivalent, modifiers: EventModifiers) -> String? {
        guard modifiers.intersection([.command, .option, .control, .shift]).isEmpty else { return nil }
        let current = costs.parts.firstIndex(where: { $0.id == id }) ?? 0
        let next: Int
        switch key {
        case .leftArrow, .upArrow: next = current - 1
        case .rightArrow, .downArrow: next = current + 1
        default: return nil
        }
        guard costs.parts.indices.contains(next) else { return nil }
        return costs.parts[next].id
    }
}
