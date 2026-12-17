import BastionKit
import SwiftUI

struct DashboardClaudeMode: View {
    @ObservedObject var usage: DashboardUsage
    let visit: DashboardUsage.ModeVisit
    let look: DashboardLook

    var body: some View {
        let target = visit.target
        let policy = target.policy
        let scope = "\(policy.owner.name) on \(target.machine)"
        let id = "\(DashboardUsageID.account(policy.account.name)).mode"
        let editor = usage.modeEditor
        let reviewed = usage.modeReview == visit
        let mode = reviewed ? editor.mode(for: target) : nil
        VStack(alignment: .leading, spacing: 8) {
            Button {
                Task { await usage.editMode(nil, from: visit) }
            } label: {
                Text(mode == nil ? "Check new chat setting" : "Check again")
                    .foregroundStyle(look.accent)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Check new Claude chat setting for \(scope)")
            .accessibilityIdentifier("\(id).check")

            if editor.busy && reviewed {
                Text("Checking \(scope)…")
                    .foregroundStyle(look.body)
                    .accessibilityIdentifier("\(id).busy")
            } else if let mode {
                let automatic = mode == .mostRoom
                Text("New chats in \(scope) · \(automatic ? "Automatic" : "Account order")")
                    .foregroundStyle(look.strong)
                    .accessibilityIdentifier("\(id).current")
                Text(verbatim: "Account order tries the first account with room. Automatic picks the account with the "
                     + "most room in its five-hour window, skipping known limits. Ties or no fresh readings use account "
                     + "order. Choosing a first account restores that order. Switching at a limit is separate.")
                    .font(look.ui(DashboardMetrics.smallFont))
                    .foregroundStyle(look.body)
                let action = automatic ? "Use account order" : "Use Automatic"
                Button {
                    Task { await usage.editMode(automatic ? .ordered : .mostRoom, from: visit) }
                } label: {
                    Text(verbatim: action)
                }
                .controlSize(.small)
                .accessibilityLabel("\(action) for new Claude chats in \(scope)")
                .accessibilityIdentifier("\(id).\(automatic ? "ordered" : "automatic")")
            }
            if reviewed, !editor.busy, let message = editor.message(for: target) {
                Text(verbatim: message)
                    .foregroundStyle(look.strong)
                    .accessibilityIdentifier("\(id).message")
                    .onAppear { AccessibilityNotification.Announcement(message).post() }
            }
        }
        .disabled(editor.busy || usage.orderChange.busy || usage.orderChange.prepared || usage.move.pending != nil)
    }
}
