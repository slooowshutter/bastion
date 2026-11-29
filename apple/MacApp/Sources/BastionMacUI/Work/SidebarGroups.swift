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
    static func rows(_ sections: [OrganizationSection], progress: [String: BNWorkspaceProgress]) -> [SidebarGroup: [SidebarRow]] {
        var groups: [SidebarGroup: [SidebarRow]] = [:]
        for organization in sections {
            for project in organization.projects {
                for row in project.rows {
                    let stage = progress[row.id]?.stage
                    groups[of(stage), default: []].append(SidebarRow(row: row, projectID: project.id, progress: progress[row.id]))
                }
            }
        }
        return groups
    }
}

/// One workspace of the list, with its project and its progress.
struct SidebarRow: Equatable {
    let row: WorkspaceRow
    let projectID: String
    let progress: BNWorkspaceProgress?

    /// "+5.6k" and "−4.2k", from the progress; `nil` while the engine has not counted them (CONTRACTS-22.md 3.2
    /// rule 3).
    var lines: (added: String, removed: String)? {
        guard let progress, progress.hasLinesAdded, progress.hasLinesRemoved else { return nil }
        return ("+" + SidebarLines.short(progress.linesAdded), "\u{2212}" + SidebarLines.short(progress.linesRemoved))
    }

    static func == (left: SidebarRow, right: SidebarRow) -> Bool {
        left.row == right.row && left.projectID == right.projectID && left.progress == right.progress
    }
}

enum SidebarLines {
    /// The web's `compact` (shared/parts.tsx 17): 950, then "5.6k" (".0" left out: "4k"), then "33k".
    static func short(_ count: UInt32) -> String {
        if count < 1000 { return String(count) }
        if count < 10000 {
            let text = String(format: "%.1f", Double(count) / 1000)
            return (text.hasSuffix(".0") ? String(text.dropLast(2)) : text) + "k"
        }
        return String(Int((Double(count) / 1000).rounded())) + "k"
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
