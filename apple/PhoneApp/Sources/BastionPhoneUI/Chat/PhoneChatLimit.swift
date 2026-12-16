import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias R = PhoneTheme.Retry

/// The host reports the wait. Only the matching, active chat can consent to changing it.
struct PhoneChatLimit: View {
    let model: PhoneModel
    let values: ChatValues
    let active: @MainActor () -> Bool

    @State private var visit: PhoneUsageWaitChoice?
    @State private var issue: String?
    @Environment(\.scenePhase) private var phase

    var waiting: BNChat? {
        guard active(), let watch = model.chat, watch.state.sessionState == .limitWait,
              watch.state.approvals.isEmpty, !watch.state.chat.hasRetry,
              let source = PhoneAgentCalls(model, values: values), watch.holdsCurrentTranscript(on: source.connection),
              let owner = PhoneMachineLink(source.id.ref.recordID, hosts: model.hosts, connection: source.connection,
                                           generation: source.id.generation),
              owner.id.epoch != nil, owner.id.commandGeneration > 0,
              let chat = owner.host.work.chats.first(where: { $0.chatID == source.id.ref.chatID }),
              chat.state == .limitWait, chat.pendingApprovals == 0 else { return nil }
        return chat
    }

    func choice(for chat: BNChat) -> PhoneUsageWaitChoice? {
        guard chat.continuesAtMs == 0, waiting == chat, let watch = model.chat,
              let record = values.recordID, let connection = model.connection(ofRecord: record) else { return nil }
        let ask = NeedsYouAsk(recordID: record, workspaceID: chat.workspaceID, chatID: chat.chatID,
                              workspace: values.workspace.name, chat: chat.title, line: "", age: "",
                              machine: values.workspace.machine, stoppedAtLimit: chat)
        // The authorized account change can advance the record before the session event arrives.
        return PhoneUsageWaitChoice.forAsk(ask, model: model) { [weak model, weak watch, active] in
            guard active(), let model, let watch, model.chat === watch, !model.chatCatchingUp,
                  model.chatRecordID == record, watch.holdsCurrentTranscript(on: connection),
                  watch.state.approvals.isEmpty, watch.state.sessionState == .limitWait else { return false }
            let current = watch.state.chat
            return current.createdMs == chat.createdMs && current.workspaceID == chat.workspaceID
                && current.chatID == chat.chatID && current.agent == chat.agent
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: R.rowGap) {
            if let chat = waiting, let record = values.recordID {
                let reason = NeedsYouLimitCard.explanation(chat, now: model.hostNow(of: record))
                    + (chat.continuesAtMs == 0 && !UsageWait.resetTooFar(chat) ? " No automatic restart is scheduled." : "")
                if let pick = choice(for: chat) {
                    Button {
                        guard phase == .active, visit == nil, waiting == chat,
                              pick.current(in: model) == pick.target else { return }
                        issue = nil
                        visit = pick
                    } label: {
                        HStack(spacing: R.gap) {
                            Text(verbatim: reason).foregroundStyle(C.amber)
                            Spacer(minLength: 0)
                            Text("Choose another account").foregroundStyle(C.accent)
                        }
                        .multilineTextAlignment(.leading)
                        .frame(minHeight: PhoneTheme.Metric.tap)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PhonePlainStyle())
                    .accessibilityLabel(Text(verbatim: reason + " Choose another account for " + pick.context))
                    .accessibilityIdentifier("chat.limit.choose")
                } else {
                    Text(verbatim: reason).foregroundStyle(C.amber)
                        .padding(.vertical, R.vertical)
                        .accessibilityIdentifier("chat.limit.status")
                }
                if let issue {
                    Text(verbatim: issue).foregroundStyle(C.soft)
                        .accessibilityIdentifier("chat.limit.issue")
                }
            }
        }
        .phoneFont(R.size)
        .padding(.horizontal, PhoneTheme.Metric.side)
        .frame(maxWidth: .infinity, alignment: .leading)
        .sheet(item: Binding(get: { visit }, set: { if $0 == nil { close() } })) { pick in
            PhoneUsageWaitPicker(pick: pick, model: model, close: close, report: {
                issue = $0
                close()
            }, doneID: "chat.limit.back")
        }
        .onChange(of: model.chat.map(ObjectIdentifier.init)) {
            issue = nil
            close()
        }
        .onChange(of: phase == .active && active()) { _, current in if !current { close() } }
        .onDisappear { close() }
    }

    private func close() {
        visit?.close()
        visit = nil
    }
}
