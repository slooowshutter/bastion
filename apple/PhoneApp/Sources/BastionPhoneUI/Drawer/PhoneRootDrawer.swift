import BastionKit
import SwiftUI

// The drawer's values from the hosts, as `workspacesValues` makes the list's.

extension PhoneRoot {
    /// Every listed workspace of every host, in the order of the list (`before`), with its project, its stage and
    /// its chats, newest first.
    static func drawerRows(hosts: [PhoneHost], facts: [String: PhoneChatFacts], now: Date) -> [PhoneDrawerRow] {
        let nowMs = UInt64(max(0, now.timeIntervalSince1970 * 1000))
        var rows: [PhoneDrawerRow] = []
        for host in hosts {
            let chats = Dictionary(grouping: host.work.chats, by: \.workspaceID)
            let projects = Dictionary(grouping: host.work.projects.filter { !$0.projectID.isEmpty }, by: \.projectID)
            let organizations = Dictionary(grouping: host.work.organizations.filter { !$0.organizationID.isEmpty }, by: \.organizationID)
            let workspaces = Dictionary(grouping: host.work.workspaces, by: \.workspaceID)
            let outcomes = host.displayTurns()
            let synced = PhoneMachineRow.link(of: host) == .connected && !host.catchingUp
            let terminals = Dictionary(grouping: host.host.terminals, by: \.workspaceID)
            for space in host.work.workspaces where isListed(space) && !host.work.isChiefWorkspace(space.workspaceID) {
                let own = chats[space.workspaceID] ?? []
                let progress = host.work.progress[space.workspaceID].flatMap { $0.workspaceID == space.workspaceID ? $0 : nil }
                let menu = PhoneWorkspaceMenu(space, on: host, terminal: terminals[space.workspaceID]?.first, progress: progress)
                let project = projects[space.projectID]?.first
                let valid = synced && workspaces[space.workspaceID]?.count == 1 && projects[space.projectID]?.count == 1
                    && project.flatMap { organizations[$0.organizationID] }?.count == 1
                rows.append(
                    PhoneDrawerRow(
                        recordID: host.id,
                        workspace: workspace(space, on: host, chats: own, facts: facts, now: now, progress: progress),
                        projectID: space.projectID, stage: progress?.stage,
                        chats: own.sorted { $0.activeMs > $1.activeMs }.map { chat in
                            let state = PhoneAgentState(dot(of: chat, facts: facts, on: host))
                            return PhoneDrawerChat(
                                id: chat.chatID, title: chat.title.isEmpty ? "New chat" : chat.title,
                                state: state,
                                age: PhoneFormat.age(seconds: Int((nowMs > chat.activeMs ? nowMs - chat.activeMs : 0) / 1000)),
                                agent: AgentKinds.name(ofAgent: chat.agent, in: host.work.agents), parentID: chat.parentChatID,
                                activeMs: chat.activeMs, unread: state == .unread ? PhoneWorkspaceRead(chat) : nil,
                                createdMs: chat.createdMs, agentID: chat.agent, replySequence: chat.lastSeq,
                                outcome: outcomes[chat.chatID],
                                failureSetAside: chat.failureFlag(for: outcomes[chat.chatID], in: space))
                        }, archive: space.state == .ready ? PhoneArchiveTarget(space, on: host) : nil, groupID: space.groupID,
                        menu: menu, face: ProjectFace.of(project), fromSyncedHost: synced,
                        review: valid ? PhoneDrawerReview(progress, menu: menu, project: project, epoch: host.host.epoch) : nil,
                        hasNextStep: progress?.next.isEmpty == false))
            }
        }
        rows.sort { before(($0.recordID, $0.workspace), ($1.recordID, $1.workspace)) }
        return rows
    }

    /// Derive the caption from the same verified account as the meter.
    static func drawerAccount(hosts: [PhoneHost], usage: PhoneDrawerUsage? = nil) -> (name: String, detail: String) {
        if let usage, usage.id.project == nil, usage.id.recordID == hosts.first?.id,
           usage.source.currentLimits(on: usage.id.recordID) {
            return (usage.organizationName, usage.id.window.account)
        }
        let organization = hosts.first?.work.organizations.first
        return (organization?.name ?? hosts.first?.record.name ?? "", organization?.accounts.first?.name ?? "")
    }
}

extension PhoneDrawerValues {
    /// The footer is for the first displayed record, independently of the active chat or Home.
    func settings(on hosts: [PhoneHost]) -> PhoneRootSheet? {
        guard let shown = groupHosts.first else { return hosts.isEmpty ? .settings(recordID: nil) : nil }
        let matches = hosts.filter { $0.id == shown.recordID }
        guard !shown.recordID.isEmpty, matches.count == 1, let host = matches.first,
              host.id.utf8.elementsEqual(shown.recordID.utf8), host.record.firstHostID == shown.hostID,
              host.host.epoch == shown.epoch else { return nil }
        return .settings(recordID: shown.recordID)
    }
}

// MARK: The sample (pictures and tests)

enum PhoneDrawerSample {
    /// The sample workspaces as the drawer lists them: a project for each, their stages, and the three chats of
    /// the chat's workspace.
    static var rows: [PhoneDrawerRow] {
        PhoneSample.workspaces.sorted { $0.created > $1.created }.map { space in
            let stage: BNWorkspaceStage =
                switch space.group {
                case .inProgress: .building
                case .inReview: space.id == "ws-admin" ? .readyToMerge : .inReview
                case .done: .merged
                }
            let chats =
                space.id == PhoneSample.chatWorkspace.id
                ? PhoneChatSample.tabs.enumerated().map { place, tab in
                    PhoneDrawerChat(id: tab.id, title: tab.title, state: tab.state, age: ["now", "1m", "40m"][place % 3])
                }
                : [PhoneDrawerChat(id: space.id + "-chat", title: space.name, state: space.state, age: space.age)]
            // The sample has no image: each project wears its letter tile.
            let project = space.branch.contains("ide") ? "ide" : space.folder
            return PhoneDrawerRow(
                recordID: "sample", workspace: space, projectID: "p-" + project, stage: stage, chats: chats,
                face: ProjectFace.letter(of: project))
        }
    }

    static var values: PhoneDrawerValues {
        let rows = rows
        let chat = PhoneSample.chatWorkspace
        return PhoneDrawerValues(
            rows: rows, place: .workspace(recordID: "sample", workspaceID: chat.id, chatID: PhoneChatSample.tabs.first?.id),
            needsYou: 2, ideasNotSent: 1, bookmarksUnread: 4, pinned: [PhoneStageChip.key(recordID: "sample", workspaceID: chat.id)],
            accountName: PhoneSample.organization, accountDetail: "Claude account b · Max 20x", usage: 0.21,
            machines: PhoneSample.machines)
    }

    static var home: PhoneHomeValues {
        PhoneHomeValues.of(rows: rows, needsYou: 2, machines: PhoneSample.machines)
    }
}
