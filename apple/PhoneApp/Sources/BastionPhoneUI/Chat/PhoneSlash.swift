import BastionKit
import Foundation

/// A menu describes this watch of this chat. A new connection can have the same IDs.
struct PhoneSlashTarget: Equatable, Sendable {
    let route: PhoneAttachmentTarget.Route
    let watch: ObjectIdentifier
    let connection: ObjectIdentifier
    let generation: Int
    let project: String
    let branch: String
    let github: Bool
    let stage: BNWorkspaceStage?
    let number: UInt32?

    var key: PhoneGitKey { PhoneGitKey(recordID: route.recordID, workspaceID: route.workspaceID) }

    @MainActor
    static func current(_ model: PhoneModel, route: PhoneAttachmentTarget.Route, values: ChatValues) -> Self? {
        guard model.chatRecordID == route.recordID, let watch = model.chat, watch.chatID == route.chatID, !model.chatCatchingUp,
              values.recordID == route.recordID, values.workspace.id == route.workspaceID, values.chatID == route.chatID,
              !values.thread, values.connected, !ChatScreen.isWaiting(values),
              values.tabs.first(where: \.selected)?.id == route.chatID,
              let connection = model.connection(ofRecord: route.recordID),
              let host = model.hosts.first(where: { $0.id == route.recordID }), host.state == .ready, host.row == nil, !host.catchingUp,
              !host.work.isChiefWorkspace(route.workspaceID),
              let space = host.work.workspaces.first(where: { $0.workspaceID == route.workspaceID }), space.state == .ready,
              space.projectID == values.projectID, space.branch == values.workspace.branch,
              let project = host.work.projects.first(where: { $0.projectID == space.projectID }), !project.chief,
              host.work.chats.contains(where: { $0.chatID == route.chatID && $0.workspaceID == route.workspaceID })
        else { return nil }
        let key = PhoneGitKey(recordID: route.recordID, workspaceID: route.workspaceID)
        let progress = host.work.progress[route.workspaceID].flatMap { $0.workspaceID == route.workspaceID ? $0 : nil }
        let watched = model.gitWatchers[key] == nil ? nil : model.gits[key]
        // The Ship bar verifies that the branch and pull request still agree.
        let info = watched?.ended == nil ? PhoneShipBar.Info.current(on: model.hosts, key, values: values, git: watched?.state) : nil
        let fallback = progress?.stage == .building || progress?.stage == .closed ? progress?.stage : nil
        return Self(route: route, watch: ObjectIdentifier(watch), connection: ObjectIdentifier(connection),
                    generation: model.modelListsConnection[host.id, default: 0],
                    project: space.projectID, branch: space.branch, github: PhoneRoot.hasGitHub(project, in: host.work),
                    stage: info?.stage ?? fallback, number: info?.number)
    }
}

enum PhoneSlashCommand: String, CaseIterable, Identifiable {
    case pr, merge, terminal, model, changes, new

    var id: String { rawValue }
    var word: String { "/" + rawValue }
    var symbol: String {
        switch self {
        case .pr: "arrow.triangle.pull"
        case .merge: "arrow.triangle.merge"
        case .terminal: "apple.terminal"
        case .model: "sparkles"
        case .changes: "doc.text.magnifyingglass"
        case .new: "square.and.pencil"
        }
    }
}

struct PhoneSlashMenu: Equatable {
    struct Row: Equatable, Identifiable {
        let command: PhoneSlashCommand
        let title: String
        let detail: String
        let enabled: Bool
        var id: String { command.id }
    }

    let text: String
    let target: PhoneSlashTarget?
    let rows: [Row]
    var first: PhoneSlashCommand? { rows.first(where: \.enabled)?.command }

    /// Text with arguments, extra lines and agent commands passes through untouched.
    static func matches(_ text: String) -> [PhoneSlashCommand] {
        guard text.first == "/" else { return [] }
        let prefix = text.lowercased()
        return PhoneSlashCommand.allCases.filter { $0.word.hasPrefix(prefix) }
    }

    @MainActor
    init?(text: String, live: ChatLive, editing: Bool, hasFiles: Bool, canShip: Bool, changes: PhoneGitKey?,
          choices: PhoneChoices?, choicesFailure: String?, creating: Bool) {
        let values = live.values
        guard !values.thread, !editing, !hasFiles, let record = values.recordID, !record.isEmpty,
              !values.workspace.id.isEmpty, !values.chatID.isEmpty, values.tabs.first(where: \.selected)?.id == values.chatID else { return nil }
        let commands = Self.matches(text)
        guard !commands.isEmpty else { return nil }
        let route = PhoneAttachmentTarget.Route(recordID: record, workspaceID: values.workspace.id, chatID: values.chatID)
        let resolved = live.actions.slashTarget(values)
        let target = values.connected && !ChatScreen.isWaiting(values) && live.actions.attachmentTarget?.route == route
            && resolved?.route == route ? resolved : nil
        self.text = text
        self.target = target
        let offline = values.catchingUp ? "Catching up with the Mac" : "Connect to this workspace first"
        rows = commands.map { command in
            func row(_ title: String, _ detail: String, off: String? = nil) -> Row {
                let reason = target == nil ? offline : off
                return Row(command: command, title: title, detail: reason ?? detail, enabled: reason == nil)
            }
            let pull = target?.number.map { "PR #\($0)" } ?? "Pull request"
            let unavailable = canShip && target?.github == true ? nil : "Requires a GitHub workspace"
            switch command {
            case .pr:
                switch target?.stage {
                case .readyForPr: return row("Create a pull request", "Review the details in Ship", off: unavailable)
                case .merged: return row(pull, "", off: "Already merged")
                case .readyToMerge, .inReview:
                    return row(target?.number == nil ? pull : "View \(pull)", target?.stage == .readyToMerge ? "Ready to merge" : "In review", off: unavailable)
                default: return row("Pull request", "Open Ship to check this branch", off: unavailable)
                }
            case .merge:
                if target?.stage == .readyToMerge, target?.number != nil {
                    return row("Merge \(pull)", "Review and confirm in Ship", off: unavailable)
                }
                let reason: String
                switch target?.stage {
                case .merged: reason = "Already merged"
                case .building, .readyForPr, .closed: reason = "Open a pull request first"
                case .inReview: reason = "Still in review"
                default: reason = "Check merge readiness in Ship"
                }
                return row(target?.number == nil ? "Merge" : "Merge \(pull)", "", off: unavailable ?? reason)
            case .terminal:
                return row("Open the terminal", ChatScreen.hostName(values.workspace.machine.name))
            case .model:
                let available = choices.map { !$0.models.isEmpty || !$0.efforts.isEmpty } == true
                let reason = choices == nil && choicesFailure == nil ? "Loading choices…" : "No choices available"
                return row("Model and effort", [values.model, values.effort].filter { !$0.isEmpty }.joined(separator: " · "),
                           off: available ? nil : reason)
            case .changes:
                let available = PhoneAttachmentAction.changes.available(on: route, thread: values.thread, changes: changes)
                return row("See the changes", values.workspace.branch, off: available ? nil : "Requires a Git workspace")
            case .new:
                return row("New chat", "Confirm in Chats · \(values.workspace.name)", off: creating ? "Starting a chat…" : nil)
            }
        }
    }

    func destination(_ command: PhoneSlashCommand, current: Self?) -> PhoneSlashTarget? {
        guard self == current, rows.contains(where: { $0.command == command && $0.enabled }) else { return nil }
        return target
    }
}
