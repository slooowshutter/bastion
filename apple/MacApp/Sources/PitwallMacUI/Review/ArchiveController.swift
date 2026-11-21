import AppKit
import PitwallKit

// Card A35, round 3 (lead). The archive of a workspace joined to its host:
// the archive sheet of card A30a (`preview_archive`, then
// `archive_workspace` with the choices of the owner), and the group
// "Archived" of card A30b under the list of workspaces, with "Restore"
// (`restore_workspace`) and "Delete" (the sheet that asks for the name,
// then `delete_workspace`). CONTRACTS-6.md section 7 and decisions 33, 35
// to 37.
//
// Every send is a new command with a new `command_id` (`Connection.run`
// makes one for each call): a resend after a failed step must not get the
// stored error of the try before (decision 33).

@MainActor
public final class ArchiveController {
    /// The window of its sheets. Card A919: a `WorkShell`, so the dock of
    /// the fixture, which has no `AppHost`, can host them too.
    private let shell: any WorkShell

    // MARK: What the owner gives

    var selection: @MainActor () -> WorkSelection? = { nil }
    var hosts: @MainActor () -> [WorkHost] = { [] }
    public var connection: @MainActor (String) -> Connection? = { _ in nil }
    var changed: @MainActor () -> Void = {}
    var notice: @MainActor (String) -> Void = { _ in }
    /// True while a sheet of another owner is over the window.
    var otherSheetIsOpen: @MainActor () -> Bool = { false }
    /// The title of a terminal of a host, for the line "This stops …".
    var terminalTitle: @MainActor (_ hostID: String, _ terminalID: String) -> String = { _, _ in "" }
    /// Shows a workspace that was restored.
    var showWorkspace: @MainActor (_ workspaceID: String, _ hostID: String) -> Void = { _, _ in }
    /// Card A945c. The name of the record whose `Welcome.host_id` is
    /// `hostID`, as `ChatController.nameOfHostID`: for the reason of a
    /// workspace that moves or moved. `nil`: no record has it.
    var nameOfHostID: @MainActor (_ hostID: String) -> String? = { _ in nil }
    /// For the dates of the archived rows. The fixture mode pins them.
    public var now: @MainActor () -> Date = { Date() }
    public var timeZone = TimeZone.current
    public var locale = Locale.current

    // MARK: State

    struct Target: Equatable {
        var hostID: String
        var workspaceID: String
    }

    /// The archive sheet: its workspace and what it shows. `nil`: closed.
    public private(set) var sheet: ArchiveSheetModel?
    private var sheetTarget: Target?
    /// Grows with each preview: an older answer changes nothing.
    private var previews = 0
    /// The delete sheet. `nil`: closed.
    public private(set) var deleteSheet: DeleteWorkspaceModel?
    private var deleteTarget: Target?
    /// The archived workspaces whose restore or delete is on its way, and
    /// why the last one failed, by workspace ID.
    private var restoring: Set<String> = []
    private var deleting: Set<String> = []
    private var failures: [String: String] = [:]
    /// The workspaces whose archive was sent again from the bar.
    private var resending: Set<String> = []

    private var overlay: SheetOverlay?

    public init(shell: any WorkShell) {
        self.shell = shell
    }

    public var hasSheet: Bool { sheet != nil || deleteSheet != nil }

    // MARK: - Archive

    /// Why the selected workspace cannot be archived now, for the menu
    /// item. `nil`: it can.
    public var blocked: String? {
        guard let selection = selection() else { return "No workspace is open." }
        if selection.project?.kind != .git { return "A plain folder is not archived: it is your own folder." }
        switch selection.workspace.state {
        case .ready: return nil
        case .archiving: return selection.workspace.error.message.isEmpty ? "This workspace is being archived." : nil
        // Card A945c: the reason of the move, as its other buttons give it.
        case .moving, .moved: return WorkspaceHeader.movedReason(selection.workspace, nameOfHostID: nameOfHostID)
        default: return "This workspace is not ready."
        }
    }

    /// The menu item "Archive Workspace…": the sheet opens at once and
    /// fills when the host has looked at the files. For a workspace whose
    /// archive stopped at a step, the command is sent again.
    public func open() {
        guard blocked == nil, !hasSheet, !otherSheetIsOpen(), let selection = selection() else { return }
        let target = Target(hostID: selection.hostID, workspaceID: selection.workspace.workspaceID)
        if selection.workspace.state == .archiving {
            resend(target.workspaceID, onHost: target.hostID)
            return
        }
        var model = ArchiveSheetModel()
        model.workspaceName = WorkspaceHeader.title(selection.workspace)
        sheet = model
        sheetTarget = target
        preview(keeping: nil)
        changed()
    }

    /// Asks the host what the archive would not keep. `keeping`: the plan
    /// of before, whose choices stay for the entries that are still there.
    private func preview(keeping old: ArchivePlan?) {
        guard let target = sheetTarget else { return }
        previews += 1
        let mine = previews
        guard let connection = connection(target.hostID) else {
            sheet?.error = "No connection to this host. Close this, and try again when it is connected."
            return
        }
        let work = hosts().first { $0.chip.id == target.hostID }?.work
        Task {
            do {
                let preview = try await connection.previewArchive(workspaceID: target.workspaceID)
                guard mine == self.previews, self.sheetTarget == target, self.sheet != nil else { return }
                var plan = ArchivePlan(entries: preview.lost.map(LostEntry.init))
                if let old {
                    for entry in plan.entries { plan.choose(old.choice(for: entry.path), for: entry.path) }
                }
                self.sheet?.plan = plan
                self.sheet?.runningChats = preview.runningChats.map { id in work?.chats.first { $0.chatID == id }?.title ?? "" }
                self.sheet?.liveTerminals = preview.liveTerminals.map { self.terminalTitle(target.hostID, $0) }
            } catch {
                guard mine == self.previews, self.sheetTarget == target, self.sheet != nil else { return }
                // The text of the host says what stands in the way ("finish
                // or abort the git operation first").
                self.sheet?.error = "The files could not be looked at: \(Self.text(of: error)). Close this, and try again after."
            }
            self.render()
        }
    }

    func send(_ action: ArchiveSheetAction) {
        guard let target = sheetTarget, let model = sheet else { return }
        switch action {
        case .cancel:
            // A command that runs is not stopped by a click: the sheet stays
            // until the host answered.
            guard !model.isArchiving else { return }
            close()
        case .choose(let path, let choice):
            guard !model.isArchiving else { return }
            sheet?.plan?.choose(choice, for: path)
            render()
        case .archive(let choices):
            // Card A945c: no archive of a workspace that moves or moved
            // (CONTRACTS-8.md 7.12); "Archive" is off, with why.
            guard !model.isArchiving, movedReason(target) == nil else { return }
            guard let connection = connection(target.hostID) else {
                sheet?.error = "No connection to this host."
                render()
                return
            }
            sheet?.isArchiving = true
            sheet?.error = ""
            render()
            Task {
                do {
                    // A new command each time: "Archive" after a failure is
                    // a resend with a new `command_id` (decision 33).
                    try await connection.archiveWorkspace(workspaceID: target.workspaceID, choices: choices)
                    guard self.sheetTarget == target else { return }
                    self.close()
                } catch {
                    guard self.sheetTarget == target, self.sheet != nil else { return }
                    self.sheet?.isArchiving = false
                    let text = Self.text(of: error)
                    if text == Self.filesChanged {
                        // Nothing was moved. The owner sees the list of now,
                        // with his choices kept where the entry is still there.
                        self.sheet?.error = "Files changed since this list was made. Look at it again, then archive."
                        self.preview(keeping: self.sheet?.plan)
                    } else {
                        // "Archive" sends it again: an archive that stopped
                        // at a step goes on from that step.
                        self.sheet?.error = "\(text). \"Archive\" tries again."
                    }
                    self.render()
                }
            }
        }
    }

    /// The text of `archive_workspace` when a file came after the preview
    /// (CONTRACTS-6.md 7.4 step 4).
    static let filesChanged = "files changed since the preview"

    /// Card A945c. Why the workspace of `target` takes no archive: it began
    /// to move, or moved, after the sheet opened (CONTRACTS-8.md 7.12), in
    /// the words of `WorkspaceHeader.movedReason`. `nil`: neither.
    private func movedReason(_ target: Target) -> String? {
        let work = hosts().first { $0.chip.id == target.hostID }?.work
        guard let workspace = work?.workspaces.first(where: { $0.workspaceID == target.workspaceID }) else { return nil }
        return WorkspaceHeader.movedReason(workspace, nameOfHostID: nameOfHostID)
    }

    private func close() {
        sheet = nil
        sheetTarget = nil
        changed()
    }

    /// "Try again" of the bar of a workspace whose archive stopped at a
    /// step: the same command again, with a new `command_id`. The choices
    /// of the first send are the ones that count (7.1).
    public func resend(_ workspaceID: String, onHost hostID: String) {
        guard !resending.contains(workspaceID) else { return }
        guard let connection = connection(hostID) else {
            notice("The archive was not sent again: no connection to this host")
            return
        }
        resending.insert(workspaceID)
        Task {
            do {
                try await connection.archiveWorkspace(workspaceID: workspaceID, choices: [])
            } catch {
                // The bar shows the error of the step, from the host.
                self.notice("The archive stopped again: \(Self.text(of: error))")
            }
            self.resending.remove(workspaceID)
            self.changed()
        }
    }

    // MARK: - The archived group

    /// The rows of the group "Archived" of a host: its archived
    /// workspaces, the newest archive first.
    public func rows(ofHost hostID: String) -> [ArchivedRow] {
        guard let work = hosts().first(where: { $0.chip.id == hostID })?.work else { return [] }
        return work.workspaces.filter(WorkController.isArchived)
            .sorted { ($0.archivedMs, $0.workspaceID) > ($1.archivedMs, $1.workspaceID) }
            .map { workspace in
                let id = workspace.workspaceID
                let state: ArchivedRow.State
                if deleting.contains(id) {
                    state = .deleting
                } else if restoring.contains(id) || (workspace.state == .restoring && workspace.error.message.isEmpty) {
                    state = .restoring
                } else if let failure = failures[id] {
                    state = .failed(failure)
                } else if workspace.state == .restoring {
                    // A restore that stopped at a step: "Restore" goes on from it.
                    state = .failed("The restore stopped: \(workspace.error.message)")
                } else {
                    state = .archived
                }
                return ArchivedRow(
                    id: id, name: workspace.name,
                    date: ArchivedRow.dateText(archivedMs: workspace.archivedMs, now: now(), timeZone: timeZone, locale: locale), state: state)
            }
    }

    func send(_ action: ArchivedListAction, onHost hostID: String) {
        switch action {
        case .restore(let workspaceID):
            restore(workspaceID, onHost: hostID)
        case .delete(let workspaceID):
            guard !hasSheet, !otherSheetIsOpen(), !deleting.contains(workspaceID), !restoring.contains(workspaceID) else { return }
            let work = hosts().first { $0.chip.id == hostID }?.work
            guard let workspace = work?.workspaces.first(where: { $0.workspaceID == workspaceID }) else { return }
            var model = DeleteWorkspaceModel()
            model.workspaceName = workspace.name
            deleteSheet = model
            deleteTarget = Target(hostID: hostID, workspaceID: workspaceID)
            changed()
        }
    }

    /// "Restore": `restore_workspace`. The row says "Restoring…" until the
    /// host answers; a failure shows in the row, with both buttons on again.
    public func restore(_ workspaceID: String, onHost hostID: String) {
        guard !restoring.contains(workspaceID), !deleting.contains(workspaceID) else { return }
        guard let connection = connection(hostID) else {
            failures[workspaceID] = "No connection to this host"
            changed()
            return
        }
        restoring.insert(workspaceID)
        failures[workspaceID] = nil
        changed()
        Task {
            do {
                try await connection.restoreWorkspace(workspaceID: workspaceID)
                self.restoring.remove(workspaceID)
                // The work is back: the window shows it.
                self.showWorkspace(workspaceID, hostID)
            } catch {
                self.restoring.remove(workspaceID)
                self.failures[workspaceID] = Self.text(of: error)
            }
            self.changed()
        }
    }

    func send(_ action: DeleteWorkspaceAction) {
        guard let target = deleteTarget, let model = deleteSheet else { return }
        switch action {
        case .cancel:
            guard !model.isDeleting else { return }
            deleteSheet = nil
            deleteTarget = nil
            changed()
        case .delete(let name):
            guard !model.isDeleting else { return }
            guard let connection = connection(target.hostID) else {
                deleteSheet?.error = "No connection to this host."
                render()
                return
            }
            deleteSheet?.isDeleting = true
            deleteSheet?.error = ""
            deleting.insert(target.workspaceID)
            failures[target.workspaceID] = nil
            changed()
            Task {
                do {
                    try await connection.deleteWorkspace(workspaceID: target.workspaceID, name: name)
                    self.deleting.remove(target.workspaceID)
                    if self.deleteTarget == target {
                        self.deleteSheet = nil
                        self.deleteTarget = nil
                    }
                } catch {
                    self.deleting.remove(target.workspaceID)
                    let text = Self.text(of: error)
                    if self.deleteTarget == target {
                        // The sheet stays with the name: "Delete" sends it
                        // again, with a new `command_id`.
                        self.deleteSheet?.isDeleting = false
                        self.deleteSheet?.error = text
                    } else {
                        self.failures[target.workspaceID] = text
                    }
                }
                self.changed()
            }
        }
    }

    // MARK: - The shell

    /// Puts the sheet of this controller into the shell, as the state says now.
    public func render() {
        if let model = deleteSheet {
            if let view = overlay?.content as? DeleteWorkspaceSheet {
                if view.model != model { view.model = model }
            } else {
                let view = DeleteWorkspaceSheet(model: model)
                view.onAction = { [weak self] action in self?.send(action) }
                present(view, size: DeleteWorkspaceSheet.size) { [weak self] in self?.send(DeleteWorkspaceAction.cancel) }
                if let field = Self.view(in: view, withID: DeleteWorkspaceID.name) { shell.window?.makeFirstResponder(field) }
            }
        } else if var model = sheet {
            model.offReason = sheetTarget.flatMap(movedReason)
            if let view = overlay?.content as? ArchiveSheet {
                if view.model != model { view.model = model }
            } else {
                let view = ArchiveSheet(model: model)
                view.onAction = { [weak self] action in self?.send(action) }
                present(view, size: ArchiveSheet.size) { [weak self] in self?.send(ArchiveSheetAction.cancel) }
            }
        } else if overlay != nil {
            overlay = nil
            shell.setSheet(nil)
        }
    }

    private func present(_ content: NSView, size: NSSize, cancel: @escaping @MainActor () -> Void) {
        let view = SheetOverlay(content: content, size: size)
        view.onCancel = cancel
        overlay = view
        shell.setSheet(view)
        shell.window?.makeFirstResponder(view)
    }

    private static func view(in root: NSView, withID id: String) -> NSView? {
        if root.identifier?.rawValue == id { return root }
        for child in root.subviews {
            if let hit = view(in: child, withID: id) { return hit }
        }
        return nil
    }

    private static func text(of error: any Error) -> String {
        (error as? CommandError)?.message ?? "\(error)"
    }
}
