import SwiftUI

extension HomeDashboard {
    var panorama: some View {
        Group {
            summary
            if sources.count > 1, width >= CGFloat(sources.count) * (HomeOverviewMetrics.runningMin - QuietHomeMetrics.side) {
                HStack(alignment: .top, spacing: gap) { agenda }
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                agenda
            }
            columns(0.56) {
                decisions
            } right: {
                projects
            }
            HStack(alignment: .top, spacing: gap) { operations }
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
