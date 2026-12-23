import SwiftUI

extension HomeDashboard {
    var planner: some View {
        columns(0.42) {
            agenda
            operations
        } right: {
            summary
            decisions
            projects
        }
    }
}
