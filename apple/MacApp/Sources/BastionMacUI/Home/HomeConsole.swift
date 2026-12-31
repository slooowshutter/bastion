import SwiftUI

extension HomeDashboard {
    var console: some View {
        Group {
            summary
            decisions
            columns(0.5) {
                projects
                operations
            } right: {
                connect
                source(.mail)
                source(.reminders)
                source(.calendar)
            }
        }
    }
}
