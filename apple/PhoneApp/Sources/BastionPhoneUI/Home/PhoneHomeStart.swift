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

    var draftDestination: String? {
        guard start.phase == .editing, !start.draft.isEmpty, let target = start.target else { return nil }
        let projects = start.projects
        guard projects.contains(target) else { return nil }
        return start.projectLabel(target, in: projects)
    }

    var body: some View {
        let hasDraft = !start.draft.isEmpty
        let destination = draftDestination
        let reason = destination == nil ? unavailable : nil
        let title = hasDraft ? "Continue workspace draft" : reason ?? "What should we build?"
        Button(action: compose) {
            HStack(spacing: H.gap) {
                Image(systemName: "square.and.pencil")
                    .foregroundStyle(C.accent)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: PhoneTheme.Workspaces.rowLineGap) {
                    Text(verbatim: title)
                        .phoneFont(H.rowSize, .medium)
                        .foregroundStyle(hasDraft ? C.text : C.soft)
                    if let destination {
                        Text(verbatim: destination)
                            .phoneFont(H.detailSize)
                            .foregroundStyle(C.soft)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(idealWidth: 0, maxWidth: .infinity, alignment: .leading)
                    }
                }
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
        .accessibilityLabel(Text(verbatim: title))
        .accessibilityValue(Text(verbatim: destination ?? ""))
        .accessibilityHint(reason ?? "Choose a project and Mac, then review your first message.")
        .accessibilityIdentifier("home.start")
    }
}
