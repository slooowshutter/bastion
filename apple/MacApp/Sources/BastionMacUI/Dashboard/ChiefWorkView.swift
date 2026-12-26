import AppKit
import BastionKit
import SwiftUI

enum MacChiefWork {
    @MainActor static func session(_ id: String, thread: String, app: AppModel?,
                                   visible: @escaping @MainActor () -> Bool) -> ChiefWorkSession? {
        guard let app, let machine = LiveMachineTarget.resolve(id, in: app),
              let generation = app.dashboardGeneration(id), let epoch = app.hosts[id]?.state.epoch else { return nil }
        return ChiefWorkSession(connection: machine.connection, host: machine.welcome, generation: generation,
                                epoch: epoch, thread: thread, models: { [weak app] agent in
            guard let lists = app?.chat.part5.agentLists, lists.isFresh(host: id, agent: agent) else { return nil }
            return lists.list(host: id, agent: agent)
        }) { [weak app] in
            guard let app, visible(), LiveMachineTarget.resolve(id, in: app) == machine,
                  app.dashboardGeneration(id) == generation, let host = app.hosts[id],
                  host.toolSnapshotGeneration == generation, host.state.epoch == epoch else { return nil }
            return host.work
        }
    }
}

struct MacChiefWorkBar: View {
    let full: Bool
    let session: ChiefWorkSession?
    let chat: () -> ChatState?
    let toggle: () -> Void
    let open: (BNChiefWorkEntry) -> Void
    @State private var displayed: ChiefWorkSession.ID?

    var body: some View {
        HStack {
            if let session {
                Button("Requests", systemImage: "list.bullet.rectangle") { displayed = session.id }
                    .popover(isPresented: Binding(get: { displayed == session.id }, set: { if !$0 { displayed = nil } })) {
                        ChiefWorkHistory(session: session, chat: chat()) { work in
                            displayed = nil
                            open(work)
                        }
                        .frame(width: 440, height: 500)
                    }
            }
            Spacer()
            Button(full ? "Show fewer steps" : "Show all steps", systemImage: "line.3.horizontal.decrease") { toggle() }
                .accessibilityValue(full ? "All steps" : "Quiet")
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
        .onChange(of: session?.id) { displayed = nil }
    }
}
