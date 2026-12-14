import BastionKit
import Foundation

/// A snapshot for one opening of Chats. Only the chat already being
/// watched can provide its own local preview.
struct PhoneChatReplies {
    struct Target: Equatable {
        let current: PhoneAgentCalls.ID
        let machine: PhoneMachineLink.ID
        let siblings: [BNChat]
    }

    struct Visit: Identifiable {
        let id = UUID()
        let target: Target
    }

    let target: Target
    let read: @Sendable (BNChat) async throws -> String?

    @MainActor init?(_ model: PhoneModel, current: PhoneAgentCalls.ID, connection: Connection, tabs: [PhoneChatTab]) {
        let ref = current.ref
        guard current.epoch != nil, current.connection == ObjectIdentifier(connection),
              model.connection(ofRecord: ref.recordID) === connection,
              model.modelListsConnection[ref.recordID, default: 0] == current.generation,
              let source = PhoneMachineLink(ref.recordID, hosts: model.hosts, connection: connection, generation: current.generation),
              source.id.source.hostID.utf8.elementsEqual(current.host.utf8), source.id.epoch == current.epoch,
              model.chatRecordID == ref.recordID, let watch = model.chat, ObjectIdentifier(watch) == current.watch,
              watch.chatID == ref.chatID, !model.chatCatchingUp,
              BastionID.isValid(current.workspace), current.created > 0, current.projectCreated > 0,
              tabs.filter(\.selected).map(\.id) == [ref.chatID] else { return nil }

        let work = source.host.work
        let spaces = work.workspaces.filter { $0.workspaceID == current.workspace }
        let projects = work.projects.filter { $0.projectID == current.project }
        guard spaces.count == 1, let space = spaces.first, space.state == .ready, space.createdMs == current.created,
              space.branch.utf8.elementsEqual(current.branch.utf8), space.projectID == current.project,
              projects.count == 1, let project = projects.first, !project.chief, project.createdMs == current.projectCreated,
              !work.isChiefWorkspace(current.workspace) else { return nil }

        let rows = work.chats(ofWorkspace: current.workspace)
        let ids = Set(tabs.map(\.id))
        guard ids.count == tabs.count, rows.count == tabs.count, ids == Set(rows.map(\.chatID)),
              work.chats.count(where: { ids.contains($0.chatID) }) == rows.count else { return nil }
        let siblings = rows.filter { row in
            row.chatID != ref.chatID && BastionID.isValid(row.chatID)
                && row.createdMs > 0 && row.lastSeq > 0 && row.lastSeq < UInt64.max
                && (row.parentChatID.isEmpty || (row.parentChatID != row.chatID && ids.contains(row.parentChatID)))
        }
        guard !siblings.isEmpty else { return nil }
        let machine = source.id
        target = Target(current: current, machine: machine, siblings: siblings)
        read = { chat in
            try await connection.chatPreview(chat, generation: machine.commandGeneration, expectedHostID: machine.source.hostID)
        }
    }

    @MainActor func fetch(whileVisible visible: () -> Bool) async -> Result<[String: String], PhoneCreateError>? {
        var lines: [String: String] = [:]
        for chat in target.siblings {
            guard !Task.isCancelled, visible() else { return nil }
            do {
                if let line = try await read(chat) { lines[chat.chatID] = line }
            } catch {
                guard !Task.isCancelled, visible() else { return nil }
                let unsupported = (error as? CommandError)?.code == .invalidArgument
                return .failure(.init(message: unsupported
                    ? "Update this Mac to check recorded replies."
                    : "Couldn’t verify replies on this Mac."))
            }
        }
        guard !Task.isCancelled, visible() else { return nil }
        return .success(lines)
    }
}
