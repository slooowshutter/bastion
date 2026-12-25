import SwiftUI

extension HomeDashboard {
    var focus: some View {
        columns(0.60) {
            decisions
            source(.mail)
            projects
        } right: {
            summary
            connect
            source(.calendar)
            source(.reminders)
            operations
        }
    }
}
