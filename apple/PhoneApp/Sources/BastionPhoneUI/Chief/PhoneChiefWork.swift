import BastionKit
import SwiftUI

enum PhoneChiefWork {
    @MainActor static func session(_ record: String, thread: String, model: PhoneModel,
                                   visible: @escaping @MainActor () -> Bool) -> ChiefWorkSession? {
        guard let link = NeedsYouChiefReceipt.link(record, in: model), let epoch = link.id.epoch else { return nil }
        let id = link.id
        return ChiefWorkSession(connection: link.connection, host: id.source.hostID, generation: id.commandGeneration,
                                epoch: epoch, thread: thread, expectedGeneration: id.commandGeneration, models: { [weak model] agent in
            guard let lists = model?.modelLists, lists.isFresh(host: record, agent: agent) else { return nil }
            return lists.list(host: record, agent: agent)
        }) { [weak model] in
            guard let model, visible(), let live = NeedsYouChiefReceipt.link(record, in: model), live.id == id else { return nil }
            return live.host.work
        }
    }

    static func visible(_ blocks: [PhoneChatEntry], in state: ChatState) -> [PhoneChatEntry] {
        let quiet = QuietChief(state)
        return blocks.filter { entry in
            guard case .tool(_, let status, let steps) = entry.block, status == "done", !steps.isEmpty,
                  entry.commandApprovals.isEmpty, entry.artifactPaths.isEmpty, entry.reply == nil, entry.turnEnd == nil else { return true }
            return !steps.allSatisfy { $0.status == .done && quiet.hides($0.id) }
        }
    }
}

struct PhoneChiefWorkBar: View {
    let session: ChiefWorkSession?
    let chat: ChatState
    @Binding var full: Bool
    let open: (BNChiefWorkEntry) -> Void
    @State private var displayed: ChiefWorkSession.ID?

    var body: some View {
        HStack {
            if let session {
                Button("Requests", systemImage: "list.bullet.rectangle") { displayed = session.id }
                    .sheet(isPresented: Binding(get: { displayed == session.id }, set: { if !$0 { displayed = nil } })) {
                        NavigationStack {
                            ChiefWorkHistory(session: session, chat: chat) { entry in
                                displayed = nil
                                open(entry)
                            }
                            .toolbar {
                                ToolbarItem(placement: .confirmationAction) {
                                    Button("Done") { displayed = nil }
                                }
                            }
                        }
                    }
            }
            Spacer()
            Button(full ? "Show fewer steps" : "Show all steps") { full.toggle() }
                .accessibilityValue(full ? "All steps" : "Quiet")
        }
        .font(.subheadline)
        .foregroundStyle(PhoneTheme.Color.accent)
        .padding(.horizontal, PhoneTheme.Metric.side)
        .padding(.vertical, 6)
        .onChange(of: session?.id) { displayed = nil }
    }
}
