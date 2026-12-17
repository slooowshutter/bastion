import BastionKit
import SwiftUI

struct DashboardUsageWait: View {
    @ObservedObject var usage: DashboardUsage
    let waiting: DashboardUsage.Waiting
    let look: DashboardLook
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: DashboardMetrics.gap) {
            Text("Continue at the reset")
                .font(look.ui(DashboardMetrics.blockTitleFont, .medium))
                .foregroundStyle(look.strong)
            if let message = usage.move.message {
                Text(verbatim: message)
                    .foregroundStyle(look.strong)
                    .accessibilityIdentifier("usage-wait-move-result")
            }
            if let rows = waiting.rows, !rows.isEmpty {
                Text(verbatim: "On \(waiting.machine), chats with automatic restart can resume work while you’re away. Oldest activity first.")
                let order = rows.map(\.policy.id)
                let source = usage.moveSource(checkCover: false)
                ForEach(rows, id: \.policy.id) { target in
                    Rectangle().fill(look.line).frame(height: 0.5)
                    WaitRow(usage: usage, target: target, look: look, locale: locale, order: order,
                            choices: source?.choices(target) ?? [])
                }
                .id(order)
                if let explanation = UsageWait.restartExplanation(rows.map(\.policy)) {
                    Text(verbatim: explanation)
                        .accessibilityIdentifier("usage.wait.explanation")
                }
            } else {
                Text(verbatim: waiting.summary)
            }
        }
        .font(look.ui(DashboardMetrics.bodyFont))
        .foregroundStyle(look.soft)
        .fixedSize(horizontal: false, vertical: true)
        .padding(DashboardUsageMetrics.pad)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dashboardCard(look)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("usage-waiting")
        .onDisappear { usage.move.clear() }
    }
}

private struct WaitRow: View {
    let usage: DashboardUsage
    let target: UsageWaitAction.Target
    let look: DashboardLook
    let locale: Locale
    let order: [String]
    let choices: [DashboardUsageMove.Choice]
    @State private var restart = UsageWaitAction()

    var body: some View {
        let chat = target.policy
        let move = usage.move
        DashboardUsageSwitch(
            target: target, look: look, title: chat.title,
            switchLabel: "Automatically restart \(chat.title) in \(chat.workspace) on \(target.machine) after a limit",
            identifier: "usage-wait-switch-\(chat.id)", enabled: chat.canChangeRestart && move.pending == nil,
            resolve: { usage.wait(id: chat.id, order: order) },
            notice: { chat.restartNotice(now: usage.usage()?.now() ?? usage.data.now,
                                         timeZone: usage.data.timeZone, locale: locale) },
            restartHeld: chat.resetTooFar, action: restart
        ) {
            Text(verbatim: [chat.workspace, chat.agent, chat.account].filter { !$0.isEmpty }.joined(separator: " · "))
            Text(verbatim: chat.detail(now: usage.data.now, timeZone: usage.data.timeZone, locale: locale))
                .monospacedDigit()
                .foregroundStyle(look.body)
        }
        if let request = move.pending {
            if request.choice.target.chat.chatID == chat.id { confirmation(request) }
        } else {
            ForEach(choices, id: \.account) { choice in
                Button {
                    move.choose(choice, restart: restart, in: usage)
                } label: {
                    Text(verbatim: "Continue on account \(choice.account)").fixedSize(horizontal: false, vertical: true)
                }
                .disabled(restart.busy || restart.prepared)
                .accessibilityLabel(Text(verbatim: "Continue \(chat.title) in \(chat.workspace) on Claude account \(choice.account)"))
                .accessibilityIdentifier("usage-wait-move-\(chat.id)-\(choice.account)")
            }
        }
    }

    @ViewBuilder private func confirmation(_ request: DashboardUsageMove.Pending) -> some View {
        let move = usage.move
        switch move.phase {
        case .asking:
            Text(verbatim: request.choice.confirmation)
                .foregroundStyle(look.strong)
                .accessibilityIdentifier("usage-wait-move-question")
            ViewThatFits(in: .horizontal) {
                HStack { actions(request) }.fixedSize()
                VStack(alignment: .leading) { actions(request) }
            }
        case .checking: Text("Checking availability…")
        case .changing: Text("Changing account…")
        case .waiting:
            Text("Waiting for the Mac to show the account change. No retry has been sent.")
            Button("Stop waiting for confirmation") { move.cancel(request) }
        case .retrying: Text("Retrying the stopped turn…")
        }
    }

    @ViewBuilder private func actions(_ request: DashboardUsageMove.Pending) -> some View {
        Button("Keep waiting", role: .cancel) { usage.move.cancel(request) }
            .keyboardShortcut(.cancelAction)
            .accessibilityIdentifier("usage-wait-move-cancel")
        Button("Continue") { Task { await usage.move.confirm(request, in: usage) } }
            .accessibilityIdentifier("usage-wait-move-confirm")
    }
}
