import BastionKit
import SwiftUI

// The Ship sheet on the hosts: its values from the model, its actions on the model, and the sheet that follows the
// `git:` stream of its workspace while it shows.

extension PhoneRoot {
    /// The values of the Ship sheet of a workspace; nil when the host does not hold it (any more).
    static func shipValues(of model: PhoneModel, _ key: PhoneGitKey, now: Date = Date()) -> PhoneShipValues? {
        guard let host = model.hosts.first(where: { $0.id == key.recordID }),
            let space = host.work.workspaces.first(where: { $0.workspaceID == key.workspaceID })
        else { return nil }
        let project = host.work.projects.first { $0.projectID == space.projectID }
        let chats = host.work.chats(ofWorkspace: key.workspaceID)
        let git = model.gits[key]
        let base = baseBranch(of: project)
        return PhoneShipValues(
            workspace: workspace(space, on: host, chats: chats, facts: model.chatFacts, now: now, progress: host.work.progress[key.workspaceID]),
            projectID: space.projectID, base: base, git: git?.state, gitEnded: git?.ended,
            gitHub: hasGitHub(project, in: host.work), connected: host.state == .ready,
            chatTitles: chats.sorted { $0.createdMs > $1.createdMs }.map(\.title),
            watchingBranch: model.gitWatchers[key] != nil && model.connection(ofRecord: key.recordID) != nil
                && PhoneChangesEntry.available(key, on: model.hosts))
    }

    private static func baseBranch(of project: BNProject?) -> String {
        let value = project?.settings.baseBranch ?? ""
        return value.isEmpty ? "main" : value
    }

    /// CONTRACTS-6.md 5.1: a git project with a GitHub origin, whose organization has a GitHub login.
    static func hasGitHub(_ project: BNProject?, in work: WorkState) -> Bool {
        guard let project, project.kind == .git,
            GitHubOrigin.matches(project.originURL)
        else { return false }
        let organization = work.organizations.first { $0.organizationID == project.organizationID }
        return !(organization?.gitLoginID ?? "").isEmpty
    }

    static func shipActions(of model: PhoneModel, _ key: PhoneGitKey) -> PhoneShipActions {
        PhoneShipActions(
            read: { try await model.readPullRequest(key) },
            refresh: { try await model.refreshPullRequest(key) })
    }

    /// A closed watch leaves a cached branch. Only a current watch may override the host's stage.
    private static func shipSummary(_ model: PhoneModel, _ key: PhoneGitKey, host: PhoneHost, space: BNWorkspace) -> PhoneShip.Summary {
        let unknown = PhoneShip.summary(git: nil, stage: nil)
        guard PhoneShip.target(on: model.hosts, key) != nil, model.connection(ofRecord: key.recordID) != nil else { return unknown }
        let progress = host.work.progress[key.workspaceID].flatMap { $0.workspaceID == key.workspaceID ? $0 : nil }
        // The first render precedes watchGit. Only the cache participates in observation.
        guard let watch = model.gits[key], model.gitWatchers[key] != nil, watch.ended == nil, let git = watch.state
        else { return PhoneShip.summary(git: nil, stage: progress?.stage) }
        guard !git.branch.isEmpty, git.branch.utf8.elementsEqual(space.branch.utf8) else { return unknown }
        if git.hasPullRequest {
            let pull = git.pullRequest
            guard let project = host.work.projects.first(where: { $0.projectID == space.projectID }),
                  let repo = GitHubOrigin.repository(project.originURL), pull.number > 0,
                  pull.url == "https://github.com/\(repo)/pull/\(pull.number)" else { return unknown }
            if let progress, progress.stage == .readyToMerge {
                guard PhoneDrawerReview.verified(pull.number, in: progress, project: project) != nil,
                      checkedStage(progress, branch: space.branch, running: false, git: nil) != nil else { return unknown }
            }
        }
        return PhoneShip.summary(git: git, stage: progress?.stage)
    }

    /// The row of the Chats sheet; nil when the workspace cannot have a pull request (no GitHub, a plain folder).
    static func shipEntry(of model: PhoneModel, _ key: PhoneGitKey) -> PhoneShipEntry? {
        guard let host = model.hosts.first(where: { $0.id == key.recordID }),
            let space = host.work.workspaces.first(where: { $0.workspaceID == key.workspaceID }),
            hasGitHub(host.work.projects.first { $0.projectID == space.projectID }, in: host.work)
        else { return nil }
        let summary = shipSummary(model, key, host: host, space: space)
        return PhoneShipEntry(
            summary: summary, sheet: { AnyView(PhoneShipLive(model: model, key: key)) },
            watch: { $0 ? model.watchGit(key) : model.unwatchGit(key) },
            bar: { values in
                guard model.chatRecordID == key.recordID, model.chat?.chatID == values.chatID,
                    !model.chatCatchingUp, let connection = model.connection(ofRecord: key.recordID),
                    let current = model.hosts.first(where: { $0.id == key.recordID })
                else { return nil }
                // Closing Ship leaves a cached Git snapshot. Only an active watch can add facts to live progress.
                let git = model.gitWatchers[key] == nil ? nil : model.gits[key]?.state
                guard var info = PhoneShipBar.Info.current(on: model.hosts, key, values: values, git: git) else { return nil }
                if !info.target.branch.isEmpty {
                    let project = current.work.projects.first { $0.projectID == info.target.projectID }
                    let base = baseBranch(of: project)
                    let id = PhoneShipBar.CheckSource.ID(
                        target: info.target, chat: values.chatID, epoch: current.host.epoch, connection: ObjectIdentifier(connection),
                        base: base, stage: info.stage, number: info.number, detail: info.detail)
                    info.checks = .init(id: id, live: {
                        guard model.chatRecordID == key.recordID, model.chat?.chatID == id.chat, !model.chatCatchingUp,
                            model.connection(ofRecord: key.recordID) === connection,
                            let host = model.hosts.first(where: { $0.id == key.recordID }), host.host.epoch == id.epoch,
                            baseBranch(of: host.work.projects.first { $0.projectID == id.target.projectID }) == id.base
                        else { return false }
                        let watched = model.gitWatchers[key] == nil ? nil : model.gits[key]?.state
                        let latest = PhoneShipBar.Info.current(on: model.hosts, key, values: values, git: watched)
                        return latest?.target == id.target && latest?.stage == id.stage
                            && latest?.number == id.number && latest?.detail == id.detail
                    }, read: { try await model.readPullRequest(key) })
                }
                return info
            })
    }
}

/// The row of the Chats sheet, and the Ship sheet it opens over it.
struct PhoneShipEntry {
    var summary: PhoneShip.Summary
    var sheet: @MainActor () -> AnyView
    /// The Chats sheet shows (true) or leaves (false): the row follows the `git:` stream meanwhile.
    var watch: @MainActor (Bool) -> Void = { _ in }
    var bar: (@MainActor (ChatValues) -> PhoneShipBar.Info?)?
}

/// The Ship sheet of a workspace of a host: it watches the workspace's `git:` stream while it shows.
struct PhoneShipLive: View {
    let model: PhoneModel
    let key: PhoneGitKey

    var body: some View {
        Group {
            if let values = PhoneRoot.shipValues(of: model, key) {
                PhoneShipSheet(values: values, actions: PhoneRoot.shipActions(of: model, key), archive: { pull in
                    guard model.connection(ofRecord: key.recordID) != nil, model.gitWatchers[key] != nil else { return nil }
                    return PhoneShip.mergedTarget(on: model.hosts, key, git: model.gits[key], pull: pull)
                }, reviewSource: PhoneReviewSource(model: model, key: key),
                   changes: PhoneShipChanges.entry(model, key))
            } else {
                Text("This workspace is not on \(PhoneRoot.hostName(of: model, recordID: key.recordID)) any more.")
                    .phoneFont(15)
                    .foregroundStyle(PhoneTheme.Color.soft)
                    .padding(PhoneTheme.Ship.side)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(PhoneTheme.Color.bg.ignoresSafeArea())
                    .accessibilityIdentifier("sheet.ship")
            }
        }
        .onAppear { model.watchGit(key) }
        .onDisappear { model.unwatchGit(key) }
    }
}
