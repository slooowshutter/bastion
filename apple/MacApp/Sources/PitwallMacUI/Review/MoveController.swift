import AppKit
import PitwallKit

// Card A804. The sheet of a move joined to its two hosts (CONTRACTS-8.md
// section 9, 7.1, 7.9): it asks for the check when it opens and again when
// the owner picks an organization or a project, runs the move through
// `MoveRunner` (card A803) when the owner presses "Move", shows the bar, and
// cancels the target first. The wiring (card A806) opens it from the menu of
// the workspace header (card A805) and gives it the hosts.

/// One end of a move, as the app knows it.
public struct MoveEnd: Equatable, Sendable {
    /// The ID of the host record of the app.
    public var recordID: String
    /// Its `Welcome.host_id` (`HostRecord.firstHostID`).
    public var hostID: String
    /// Its name, for the texts.
    public var name: String

    public init(recordID: String, hostID: String, name: String) {
        self.recordID = recordID
        self.hostID = hostID
        self.name = name
    }
}

@MainActor
public final class MoveController {
    /// The connection of a host record, or `nil` when it is not connected.
    public var host: @MainActor (_ recordID: String) -> (any MoveHost)? = { _ in nil }
    /// The work of a host record: the organizations and the projects of the
    /// target, for the pickers.
    public var work: @MainActor (_ recordID: String) -> WorkState? = { _ in nil }
    /// Called after each change of `sheet`.
    public var changed: @MainActor () -> Void = {}
    /// The title of a terminal of a host record, for the line "closed". Empty:
    /// not known, and the sheet says "A terminal".
    public var terminalTitle: @MainActor (_ recordID: String, _ terminalID: String) -> String = { _, _ in "" }
    /// Shows the workspace on the target after the move.
    public var showWorkspace: @MainActor (_ workspaceID: String, _ recordID: String) -> Void = { _, _ in }

    /// The sheet, or `nil` when it is closed.
    public private(set) var sheet: MoveSheetModel?

    private let runner: MoveRunner
    private var workspaceID = ""
    private var source = MoveEnd(recordID: "", hostID: "", name: "")
    private var target = MoveEnd(recordID: "", hostID: "", name: "")
    /// Grows with each check and each open: an older answer changes nothing
    /// (as `ArchiveController.preview` does).
    private var checks = 0
    private var session = 0
    /// A cancel runs: the progress of the move that it stops changes nothing.
    private var cancelling = false

    /// `runner`: the one runner of the app (one move at a time, 9).
    public init(runner: MoveRunner) {
        self.runner = runner
    }

    /// Opens the sheet for `workspaceID` of `source`, to `target`, and asks
    /// for the check (`MoveRunner.check`) with the default organization of
    /// `MoveSheetModel.defaultOrganization` and no project. A sheet that is
    /// open already stays as it is. A host that is not connected: the sheet
    /// shows `failed` with "No connection to <name>.".
    public func open(workspaceID: String, workspaceName: String, source: MoveEnd, target: MoveEnd) {
        guard sheet == nil else { return }
        session += 1
        checks += 1
        cancelling = false
        self.workspaceID = workspaceID
        self.source = source
        self.target = target
        var model = MoveSheetModel()
        model.workspaceName = workspaceName
        model.sourceName = source.name
        model.targetName = target.name
        sheet = model
        guard let from = host(source.recordID) else { return fail("No connection to \(source.name).") }
        guard let to = host(target.recordID) else { return fail("No connection to \(target.name).") }
        refreshWork()
        changed()
        let mine = checks
        let live = session
        Task {
            do {
                // The head of the preview names the organization of the
                // source, which the first check of the target needs (8.2):
                // the runner's check reuses this preview.
                let preview = try await from.previewMove(workspaceID: workspaceID)
                guard mine == self.checks, live == self.session, self.sheet != nil else { return }
                let chosen = MoveSheetModel.defaultOrganization(for: preview.head, in: self.sheet?.organizations ?? []) ?? ""
                self.sheet?.organizationID = chosen
                let answer = try await self.runner.check(
                    workspaceID: workspaceID, organizationID: chosen, projectID: "", source: PreviewedSource(preview: preview, host: from),
                    target: to)
                self.apply(answer, mine, live)
            } catch {
                self.fail(Self.checkText(error), mine, live)
            }
        }
    }

    /// The actions of the view: a box changes `checkedShared` (only for an
    /// enabled row); a pick of an organization or a project changes the
    /// model and asks for the check again with it (an older answer changes
    /// nothing); "Move" runs `MoveRunner.move` with a `MovePlan` of the
    /// checked folders, the organization and the project, and follows its
    /// progress; "Cancel" during the move runs `MoveRunner.cancel` (the
    /// target first, 7.9) while `canCancel`, else closes the sheet.
    public func send(_ action: MoveSheetAction) {
        guard let model = sheet else { return }
        let choosing = model.phase == .looking || model.phase == .ready
        switch action {
        case .toggleShared(let path):
            guard choosing, model.sharedRows.first(where: { $0.id == path })?.enabled == true else { return }
            if model.checkedShared.contains(path) {
                sheet?.checkedShared.remove(path)
            } else {
                sheet?.checkedShared.insert(path)
            }
            changed()
        case .pickOrganization(let id):
            guard choosing, model.organizations.contains(where: { $0.organizationID == id }), id != model.organizationID else { return }
            sheet?.organizationID = id
            look()
        case .pickProject(let id):
            guard choosing, model.projects.contains(where: { $0.projectID == id }), id != model.projectID else { return }
            sheet?.projectID = id
            look()
        case .move:
            // "Try again" for a prepared source: go on from where it stands.
            if model.isPrepared { startMove(model, goingOn: true) } else if model.canMove { startMove(model, goingOn: false) }
        case .cancel:
            if model.phase == .moving || model.isPrepared {
                if model.canCancel { cancelMove(model) }
            } else {
                close()
            }
        case .close:
            close()
        }
    }

    /// Closes the sheet. A move that runs goes on; its row shows the bar
    /// (card A805).
    public func close() {
        guard sheet != nil else { return }
        // Its checks end with it: an answer that comes later finds no sheet.
        checks += 1
        sheet = nil
        changed()
    }

    // MARK: The check

    /// The organizations and the projects of kind `GIT` of the target.
    private func refreshWork() {
        let state = work(target.recordID)
        sheet?.organizations = state?.organizations ?? []
        sheet?.projects = (state?.projects ?? []).filter { $0.kind == .git }
    }

    /// A new check with the picks of the sheet. Each is a new command: a
    /// resend never gets an old stored error.
    private func look() {
        guard let from = host(source.recordID) else { return fail("No connection to \(source.name).") }
        guard let to = host(target.recordID) else { return fail("No connection to \(target.name).") }
        checks += 1
        let mine = checks
        let live = session
        let id = workspaceID
        let organizationID = sheet?.organizationID ?? ""
        let projectID = sheet?.projectID ?? ""
        sheet?.phase = .looking
        changed()
        Task {
            do {
                let answer = try await self.runner.check(
                    workspaceID: id, organizationID: organizationID, projectID: projectID, source: from, target: to)
                self.apply(answer, mine, live)
            } catch {
                self.fail(Self.checkText(error), mine, live)
            }
        }
    }

    private func apply(_ answer: MoveCheck, _ mine: Int, _ live: Int) {
        guard mine == checks, live == session, sheet != nil else { return }
        var answer = answer
        // The host names its chats by ID; the sheet shows their titles.
        let chats = work(source.recordID)?.chats ?? []
        answer.preview.runningChats = titles(answer.preview.runningChats, chats)
        answer.preview.queuedChats = titles(answer.preview.queuedChats, chats)
        answer.preview.newSessionChats = titles(answer.preview.newSessionChats, chats)
        answer.preview.liveTerminals = answer.preview.liveTerminals.map { terminalTitle(source.recordID, $0) }
        sheet?.check = answer
        // A folder that left the list has no box to keep.
        sheet?.checkedShared.formIntersection(answer.preview.shared.map(\.path))
        refreshWork()
        sheet?.phase = .ready
        sheet?.error = ""
        changed()
    }

    /// Chat IDs as titles; one that the app does not know reads "" ("New chat").
    private func titles(_ ids: [String], _ chats: [PWChat]) -> [String] {
        ids.map { id in chats.first { $0.chatID == id }?.title ?? "" }
    }

    private func fail(_ text: String, _ mine: Int? = nil, _ live: Int? = nil) {
        if let mine, let live, mine != checks || live != session { return }
        guard sheet != nil else { return }
        sheet?.phase = .failed
        sheet?.error = text
        changed()
    }

    // MARK: The move

    private func startMove(_ model: MoveSheetModel, goingOn: Bool) {
        guard let from = host(source.recordID) else { return fail("No connection to \(source.name).") }
        guard let to = host(target.recordID) else { return fail("No connection to \(target.name).") }
        let shared = (model.check?.preview.shared ?? []).map(\.path).filter { model.checkedShared.contains($0) }
        let plan = MovePlan(
            workspaceID: workspaceID, targetHostID: target.hostID, targetName: target.name, includeShared: shared,
            organizationID: model.organizationID, projectID: model.projectID)
        checks += 1
        cancelling = false
        sheet?.phase = .moving
        if !goingOn { sheet?.progress = nil }
        sheet?.error = ""
        changed()
        let live = session
        let id = workspaceID
        let end = target
        // The chunks never pass here: only `MoveProgress` does, in order.
        let (progress, updates) = AsyncStream<MoveProgress>.makeStream()
        let follower = Task {
            for await update in progress { self.follow(update, live) }
        }
        Task {
            do {
                let outcome =
                    goingOn
                    ? try await self.runner.goOn(plan, source: from, target: to) { updates.yield($0) }
                    : try await self.runner.move(plan, source: from, target: to) { updates.yield($0) }
                updates.finish()
                await follower.value
                self.finished(outcome, id, end, live)
            } catch {
                updates.finish()
                await follower.value
                self.stopped(error, live)
            }
        }
    }

    private func follow(_ update: MoveProgress, _ live: Int) {
        guard live == session, sheet?.phase == .moving, !cancelling else { return }
        sheet?.progress = update
        changed()
    }

    private func finished(_ outcome: MoveOutcome, _ id: String, _ end: MoveEnd, _ live: Int) {
        switch outcome {
        case .moved:
            if live == session, sheet != nil {
                sheet?.phase = .done
                sheet?.progress = nil
                changed()
            }
            showWorkspace(id, end.recordID)
        case .cancelled:
            if live == session { close() }
        }
    }

    /// A move that ended with an error. A cancel ends the run with
    /// `CancellationError`: the cancel itself says what comes next.
    private func stopped(_ error: any Error, _ live: Int) {
        guard live == session, sheet != nil, !cancelling, !(error is CancellationError) else { return }
        // The prepare answered: the source is in Moving. Whatever stopped the
        // move, the owner cancels it or tries again (7.9).
        if let moveID = sheet?.progress?.moveID, !moveID.isEmpty {
            if case MoveRunnerError.lacks(let lacks) = error { sheet?.check?.status.lacks = lacks }
            let name = sheet?.workspaceName ?? ""
            sheet?.phase = .failed
            let text = Self.text(of: error)
            sheet?.error = "\(text.prefix(1).uppercased() + text.dropFirst()). \(name) stays in Moving until you cancel the move or try again."
            changed()
            return
        }
        switch error {
        case MoveRunnerError.lacks(let lacks):
            // The check of the move found what the sheet did not: it shows
            // it, and "Move" is off until it is gone.
            sheet?.check?.status.lacks = lacks
            sheet?.phase = .ready
        case MoveRunnerError.queued(let chats):
            sheet?.check?.preview.queuedChats = titles(chats, work(source.recordID)?.chats ?? [])
            sheet?.phase = .ready
        default:
            sheet?.phase = .failed
            sheet?.error = "The move stopped: \(Self.text(of: error))"
        }
        sheet?.progress = nil
        changed()
    }

    private func cancelMove(_ model: MoveSheetModel) {
        guard let from = host(source.recordID) else { return fail("No connection to \(source.name).") }
        cancelling = true
        let shown = model.progress ?? MoveProgress(moveID: "", phase: .checking, sent: 0, total: 0)
        sheet?.phase = .moving
        sheet?.error = ""
        sheet?.progress = MoveProgress(moveID: shown.moveID, phase: .cancelling, sent: shown.sent, total: shown.total)
        changed()
        let live = session
        let id = workspaceID
        let end = target
        let to = host(target.recordID)
        Task {
            do {
                let outcome = try await self.runner.cancel(
                    moveID: shown.moveID, workspaceID: id, source: from, target: to, targetName: end.name)
                self.cancelling = false
                self.finished(outcome, id, end, live)
            } catch {
                self.cancelling = false
                guard live == self.session, self.sheet != nil else { return }
                // The move is still there: the owner cancels again or tries again.
                self.sheet?.phase = .failed
                self.sheet?.progress = shown
                self.sheet?.error = Self.text(of: error)
                self.changed()
            }
        }
    }

    private static func checkText(_ error: any Error) -> String {
        "The move could not be looked at: \(text(of: error)). Close this, and try again after."
    }

    private static func text(of error: any Error) -> String {
        switch error {
        case let error as CommandError: return error.message
        case MoveRunnerError.busy: return "Another move runs in this app."
        case MoveRunnerError.unreachable(let text): return text
        case MoveRunnerError.shortFile: return "The old copy gave less than the package says it holds."
        case MoveRunnerError.notReady: return "The target did not finish the workspace."
        default: return "\(error)"
        }
    }
}

/// The source of the first check: the preview that the controller has
/// already (it needs its head for the default organization), and the real
/// host for everything else.
private struct PreviewedSource: MoveHost {
    let preview: PWMovePreview
    let host: any MoveHost

    func previewMove(workspaceID: String) async throws -> PWMovePreview { preview }
    func moveOutPrepare(workspaceID: String, targetHostID: String, includeShared: [String], fullBundle: Bool) async throws -> PWMoveManifest {
        try await host.moveOutPrepare(workspaceID: workspaceID, targetHostID: targetHostID, includeShared: includeShared, fullBundle: fullBundle)
    }
    func moveRead(moveID: String, file: String, offset: UInt64) async throws -> PWMoveChunk {
        try await host.moveRead(moveID: moveID, file: file, offset: offset)
    }
    func moveOutFinish(moveID: String) async throws -> PWWorkspace { try await host.moveOutFinish(moveID: moveID) }
    func moveCancel(moveID: String) async throws { try await host.moveCancel(moveID: moveID) }
    func moveInBegin(manifest: PWMoveManifest, organizationID: String, projectID: String, checkOnly: Bool) async throws -> PWMoveInStatus {
        try await host.moveInBegin(manifest: manifest, organizationID: organizationID, projectID: projectID, checkOnly: checkOnly)
    }
    func moveWrite(moveID: String, file: String, offset: UInt64, data: Data) async throws -> PWMoveWritten {
        try await host.moveWrite(moveID: moveID, file: file, offset: offset, data: data)
    }
    func moveInFinish(moveID: String) async throws -> PWWorkspace { try await host.moveInFinish(moveID: moveID) }
}
