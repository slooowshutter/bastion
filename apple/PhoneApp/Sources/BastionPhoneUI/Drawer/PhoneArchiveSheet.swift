import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias M = PhoneTheme.Metric
private typealias H = PhoneTheme.Home

struct PhoneArchiveSheet: View {
    /// Nil opens the list of every host's archives.
    let target: PhoneArchiveTarget?
    let actions: PhoneArchiveActions
    var completed: (@MainActor (PhoneArchiveTarget, PhoneArchiveConnection) -> Void)?
    var restoring: PhoneArchiveTarget?

    @Environment(\.dismiss) private var dismiss
    @State private var flow = PhoneArchiveFlow()
    @State private var confirmation: Confirmation?
    @State private var check: Task<Void, Never>?

    private func cancelReview() {
        guard !flow.busy else { return }
        flow.cancel()
        check?.cancel()
        check = nil
    }

    private enum Confirmation {
        case archive(PhoneArchiveReview)
        case restore(PhoneArchiveTarget)

        @MainActor func title(_ actions: PhoneArchiveActions) -> String {
            let item: PhoneArchiveTarget
            let verb: String
            switch self {
            case .archive(let review): (verb, item) = ("Archive", review.target)
            case .restore(let saved): (verb, item) = ("Restore", saved)
            }
            return "\(verb) “\(item.name)” on \(actions.machine(item.id.recordID, named: item.machine))?"
        }
    }

    var body: some View {
        VStack(spacing: H.gap) {
            HStack(spacing: H.gap) {
                title(target == nil ? "Archived" : "Archive workspace")
                Spacer(minLength: 0)
                Button(target != nil && !finished ? "Cancel" : "Done") {
                    guard !flow.busy else { return }
                    cancelReview()
                    dismiss()
                }
                .phoneFont(H.rowSize, .semibold)
                .foregroundStyle(C.accent)
                .frame(minHeight: M.tap)
                .disabled(flow.busy)
                .accessibilityIdentifier("archive.close")
            }
            .padding(.top, M.side)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: H.gap) {
                    if let message = flow.message {
                        line(message, color: C.del).accessibilityIdentifier("archive.error")
                    }
                    if let target { archive(target) } else { archived }
                    if flow.busy {
                        line("Waiting for the Mac to confirm. If it goes offline, check the workspace on that Mac before trying again.")
                    }
                }
                .padding(.bottom, H.sectionTop)
            }
        }
        .padding(.horizontal, M.side)
        .background(C.bg.ignoresSafeArea())
        .buttonStyle(PhonePlainStyle())
        .presentationDetents([.large])
        .presentationBackground(C.bg)
        .interactiveDismissDisabled(flow.busy)
        .task {
            if let target { await flow.preview(target, actions: actions) }
        }
        .onDisappear { cancelReview() }
        .alert(
            confirmation?.title(actions) ?? "",
            isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }),
            presenting: confirmation
        ) { intent in
            switch intent {
            case .archive(let review):
                Button("Archive workspace", role: .destructive) {
                    check = Task { await flow.confirm(review, actions: actions, completed: completed) }
                }
            case .restore(let item):
                Button("Restore") { Task { await flow.restore(item, actions: actions) } }
            }
            Button("Cancel", role: .cancel) {}
        } message: { intent in
            switch intent {
            case .archive(let review):
                Text(verbatim: archiveMessage(review))
            case .restore(let item):
                Text(verbatim: "\(item.project) · \(item.branch)\nChanges return unstaged. Approved setup commands can run again.")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(target == nil ? "sheet.archived" : "sheet.archive")
    }

    private var finished: Bool {
        switch flow.step {
        case .archived, .restored: true
        default: false
        }
    }

    @ViewBuilder private func archive(_ item: PhoneArchiveTarget) -> some View {
        workspace(item)
        switch flow.step {
        case .reading: ProgressView("Checking files on \(item.machine)…")
        case .review(let review): preview(review)
        case .checking: ProgressView("Checking the preview again…")
        case .archiving: ProgressView("Archiving on \(item.machine)…")
        case .archived(let saved):
            if completed == nil {
                line("Workspace archived. You can also restore it later from Archived in the drawer.")
                action("Undo archive", id: "archive.undo") { confirmation = .restore(saved) }
            }
        case .restoring: ProgressView("Restoring on \(item.machine)…")
        case .restored: line("Workspace restored. It’s back in the drawer.")
        case .idle:
            if flow.message != nil {
                action("Try again", id: "archive.retry") { Task { await flow.preview(item, actions: actions) } }
            }
        case .cancelled: EmptyView()
        }
    }

    private func stops(_ review: PhoneArchiveReview) -> (chats: [String], terminals: [String]) {
        let host = actions.hosts().first { $0.id == review.target.id.recordID }
        let chats = review.preview.runningChats.map { id in
            let chat = host?.work.chats.first { $0.workspaceID == review.target.id.workspaceID && $0.chatID == id }
            let name = chat?.title ?? ""
            return name.isEmpty ? id : name
        }
        let terminals = review.preview.liveTerminals.map { id in
            let tab = host?.host.terminals.first { $0.workspaceID == review.target.id.workspaceID && $0.id == id }
            return [tab?.name, tab?.title].compactMap { $0 }.first { !$0.isEmpty } ?? id
        }
        return (chats, terminals)
    }

    private func archiveMessage(_ review: PhoneArchiveReview) -> String {
        let names = stops(review)
        var lines = ["\(review.target.project) · \(review.target.branch)", review.plan.summary]
        if !names.chats.isEmpty { lines.append("Stops " + names.chats.joined(separator: ", ")) }
        if !names.terminals.isEmpty { lines.append("Closes " + names.terminals.joined(separator: ", ")) }
        lines.append("Writes from outside processes during archive can be lost.")
        return lines.joined(separator: "\n")
    }

    @ViewBuilder private func preview(_ review: PhoneArchiveReview) -> some View {
        line("Archiving stops chats, ends pending approvals and closes terminals. It saves a checkpoint and removes the working folder. The branch and chats stay.")
            .accessibilityIdentifier("archive.review")
        line("Stop any outside processes first. Changes they write during archiving can be lost.", color: C.amber)
        let names = stops(review)
        if !names.chats.isEmpty {
            title("Chats that will stop")
            line(names.chats.joined(separator: "\n")).accessibilityIdentifier("archive.chats")
        }
        if !names.terminals.isEmpty {
            title("Terminals that will close")
            line(names.terminals.joined(separator: "\n")).accessibilityIdentifier("archive.terminals")
        }
        if !review.plan.entries.isEmpty {
            title("Files outside the checkpoint")
            line("Keep saves these files with the archive. Moving to a shared folder moves the entire top folder to the main project.")
            ForEach(review.plan.entries) { entry in
                VStack(alignment: .leading, spacing: H.gap) {
                    Text(verbatim: ArchivePlan.name(of: entry)).phoneFont(H.rowSize, .medium, mono: true).foregroundStyle(C.text)
                    let reason = entry.path == ArchivePlan.restPath ? "Always kept" : entry.reason.text
                    line(reason + " · " + ArchivePlan.bytesText(entry.bytes))
                    if review.canMove(entry.path) {
                        Menu {
                            ForEach([LostChoice.keep, .moveToShared], id: \.rawValue) { choice in
                                Button(choice.title) { flow.choose(choice, for: entry.path) }
                            }
                        } label: {
                            Label(review.plan.choice(for: entry.path).title, systemImage: "chevron.up.chevron.down")
                                .phoneFont(H.rowSize, .medium)
                                .foregroundStyle(C.accent)
                                .frame(minHeight: M.tap)
                                .contentShape(Rectangle())
                        }
                        .menuStyle(.button)
                        .accessibilityHint("Changes how this file is kept")
                    } else {
                        line(LostChoice.keep.title, color: C.text)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(M.cardInside)
                .background(RoundedRectangle(cornerRadius: M.cardRadius).fill(C.surface))
            }
        }
        line(review.plan.summary, color: C.text)
        if let reason = unavailable(review) {
            line(reason, color: C.amber)
        } else {
            action("Archive…", id: "archive.confirm") { confirmation = .archive(review) }
        }
    }

    private func unavailable(_ review: PhoneArchiveReview) -> String? {
        do {
            let current = try actions.current(review.target)
            return current.id == review.connectionID ? nil : "The connection changed. Close this and start again."
        } catch {
            return PhoneCreateError.of(error, host: review.target.machine).message
        }
    }

    @ViewBuilder private var archived: some View {
        let hosts = actions.hosts()
        if hosts.isEmpty { line("Pair a Mac to see its archived workspaces.") }
        if case .restored(let item) = flow.step {
            line("Restored \(item.name) on \(actions.machine(item.id.recordID, named: item.machine)).", color: C.add)
        }
        ForEach(hosts) { host in
            let rows = PhoneArchiveTarget.archived(on: host)
            let now = actions.hostNow(host.id)
            let connected = PhoneMachineRow.link(of: host) == .connected && !host.catchingUp
            title(actions.machine(host.id, named: host.record.name))
            if !connected { line("Waiting for this Mac to connect and finish syncing.", color: C.amber) }
            if rows.isEmpty && connected { line("No archived workspaces.") }
            ForEach(rows) { item in
                let space = host.work.workspaces.first { $0.workspaceID == item.id.workspaceID }
                let project = host.work.projects.first { $0.projectID == item.projectID && !item.projectID.isEmpty }
                let failure = space?.error.message ?? ""
                VStack(alignment: .leading, spacing: H.gap) {
                    HStack(spacing: H.gap) {
                        PhoneProjectBadge(face: ProjectFace.of(project), size: PhoneTheme.Drawer.project)
                            .saturation(0)
                        VStack(alignment: .leading, spacing: H.gap) {
                            workspace(item)
                            if let detail = item.subtitle(on: host, now: now) { line(detail) }
                        }
                    }
                    if !failure.isEmpty { line(failure, color: C.del) }
                    if restoring == item || flow.step == .restoring(item) || (space?.state == .restoring && failure.isEmpty) {
                        ProgressView("Restoring…")
                    } else if connected && flow.step != .restored(item) {
                        action("Restore…", id: "archive.restore.\(host.id).\(item.id.workspaceID)") { confirmation = .restore(item) }
                            .disabled(flow.busy)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(M.cardInside)
                .background(RoundedRectangle(cornerRadius: M.cardRadius).fill(C.surface))
            }
        }
    }

    @ViewBuilder private func workspace(_ item: PhoneArchiveTarget) -> some View {
        Text(verbatim: item.name).phoneFont(H.sectionSize, .semibold).foregroundStyle(C.text)
        let machine = target == nil ? "" : actions.machine(item.id.recordID, named: item.machine)
        line([machine, item.project, item.branch].filter { !$0.isEmpty }.joined(separator: " · "))
    }

    private func title(_ text: String) -> some View {
        Text(verbatim: text).phoneFont(H.sectionSize, .semibold).foregroundStyle(C.text).accessibilityAddTraits(.isHeader)
    }

    private func line(_ text: String, color: Color = C.soft) -> some View {
        Text(verbatim: text).phoneFont(H.rowSize).foregroundStyle(color).fixedSize(horizontal: false, vertical: true)
    }

    private func action(_ text: String, id: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Text(text)
                .phoneFont(H.rowSize, .medium)
                .foregroundStyle(C.onText)
                .frame(maxWidth: .infinity, minHeight: M.tap)
                .background(RoundedRectangle(cornerRadius: M.cardRadius).fill(C.text))
                .contentShape(Rectangle())
        }
        .accessibilityIdentifier(id)
    }
}
