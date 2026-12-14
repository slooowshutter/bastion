import BastionKit
import SwiftUI

private typealias M = HomeOverviewMetrics

struct HomeProjectTools: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var source: DashboardToolsSource
    let item: HomeProjectSummary
    let current: @MainActor () -> Bool
    @State private var visit = UUID()

    var body: some View {
        let look = model.look
        VStack(alignment: .leading, spacing: M.lineGap) {
            Text(verbatim: "Tools on \(item.project.machine)")
                .font(look.ui(M.nameFont, .semibold)).foregroundStyle(look.strong)
                .accessibilityAddTraits(.isHeader)
            if let rows = source.hub?.report(item.id, visit: visit) {
                if rows.isEmpty {
                    Text("This Mac reports no MCP servers.")
                } else {
                    Text("Mac-wide status. Access depends on the organization and workspace.")
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(rows) { row in
                        DashboardFlow(spacing: M.lineGap, lineSpacing: M.sideGap) {
                            Text(verbatim: row.name).font(look.ui(M.quietFont, .medium))
                                .foregroundStyle(look.strong)
                            let status = DashboardToolsWords.state(row.state)
                            Text(verbatim: row.expired ? "Login expired" : status.word)
                                .foregroundStyle(status.tone.color(look))
                                .accessibilityIdentifier("home.project.tools.status." + row.name)
                            if let review = row.review {
                                let login = row.expired ? "Sign in again via Tools…" : "Log in via Tools…"
                                let label = row.state == .needsLogin ? login : "Review in Tools…"
                                Button {
                                    if current() { review() }
                                } label: {
                                    HStack(spacing: M.sideGap) {
                                        Text(label)
                                        Image(systemName: "arrow.right").accessibilityHidden(true)
                                    }
                                    .font(look.ui(M.quietFont, .medium))
                                    .foregroundStyle(look.accent)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("\(label) for \(row.name) on \(item.project.machine)")
                                .accessibilityIdentifier("home.project.tools.review." + row.name)
                            }
                        }
                        .accessibilityElement(children: .contain)
                    }
                }
            } else {
                Text("This Mac’s tool status is unavailable.")
            }
        }
        .font(look.ui(M.quietFont))
        .foregroundStyle(look.soft)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.project.tools")
        .onAppear { source.hub?.watchProject(item.id, visit: visit) }
        .onChange(of: model.forward) { source.hub?.refresh() }
        .onDisappear { source.hub?.watchProject(nil, visit: visit) }
    }
}
