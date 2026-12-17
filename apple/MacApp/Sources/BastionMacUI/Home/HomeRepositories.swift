import AppKit
import BastionKit
import SwiftUI

private typealias M = HomeOverviewMetrics

extension HomeOrganization {
    static func summary(_ items: [HomeProjectSummary]) -> String {
        let git = items.count { $0.projectKind == .git }
        let folders = items.count { $0.projectKind == .folder }
        let count = items.reduce(0) { $0 + $1.rows.count }
        var words = [git == 1 ? "1 repository" : "\(git) repositories"]
        if folders > 0 { words.append(folders == 1 ? "1 folder" : "\(folders) folders") }
        words.append(count == 1 ? "1 active workspace" : "\(count) active workspaces")
        return words.joined(separator: " · ")
    }
}

/// The host has already supplied these assignments. None of the names
/// establish a sign-in, a live session, or access to a tool.
struct HomeRepositories<Details: View>: View {
    let model: DashboardModel
    let owner: HomeOrganization
    let items: [HomeProjectSummary]
    let current: HomeProjectSummary?
    let wide: Bool
    let hasGit: Bool
    let selected: @MainActor () -> Bool
    let choose: @MainActor (HomeProjectSummary) -> Void
    @ViewBuilder let details: (HomeProjectSummary) -> Details
    @Environment(\.notionTokens) private var tokens

    var body: some View {
        VStack(alignment: .leading, spacing: M.rowGap) {
            VStack(alignment: .leading, spacing: M.sideGap) {
                Text(verbatim: owner.name).font(tokens.ui(NotionMetrics.lineFont, .semibold))
                    .foregroundStyle(Color(tokens.text))
                    .accessibilityAddTraits(.isHeader)
                Text(verbatim: owner.machine + " · " + HomeOrganization.summary(items))
                if owner.unavailable {
                    NotionStatus("Not connected · Last known projects", tone: .orange)
                } else if !owner.accounts.isEmpty {
                    Text(verbatim: "Assigned accounts · " + owner.accounts.joined(separator: ", "))
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            if items.isEmpty {
                Text(verbatim: "No projects in \(owner.title) yet.")
            }
            if !hasGit {
                if let controller = model.owner?.work {
                    HomeFirstRepository(controller: controller, model: model, owner: owner, selected: selected)
                        .id(owner.id)
                } else {
                    Text(verbatim: "Clone from GitHub is unavailable for \(owner.title).")
                }
            }
            if !items.isEmpty {
                Divider()
                let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: M.columnGap))
                    : AnyLayout(VStackLayout(alignment: .leading, spacing: M.rowGap))
                layout {
                    VStack(alignment: .leading, spacing: M.sideGap) {
                        ForEach(items) { item in row(item) }
                    }
                    .frame(width: wide ? M.runningMin : nil, alignment: .leading)
                    if let current {
                        details(current)
                    } else {
                        Text("This project is no longer available.")
                    }
                }
            }
        }
        .font(tokens.ui(M.nameFont))
        .foregroundStyle(Color(tokens.soft))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ item: HomeProjectSummary) -> some View {
        let active = item.id == current?.id
        let label = item.repository ?? item.project.name
        let kind = item.repository != nil ? "GitHub" : item.kind
        let count = item.rows.count
        let spaces = count == 0 ? "No active workspaces" :
            (count == 1 ? "1 workspace · " : "\(count) workspaces · ") + item.rows.map(\.name).joined(separator: ", ")
        let summary = [kind, item.repository, spaces].compactMap { $0 }.joined(separator: ", ")
        return Button {
            choose(item)
        } label: {
            HStack(spacing: M.lineGap) {
                mark(item)
                VStack(alignment: .leading, spacing: M.sideGap) {
                    Text(verbatim: label)
                        .font(tokens.ui(M.nameFont, .medium))
                        .foregroundStyle(Color(tokens.text))
                        .lineLimit(1).truncationMode(.middle)
                    Text(verbatim: item.repository != nil ? item.project.name + " · " + spaces : spaces)
                        .font(tokens.ui(M.hostFont)).lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, M.cardInsetX)
            .padding(.vertical, M.lineGap)
            .background(active ? tokens.tintShade : Color.clear, in: RoundedRectangle(cornerRadius: M.cardRadius))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(item.project.title + " · " + summary)
        .accessibilityLabel(item.project.title)
        .accessibilityValue(summary)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    @ViewBuilder private func mark(_ item: HomeProjectSummary) -> some View {
        if item.repository != nil, let mark = HomeGitHubMark.image {
            Image(nsImage: mark).renderingMode(.template).resizable()
                .frame(width: M.workspaceIcon, height: M.workspaceIcon)
                .foregroundStyle(Color(tokens.text))
        } else {
            Image(systemName: item.projectKind == .folder ? "folder" : item.projectKind == .git ? "arrow.triangle.branch" : "square")
                .frame(width: M.workspaceIcon, height: M.workspaceIcon)
        }
    }
}

@MainActor
enum HomeGitHubMark {
    /// The local GitHub path from testing-ui/app/dashboard/pages/projects.data.ts.
    static let image: NSImage? = {
        let svg = #"<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24"><path d="M12 .297c-6.63 0-12 5.373-12 12 0 5.303 3.438 9.8 8.205 11.385.6.113.82-.258.82-.577 0-.285-.01-1.04-.015-2.04-3.338.724-4.042-1.61-4.042-1.61C4.422 18.07 3.633 17.7 3.633 17.7c-1.087-.744.084-.729.084-.729 1.205.084 1.838 1.236 1.838 1.236 1.07 1.835 2.809 1.305 3.495.998.108-.776.417-1.305.76-1.605-2.665-.3-5.466-1.332-5.466-5.93 0-1.31.465-2.38 1.235-3.22-.135-.303-.54-1.523.105-3.176 0 0 1.005-.322 3.3 1.23.96-.267 1.98-.399 3-.405 1.02.006 2.04.138 3 .405 2.28-1.552 3.285-1.23 3.285-1.23.645 1.653.24 2.873.12 3.176.765.84 1.23 1.91 1.23 3.22 0 4.61-2.805 5.625-5.475 5.92.42.36.81 1.096.81 2.22 0 1.606-.015 2.896-.015 3.286 0 .315.21.69.825.57C20.565 22.092 24 17.592 24 12.297c0-6.627-5.373-12-12-12"/></svg>"#
        return NSImage(data: Data(svg.utf8))
    }()
}
