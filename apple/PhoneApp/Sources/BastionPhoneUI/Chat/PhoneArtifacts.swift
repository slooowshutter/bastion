import BastionKit
import SwiftUI

/// The title sheet already verifies its watched chat. Bind the file list to that
/// watch and the same paired device, including a replacement on the same Mac.
struct PhoneArtifacts {
    struct Target: Equatable {
        let chat: PhoneAgentCalls.ID
        let machine: PhoneMachineLink.ID
        let name: Data
        let branch: Data
        let session: Data
    }

    struct Visit: Identifiable {
        let id = UUID()
        let source: PhoneArtifacts
        var reply: PhoneReplyArtifact?

        @MainActor func current(_ latest: PhoneArtifacts?) -> Bool {
            guard let latest, latest.target == source.target else { return false }
            guard let reply else { return true }
            guard let shown = latest.replyContext() else { return false }
            return reply.matches(shown.blocks)
        }
    }

    let target: Target
    let workspace: BNWorkspace
    private let connection: Connection
    private let work: WorkState
    private let replyContext: @MainActor () -> (blocks: [PhoneChatEntry], state: ChatState)?

    @MainActor init?(_ model: PhoneModel, calls: PhoneAgentCalls) {
        let chat = calls.id
        let record = chat.ref.recordID
        guard model.presence.active, chat.epoch != nil, chat.chatCreated > 0, chat.projectCreated > 0,
              chat.created > 0, BastionID.isValid(chat.workspace),
              model.chatRecordID == record, let watch = model.chat, ObjectIdentifier(watch) == chat.watch,
              !model.chatCatchingUp, watch.holdsCurrentTranscript(on: calls.connection),
              model.connection(ofRecord: record) === calls.connection,
              model.modelListsConnection[record, default: 0] == chat.generation,
              let link = PhoneMachineLink(record, hosts: model.hosts, connection: calls.connection, generation: chat.generation),
              link.id.epoch == chat.epoch, link.id.source.hostID.utf8.elementsEqual(chat.host.utf8),
              link.id.commandGeneration > 0,
              let space = link.host.work.workspaces.first(where: { $0.workspaceID == chat.workspace }),
              space.state == .ready, space.createdMs == chat.created, space.archivedMs == 0,
              space.movedMs == 0, space.moveID.isEmpty, space.movedToHostID.isEmpty,
              space.projectID.utf8.elementsEqual(chat.project.utf8),
              space.branch.utf8.elementsEqual(chat.branch.utf8) else { return nil }
        workspace = space
        connection = calls.connection
        work = link.host.work
        target = Target(chat: chat, machine: link.id, name: Data(space.name.utf8), branch: Data(chat.branch.utf8),
                        session: Data(chat.session.utf8))
        replyContext = { [weak model, weak watch] in
            guard let model, let watch, model.chat === watch, model.presence.active, !model.chatCatchingUp,
                  let values = PhoneRoot.chatValues(of: model, recordID: record, workspaceID: chat.workspace),
                  values.chatID.utf8.elementsEqual(chat.ref.chatID.utf8),
                  let calls = PhoneAgentCalls(model, values: values), calls.id == chat else { return nil }
            return (values.blocks, watch.state)
        }
    }

    @MainActor func open(_ page: PhoneReplyArtifact, from displayed: Target) -> Visit? {
        guard target == displayed, let shown = replyContext(), page.matches(shown.blocks),
              page.matchesTurn(in: shown.state) else { return nil }
        return Visit(source: self, reply: page)
    }

    func ready() async -> Bool {
        await Self.ready(connection, on: target.machine)
    }

    static func ready(_ connection: Connection, on machine: PhoneMachineLink.ID) async -> Bool {
        guard await connection.connectionVersion == Limits.protocolVersion,
              await connection.chatActionGeneration == machine.commandGeneration else { return false }
        return !Task.isCancelled
    }

    @MainActor func saved(whileCurrent latest: @escaping @MainActor () -> PhoneArtifacts?) -> SavedArtifactAccess {
        SavedArtifactAccess(workspace: workspace, connection: connection, host: target.chat.host, archives: {
            guard let source = latest(), source.target == target else { return [] }
            return ArchivedArtifactWorkspace.eligible(in: source.work)
        }, resolve: { id in
            // Copies can outlive their active workspace. Resolve them on this
            // Mac again, including while a removal confirmation is open.
            guard let source = latest(), source.target == target else { return nil }
            return Self.savedWorkspace(id, in: source.work)
        }, ready: {
            guard latest()?.target == target, await ready(), latest()?.target == target else {
                throw ConnectionError.stopped
            }
            return target.machine.commandGeneration
        })
    }

    @MainActor static func window(in environment: EnvironmentValues) -> RGB {
        let color = PhoneTheme.Color.bg.resolve(in: environment)
        func byte(_ value: Float) -> UInt8 { UInt8(clamping: Int((value * Float(UInt8.max)).rounded())) }
        return RGB(red: byte(color.red), green: byte(color.green), blue: byte(color.blue))
    }

    static func savedWorkspace(_ id: String, in work: WorkState) -> BNWorkspace? {
        let matches = work.workspaces.filter { $0.workspaceID == id }
        guard BastionID.isValid(id), matches.count == 1, let space = matches.first, space.createdMs > 0,
              space.movedMs == 0, space.moveID.isEmpty, space.movedToHostID.isEmpty,
              (space.state == .ready && space.archivedMs == 0) || (space.state == .archived && space.archivedMs > 0),
              BastionID.isValid(space.projectID), !work.isChiefWorkspace(id) else { return nil }
        let projects = work.projects.filter { $0.projectID == space.projectID }
        guard projects.count == 1, let project = projects.first, project.createdMs > 0, !project.chief,
              project.projectID.utf8.elementsEqual(space.projectID.utf8) else { return nil }
        return space
    }

    @MainActor func list(whileCurrent current: () -> Bool) async throws -> WorkspaceArtifact.Listing {
        guard current() else { throw ConnectionError.stopped }
        let result = try await connection.workspaceArtifacts(
            workspace, generation: target.machine.commandGeneration, expectedHostID: target.chat.host)
        guard current() else { throw ConnectionError.stopped }
        return result
    }

    @MainActor func read(_ path: String, whileCurrent current: () -> Bool) async throws -> WorkspaceArtifact {
        guard current() else { throw ConnectionError.stopped }
        let page = try await connection.workspaceArtifact(
            workspace, path: path, generation: target.machine.commandGeneration, expectedHostID: target.chat.host)
        guard current() else { throw ConnectionError.stopped }
        return page
    }
}

struct PhoneArtifactsSheet: View {
    let visit: PhoneArtifacts.Visit
    @Binding var selection: PhoneArtifacts.Visit?
    let latest: @MainActor () -> PhoneArtifacts?
    @Environment(\.self) private var environment
    @State private var confirmed = false

    private var current: Bool {
        environment.scenePhase != .background && (visit.reply == nil || environment.scenePhase == .active)
            && selection?.id == visit.id && visit.current(latest())
    }

    private func close() {
        if selection?.id == visit.id { selection = nil }
    }

    var body: some View {
        let valid = current
        Group {
            if valid && confirmed {
                WorkspaceArtifactsView(
                    workspaceName: visit.source.workspace.name, window: PhoneArtifacts.window(in: environment),
                    saved: visit.source.saved {
                        environment.scenePhase == .active && current ? latest() : nil
                    },
                    list: { try await visit.source.list { current } },
                    read: { path in try await visit.source.read(path) { current } },
                    current: { current }, close: close
                )
                .openFromChat(visit.reply?.path)
                .id(visit.id)
            } else {
                ProgressView()
            }
        }
        .presentationDetents([.large])
        .presentationBackground(PhoneTheme.Color.bg)
        .task(id: valid) {
            guard valid, await visit.source.ready(), current else {
                if !Task.isCancelled { close() }
                return
            }
            confirmed = true
        }
    }
}
