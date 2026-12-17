import AppKit
import BastionKit

// Fix wave "mac" (25 Nov 2026): part 8's wiring of the move, out of
// `AppModel.swift` as it was (card A806). The state it keeps is
// `AppModel`'s; the move sheet is `MoveController`.

// MARK: - Part 8 (card A806)

/// What the app knows of each of its hosts for a move (CONTRACTS-8.md
/// section 9, 3.4): its record, whether it is connected, and the features
/// of its `Welcome`. Plain values, so a test gives them. The wiring makes
/// one from the hosts of the app (`AppModel.moveHosts`), and the menu of
/// the workspace header (card A805), the move sheet (card A804), the rows
/// of a `MOVED` workspace and "Send back" read it.
public struct MoveHosts: Equatable, Sendable {
    public struct Entry: Equatable, Sendable {
        public var record: HostRecord
        /// Its connection is ready now.
        public var connected: Bool
        /// `Welcome.features` of its last connection; empty before.
        public var features: [String]

        public init(record: HostRecord, connected: Bool, features: [String]) {
            self.record = record
            self.connected = connected
            self.features = features
        }
    }

    /// In the order of the host file.
    public var entries: [Entry]

    public init(entries: [Entry]) {
        self.entries = entries
    }

    /// The record whose `Welcome.host_id` is `hostID`
    /// (`HostRecord.firstHostID`), or `nil`: the lookup of a
    /// `moved_to_host_id` and a `came_from_host_id`.
    public func record(forHostID hostID: String) -> HostRecord? {
        // A record with no first welcome has no host ID: an empty ID names none.
        guard !hostID.isEmpty else { return nil }
        return entries.first { $0.record.firstHostID == hostID }?.record
    }

    /// The hosts as the move items see them (`MoveMenuHost`): `hostID` is
    /// `firstHostID` (empty while `nil`), `isLocal` from the endpoint,
    /// `hasMove` when `features` holds `move`.
    public var menuHosts: [MoveMenuHost] {
        entries.map { entry in
            MoveMenuHost(
                recordID: entry.record.id, hostID: entry.record.firstHostID ?? "", name: entry.record.name, isLocal: entry.record.isLocal,
                connected: entry.connected, hasMove: entry.hasMove)
        }
    }

    /// The target of "Take offline" for a workspace of the record
    /// `recordID`: the record of the Local engine, when it is not
    /// `recordID`, is connected and has `move`; else `nil` (section 9).
    public func takeOfflineTarget(from recordID: String) -> HostRecord? {
        entries.first { $0.record.isLocal && $0.record.id != recordID && $0.connected && $0.hasMove }?.record
    }

    /// The target of "Send back" for `workspace` of the record `recordID`:
    /// the record whose `firstHostID` is `came_from_host_id`, when it is
    /// another record, connected, with `move`; else `nil` (section 9).
    public func sendBackTarget(of workspace: BNWorkspace, from recordID: String) -> HostRecord? {
        guard let back = record(forHostID: workspace.cameFromHostID), back.id != recordID,
            let entry = entries.first(where: { $0.record.id == back.id }), entry.connected, entry.hasMove
        else { return nil }
        return back
    }
}

extension MoveHosts.Entry {
    /// The feature of a host of part 8 (3.4).
    static let moveFeature = "move"

    var hasMove: Bool { features.contains(Self.moveFeature) }
}

extension AppModel {
    /// The hosts of the app now, for a move (`MoveHosts`): every record of
    /// the host file, connected when its connection is ready, with the
    /// features of its last `welcome` (which the app keeps from then on).
    public var moveHosts: MoveHosts {
        MoveHosts(
            entries: order.compactMap { id in
                guard let host = hosts[id] else { return nil }
                var record = host.record
                // The Local engine keeps no first host ID in the host file: its welcome names it.
                if record.firstHostID == nil, !host.welcomeHostID.isEmpty { record.firstHostID = host.welcomeHostID }
                return MoveHosts.Entry(record: record, connected: host.connectionState == .ready, features: host.features)
            })
    }
}


// MARK: - The wiring of the move (card A806)

/// A move that this app ran: its two ends, the choices of its sheet, and the
/// bytes for the bar (section 9).
struct MoveRun {
    var source: MoveEnd
    var target: MoveEnd
    var organizationID = ""
    var projectID = ""
    /// Empty until the prepare answered.
    var moveID = ""
    /// The size of each file of the manifest, and what the target holds of it.
    var sizes: [String: UInt64] = [:]
    var received: [String: UInt64] = [:]
    var total: UInt64 = 0

    init(source: MoveEnd, target: MoveEnd) {
        self.source = source
        self.target = target
    }

    /// The bytes that the target holds, as `MoveRunner` counts them.
    var sent: UInt64 {
        sizes.reduce(0) { $0 + min(received[$1.key] ?? 0, $1.value) }
    }
}

/// What a host of a move answered that the bar needs. Never the bytes of a chunk.
private enum MoveSeen: Sendable {
    case prepared(workspaceID: String, moveID: String, sizes: [String: UInt64], total: UInt64)
    case held(moveID: String, received: [String: UInt64])
    case written(moveID: String, file: String, received: UInt64)
}

/// The connection of a host as `MoveRunner` sees it, which also tells the
/// app the sizes of the package and the bytes that the target holds: the
/// bar of a `MOVING` workspace follows a move whose sheet is closed.
private struct WatchedMoveHost: MoveHost {
    let connection: Connection
    let seen: @MainActor @Sendable (MoveSeen) -> Void

    func previewMove(workspaceID: String) async throws -> BNMovePreview {
        try await connection.previewMove(workspaceID: workspaceID)
    }

    func moveOutPrepare(workspaceID: String, targetHostID: String, includeShared: [String], fullBundle: Bool) async throws -> BNMoveManifest {
        let manifest = try await connection.moveOutPrepare(
            workspaceID: workspaceID, targetHostID: targetHostID, includeShared: includeShared, fullBundle: fullBundle)
        let sizes = Dictionary(manifest.files.map { ($0.name, $0.bytes) }, uniquingKeysWith: { _, last in last })
        await seen(.prepared(workspaceID: workspaceID, moveID: manifest.moveID, sizes: sizes, total: manifest.bytes))
        return manifest
    }

    func moveRead(moveID: String, file: String, offset: UInt64) async throws -> BNMoveChunk {
        try await connection.moveRead(moveID: moveID, file: file, offset: offset)
    }

    func moveOutFinish(moveID: String) async throws -> BNWorkspace {
        try await connection.moveOutFinish(moveID: moveID)
    }

    func moveCancel(moveID: String) async throws {
        try await connection.moveCancel(moveID: moveID)
    }

    func moveInBegin(manifest: BNMoveManifest, organizationID: String, projectID: String, checkOnly: Bool) async throws -> BNMoveInStatus {
        let status = try await connection.moveInBegin(manifest: manifest, organizationID: organizationID, projectID: projectID, checkOnly: checkOnly)
        if !checkOnly, !status.moveID.isEmpty {
            let received = Dictionary(status.files.map { ($0.name, $0.received) }, uniquingKeysWith: { _, last in last })
            await seen(.held(moveID: status.moveID, received: received))
        }
        return status
    }

    func moveWrite(moveID: String, file: String, offset: UInt64, data: Data) async throws -> BNMoveWritten {
        let written = try await connection.moveWrite(moveID: moveID, file: file, offset: offset, data: data)
        await seen(.written(moveID: moveID, file: file, received: written.received))
        return written
    }

    func moveInFinish(moveID: String) async throws -> BNWorkspace {
        try await connection.moveInFinish(moveID: moveID)
    }
}

/// The receiver of one item of the menu of a `MOVED` workspace. The item
/// keeps it alive: the target of an item is weak.
@MainActor
private final class MovedItemAction: NSObject {
    private let run: @MainActor () -> Void

    init(_ run: @escaping @MainActor () -> Void) {
        self.run = run
    }

    @objc func pick(_ sender: NSMenuItem) {
        run()
    }
}

extension AppModel {
    /// The move sheet or the old copy sheet is over the window.
    /// Card A806b: the sheet "Add a machine" counts too, so every other sheet waits for it.
    var moveSheetIsOpen: Bool { moves.sheet != nil || oldCopy != nil || addMachine != nil }

    func wireMoves() {
        chat.hasHostSnapshot = { [weak self] recordID in self?.hosts[recordID]?.state.epoch != nil }
        moves.host = { [weak self] recordID in self?.moveHost(recordID) }
        moves.work = { [weak self] recordID in self?.hosts[recordID]?.work }
        moves.changed = { [weak self] in self?.moveSheetChanged() }
        moves.terminalTitle = { [weak self] recordID, terminalID in
            guard let terminal = self?.hosts[recordID]?.state.terminals.first(where: { $0.id == terminalID }) else { return "" }
            return terminal.name.isEmpty ? terminal.title : terminal.name
        }
        moves.showWorkspace = { [weak self] workspaceID, recordID in
            guard let self else { return }
            if let run = self.moveRuns[workspaceID], run.target.recordID == recordID {
                self.chat.moveReadPositions(in: workspaceID, from: run.source.recordID, to: recordID)
            }
            self.work.show(workspaceID: workspaceID, onHost: recordID)
        }
        work.moveBar = { [weak self] selection in self?.moveBar(selection) }
        work.moveBarAction = { [weak self] button, selection in self?.moveBarAction(button, selection) }
        work.hostName = { [weak self] hostID in self?.moveHosts.record(forHostID: hostID)?.name }
        // Card A926. The menu of a machine of the tab Workspaces, and of a row of its list.
        work.hostMenu = { [weak self] hostID in self?.fullHostChipMenu(forHost: hostID) }
        var lastMenu = UUID()
        work.rowMenu = { [weak self] workspaceID, hostID in
            let visit = UUID()
            lastMenu = visit
            return self?.workspaceMenu(workspaceID, onHost: hostID) { lastMenu == visit }
        }
    }

    /// The connection of a record for a move, or `nil` when it is not ready.
    private func moveHost(_ recordID: String) -> (any MoveHost)? {
        guard let host = hosts[recordID], host.connectionState == .ready else { return nil }
        return WatchedMoveHost(connection: host.connection) { [weak self] seen in self?.moveSeen(seen) }
    }

    /// One end of a move, from the hosts of the app now.
    private func moveEnd(_ recordID: String) -> MoveEnd? {
        guard let record = moveHosts.entries.first(where: { $0.record.id == recordID })?.record else { return nil }
        return MoveEnd(recordID: record.id, hostID: record.firstHostID ?? "", name: record.name)
    }

    func isReady(_ recordID: String) -> Bool {
        hosts[recordID]?.connectionState == .ready
    }

    /// A move runs in this app: every move item is off (section 9).
    private var aMoveRuns: Bool {
        moveRunning != nil || moves.sheet?.phase == .moving
    }

    private func moveNotice(_ text: String) {
        noticeInChat(text)
    }

    private static func moveText(_ error: any Error) -> String {
        switch error {
        case let error as CommandError: return error.message
        case MoveRunnerError.unreachable(let text): return text
        case MoveRunnerError.busy: return "Another move runs in this app."
        default: return "\(error)"
        }
    }

    // MARK: The menu of the host chip

    /// The move items of the selected workspace of `hostID` (card A805): for
    /// a `MOVED` one "Show on <host>" and "Remove the old copy…", else
    /// "Move to ▸", "Take offline" and "Send back to <host>".
    func addMoveItems(to menu: NSMenu?, hostID: String) -> NSMenu? {
        guard let selected = work.selected, selected.hostID == hostID else { return menu }
        return addMoveItems(to: menu, workspace: selected.workspace, hostID: hostID)
    }

    /// A right click on another row must never mark the selected workspace read.
    fileprivate func workspaceMenu(_ workspaceID: String, onHost hostID: String, current: @escaping @MainActor () -> Bool) -> NSMenu? {
        guard let workspace = hosts[hostID]?.work.workspaces.first(where: { $0.workspaceID == workspaceID }) else { return nil }
        let moves = addMoveItems(to: nil, workspace: workspace, hostID: hostID)
        guard workspace.state == .ready, let selected = work.selected, selected.hostID == hostID,
              selected.workspace == workspace, let owner = (host as? DockAppHost)?.controller,
              canUseWorkspaceMenu(in: owner) else { return moves?.items.isEmpty == false ? moves : nil }
        let read = owner.workspaceReadAction()
        let item = DockMenuAction.item("Mark as read") { [weak self, weak owner] in
            guard let self, let owner, self.canUseWorkspaceMenu(in: owner) else { return }
            _ = read?()
        }
        item.isEnabled = read != nil
        let menu = moves ?? NSMenu()
        menu.autoenablesItems = false
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        let details = WorkspaceMenuDetails(self, owner)
        details?.addSummary(to: menu, in: self)
        menu.addItem(item)
        details?.addActions(to: menu, in: self, owner: owner, current: current)
        if let run = projectRun.item(in: self) { menu.addItem(run) }
        if let preview = ProjectPreview.menuItem(in: self) { menu.addItem(preview) }
        return menu
    }

    func canUseWorkspaceMenu(in owner: DockWindowController) -> Bool {
        guard let window = owner.window, let panel = owner.workShell?.view.list as? WorkPanelView,
              panel.window === window, !panel.isHiddenOrHasHiddenAncestor, work.isListOpen,
              owner.work === work, owner.chat === chat, owner.dashboard?.model.registeredApp() === self,
              !owner.home.isOn, !owner.chief.isOn, !owner.palette.isOpen,
              !owner.root.hasSheet, window.attachedSheet == nil, !anySheetOpen(), TourPresenter.current == nil
        else { return false }
        return true
    }

    /// Card A926. The places that the selected workspace can move to now,
    /// for the command bar: the items of the machine's menu that are on,
    /// in their order, each opening the move sheet as its pick does.
    func moveTargets() -> [PaletteActions.Target] {
        guard let selected = work.selected, !aMoveRuns, !moveSheetIsOpen else { return [] }
        let workspace = selected.workspace
        let hostID = selected.hostID
        return WorkspaceMoveMenu.items(for: workspace, on: hostID, hosts: moveHosts.menuHosts, moveRuns: aMoveRuns).filter(\.isOn).map { item in
            PaletteActions.Target(title: item.title) { [weak self] in self?.openMove(item, workspace, from: hostID) }
        }
    }

    /// The move items of `workspace` on `hostID`, added to `menu`.
    func addMoveItems(to menu: NSMenu?, workspace: BNWorkspace, hostID: String) -> NSMenu? {
        let all = moveHosts
        guard workspace.state == .moved else {
            let items = WorkspaceMoveMenu.items(for: workspace, on: hostID, hosts: all.menuHosts, moveRuns: aMoveRuns)
            guard !items.isEmpty else { return menu }
            return WorkspaceMoveMenu.add(items, to: menu) { [weak self] item in self?.openMove(item, workspace, from: hostID) }
        }
        let there = all.record(forHostID: workspace.movedToHostID)
        let items = WorkspaceMoveRows.movedItems(workspace, hostName: there?.name, connected: there.map { isReady($0.id) } ?? false)
        let menu = menu ?? NSMenu()
        menu.autoenablesItems = false
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        for item in items {
            let action = MovedItemAction { [weak self] in
                guard item.isOn, let self else { return }
                switch item.kind {
                case .showOn:
                    if let there { self.work.show(workspaceID: workspace.workspaceID, onHost: there.id) }
                case .removeOldCopy:
                    self.openOldCopy(.oldCopy, workspace, on: hostID)
                }
            }
            let entry = NSMenuItem(title: item.title, action: #selector(MovedItemAction.pick(_:)), keyEquivalent: "")
            entry.target = action
            entry.representedObject = action
            entry.isEnabled = item.isOn
            menu.addItem(entry)
        }
        return menu
    }

    /// A pick of a move item: the move sheet, from the host of the workspace to the target.
    private func openMove(_ item: MoveMenuItem, _ workspace: BNWorkspace, from hostID: String) {
        guard item.isOn, !aMoveRuns, !moveSheetIsOpen, let source = moveEnd(hostID), let target = moveEnd(item.targetRecordID) else {
            NSSound.beep()
            return
        }
        moveSheetFor = (workspace.workspaceID, source, target)
        moves.open(workspaceID: workspace.workspaceID, workspaceName: WorkspaceHeader.title(workspace), source: source, target: target)
    }

    /// After each change of the move sheet: a move that starts is kept with
    /// its ends and its choices, for the bar, "Go on" and "Cancel the move".
    private func moveSheetChanged() {
        if let sheet = moves.sheet, let open = moveSheetFor {
            if sheet.phase == .moving {
                var run = moveRuns[open.workspaceID] ?? MoveRun(source: open.source, target: open.target)
                if run.source != open.source || run.target != open.target { run = MoveRun(source: open.source, target: open.target) }
                run.organizationID = sheet.organizationID
                run.projectID = sheet.projectID
                moveRuns[open.workspaceID] = run
            }
        } else if moves.sheet == nil {
            moveSheetFor = nil
        }
        watchMoveRun()
        render()
    }

    // MARK: The bar of a workspace in `MOVING`

    /// What the host of a move answered: the bar of the bytes moves on.
    private func moveSeen(_ seen: MoveSeen) {
        let before = moveRunning.flatMap { moveRuns[$0] }.map { Self.percent($0) }
        switch seen {
        case .prepared(let workspaceID, let moveID, let sizes, let total):
            guard var run = moveRuns[workspaceID] else { break }
            if run.moveID != moveID { run.received = [:] }
            run.moveID = moveID
            run.sizes = sizes
            run.total = total
            moveRuns[workspaceID] = run
        case .held(let moveID, let received):
            guard let id = moveRuns.first(where: { $0.value.moveID == moveID })?.key else { break }
            moveRuns[id]?.received = received
        case .written(let moveID, let file, let received):
            guard let id = moveRuns.first(where: { $0.value.moveID == moveID })?.key else { break }
            moveRuns[id]?.received[file] = received
        }
        watchMoveRun()
        // A new whole percent draws the bar again; a chunk alone does not.
        let after = moveRunning.flatMap { moveRuns[$0] }.map { Self.percent($0) }
        if before != after { render() }
    }

    /// How often the app looks whether the move still runs: the runner tells
    /// no end to a sheet that is closed, and a quarter second is a bar that
    /// looks live without work for the main actor. Not a limit of the contract.
    private static let moveRunLook = Duration.milliseconds(250)

    static func percent(_ run: MoveRun) -> Int {
        run.total == 0 ? 0 : Int(min(1, Double(run.sent) / Double(run.total)) * 100)
    }

    /// Follows `MoveRunner.running` while a move runs: it ends in the
    /// runner, also for a move whose sheet is closed, and the bar then shows
    /// what the host says.
    private func watchMoveRun() {
        guard !moveRunWatched else { return }
        moveRunWatched = true
        let runner = moveRunner
        Task { [weak self] in
            while true {
                let running = await runner.running
                guard let self else { return }
                if self.moveRunning != running {
                    self.moveRunning = running
                    self.render()
                }
                guard running != nil, !self.stopping else {
                    self.moveRunWatched = false
                    return
                }
                try? await Task.sleep(for: Self.moveRunLook)
            }
        }
    }

    /// The two ends of the move of `workspace` on `hostID`, when this app
    /// knows them: a move that it ran, a source row, which names its target
    /// from the prepare on (`moved_to_host_id`, 7.3 step 1), or a target row,
    /// which names its source (`came_from_host_id`).
    private func moveEnds(of workspace: BNWorkspace, on hostID: String) -> (source: MoveEnd, target: MoveEnd)? {
        if let run = moveRuns[workspace.workspaceID], run.source.recordID == hostID || run.target.recordID == hostID,
            run.moveID.isEmpty || workspace.moveID.isEmpty || run.moveID == workspace.moveID
        {
            return (run.source, run.target)
        }
        if workspace.step == .moveOut, let there = moveHosts.record(forHostID: workspace.movedToHostID), there.id != hostID,
            let here = moveEnd(hostID), let to = moveEnd(there.id)
        {
            return (here, to)
        }
        guard workspace.step == .moveIn, let source = moveHosts.record(forHostID: workspace.cameFromHostID), source.id != hostID,
            let from = moveEnd(source.id), let here = moveEnd(hostID)
        else { return nil }
        return (from, here)
    }

    func moveBar(_ selection: WorkSelection) -> MoveBarModel? {
        let workspace = selection.workspace
        guard workspace.state == .moving else { return nil }
        let ends = moveEnds(of: workspace, on: selection.hostID)
        var running: MoveProgress?
        var targetName = ends?.target.name ?? ""
        if moveRunning == workspace.workspaceID {
            let run = moveRuns[workspace.workspaceID]
            running = MoveProgress(moveID: run?.moveID ?? "", phase: .carrying, sent: run?.sent ?? 0, total: run?.total ?? 0)
            targetName = run?.target.name ?? targetName
        }
        // One move at a time (9): no button while another runs here, or while "Try again" is out.
        let both = ends.map { isReady($0.source.recordID) && isReady($0.target.recordID) } ?? false
            && moveRunning == nil && !finishing.contains(workspace.workspaceID)
        return MoveBarModel.make(workspace, running: running, targetName: targetName, bothConnected: both)
    }

    func moveBarAction(_ button: MoveBarButton, _ selection: WorkSelection) {
        let workspace = selection.workspace
        switch button {
        case .goOn:
            goOn(workspace, on: selection.hostID)
        case .cancelMove:
            cancelMove(workspace, on: selection.hostID)
        case .tryAgain:
            finishAgain(workspace, on: selection.hostID)
        case .removeHalfMade:
            openOldCopy(.halfMade, workspace, on: selection.hostID)
        }
    }

    /// "Go on" (7.1): `MoveRunner.goOn`, from where the move stands.
    func goOn(_ workspace: BNWorkspace, on hostID: String) {
        guard let ends = moveEnds(of: workspace, on: hostID), let source = moveHost(ends.source.recordID),
            let target = moveHost(ends.target.recordID)
        else {
            notice("The move of \(WorkspaceHeader.title(workspace)) did not go on: its two hosts are not both connected")
            return
        }
        let id = workspace.workspaceID
        var run = moveRuns[id] ?? MoveRun(source: ends.source, target: ends.target)
        if run.source != ends.source || run.target != ends.target { run = MoveRun(source: ends.source, target: ends.target) }
        moveRuns[id] = run
        let plan = MovePlan(
            workspaceID: id, targetHostID: ends.target.hostID, targetName: ends.target.name, organizationID: run.organizationID,
            projectID: run.projectID)
        let runner = moveRunner
        Task {
            do {
                if try await runner.goOn(plan, source: source, target: target, progress: { _ in }) == .moved {
                    self.chat.moveReadPositions(in: id, from: ends.source.recordID, to: ends.target.recordID)
                    self.work.show(workspaceID: id, onHost: ends.target.recordID)
                }
            } catch is CancellationError {
                // A cancel stopped it: the cancel says what comes next.
            } catch {
                self.moveNotice(Self.moveText(error))
            }
            self.watchMoveRun()
        }
        watchMoveRun()
    }

    /// "Cancel the move" (7.9): the target first, through `MoveRunner`.
    func cancelMove(_ workspace: BNWorkspace, on hostID: String) {
        guard let ends = moveEnds(of: workspace, on: hostID), let source = moveHost(ends.source.recordID) else {
            notice("The move of \(WorkspaceHeader.title(workspace)) was not cancelled: its source is not connected")
            return
        }
        let id = workspace.workspaceID
        let target = moveHost(ends.target.recordID)
        let runner = moveRunner
        Task {
            do {
                let outcome = try await runner.cancel(
                    moveID: workspace.moveID, workspaceID: id, source: source, target: target, targetName: ends.target.name)
                // The target had finished it: the workspace is there.
                if outcome == .moved {
                    self.chat.moveReadPositions(in: id, from: ends.source.recordID, to: ends.target.recordID)
                    self.work.show(workspaceID: id, onHost: ends.target.recordID)
                }
            } catch {
                self.moveNotice(Self.moveText(error))
            }
            self.watchMoveRun()
        }
        watchMoveRun()
    }

    /// "Try again" of a target that stopped at a step (7.8): `move_in_finish`
    /// again, a new command. Once the target is `READY`, "Go on" finishes the
    /// source when it is connected (`move_out_finish` only after `READY`).
    private func finishAgain(_ workspace: BNWorkspace, on hostID: String) {
        guard !finishing.contains(workspace.workspaceID), moveRunning == nil else { return }
        guard let connection = hosts[hostID]?.connection, isReady(hostID) else {
            notice("The move of \(WorkspaceHeader.title(workspace)) was not tried again: no connection to this host")
            return
        }
        finishing.insert(workspace.workspaceID)
        render()
        Task {
            defer {
                self.finishing.remove(workspace.workspaceID)
                self.render()
            }
            do {
                let finished = try await connection.moveInFinish(moveID: workspace.moveID)
                if finished.state == .ready, let ends = self.moveEnds(of: workspace, on: hostID), self.isReady(ends.source.recordID) {
                    self.goOn(workspace, on: hostID)
                }
            } catch {
                self.moveNotice(Self.moveText(error))
            }
        }
    }

    // MARK: The old copy sheet

    private func openOldCopy(_ kind: OldCopyModel.Kind, _ workspace: BNWorkspace, on hostID: String) {
        guard !anySheetOpen() else {
            NSSound.beep()
            return
        }
        let model = OldCopyModel(
            kind: kind, workspaceID: workspace.workspaceID, workspaceName: workspace.label, hostName: hosts[hostID]?.record.name ?? "")
        oldCopy = (hostID, model)
        render()
    }

    /// The actions of the old copy sheet: "Remove" sends `delete_workspace`
    /// with the name as typed (`Connection.removeCopy`), a new command each
    /// time; a refusal of a changed old copy asks for the name again, then
    /// sends with `even_if_changed` (7.12).
    private func oldCopyAction(_ action: OldCopyAction) {
        guard var sheet = oldCopy else { return }
        switch action {
        case .typed(let text):
            sheet.model.typed = text
        case .typedAgain(let text):
            sheet.model.typedAgain = text
        case .cancel:
            guard !sheet.model.isRemoving else { return }
            oldCopy = nil
            render()
            return
        case .remove(let name, let evenIfChanged):
            guard sheet.model.canRemove else { return }
            guard let connection = hosts[sheet.hostID]?.connection, isReady(sheet.hostID) else {
                sheet.model.error = "No connection to \(sheet.model.hostName)."
                break
            }
            sheet.model.isRemoving = true
            sheet.model.error = ""
            let id = sheet.model.workspaceID
            Task {
                do {
                    try await connection.removeCopy(workspaceID: id, name: name, evenIfChanged: evenIfChanged)
                    if self.oldCopy?.model.workspaceID == id { self.oldCopy = nil }
                } catch let refusal as CommandError {
                    self.oldCopy?.model.refused(refusal)
                } catch {
                    self.oldCopy?.model.isRemoving = false
                    self.oldCopy?.model.error = Self.moveText(error)
                }
                self.render()
            }
        }
        oldCopy = sheet
        render()
    }

    // MARK: The sheets over the window

    /// Puts the move sheet or the old copy sheet into the shell, as the state says now.
    func renderMoveSheets() {
        if let model = moves.sheet {
            if let view = moveOverlay?.view.content as? MoveSheet {
                if view.model != model { view.model = model }
            } else {
                let view = MoveSheet(model: model)
                view.onAction = { [weak self] action in self?.moves.send(action) }
                presentMoveSheet(view, size: MoveSheet.size) { [weak self] in self?.moves.send(.close) }
            }
        } else if let sheet = oldCopy {
            if let view = moveOverlay?.view.content as? OldCopyView {
                if view.model != sheet.model { view.model = sheet.model }
                // The second question makes the sheet taller.
                if moveOverlay?.height != view.neededHeight {
                    presentMoveSheet(view, size: NSSize(width: OldCopyView.size.width, height: view.neededHeight)) { [weak self] in
                        self?.oldCopyAction(.cancel)
                    }
                    focusOldCopyField()
                }
            } else {
                let view = OldCopyView(model: sheet.model)
                view.onAction = { [weak self] action in self?.oldCopyAction(action) }
                presentMoveSheet(view, size: NSSize(width: OldCopyView.size.width, height: view.neededHeight)) { [weak self] in
                    self?.oldCopyAction(.cancel)
                }
                focusOldCopyField()
            }
        } else if let overlay = moveOverlay {
            moveOverlay = nil
            if host.shownSheet === overlay.view { host.setSheet(nil) }
        }
    }

    private func presentMoveSheet(_ content: NSView, size: NSSize, cancel: @escaping @MainActor () -> Void) {
        // Card A926: a dialog in the web's look, over the scrim of the dock's other sheets.
        let view = SheetOverlay(dialog: content, size: size)
        view.onCancel = cancel
        moveOverlay = (view, size.height)
        host.setSheet(view)
        host.window?.makeFirstResponder(view)
    }

    /// The keys go to the field of the name that the sheet asks for now.
    private func focusOldCopyField() {
        guard let sheet = oldCopy, let overlay = moveOverlay?.view, let window = host.window else { return }
        let id = sheet.model.changedFiles == nil ? OldCopyID.name : OldCopyID.nameAgain
        guard let field = Self.moveView(in: overlay, withID: id) else { return }
        window.makeFirstResponder(field)
    }

    static func moveView(in root: NSView, withID id: String) -> NSView? {
        if root.identifier?.rawValue == id { return root }
        for child in root.subviews {
            if let hit = moveView(in: child, withID: id) { return hit }
        }
        return nil
    }
}
