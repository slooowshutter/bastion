import BastionKit
import SwiftUI

/// A Mac's own Chief. It is never a project, a workspace row or an ordinary agent target.
struct PhoneChiefAgents: Identifiable {
    struct Target: Equatable {
        let link: PhoneMachineLink.ID
        let machine: String
        let projectID: String
        let projectCreated: UInt64
        let workspaceCreated: UInt64
        let chat: BNChat

        var recordID: String { link.source.recordID }

        var canRead: Bool {
            BastionID.isValid(chat.workspaceID) && BastionID.isValid(chat.chatID)
                && chat.lastSeq > 0 && chat.lastSeq < UInt64.max
        }
    }

    struct Thread: Identifiable {
        let target: Target
        let row: ChiefThreadRow
        var id: String { row.chatID }
    }

    /// Today's usage belongs to the Chief workspace, including threads no longer in the live list.
    struct Activity: Equatable {
        let link: PhoneMachineLink.ID
        let machine: String
        let projectID: String
        let projectCreated: UInt64
        let workspaceID: String
        let createdMs: UInt64

        var recordID: String { link.source.recordID }
    }

    let id: String
    let machine: String
    let status: String
    let working: Bool
    let threads: [Thread]
    var activity: Activity?

    /// Use the Chief tab's titles and states. Never borrow another Mac's seen cursor or failure.
    @MainActor static func roots(_ hosts: [PhoneHost], facts: [String: PhoneChatFacts], now: Date,
                      link: (PhoneHost) -> PhoneMachineLink.ID?) -> [Self] {
        let records = Dictionary(grouping: hosts, by: \.id)
        let names = hosts.map { OrganizationAccounts.display($0.record.name) ?? "Mac" }
        let chats = Dictionary(grouping: hosts.flatMap(\.work.chats), by: \.chatID)
        let known = facts.filter { chats[$0.key]?.count == 1 }
        return hosts.enumerated().compactMap { index, host in
            let work = host.work
            guard !host.id.isEmpty, records[host.id]?.count == 1,
                  let id = PhoneRoot.chiefWorkspaceID(of: work) else { return nil }
            let name = names[index]
            let machine = names.count(where: { $0.lowercased() == name.lowercased() }) > 1 ? "\(name) · \(index + 1)" : name
            func empty(_ message: String) -> Self {
                Self(id: host.id, machine: machine, status: message, working: false, threads: [])
            }
            guard PhoneMachineRow.link(of: host) == .connected else { return empty("Offline") }
            guard !host.catchingUp else { return empty("Catching up…") }
            let chiefs = work.projects.filter(\.chief)
            guard !id.isEmpty, let source = link(host), source.epoch != nil,
                  source.source.recordID == host.id, source.source.hostID == host.record.firstHostID,
                  chiefs.count == 1, let project = chiefs.first, project.kind == .folder, project.createdMs > 0,
                  !project.projectID.isEmpty, work.projects.count(where: { $0.projectID == project.projectID }) == 1,
                  work.workspaces.count(where: { $0.projectID == project.projectID }) == 1,
                  work.workspaces.count(where: { $0.workspaceID == id }) == 1,
                  let space = work.workspaces.first(where: { $0.workspaceID.utf8.elementsEqual(id.utf8) }),
                  space.state == .ready, space.archivedMs == 0, space.createdMs > 0,
                  space.projectID.utf8.elementsEqual(project.projectID.utf8),
                  work.chief.home?.projectID.utf8.elementsEqual(project.projectID.utf8) != false
            else { return empty("Unavailable") }
            let threads = work.chiefThreads
            let counts = Dictionary(grouping: work.chats, by: \.chatID)
            var rows: [Thread] = []
            for chat in threads {
                guard !chat.chatID.isEmpty, counts[chat.chatID]?.count == 1, chat.createdMs > 0,
                      chat.workspaceID.utf8.elementsEqual(id.utf8), chat.parentChatID.isEmpty,
                      chat.state != .unspecified else { return empty("Unavailable") }
                if case .UNRECOGNIZED = chat.state { return empty("Unavailable") }
                let target = Target(link: source, machine: machine, projectID: project.projectID, projectCreated: project.createdMs,
                                    workspaceCreated: space.createdMs, chat: chat)
                var row = PhoneRoot.chiefThreadRow(chat, in: work, facts: known, now: now, on: host)
                row.title = display(row.title)
                row.detail = display(row.detail)
                rows.append(Thread(target: target, row: row))
            }
            let state = rows.map { $0.row.tone == .needsYou ? PhoneAgentState.needsYou : $0.row.state }
                .min { $0.rawValue < $1.rawValue }
            let activity = Activity(link: source, machine: machine, projectID: project.projectID, projectCreated: project.createdMs,
                                    workspaceID: id, createdMs: space.createdMs)
            return Self(id: host.id, machine: machine, status: state?.spoken ?? "No threads",
                        working: rows.contains { $0.row.state == .working }, threads: rows, activity: activity)
        }
    }

    private static func display(_ text: String) -> String {
        guard !text.unicodeScalars.contains(where: {
            $0.properties.generalCategory == .control || $0.properties.isBidiControl
        }) else { return "Unavailable" }
        return ToolCallText.safe(text)
    }

    /// The same textual ID can name a different thread after a host reset.
    func contains(_ target: Target) -> Bool {
        guard id.utf8.elementsEqual(target.recordID.utf8),
              let current = threads.first(where: { $0.target == target })?.target else { return false }
        return current.chat.chatID.utf8.elementsEqual(target.chat.chatID.utf8)
            && current.chat.nativeSessionID.utf8.elementsEqual(target.chat.nativeSessionID.utf8)
            && current.chat.workspaceID.utf8.elementsEqual(target.chat.workspaceID.utf8)
            && current.projectID.utf8.elementsEqual(target.projectID.utf8)
    }
}

extension PhoneRoot {
    /// An existing thread can be deep-linked without creating a Chief project on every other paired Mac.
    static func chiefRootVisible(_ tab: PhoneTab, loaded: Bool, path: [PhoneChiefRoute]) -> Bool {
        loaded && tab == .chief && path.isEmpty
    }
}
