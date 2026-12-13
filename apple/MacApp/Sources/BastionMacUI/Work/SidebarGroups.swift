import AppKit
import BastionKit

// Part 22, card A2205 (CONTRACTS-22.md 5.1 rules 6 and 7). What the Sidebar shows, from what the app holds: the
// groups by status, from each workspace's stage (`WorkState.progress`), the lines it adds and removes in the web's
// short form, and the groups the owner folded, kept in the app's defaults.

/// A group of the Sidebar's list, in its order.
enum SidebarGroup: String, CaseIterable, Sendable {
    case inProgress, inReview, done, archived

    /// Its heading, the web's `statusGroups`, then "Archived".
    var title: String {
        switch self {
        case .inProgress: "In progress"
        case .inReview: "In review"
        case .done: "Done"
        case .archived: "Archived"
        }
    }

    /// Done and Archived are folded until the owner opens them.
    var foldedAtFirst: Bool { self == .done || self == .archived }

    /// The group of a workspace with this stage: no stage yet, Idea, Building and Ready for PR are In progress; In
    /// review and Ready to merge are In review; Merged and Closed are Done. A stage this build does not know (an
    /// engine newer than the app) stays In progress.
    static func of(_ stage: BNWorkspaceStage?) -> SidebarGroup {
        switch stage {
        case .inReview?, .readyToMerge?: .inReview
        case .merged?, .closed?: .done
        default: .inProgress
        }
    }

    /// The rows of `sections` by group, each in the order of the old list (organization, project, then status and
    /// newest first), with the stages of `progress` (`WorkspaceStages.shown`). Archived workspaces are not in
    /// `sections`: their group is filled by the archive.
    static func rows(_ sections: [OrganizationSection], progress: [String: BNWorkspaceProgress], projectID: String? = nil) -> [SidebarGroup: [SidebarRow]] {
        Dictionary(grouping: entries(sections, progress: progress, projectID: projectID)) { of($0.progress?.stage) }
    }

    static func entries(_ sections: [OrganizationSection], progress: [String: BNWorkspaceProgress], projectID: String?) -> [SidebarRow] {
        var rows: [SidebarRow] = []
        for organization in sections {
            for project in organization.projects where projectID == nil || project.id == projectID {
                for row in project.rows {
                    rows.append(SidebarRow(row: row, projectID: project.id, progress: progress[row.id]))
                }
            }
        }
        return rows
    }
}

/// One workspace of the list, with its project and its progress.
struct SidebarRow: Equatable {
    let row: WorkspaceRow
    let projectID: String
    let progress: BNWorkspaceProgress?

    /// Only the PR's own rows carry its address unconditionally. A check or preview may link elsewhere.
    var reviewNumber: UInt32? {
        guard let progress, SidebarGroup.of(progress.stage) == .inReview else { return nil }
        for step in progress.left where step.id == "pr_open" || step.id == "merge" {
            if let link = ChiefLinks.pullRequest(step.url), link.label.hasPrefix("PR #"),
               let number = UInt32(link.url.lastPathComponent), number > 0 { return number }
        }
        return nil
    }

    static func == (left: SidebarRow, right: SidebarRow) -> Bool {
        left.row == right.row && left.projectID == right.projectID && left.progress == right.progress
    }
}

/// The groups the owner folded or opened, in the app's defaults (as every look setting, `SettingsDefaults.app()`):
/// what he chose for each, and the group's own fold until he chooses.
@MainActor
final class SidebarFolds {
    /// The app's. A test puts its own in front, and this one back.
    static var current = SidebarFolds(defaults: SettingsDefaults.app())
    static let key = "bastion.sidebar.folded"

    private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    func isFolded(_ group: SidebarGroup) -> Bool {
        (saved[group.rawValue] as? Bool) ?? group.foldedAtFirst
    }

    func toggle(_ group: SidebarGroup) {
        var all = saved
        all[group.rawValue] = !isFolded(group)
        defaults.set(all, forKey: Self.key)
    }

    /// Read through `object(forKey:)`, the one read every store of the app's defaults answers (`MemoryDefaults`).
    private var saved: [String: Any] {
        defaults.object(forKey: Self.key) as? [String: Any] ?? [:]
    }
}
