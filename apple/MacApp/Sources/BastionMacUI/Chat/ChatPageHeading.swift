import AppKit
import BastionKit
import SwiftUI

struct ChatPageReview: Equatable {
    let visit: UUID
    let connection: ObjectIdentifier?
    let changes: String?
    let preview: ChatChangesPreview?
    let checks: String?
    let pending: Bool
    let command: ComposerSlash.ReviewCommand?

    init(visit: UUID, connection: ObjectIdentifier?, git: BNGitState?, diff: BNWorkspaceDiff?, preview: ChatChangesPreview? = nil) {
        self.visit = visit
        self.connection = connection
        command = git.flatMap(ComposerSlash.ReviewCommand.init)
        self.preview = preview
        changes = preview?.summary ?? Self.changes(git, diff: diff)
        let request = git?.pullRequest
        if let git, git.hasPullRequest, git.prError.isEmpty, let request,
           request.number > 0, request.state == .open || request.state == .draft,
           UInt64(request.checksPassed) + UInt64(request.checksFailed) + UInt64(request.checksPending) <= UInt32.max {
            checks = ChecksDrawerModel.make(pullRequest: PullRequestInfo(request), error: "").meta
            pending = request.checksPending > 0
        } else {
            checks = nil
            pending = false
        }
    }

    private static func changes(_ git: BNGitState?, diff: BNWorkspaceDiff?) -> String? {
        // A branch count and an independently refreshed diff can describe different commits.
        let complete = diff.flatMap { !$0.cut && $0.skipped.isEmpty ? $0 : nil }
        if let git, git.hasLinesAdded && git.hasLinesRemoved {
            let lines = "+\(git.linesAdded) −\(git.linesRemoved)"
            guard let complete, complete.added == git.linesAdded, complete.removed == git.linesRemoved else { return lines }
        }
        guard let complete else { return nil }
        let count = complete.files.count
        return "+\(complete.added) −\(complete.removed) in \(count) \(count == 1 ? "file" : "files")"
    }
}

struct ChatPageSummary: Equatable {
    let chat: ShownChat
    let projectID: String
    let face: ProjectFace?
    let title: String
    let stage: String
    let agent: String
    let review: ChatPageReview?
}

extension ChatController {
    private func pageSummary(_ slot: ChatPaneSlot) -> ChatPageSummary? {
        let chat = slot.chat
        // The quiet design says all of this in the workspace panel, and the title in the tab.
        guard !Quiet.on, slot === frontSlot, shown == chat, slot.pane.list.appearanceSettings.layout == .notion,
              let selected = selection(), selected.hostID == chat.hostID, selected.workspace.workspaceID == chat.workspaceID,
              selected.workspace.state == .ready, let project = selected.project, project.projectID == selected.workspace.projectID,
              isReady(chat.hostID), let work = workHost(chat.hostID)?.work, !work.isChiefWorkspace(chat.workspaceID),
              let record = record(of: chat), record.workspaceID == chat.workspaceID, movedReason(of: chat) == nil,
              !chat.chatID.isEmpty, !chat.workspaceID.isEmpty, !chat.hostID.isEmpty, !project.projectID.isEmpty else { return nil }
        let progress = WorkspaceStages.progress(ofWorkspace: chat.workspaceID, in: work)
        let stage = progress.flatMap { $0.workspaceID == chat.workspaceID ? NeedsYouStageWords.name($0.stage) : nil } ?? ""
        let agent = [dot(of: record).label, record.model].filter { !$0.isEmpty }.joined(separator: " · ")
        return ChatPageSummary(chat: chat, projectID: project.projectID, face: ProjectFace.of(project),
                               title: record.title.isEmpty ? "New chat" : record.title, stage: stage, agent: agent,
                               review: fileReview?.chatPageReview(for: selected, includeFiles: true))
    }

    func refreshChatPage() {
        guard let slot = frontSlot else { return }
        guard let current = pageSummary(slot) else {
            slot.pane.setPage(nil)
            return
        }
        slot.pane.setPage(current, isCurrent: { [weak self, weak slot] page in
            guard let self, let slot, !self.hasSheet, !self.otherSheetIsOpen() else { return false }
            return self.pageSummary(slot) == page
        }) { [weak self] page, drawer in
            guard let self, page.review != nil else { return }
            switch drawer {
            case .changes where page.review?.changes != nil, .checks where page.review?.checks != nil:
                self.fileReview?.openDrawer(drawer)
            default: break
            }
        }
    }
}

/// Keep the facts inside the existing conversation column. A short pane gives
/// the space back to the conversation and the approval controls first.
struct ChatPageHeading: View {
    private typealias M = NotionMetrics
    let page: ChatPageSummary
    let tokens: StyleTokens
    let expanded: Bool
    let canExpand: Bool
    let previewHeight: CGFloat
    let showingFiles: Bool
    let toggle: @MainActor () -> Void
    let toggleFiles: @MainActor () -> Void
    let open: @MainActor (DrawerKind) -> Void

    static func height(_ page: ChatPageSummary, expanded: Bool) -> CGFloat {
        var height = M.headingLeading + M.factsRowGap
        guard expanded else { return height }
        let count = [page.stage.isEmpty ? nil : page.stage, page.agent, page.review?.changes, page.review?.checks].compactMap { $0 }.count
        height += CGFloat(count) * (M.factsLeading + M.factsRowGap)
        return height
    }

    var body: some View {
        VStack(alignment: .leading, spacing: M.factsRowGap) {
            Button(action: toggle) {
                HStack(spacing: M.headingCountGap) {
                    if let face = page.face {
                        Image(nsImage: ProjectIconRender.image(of: face, side: M.headingLeading))
                            .accessibilityHidden(true)
                    }
                    Text(verbatim: page.title)
                        .font(.system(size: M.headingFont, weight: .semibold))
                        .foregroundStyle(Color(tokens.text))
                        .lineLimit(1)
                    if canExpand { NotionCaret(open: expanded) }
                }
                .frame(maxWidth: .infinity, minHeight: M.headingLeading, maxHeight: M.headingLeading, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canExpand)
            .accessibilityIdentifier("chat.page.title")
            .accessibilityLabel(Text(verbatim: page.title))
            .accessibilityValue(Text(expanded ? "Expanded" : "Collapsed"))
            .help(page.title)
            if expanded {
                if !page.stage.isEmpty { fact("Status", page.stage) }
                fact("Agent", page.agent)
                if let changes = page.review?.changes {
                    HStack(spacing: M.buttonGap) {
                        link("Changes", changes, .changes, id: "chat.page.changes")
                        if previewHeight > 0 {
                            Button(action: toggleFiles) {
                                NotionCaret(open: showingFiles, size: M.caretRowSize)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("chat.page.preview")
                            .accessibilityLabel(Text("Changed files"))
                            .accessibilityValue(Text(showingFiles ? "Expanded" : "Collapsed"))
                            .help(showingFiles ? "Hide changed files" : "Preview changed files")
                        }
                    }
                    if showingFiles, let preview = page.review?.preview {
                        ChatChangesRows(preview: preview) { open(.changes) }
                            .frame(height: previewHeight)
                    }
                }
                if let checks = page.review?.checks {
                    link("Checks", checks, .checks, id: "chat.page.checks", pending: page.review?.pending == true)
                }
            }
        }
        .font(.system(size: M.rowFont))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .environment(\.notionTokens, tokens)
    }

    private func link(_ name: String, _ value: String, _ drawer: DrawerKind, id: String, pending: Bool = false) -> some View {
        Button { open(drawer) } label: {
            fact(name, value, link: true, pending: pending)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
        .accessibilityHint(Text("Open \(name)"))
    }

    private func fact(_ name: String, _ value: String, link: Bool = false, pending: Bool = false) -> some View {
        HStack(spacing: M.factsGap) {
            Text(verbatim: name).foregroundStyle(Color(tokens.faint))
                .frame(width: M.factsLabel, alignment: .leading)
            if pending { ProgressView().controlSize(.mini).accessibilityHidden(true) }
            Text(verbatim: value).foregroundStyle(Color(link ? tokens.accent : tokens.text))
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, minHeight: M.factsLeading, maxHeight: M.factsLeading, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: name + ", " + value + (pending ? ", pending" : "")))
        .help(value)
    }
}
