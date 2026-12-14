import BastionKit
import Foundation

/// A destination for navigation only. An agent can be running or waiting for the owner's answer.
struct PhoneShipChat: Equatable, Sendable {
    struct Choice: Identifiable, Equatable, Sendable {
        let id: String
        let name: String
        let agent: String
        let created: UInt64
    }

    private let link: PhoneMachineLink.ID
    private let workspace: PhoneArchiveTarget
    private let projectCreated: UInt64
    private let origin: String
    private let base: String
    private let ownerID: String
    private let ownerCreated: UInt64
    private let loginID: String
    private let pull: BNPullRequest?
    let chats: [Choice]

    var number: UInt32? { pull?.number }

    private static func choices(_ chats: [BNChat], workspaceID: String) -> [Choice] {
        let roots = chats.filter { $0.workspaceID == workspaceID && $0.parentChatID.isEmpty }
        let ids = Dictionary(grouping: chats, by: \.chatID)
        var names = Set<String>()
        var result: [Choice] = []
        for chat in roots {
            let name = PhoneReviewOffer.chatName(chat)
            // Dropping one of two ambiguous choices could silently turn the other into a direct link.
            guard chat.workspaceID.utf8.elementsEqual(workspaceID.utf8), !chat.chatID.isEmpty,
                  ids[chat.chatID]?.count == 1, chat.createdMs > 0, !chat.agent.isEmpty,
                  names.insert(name).inserted else { return [] }
            result.append(Choice(id: chat.chatID, name: name, agent: chat.agent, created: chat.createdMs))
        }
        return result
    }

    @MainActor init?(_ values: PhoneShipValues, details: BNPullRequestDetails, key: PhoneGitKey, on live: PhoneMachineLink) {
        let host = live.host
        let work = host.work
        guard live.id.epoch != nil, let target = PhoneShip.target(on: [host], key),
              target.id.workspaceID.utf8.elementsEqual(key.workspaceID.utf8),
              values.workspace.id == key.workspaceID, UInt64(exactly: values.workspace.created) == target.createdMs,
              values.workspace.name == target.name, values.projectID == target.projectID,
              let project = work.projects.first(where: { $0.projectID == target.projectID }),
              let repository = GitHubOrigin.repository(project.originURL),
              !project.organizationID.isEmpty, work.organizations.count(where: { $0.organizationID == project.organizationID }) == 1,
              let owner = work.organizations.first(where: { $0.organizationID == project.organizationID }),
              let git = values.git, git.branch.utf8.elementsEqual(target.branch.utf8),
              git.hasPullRequest == details.hasPullRequest, PhoneShipTrack(values, details: details) != nil
        else { return nil }
        if git.hasPullRequest {
            let review = git.pullRequest
            guard review.state == details.pullRequest.state, review.number == details.pullRequest.number,
                  review.url.utf8.elementsEqual(details.pullRequest.url.utf8),
                  review.url == "https://github.com/\(repository)/pull/\(review.number)" else { return nil }
        }
        link = live.id
        workspace = target
        projectCreated = project.createdMs
        origin = project.originURL
        base = values.base
        ownerID = owner.organizationID
        ownerCreated = owner.createdMs
        loginID = owner.gitLoginID
        pull = git.hasPullRequest ? git.pullRequest : nil
        chats = Self.choices(work.chats, workspaceID: key.workspaceID)
    }

    @MainActor func open(_ choice: Choice, from source: PhoneReviewSource, details: BNPullRequestDetails?,
                        readOn: PhoneMachineLink.ID?, route: PhoneReviewRoute, active: Bool) {
        guard active, source.key == workspace.id, route.showing(source.key),
              let current = source.shipChat(details: details, readOn: readOn), current == self,
              current.workspace.branch.utf8.elementsEqual(workspace.branch.utf8),
              current.chats.contains(where: {
                  $0 == choice && $0.id.utf8.elementsEqual(choice.id.utf8) && $0.agent.utf8.elementsEqual(choice.agent.utf8)
              }) else { return }
        route.open(source.key, choice.id)
    }
}

extension PhoneReviewSource {
    var shipLink: PhoneMachineLink? {
        guard let connection = model.connection(ofRecord: key.recordID) else { return nil }
        return PhoneMachineLink(key.recordID, hosts: model.hosts, connection: connection,
                                generation: model.modelListsConnection[key.recordID, default: 0])
    }

    func shipChat(_ shown: PhoneShipValues? = nil, details: BNPullRequestDetails?, readOn: PhoneMachineLink.ID?) -> PhoneShipChat? {
        guard let details, let link = shipLink, link.id == readOn,
              let values = shown ?? PhoneRoot.shipValues(of: model, key), model.gitWatchers[key] != nil,
              model.gits[key] == PhoneGit(state: values.git, ended: nil) else { return nil }
        return PhoneShipChat(values, details: details, key: key, on: link)
    }
}
