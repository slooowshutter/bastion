import SwiftUI

extension HomeDashboard {
    var briefing: some View {
        Group {
            summary
            columns(0.59) {
                decisions
                projects
                servers
            } right: {
                agenda
                limits
            }
        }
    }
}
