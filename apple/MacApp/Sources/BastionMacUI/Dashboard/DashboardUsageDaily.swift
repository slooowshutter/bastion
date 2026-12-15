import BastionKit
import SwiftUI

extension DashboardUsage {
    struct Daily: Identifiable {
        struct Target: Equatable {
            let spend: SpendRequest
            let host: HostRecord
            let machine: String
            let welcome: String
            let generation: Int
            let epoch: UInt32
            let app: ObjectIdentifier
            let registration: Int
            let forward: Int
            let home: Bool
            let query: DailyAccountSpend.Request
        }

        enum Phase: Equatable {
            case closed, reading, report(DailyAccountSpend), failed(String)
        }

        let id = UUID()
        let target: Target
        let phase: Phase
    }
}

struct DashboardUsageDaily: View {
    @ObservedObject var usage: DashboardUsage
    let look: DashboardLook

    var body: some View {
        if let state = usage.displayedDaily {
            VStack(alignment: .leading, spacing: DashboardMetrics.gap) {
                ViewThatFits(in: .horizontal) {
                    HStack { heading.fixedSize(); Spacer(); buttons(state) }
                    VStack(alignment: .leading) { heading; buttons(state) }
                }
                Text(verbatim: "\(state.target.machine) · \(state.target.spend.period.rawValue)")
                    .fixedSize(horizontal: false, vertical: true)
                switch state.phase {
                case .closed: EmptyView()
                case .reading:
                    Text("Reading daily costs…")
                        .accessibilityIdentifier("usage.daily.reading")
                case .report(let report):
                    DailyAccountChart(report: report)
                        .foregroundStyle(look.ink)
                        .id(state.id)
                case .failed(let reason):
                    Text(reason)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("usage.daily.failure")
                }
            }
            .font(look.ui(DashboardMetrics.bodyFont))
            .foregroundStyle(look.soft)
            .padding(DashboardUsageMetrics.pad)
            .frame(maxWidth: .infinity, alignment: .leading)
            .dashboardCard(look)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("usage.daily")
        }
    }

    private var heading: some View {
        Text("Daily spend by account")
            .accessibilityAddTraits(.isHeader)
            .font(look.ui(DashboardMetrics.blockTitleFont, .medium))
            .foregroundStyle(look.strong)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func buttons(_ state: DashboardUsage.Daily) -> some View {
        HStack {
            switch state.phase {
            case .closed:
                DashboardSmallButton(title: "Show chart", look: look) { usage.readDaily(state.id) }
                    .accessibilityLabel("Show daily spend by account")
                    .accessibilityIdentifier("usage.daily.show")
            case .reading, .report, .failed:
                DashboardSmallButton(title: "Refresh", look: look) { usage.readDaily(state.id) }
                    .disabled(state.phase == .reading)
                    .accessibilityLabel("Refresh daily spend by account")
                    .accessibilityIdentifier("usage.daily.refresh")
                DashboardSmallButton(title: "Hide", look: look) { usage.closeDaily(state.id) }
                    .accessibilityLabel("Hide daily spend by account")
                    .accessibilityIdentifier("usage.daily.hide")
            }
        }
        .fixedSize()
    }
}
