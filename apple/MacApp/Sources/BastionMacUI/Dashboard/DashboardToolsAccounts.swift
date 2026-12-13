import BastionKit
import SwiftUI

typealias DashboardGitAccounts = GitLoginAssignments

extension GitLoginAssignments {
    init(_ work: WorkState) {
        self.init(work, showing: PairSheetModel.shown)
    }
}

struct DashboardToolsAccounts: View {
    let accounts: DashboardGitAccounts
    let look: DashboardLook

    var body: some View {
        if !accounts.rows.isEmpty || !accounts.unassigned.isEmpty || !accounts.unresolved.isEmpty {
            VStack(alignment: .leading, spacing: DashboardToolsMetrics.gap) {
                Text("GitHub logins").font(look.ui(DashboardMetrics.bodyFont, .medium)).foregroundStyle(look.strong)
                ForEach(accounts.rows) { row in
                    VStack(alignment: .leading) {
                        Text(verbatim: row.name).foregroundStyle(look.ink)
                        Text(verbatim: row.status).foregroundStyle(look.soft)
                        Text(verbatim: row.assignment).foregroundStyle(look.soft)
                    }
                    .accessibilityElement(children: .combine)
                }
                if !accounts.unassigned.isEmpty {
                    Text("No login selected for \(accounts.unassigned.formatted(.list(type: .and))).")
                        .foregroundStyle(look.soft)
                }
                if !accounts.unresolved.isEmpty {
                    Text("Couldn’t identify the login for \(accounts.unresolved.formatted(.list(type: .and))).")
                        .foregroundStyle(look.amber)
                }
            }
            .font(look.ui(DashboardMetrics.smallFont))
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(DashboardToolsMetrics.pad)
            .dashboardCard(look)
            .accessibilityIdentifier("dashboard.tools.github")
        }
    }
}
