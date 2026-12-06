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
                    groups[of(stage), default: []].append(SidebarRow(row: row, projectID: project.id, projectName: project.name, progress: progress[row.id]))
                }
            }
        }
        return groups
    }
}

/// How the rows of each group are ordered. `listed` is the order the engine gives (project, then newest first).
enum SidebarSort: String, CaseIterable, Sendable {
    case listed, updated, created, name, project

    var title: String {
        switch self {
        case .listed: "Default"
        case .updated: "Last updated"
        case .created: "Date created"
        case .name: "Name"
        case .project: "Project"
        }
    }

    /// Stable: equal rows keep their listed order. Newest first for the dates, A to Z for the names.
    func apply(_ rows: [SidebarRow]) -> [SidebarRow] {
        func updated(_ row: SidebarRow) -> UInt64 { max(row.progress?.updatedMs ?? 0, row.row.createdMs) }
        func by<T: Comparable>(_ key: (SidebarRow) -> T, _ less: (T, T) -> Bool) -> [SidebarRow] {
            rows.enumerated().sorted { a, b in
                let (x, y) = (key(a.element), key(b.element))
                return x == y ? a.offset < b.offset : less(x, y)
            }.map(\.element)
        }
        switch self {
        case .listed: return rows
        case .updated: return by(updated, >)
        case .created: return by({ $0.row.createdMs }, >)
        case .name: return by({ $0.row.name.lowercased() }, <)
        case .project: return by({ $0.projectName.lowercased() }, <)
        }
    }
}

/// One workspace of the list, with its project and its progress.
struct SidebarRow: Equatable {
    let row: WorkspaceRow
    let projectID: String
    var projectName = ""
    let progress: BNWorkspaceProgress?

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

    var sort: SidebarSort {
        get { (defaults.object(forKey: Self.sortKey) as? String).flatMap(SidebarSort.init) ?? .listed }
        set { defaults.set(newValue.rawValue, forKey: Self.sortKey) }
    }
    static let sortKey = "bastion.sidebar.sort"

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
