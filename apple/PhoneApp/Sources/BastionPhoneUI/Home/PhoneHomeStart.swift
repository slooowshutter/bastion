import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias M = PhoneTheme.Metric
private typealias H = PhoneTheme.Home

/// Expanding into a sheet leaves the Dashboard scrollable even on a small phone.
struct PhoneHomeStart: View {
    let start: PhoneWorkspaceStart
    let compose: @MainActor () -> Void

    var unavailable: String? {
        guard start.projects.isEmpty else { return nil }
        if start.model.hosts.contains(where: { $0.state == .ready && $0.row == nil && !$0.catchingUp }) {
            return "No Git project available"
        }
        return "Connect a Mac to start"
    }

    var body: some View {
        let hasDraft = !start.draft.isEmpty
        let reason = unavailable
        let title = hasDraft ? "Continue workspace draft" : reason ?? "What should we build?"
        Button(action: compose) {
            HStack(spacing: H.gap) {
                Image(systemName: "square.and.pencil")
                    .foregroundStyle(C.accent)
                    .accessibilityHidden(true)
                Text(verbatim: title)
                    .phoneFont(H.rowSize, .medium)
                    .foregroundStyle(hasDraft ? C.text : C.soft)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up")
                    .foregroundStyle(C.mute)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, H.gap)
            .frame(maxWidth: .infinity, minHeight: M.tap)
            .background(RoundedRectangle(cornerRadius: M.cardRadius).fill(C.sunk))
            .contentShape(Rectangle())
        }
        .buttonStyle(PhonePlainStyle())
        .disabled(start.busy || (reason != nil && !hasDraft))
        .accessibilityHint(reason ?? "Choose a project and Mac, then review your first message.")
        .accessibilityIdentifier("home.start")
        .padding(.horizontal, M.side)
        .padding(.vertical, PhoneTheme.NewWorkspace.footGap)
    }
}
