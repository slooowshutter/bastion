import BastionKit
import SwiftUI

/// A visit belongs to one selected Mac, even if a replacement uses the same name.
@MainActor struct PhoneMachineArtifacts: Identifiable {
    let id = UUID()
    let selection: PhoneMachineDetails.Selection
    let model: PhoneModel
    private let connection: Connection

    init?(_ selection: PhoneMachineDetails.Selection, model: PhoneModel) {
        guard let link = Self.link(selection, model: model) else { return nil }
        self.selection = selection
        self.model = model
        connection = link.connection
    }

    private static func link(_ selection: PhoneMachineDetails.Selection, model: PhoneModel) -> PhoneMachineLink? {
        let record = selection.link.source.recordID
        guard model.presence.active, let connection = model.connection(ofRecord: record),
              let generation = model.modelListsConnection[record],
              let link = PhoneMachineLink(record, hosts: model.hosts, connection: connection, generation: generation),
              link.id == selection.link, link.id.epoch != nil, link.id.commandGeneration > 0,
              PhoneRoot.machine(of: link.host.record) == selection.machine,
              PairingAddress.text(of: link.host.record.endpoint) == selection.address else { return nil }
        return link
    }

    private var work: WorkState? {
        guard let link = Self.link(selection, model: model), link.connection === connection else { return nil }
        return link.host.work
    }

    var current: Bool { work != nil }

    func ready() async -> Bool {
        guard current, await PhoneArtifacts.ready(connection, on: selection.link) else { return false }
        return current
    }

    func library(whileCurrent active: @escaping @MainActor () -> Bool) -> SavedArtifactAccess {
        SavedArtifactAccess(connection: connection, host: selection.link.source.hostID, archives: {
            guard active(), let work = self.work else { return [] }
            return ArchivedArtifactWorkspace.eligible(in: work)
        }, resolve: { id in
            guard active(), let work = self.work else { return nil }
            return PhoneArtifacts.savedWorkspace(id, in: work)
        }, ready: {
            guard active(), await ready(), active() else { throw ConnectionError.stopped }
            return selection.link.commandGeneration
        })
    }
}

struct PhoneMachineArtifactsSheet: View {
    let visit: PhoneMachineArtifacts
    @Binding var presented: PhoneMachineArtifacts?
    let visible: @MainActor () -> Bool
    @Environment(\.self) private var environment
    @State private var confirmed = false

    private var current: Bool {
        environment.scenePhase == .active && presented?.id == visit.id && visible() && visit.current
    }

    private func close() {
        if presented?.id == visit.id { presented = nil }
    }

    var body: some View {
        let valid = current
        Group {
            if valid && confirmed {
                WorkspaceArtifactsView(machineName: visit.selection.machine.name,
                                       window: PhoneArtifacts.window(in: environment),
                                       library: visit.library { current }, current: { current }, close: close)
                    .id(visit.id)
            } else {
                ProgressView()
            }
        }
        .presentationDetents([.large])
        .presentationBackground(PhoneTheme.Color.bg)
        .task(id: valid) {
            guard valid, await visit.ready(), current else {
                if !Task.isCancelled { close() }
                return
            }
            confirmed = true
        }
    }
}
