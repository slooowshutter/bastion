import AppKit
import SwiftUI

struct HomeWorkspaceComposer: View {
    @ObservedObject var start: HomeWorkspaceStart
    @ObservedObject var model: DashboardModel
    @ObservedObject var controller: WorkController
    @ObservedObject var settings: ChatSettings
    let close: @MainActor () -> Void
    @FocusState private var focused: Bool

    private let gap = HomeOverviewMetrics.lineGap

    var body: some View {
        let valid = start.sameTarget
        VStack(alignment: .leading, spacing: gap) {
            if !valid {
                Text("The project or Mac changed. Close this composer and check your selection.")
                Button("Close", action: close)
            } else if start.busy {
                Text(verbatim: progress).accessibilityIdentifier("home.projects.progress")
                Button("Stop", action: start.interrupt)
                    .help("Stop the remaining steps. This cannot undo work already requested.")
            } else if start.phase == .stopped {
                message(start.draft)
                Button("Close", action: close)
            } else if start.phase == .sent {
                Text("Message accepted")
            } else if let review = start.review {
                confirmation(review)
            } else {
                editor
            }
            if let issue = start.issue {
                Text(verbatim: issue).foregroundStyle(model.look.amber)
                    .accessibilityIdentifier("home.projects.messageIssue")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .task { await start.prepare() }
        .onChange(of: valid) { _, valid in if !valid { start.dismiss() } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            start.interrupt()
        }
    }

    private var progress: String {
        switch start.phase {
        case .creating: "Creating workspace…"
        case .setup: "Waiting for the workspace to be ready…"
        case .chat, .waiting: "Creating the first chat…"
        case .sending: "Sending the first message…"
        default: ""
        }
    }

    private var editor: some View {
        let choices = start.options
        let chosen = start.option.flatMap { choices.contains($0) ? $0 : nil }
        let look = model.look
        return VStack(alignment: .leading, spacing: gap) {
            Text("What should we build?").font(look.ui(HomeOverviewMetrics.nameFont, .medium))
            TextEditor(text: Binding(get: { start.draft }, set: { start.edit($0) }))
                .font(look.ui(DashboardMetrics.bodyFont))
                .scrollContentBackground(.hidden)
                .focused($focused)
                .padding(NeedsYouOwnMetrics.noteInset)
                .frame(height: NeedsYouOwnMetrics.noteMax)
                .background(look.wash, in: RoundedRectangle(cornerRadius: look.innerRadius))
                .overlay(RoundedRectangle(cornerRadius: look.innerRadius).strokeBorder(focused ? look.accent : look.hairline))
                .accessibilityLabel("First message")
                .accessibilityIdentifier("home.projects.message")
            Menu {
                ForEach(choices) { option in
                    Button { start.choose(option) } label: { Text(verbatim: option.label) }
                }
            } label: {
                Text(verbatim: chosen?.label ?? "Choose a model").lineLimit(1).truncationMode(.middle)
            }
            .accessibilityLabel("Agent and model")
            .accessibilityValue(chosen?.label ?? "Choose a model")
            .accessibilityIdentifier("home.projects.model")
            .disabled(choices.isEmpty)
            if choices.isEmpty {
                Text("No verified models yet. Refresh the list or check Agents in Settings.")
                    .foregroundStyle(look.soft)
            }
            if start.oversized {
                Text("Shorten your first message before creating the workspace.").foregroundStyle(look.amber)
            }
            DashboardFlow(spacing: gap, lineSpacing: gap) {
                Button("Review…", action: start.showReview)
                    .disabled(!start.canReview || controller.creatingFromHome != nil)
                    .accessibilityIdentifier("home.projects.reviewMessage")
                Button("Refresh models", action: start.refresh)
                Button("Cancel", action: close)
            }
        }
    }

    private func message(_ text: String) -> some View {
        ScrollView {
            Text(verbatim: text).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("home.projects.messagePreview")
        }
        .frame(height: NeedsYouOwnMetrics.noteMax)
        .background(model.look.wash, in: RoundedRectangle(cornerRadius: model.look.innerRadius))
    }

    private func confirmation(_ review: HomeWorkspaceStart.Review) -> some View {
        let project = start.choice.project
        let valid = start.options.contains(review.option)
        return VStack(alignment: .leading, spacing: gap) {
            Text(verbatim: "Create a workspace in \(project.name) on \(project.machine)?")
                .font(model.look.ui(HomeOverviewMetrics.nameFont, .medium))
            Text(verbatim: "\(start.organization) · \(review.option.label)")
                .accessibilityIdentifier("home.projects.messageTarget")
            Text("The Mac names the workspace. When it is ready, this message starts its first chat.")
            if !start.choice.repository.settings.setupCommand.isEmpty {
                if start.choice.repository.setupApproved {
                    Text("The approved setup command runs automatically. The chat can begin before it finishes.")
                } else {
                    Text("Setup waits for you in Terminal. The chat can begin before setup runs.")
                }
            }
            message(review.text)
            if !valid { Text("The model changed. Go back and choose again.").foregroundStyle(model.look.amber) }
            DashboardFlow(spacing: gap, lineSpacing: gap) {
                Button("Create and send") { start.confirm(review) }
                    .disabled(!valid || controller.creatingFromHome != nil)
                    .accessibilityIdentifier("home.projects.sendMessage")
                Button("Back") { start.back(review) }
                    .accessibilityIdentifier("home.projects.editMessage")
            }
        }
    }
}
