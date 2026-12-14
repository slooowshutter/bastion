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
    }

    let target: Target
    let workspace: BNWorkspace
    private let connection: Connection

    @MainActor init?(_ model: PhoneModel, calls: PhoneAgentCalls) {
        let chat = calls.id
        let record = chat.ref.recordID
        guard chat.epoch != nil, chat.chatCreated > 0, chat.projectCreated > 0,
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
        target = Target(chat: chat, machine: link.id, name: Data(space.name.utf8), branch: Data(chat.branch.utf8),
                        session: Data(chat.session.utf8))
    }

    func ready() async -> Bool {
        guard await connection.connectionVersion == Limits.protocolVersion,
              await connection.chatActionGeneration == target.machine.commandGeneration else { return false }
        return !Task.isCancelled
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
        environment.scenePhase != .background && selection?.id == visit.id && latest()?.target == visit.source.target
    }

    private func close() {
        if selection?.id == visit.id { selection = nil }
    }

    private var window: RGB {
        let color = PhoneTheme.Color.bg.resolve(in: environment)
        func byte(_ value: Float) -> UInt8 { UInt8(clamping: Int((value * Float(UInt8.max)).rounded())) }
        return RGB(red: byte(color.red), green: byte(color.green), blue: byte(color.blue))
    }

    var body: some View {
        let valid = current
        Group {
            if valid && confirmed {
                WorkspaceArtifactsView(
                    workspaceName: visit.source.workspace.name, window: window,
                    list: { try await visit.source.list { current } },
                    read: { path in try await visit.source.read(path) { current } },
                    current: { current }, close: close
                )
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
