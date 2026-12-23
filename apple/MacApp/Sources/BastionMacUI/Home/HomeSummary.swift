import BastionKit
import SwiftUI

private typealias Q = QuietHomeMetrics

struct HomeSummary: View {
    @ObservedObject var model: DashboardModel
    let work: NeedsYouWork
    let workspaces: [HomeWorkspace]
    let design: HomeDesign
    let width: CGFloat
    @Environment(\.notionTokens) private var tokens

    private var compact: Bool { design == .console || design == .planner || width < 2 * HomeOverviewMetrics.runningMin }

    var body: some View {
        let stack = design == .focus || width < HomeOverviewMetrics.runningMax
        let layout = stack ? AnyLayout(VStackLayout(spacing: Q.inset)) : AnyLayout(HStackLayout(spacing: design == .briefing ? Q.gap : Q.inset))
        layout {
            let entries = NeedsYouEntry.all(model: model, work: work)
            let kinds = HomeOverviewData.kinds(entries)
            let caption = kinds.map { kind, count in
                let noun = switch kind {
                case .decide: "decision"
                case .test: "test"
                case .todo: "task"
                }
                return "\(count) \(noun)\(count == 1 ? "" : "s")"
            }.joined(separator: " · ")
            metric("Open items", count: entries.count, note: kinds.isEmpty ? "All clear" : caption, tone: .orange, action: { model.page = .needsYou }) {
                ring(kinds.map { ($0.count, $0.kind.tone.quietDot) })
            }
            let agents = model.state.all
            let active = agents.filter { $0.status == .running }.count
            metric("Agents at work", count: active, note: "\(agents.count) total  ·  \(model.state.waiting.count) waiting",
                   tone: .blue, action: { model.page = .agents }) {
                matrix(active: active, total: agents.count)
            }
            let groups = Dictionary(grouping: workspaces) { [$0.hostID, $0.projectID] }
            let ports = workspaces.reduce(0) { $0 + $1.ports.count }
            let note = "\(groups.count) \(groups.count == 1 ? "project" : "projects")  ·  \(ports) \(ports == 1 ? "server" : "servers")"
            metric("Workspaces", count: workspaces.count, note: note, tone: .green, action: { model.showWorkspaces() }) {
                distribution(groups.values.map(\.count).sorted(by: >))
            }
        }
        .padding(design == .panorama ? Q.inset : 0)
        .background {
            if design == .panorama {
                let colors = [NotionTone.orange.quietDot.opacity(0.13), NotionTone.blue.quietDot.opacity(0.19),
                              NotionTone.green.quietDot.opacity(0.12)]
                RoundedRectangle(cornerRadius: Q.radius)
                    .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
            }
        }
    }

    private func metric<Chart: View>(_ label: String, count: Int, note: String, tone: NotionTone,
                                     action: @escaping () -> Void, @ViewBuilder chart: () -> Chart) -> some View {
        Button { [visit = model.overviewVisit] in
            if model.acceptsOverviewAction(visit) { action() }
        } label: {
            HStack(spacing: Q.inset) {
                VStack(alignment: .leading, spacing: HomeOverviewMetrics.subTop) {
                    Text(label)
                        .font(tokens.ui(SidebarMetrics.headingSize, .medium))
                        .foregroundStyle(design == .console ? tone.quietDot : Color(tokens.soft))
                    Text(String(count))
                        .font(.system(size: compact ? SidebarMetrics.iconBox : Q.partGap,
                                      weight: .semibold, design: design == .console ? .monospaced : .rounded))
                        .foregroundStyle(Color(tokens.text))
                    if !compact {
                        Text(note).font(tokens.ui(SidebarMetrics.headingSize)).foregroundStyle(Color(tokens.soft))
                            .minimumScaleFactor(0.82)
                    }
                }
                .lineLimit(1)
                .monospacedDigit()
                Spacer(minLength: 0)
                if !compact {
                    chart().frame(width: Q.chart, height: Q.chart).allowsHitTesting(false)
                } else if design == .console && width >= HomeOverviewMetrics.wideFrom {
                    chart().frame(width: Quiet.bar, height: Quiet.bar).allowsHitTesting(false)
                }
            }
            .padding(.horizontal, compact ? 0 : Q.inset)
            .boardPanel(design, tone: tone)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(label) · \(note)")
        .accessibilityLabel("\(label), \(count). \(note)")
    }

    private func ring(_ slices: [(Int, Color)]) -> some View {
        let total = CGFloat(slices.reduce(0) { $0 + $1.0 })
        return ZStack {
            Circle().stroke(tokens.tintShade, lineWidth: Q.inset)
            if total > 0 {
                ForEach(slices.indices, id: \.self) { i in
                    let from = CGFloat(slices.prefix(i).reduce(0) { $0 + $1.0 }) / total
                    let to = from + CGFloat(slices[i].0) / total
                    Circle().trim(from: from, to: max(from, to - (slices.count > 1 ? 0.015 : 0)))
                        .stroke(slices[i].1, lineWidth: Q.inset)
                        .rotationEffect(.degrees(-90))
                }
            }
        }
        .padding(Q.inset / 2)
    }

    /// The area filled is the proportion of active agents. Keep the drawing cost independent of host count.
    private func matrix(active: Int, total: Int) -> some View {
        let blue = NotionTone.blue.quietDot
        let muted = Color(tokens.text).opacity(0.13)
        return Canvas { context, size in
            let side = Int(size.width / Q.inset)
            let lit = (Double(side * side) * Double(active) / Double(max(1, total))).rounded()
            for index in 0..<(side * side) {
                let box = CGRect(x: CGFloat(index % side) * Q.inset, y: CGFloat(side - 1 - index / side) * Q.inset,
                                 width: Quiet.dot, height: Quiet.dot)
                context.fill(Path(roundedRect: box, cornerRadius: 1.5), with: .color(Double(index) < lit ? blue : muted))
            }
        }
    }

    private func distribution(_ counts: [Int]) -> some View {
        let rows = counts.prefix(HomeOverviewMetrics.workspaceRows)
        let peak = CGFloat(rows.first ?? 1)
        return HStack(alignment: .bottom, spacing: HomeOverviewMetrics.subTop) {
            ForEach(Array(rows.indices), id: \.self) { index in
                RoundedRectangle(cornerRadius: 2)
                    .fill(NotionTone.green.quietDot.opacity(1 - Double(index) / Double(rows.count + 1)))
                    .frame(maxWidth: Q.inset)
                    .frame(height: (compact ? Quiet.bar : Q.chart) * CGFloat(rows[index]) / peak)
            }
        }
        .frame(maxHeight: .infinity, alignment: .bottom)
    }
}
