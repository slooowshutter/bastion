import AppKit
import Foundation
import PitwallKit
import Testing

@testable import PitwallMacUI

// Extra tests of card A804: the controller against scripted hosts (an older
// check answer, the plan of "Move", the bar, a refusal, the two cancels), a
// long list of stays, and the pictures of every state of the sheet in
// `apple/MacApp/.build/shots/a804-*.png`. No test waits a fixed time: each
// waits for the state it needs.

private let xWorkspace = "11111111-2222-4333-8444-555555555555"
private let xTerminalID = "0193a7c2-5d1e-7b3a-9c40-2f6e8d1a4b77"
private let xTerminalOther = "0193a7c2-5d1e-7b3a-9c40-2f6e8d1a4b78"
private let xChatID = "0193a7c1-aaaa-7b3a-9c40-2f6e8d1a4b01"
private let xQueuedID = "0193a7c1-aaaa-7b3a-9c40-2f6e8d1a4b02"

// MARK: What the hosts say

private func xLack(_ kind: PWMoveLackKind, _ text: String) -> PWMoveLack {
    var lack = PWMoveLack()
    lack.kind = kind
    lack.text = text
    return lack
}

private func xStatus(_ lacks: [PWMoveLack] = [], clone: Bool = false) -> PWMoveInStatus {
    var status = PWMoveInStatus()
    status.lacks = lacks
    status.willClone = clone
    return status
}

private func xLost(_ path: String, _ bytes: UInt64, _ why: PWLostWhy, count: UInt32 = 0) -> PWLostFile {
    var lost = PWLostFile()
    lost.path = path
    lost.bytes = bytes
    lost.why = why
    lost.count = count
    return lost
}

/// `raw`: as a host gives it (IDs of chats and terminals); else with the titles.
private func xPreview(stays: [PWLostFile]? = nil, raw: Bool = false, queued: [String] = []) -> PWMovePreview {
    var preview = PWMovePreview()
    preview.bytes = 48_000_000
    var data = PWMoveSharedFolder()
    data.path = "data"
    data.bytes = 12_000_000
    data.files = 40
    var assets = PWMoveSharedFolder()
    assets.path = "assets"
    assets.bytes = 9_000_000_000
    assets.files = 200_000
    assets.tooLarge = true
    preview.shared = [data, assets]
    preview.stays = stays ?? [xLost("node_modules/", 300_000_000, .ignored), xLost("vendor/lib/", 2_000_000, .nestedRepo)]
    preview.runningChats = raw ? [xChatID] : ["Tie-break rule"]
    preview.liveTerminals = raw ? [xTerminalID, xTerminalOther] : ["dev server"]
    preview.queuedChats = queued
    preview.newSessionChats = ["OpenCode chat"]
    var head = PWMoveManifest()
    head.version = 1
    head.workspaceID = xWorkspace
    head.organizationID = "org-source"
    head.organizationName = "Personal"
    head.projectName = "fitfight"
    head.bytes = preview.bytes
    preview.head = head
    return preview
}

private func xOrganization(_ id: String, _ name: String) -> PWOrganization {
    var organization = PWOrganization()
    organization.organizationID = id
    organization.name = name
    return organization
}

private func xWork() -> WorkState {
    var work = WorkState()
    work.organizations = [xOrganization("org-source", "Personal"), xOrganization("org-work", "Work")]
    var git = PWProject()
    git.projectID = "proj-git"
    git.name = "fitfight"
    git.kind = .git
    var other = PWProject()
    other.projectID = "proj-other"
    other.name = "fitfight-site"
    other.kind = .git
    work.projects = [git, other]
    var running = PWChat()
    running.chatID = xChatID
    running.title = "Tie-break rule"
    var waiting = PWChat()
    waiting.chatID = xQueuedID
    waiting.title = "Standings"
    work.chats = [running, waiting]
    return work
}

private func xModel(
    status: PWMoveInStatus = xStatus(), preview: PWMovePreview = xPreview(), phase: MoveSheetModel.Phase = .ready
) -> MoveSheetModel {
    var model = MoveSheetModel()
    model.workspaceName = "tie-break"
    model.sourceName = "home-mac"
    model.targetName = "build-box"
    model.check = MoveCheck(preview: preview, status: status)
    model.organizations = xWork().organizations
    model.projects = xWork().projects
    model.phase = phase
    return model
}

/// Holds a caller until `release()`.
private actor XGate {
    private var open = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if open { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func release() {
        open = true
        for continuation in waiting { continuation.resume() }
        waiting = []
    }
}

/// The order in which the two hosts were asked.
private actor XLog {
    private(set) var lines: [String] = []
    func add(_ line: String) { lines.append(line) }
}

/// A source or a target of a move. A source answers the preview and
/// `move_read`; a target answers the checks and `move_write`.
private actor XHost: MoveHost {
    let name: String
    let log: XLog
    /// The answers of the check-only calls, in order; the last one repeats.
    private let checks: [PWMoveInStatus]
    private let holdFirstCheck: XGate?
    /// `move_write` of this file waits for the gate.
    private let holdWrite: (file: String, gate: XGate)?
    private let refuse: CommandError?
    private let queued: [String]

    private(set) var checkCalls = 0
    private(set) var checkReturns = 0
    private(set) var prepares: [(includeShared: [String], targetHostID: String)] = []
    private(set) var begins: [(organizationID: String, projectID: String)] = []
    private(set) var written: UInt64 = 0

    init(
        _ name: String, log: XLog, checks: [PWMoveInStatus] = [PWMoveInStatus()], holdFirstCheck: XGate? = nil,
        holdWrite: (file: String, gate: XGate)? = nil, refuse: CommandError? = nil, queued: [String] = []
    ) {
        self.queued = queued
        self.name = name
        self.log = log
        self.checks = checks
        self.holdFirstCheck = holdFirstCheck
        self.holdWrite = holdWrite
        self.refuse = refuse
    }

    func previewMove(workspaceID: String) async throws -> PWMovePreview { xPreview(raw: true, queued: queued) }

    func moveInBegin(manifest: PWMoveManifest, organizationID: String, projectID: String, checkOnly: Bool) async throws -> PWMoveInStatus {
        if checkOnly {
            checkCalls += 1
            let call = checkCalls
            if call == 1, let holdFirstCheck { await holdFirstCheck.wait() }
            checkReturns += 1
            return checks[min(call, checks.count) - 1]
        }
        begins.append((organizationID, projectID))
        if let refuse { throw refuse }
        var status = PWMoveInStatus()
        status.moveID = "m1"
        status.state = .open
        return status
    }

    func moveOutPrepare(workspaceID: String, targetHostID: String, includeShared: [String], fullBundle: Bool) async throws -> PWMoveManifest {
        prepares.append((includeShared, targetHostID))
        var manifest = xPreview().head
        manifest.moveID = "m1"
        var first = PWMoveFile()
        first.name = "chats.pack"
        first.bytes = 10
        var second = PWMoveFile()
        second.name = "worktree.pack"
        second.bytes = 30
        manifest.files = [first, second]
        manifest.bytes = 40
        return manifest
    }

    func moveRead(moveID: String, file: String, offset: UInt64) async throws -> PWMoveChunk {
        var chunk = PWMoveChunk()
        chunk.file = file
        chunk.offset = offset
        chunk.data = Data(count: file == "chats.pack" ? 10 : 30)
        return chunk
    }

    func moveWrite(moveID: String, file: String, offset: UInt64, data: Data) async throws -> PWMoveWritten {
        if let holdWrite, holdWrite.file == file { await holdWrite.gate.wait() }
        var answer = PWMoveWritten()
        answer.file = file
        answer.written = true
        answer.received = offset + UInt64(data.count)
        return answer
    }

    func moveInFinish(moveID: String) async throws -> PWWorkspace {
        await log.add("\(name) move_in_finish")
        var workspace = PWWorkspace()
        workspace.state = .ready
        return workspace
    }

    func moveOutFinish(moveID: String) async throws -> PWWorkspace {
        await log.add("\(name) move_out_finish")
        var workspace = PWWorkspace()
        workspace.state = .moved
        return workspace
    }

    func moveCancel(moveID: String) async throws {
        await log.add("\(name) move_cancel")
    }
}

@MainActor
private func xUntil(_ what: String, _ condition: @MainActor () async -> Bool) async throws {
    // The lead (20 Nov): 30 seconds, as `a35Until`: the whole suite runs to
    // its end on this branch, and under its load 10 ran out (A926's runs).
    let end = ContinuousClock.now + .seconds(30)
    while !(await condition()) {
        guard ContinuousClock.now < end else {
            Issue.record("never: \(what)")
            return
        }
        try await Task.sleep(for: .milliseconds(5))
    }
}

@MainActor
private func xController(source: XHost, target: XHost, work: WorkState = xWork()) -> MoveController {
    let controller = MoveController(runner: MoveRunner())
    controller.host = { recordID -> (any MoveHost)? in
        switch recordID {
        case "rec-source": return source
        case "rec-target": return target
        default: return nil
        }
    }
    controller.work = { $0 == "rec-target" || $0 == "rec-source" ? work : nil }
    controller.terminalTitle = { _, id in id == xTerminalID ? "dev server" : "" }
    return controller
}

@MainActor
private func xOpen(_ controller: MoveController) {
    controller.open(
        workspaceID: xWorkspace, workspaceName: "tie-break", source: MoveEnd(recordID: "rec-source", hostID: "host-s", name: "home-mac"),
        target: MoveEnd(recordID: "rec-target", hostID: "host-t", name: "build-box"))
}

// MARK: The controller

@MainActor @Test func a804_anOlderCheckAnswerChangesNothing() async throws {
    let log = XLog()
    let gate = XGate()
    let source = XHost("source", log: log)
    let target = XHost(
        "target", log: log, checks: [xStatus([xLack(.disk, "old answer")]), xStatus([xLack(.disk, "new answer")])], holdFirstCheck: gate)
    let controller = xController(source: source, target: target)
    xOpen(controller)
    try await xUntil("the first check is at the target") { await target.checkCalls == 1 }
    controller.send(.pickProject("proj-git"))
    try await xUntil("the new answer") { controller.sheet?.phase == .ready }
    #expect(controller.sheet?.lackTexts == ["new answer"])
    // The first check answers now, after the second.
    await gate.release()
    try await xUntil("the old answer came back") { await target.checkReturns == 2 }
    for _ in 0..<50 { await Task.yield() }
    #expect(controller.sheet?.lackTexts == ["new answer"], "an older answer changes nothing")
    #expect(controller.sheet?.projectID == "proj-git" && controller.sheet?.phase == .ready)
    controller.close()
}

@MainActor @Test func a804_moveSendsTheCheckedFoldersTheOrganizationAndTheProject() async throws {
    let log = XLog()
    let gate = XGate()
    let source = XHost("source", log: log)
    let target = XHost("target", log: log, holdWrite: (file: "worktree.pack", gate: gate))
    let controller = xController(source: source, target: target)
    var shown: [(String, String)] = []
    controller.showWorkspace = { shown.append(($0, $1)) }
    xOpen(controller)
    try await xUntil("the check") { controller.sheet?.phase == .ready }
    controller.send(.toggleShared("data"))
    controller.send(.pickProject("proj-other"))
    try await xUntil("the check with the project") { await target.checkCalls == 2 && controller.sheet?.phase == .ready }
    #expect(controller.sheet?.canMove == true)
    controller.send(.move)
    #expect(controller.sheet?.phase == .moving)
    // The first file is across and the second is held: the bar stands at 10 of 40.
    try await xUntil("the bar at a quarter") { controller.sheet?.progress?.sent == 10 }
    #expect(controller.sheet?.fraction == 0.25)
    #expect(controller.sheet?.progress?.phase == .carrying && controller.sheet?.canCancel == true)
    await gate.release()
    try await xUntil("the end") { controller.sheet?.phase == .done }
    #expect(controller.sheet?.doneText == "Moved. The old copy stays on home-mac until you remove it.")
    #expect(controller.sheet?.fraction == nil)
    let prepares = await source.prepares
    #expect(prepares.count == 1 && prepares[0].includeShared == ["data"] && prepares[0].targetHostID == "host-t")
    let begins = await target.begins
    #expect(begins.count == 1 && begins[0].organizationID == "org-source" && begins[0].projectID == "proj-other")
    #expect(shown.count == 1 && shown[0].0 == xWorkspace && shown[0].1 == "rec-target")
    let lines = await log.lines
    #expect(lines == ["target move_in_finish", "source move_out_finish"])
    controller.send(.close)
    #expect(controller.sheet == nil)
}

@MainActor @Test func a804_aRefusalAfterThePrepareOffersCancelAndTryAgain() async throws {
    let log = XLog()
    let source = XHost("source", log: log)
    let target = XHost(
        "target", log: log, refuse: CommandError(code: .failedPrecondition, message: "the package is not complete"))
    let controller = xController(source: source, target: target)
    xOpen(controller)
    try await xUntil("the check") { controller.sheet?.phase == .ready }
    controller.send(.move)
    try await xUntil("the refusal") { controller.sheet?.phase == .failed }
    let model = try #require(controller.sheet)
    #expect(model.error.hasPrefix("The package is not complete.") && model.error.contains("stays in Moving"))
    #expect(model.isPrepared && model.canCancel)
    let sheet = MoveSheet(model: model)
    let window = host(sheet, size: MoveSheet.size)
    defer { window.close() }
    sheet.layoutSubtreeIfNeeded()
    #expect(text(sheet, MoveSheetID.problem)?.contains("The package is not complete") == true)
    #expect(text(sheet, MoveSheetID.move) == "Try again" && isOn(sheet, MoveSheetID.move))
    #expect(text(sheet, MoveSheetID.cancel) == "Cancel the move" && isOn(sheet, MoveSheetID.cancel))
    let seen = Seen<MoveSheetAction>()
    sheet.onAction = { seen.actions.append($0) }
    #expect(press(sheet, MoveSheetID.cancel) && press(sheet, MoveSheetID.move))
    #expect(seen.actions == [.cancel, .move])
    _ = try shoot(sheet, size: MoveSheet.size, as: "a804-failed-prepared.png")
    // "Cancel the move" cancels both sides, the target first, and the sheet closes.
    controller.send(.cancel)
    try await xUntil("the sheet closes") { controller.sheet == nil }
    let lines = await log.lines
    #expect(lines == ["target move_cancel", "source move_cancel"])
}

@MainActor @Test func a804_hideDuringTheMoveLetsItGoOn() async throws {
    let log = XLog()
    let gate = XGate()
    let source = XHost("source", log: log)
    let target = XHost("target", log: log, holdWrite: (file: "worktree.pack", gate: gate))
    let controller = xController(source: source, target: target)
    var shown: [String] = []
    controller.showWorkspace = { id, _ in shown.append(id) }
    xOpen(controller)
    try await xUntil("the check") { controller.sheet?.phase == .ready }
    controller.send(.move)
    try await xUntil("the bar") { controller.sheet?.progress?.sent == 10 }
    let sheet = MoveSheet(model: try #require(controller.sheet))
    let window = host(sheet, size: MoveSheet.size)
    defer { window.close() }
    sheet.layoutSubtreeIfNeeded()
    let seen = Seen<MoveSheetAction>()
    sheet.onAction = { seen.actions.append($0) }
    #expect(press(sheet, "move.hide") && seen.actions == [.close])
    controller.send(.close)
    #expect(controller.sheet == nil)
    await gate.release()
    try await xUntil("the move ended") { shown.count == 1 }
    #expect(shown == [xWorkspace])
    let lines = await log.lines
    #expect(lines == ["target move_in_finish", "source move_out_finish"])
}

@MainActor @Test func a804_terminalsShowTheirTitleNeverAnID() async throws {
    let log = XLog()
    let controller = xController(
        source: XHost("source", log: log, queued: [xQueuedID]), target: XHost("target", log: log))
    xOpen(controller)
    try await xUntil("the check") { controller.sheet?.phase == .ready }
    let model = try #require(controller.sheet)
    #expect(model.stopsText == "Chat Tie-break rule: stopped now\nTerminal dev server: closed\nA terminal: closed")
    #expect(!model.stopsText.contains(xTerminalID) && !model.stopsText.contains(xTerminalOther))
    #expect(model.queuedText.contains("Standings") && !model.queuedText.contains(xQueuedID))
    // A chat that the app does not know reads "New chat", as in the archive.
    var unknown = model
    unknown.check?.preview.runningChats = [""]
    #expect(unknown.stopsText.hasPrefix("Chat New chat: stopped now"))
}

@MainActor @Test func a804_cancelBeforeMoveClosesTheSheetAndSendsNothing() async throws {
    let log = XLog()
    let source = XHost("source", log: log)
    let target = XHost("target", log: log)
    let controller = xController(source: source, target: target)
    xOpen(controller)
    try await xUntil("the check") { controller.sheet?.phase == .ready }
    controller.send(.cancel)
    #expect(controller.sheet == nil)
    let prepares = await source.prepares
    let begins = await target.begins
    let lines = await log.lines
    #expect(prepares.isEmpty && begins.isEmpty && lines.isEmpty)
}

@MainActor @Test func a804_cancelDuringTheMoveAsksTheTargetFirst() async throws {
    let log = XLog()
    let gate = XGate()
    let source = XHost("source", log: log)
    let target = XHost("target", log: log, holdWrite: (file: "worktree.pack", gate: gate))
    let controller = xController(source: source, target: target)
    xOpen(controller)
    try await xUntil("the check") { controller.sheet?.phase == .ready }
    controller.send(.move)
    try await xUntil("the bar") { controller.sheet?.progress?.sent == 10 }
    controller.send(.cancel)
    try await xUntil("the sheet closes") { controller.sheet == nil }
    let lines = await log.lines
    #expect(lines == ["target move_cancel", "source move_cancel"], "the target first (7.9)")
    // The write that was on its way ends the run; the sheet stays closed.
    await gate.release()
    for _ in 0..<50 { await Task.yield() }
    #expect(controller.sheet == nil)
}

@MainActor @Test func a804_noConnectionShowsInTheSheet() throws {
    let log = XLog()
    let controller = MoveController(runner: MoveRunner())
    controller.host = { $0 == "rec-source" ? XHost("source", log: log) : nil }
    xOpen(controller)
    #expect(controller.sheet?.phase == .failed && controller.sheet?.error == "No connection to build-box.")
}

// MARK: The look

@MainActor
private func xShow(_ model: MoveSheetModel, as name: String, open stays: Bool = false) throws -> MoveSheet {
    let sheet = MoveSheet(model: model)
    let window = host(sheet, size: MoveSheet.size)
    sheet.layoutSubtreeIfNeeded()
    if stays { _ = press(sheet, MoveSheetID.staysTitle) }
    sheet.layoutSubtreeIfNeeded()
    #expect(cutLabels(sheet).isEmpty, "\(name): \(cutLabels(sheet))")
    for id in [MoveSheetID.move, MoveSheetID.cancel] where isShown(sheet, id) {
        let frame = topFrame(find(sheet, id) ?? sheet, in: sheet)
        #expect(sheet.bounds.contains(frame), "\(name): \(id) is inside the sheet")
    }
    _ = try shoot(sheet, size: MoveSheet.size, as: name)
    withExtendedLifetime(window) {}
    return sheet
}

@MainActor @Test func a804_theLookingSheet() throws {
    var model = MoveSheetModel()
    model.workspaceName = "tie-break"
    model.sourceName = "home-mac"
    model.targetName = "build-box"
    let sheet = try xShow(model, as: "a804-looking.png")
    #expect(isShown(sheet, "move.heading") && !isOn(sheet, MoveSheetID.move) && isOn(sheet, MoveSheetID.cancel))
}

@MainActor @Test func a804_theReadySheetWithEverySection() throws {
    var model = xModel()
    model.checkedShared = ["data"]
    let sheet = try xShow(model, as: "a804-ready.png")
    #expect(text(sheet, MoveSheetID.keptShared)?.contains("kept-shared/") == true)
    #expect(text(sheet, MoveSheetID.stops)?.contains("stopped now") == true)
    #expect((find(sheet, MoveSheetID.shared("data")) as? NSButton)?.state == .on)
    #expect(isOn(sheet, MoveSheetID.move))
    // The list of stays is folded until its head is pressed.
    #expect(!isShown(sheet, MoveSheetID.stays))
}

@MainActor @Test func a804_aLongListOfStaysScrollsInsideTheSheet() throws {
    var stays = (0..<60).map { xLost("packages/app-\($0)/node_modules/", UInt64(1_000_000 + $0), .ignored) }
    stays.append(xLost("…", 5_000_000, .ignored, count: 140))
    let sheet = try xShow(xModel(preview: xPreview(stays: stays)), as: "a804-stays-open.png", open: true)
    let list = try #require(find(sheet, MoveSheetID.stays) as? NSScrollView)
    #expect(isShown(sheet, MoveSheetID.stays))
    let document = try #require(list.documentView)
    #expect(document.frame.height > list.frame.height, "the list scrolls inside the sheet")
    #expect(topFrame(list, in: sheet).maxY < topFrame(find(sheet, MoveSheetID.move) ?? sheet, in: sheet).minY)
    // The last entry is the one that counts the rest.
    #expect(xModel(preview: xPreview(stays: stays)).stays.last == "140 more entries · 5 MB")
}

@MainActor @Test func a804_theLackAndTheQueuedChat() throws {
    let lacks = [
        xLack(.disk, "build-box needs 3 GB free for this move."),
        xLack(.agent, "codex is not installed on build-box."),
        xLack(.account, "The account work of claude has no folder on build-box: log in to it in a terminal of build-box first."),
    ]
    let lack = try xShow(xModel(status: xStatus(lacks)), as: "a804-lack.png")
    #expect(!isOn(lack, MoveSheetID.move) && text(lack, MoveSheetID.lack(2))?.hasPrefix("The account work") == true)
    var preview = xPreview()
    preview.queuedChats = ["Standings", "Tie-break rule"]
    let queued = try xShow(xModel(preview: preview), as: "a804-queued.png")
    #expect(!isOn(queued, MoveSheetID.move) && isShown(queued, MoveSheetID.queued))
}

@MainActor @Test func a804_theOrganizationPicker() throws {
    var model = xModel(status: xStatus(clone: true))
    let before = try xShow(model, as: "a804-organization.png")
    let menu = try #require(find(before, MoveSheetID.organization) as? NSPopUpButton)
    #expect(!isOn(before, MoveSheetID.move), "no organization chosen")
    #expect(choiceItems(menu.menu).map(\.id) == ["org-source", "org-work"])
    #expect(menu.selectedItem?.representedObject == nil, "the first item names what to do")
    let seen = Seen<MoveSheetAction>()
    before.onAction = { seen.actions.append($0) }
    #expect(pickItem(menu.menu, "org-work"))
    #expect(seen.actions == [.pickOrganization("org-work")])
    model.organizationID = "org-source"
    let after = try xShow(model, as: "a804-organization-chosen.png")
    let chosen = try #require(find(after, MoveSheetID.organization) as? NSPopUpButton)
    #expect(chosen.selectedItem?.representedObject as? String == "org-source")
    #expect(isOn(after, MoveSheetID.move))
    #expect(!isShown(after, MoveSheetID.keptShared))
}

@MainActor @Test func a804_theProjectPicker() throws {
    let text = "A folder fitfight is in the projects folder of build-box: choose its project, or move it away."
    var model = xModel(status: xStatus([xLack(.project, text)]))
    let sheet = try xShow(model, as: "a804-project.png")
    #expect(isShown(sheet, MoveSheetID.project) && !isShown(sheet, MoveSheetID.organization))
    let menu = try #require(find(sheet, MoveSheetID.project) as? NSPopUpButton)
    #expect(choiceItems(menu.menu).map(\.id) == ["proj-git", "proj-other"])
    let seen = Seen<MoveSheetAction>()
    sheet.onAction = { seen.actions.append($0) }
    #expect(pickItem(menu.menu, "proj-other"))
    #expect(seen.actions == [.pickProject("proj-other")])
    model.projectID = "proj-other"
    model.check?.status.lacks = []
    let picked = try xShow(model, as: "a804-project-chosen.png")
    #expect(!isShown(picked, MoveSheetID.project), "the lack is gone, so is the picker")
}

@MainActor @Test func a804_theMovingTheDoneAndTheFailedSheet() throws {
    var moving = xModel(phase: .moving)
    moving.progress = MoveProgress(moveID: "m", phase: .carrying, sent: 36_000_000, total: 48_000_000)
    let carrying = try xShow(moving, as: "a804-carrying.png")
    #expect(text(carrying, MoveSheetID.cancel) == "Cancel the move" && !isOn(carrying, MoveSheetID.move))
    #expect(!isOn(carrying, MoveSheetID.shared("data")), "no box changes while the move runs")

    moving.progress = MoveProgress(moveID: "m", phase: .finishing, sent: 48_000_000, total: 48_000_000)
    let finishing = try xShow(moving, as: "a804-finishing.png")
    #expect(!isShown(finishing, MoveSheetID.cancel), "Cancel goes once move_in_finish is sent")

    moving.progress = MoveProgress(moveID: "m", phase: .cancelling, sent: 12_000_000, total: 48_000_000)
    _ = try xShow(moving, as: "a804-cancelling.png")

    var done = xModel(phase: .done)
    done.progress = nil
    let finished = try xShow(done, as: "a804-done.png")
    #expect(text(finished, MoveSheetID.done) == "Moved. The old copy stays on home-mac until you remove it.")
    #expect(text(finished, MoveSheetID.cancel) == "Close" && !isShown(finished, MoveSheetID.bar))

    var failed = xModel(phase: .failed)
    failed.error = "The move stopped: the disk of build-box is full."
    let broken = try xShow(failed, as: "a804-failed.png")
    #expect(text(broken, MoveSheetID.problem) == "The move stopped: the disk of build-box is full.")

    var empty = MoveSheetModel()
    empty.workspaceName = "tie-break"
    empty.sourceName = "home-mac"
    empty.targetName = "build-box"
    empty.phase = .failed
    empty.error = "No connection to build-box."
    _ = try xShow(empty, as: "a804-noconnection.png")
}
