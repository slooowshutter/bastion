import AppKit
import Foundation
import PitwallKit
import Testing

@testable import PitwallMacUI

// Acceptance tests of card A804: the sheet of a move and its controller
// (CONTRACTS-8.md section 9, 7.2, 7.7, 8.2, 7.9). The model is made from a
// preview and a check-only answer as the hosts give them; the controller
// runs against two scripted hosts. Each test first calls a function of
// A804, so before the card it stops at `notBuilt("A804")`.

private let a804Workspace = "11111111-2222-4333-8444-555555555555"

private func a804Lack(_ kind: PWMoveLackKind, _ text: String) -> PWMoveLack {
    var lack = PWMoveLack()
    lack.kind = kind
    lack.text = text
    return lack
}

private func a804Preview() -> PWMovePreview {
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
    var ignored = PWLostFile()
    ignored.path = "node_modules/"
    ignored.bytes = 300_000_000
    ignored.why = .ignored
    var nested = PWLostFile()
    nested.path = "vendor/lib/"
    nested.bytes = 2_000_000
    nested.why = .nestedRepo
    preview.stays = [ignored, nested]
    preview.runningChats = ["Tie-break rule"]
    preview.liveTerminals = ["dev server"]
    preview.newSessionChats = ["OpenCode chat"]
    var head = PWMoveManifest()
    head.version = 1
    head.workspaceID = a804Workspace
    head.organizationID = "org-source"
    head.organizationName = "Personal"
    head.projectName = "fitfight"
    head.originURL = "https://github.com/marc/fitfight"
    head.bytes = preview.bytes
    preview.head = head
    return preview
}

private func a804Organization(_ id: String, _ name: String) -> PWOrganization {
    var organization = PWOrganization()
    organization.organizationID = id
    organization.name = name
    return organization
}

private func a804Model(status: PWMoveInStatus = PWMoveInStatus()) -> MoveSheetModel {
    var model = MoveSheetModel()
    model.workspaceName = "tie-break"
    model.sourceName = "home-mac"
    model.targetName = "build-box"
    model.check = MoveCheck(preview: a804Preview(), status: status)
    model.phase = .ready
    return model
}

@Test func a804_sharedOffByDefault() {
    let model = a804Model()
    #expect(model.checkedShared.isEmpty)
    let rows = model.sharedRows
    #expect(rows.map(\.id) == ["data", "assets"])
    #expect(rows.allSatisfy { !$0.checked }, "every box is off at the start")
    #expect(rows[0].enabled && !rows[1].enabled, "a folder too large for a pack cannot travel")
    #expect(rows[0].detail.contains(ArchivePlan.bytesText(12_000_000)))
    var checked = model
    checked.checkedShared = ["data"]
    #expect(checked.sharedRows[0].checked)
    #expect(!model.travelText.isEmpty && model.travelText.contains(ArchivePlan.bytesText(48_000_000)))
}

@Test func a804_moveOffWithLack() {
    var model = a804Model()
    #expect(model.canMove)
    var status = PWMoveInStatus()
    status.lacks = [
        a804Lack(.disk, "build-box needs 3 GB free for this move."),
        a804Lack(.agent, "codex is not installed on build-box."),
    ]
    model = a804Model(status: status)
    #expect(!model.canMove)
    #expect(model.lackTexts == ["build-box needs 3 GB free for this move.", "codex is not installed on build-box."])
    // Before the check, nothing can move either.
    var looking = MoveSheetModel()
    looking.phase = .looking
    #expect(!looking.canMove)
}

@Test func a804_moveOffWithQueued() {
    var model = a804Model()
    var preview = a804Preview()
    preview.queuedChats = ["Standings"]
    model.check = MoveCheck(preview: preview, status: PWMoveInStatus())
    #expect(!model.canMove)
    #expect(model.queuedText.contains("Standings"))
    #expect(a804Model().queuedText.isEmpty)
    #expect(model.newSessionText.contains("OpenCode chat"))
}

@Test func a804_showsStays() {
    let model = a804Model()
    #expect(model.staysTitle == "Stays in the old copy on home-mac")
    #expect(model.stays.count == 2)
    #expect(model.stays[0].contains("node_modules/") && model.stays[1].contains("vendor/lib/"))
    #expect(model.stopsText.contains("Tie-break rule") && model.stopsText.contains("stopped now"))
    #expect(model.stopsText.contains("dev server") && model.stopsText.contains("closed"))
    var nothing = model
    var preview = a804Preview()
    preview.stays = []
    nothing.check = MoveCheck(preview: preview, status: PWMoveInStatus())
    #expect(nothing.staysTitle.isEmpty && nothing.stays.isEmpty)
}

@Test func a804_picksOrganization() {
    let head = a804Preview().head
    let organizations = [a804Organization("org-other", "Work"), a804Organization("org-source", "Personal")]
    #expect(MoveSheetModel.defaultOrganization(for: head, in: organizations) == "org-source", "the same ID first")
    let byName = [a804Organization("org-x", "personal"), a804Organization("org-y", "Work")]
    #expect(MoveSheetModel.defaultOrganization(for: head, in: byName) == "org-x", "then the same name, without case")
    #expect(MoveSheetModel.defaultOrganization(for: head, in: [a804Organization("org-z", "Work")]) == nil, "else the owner picks")

    // A clone needs the organization: the picker shows, and Move waits for a pick.
    var status = PWMoveInStatus()
    status.willClone = true
    var model = a804Model(status: status)
    model.organizations = [a804Organization("org-z", "Work")]
    #expect(model.showsOrganizationPicker)
    #expect(!model.canMove, "no organization chosen")
    model.organizationID = "org-z"
    #expect(model.canMove)
    // A project of the target matches: no picker.
    #expect(!a804Model().showsOrganizationPicker)
    // The lack ORGANIZATION shows it too.
    var lacking = PWMoveInStatus()
    lacking.lacks = [a804Lack(.organization, "Choose an organization of build-box.")]
    #expect(a804Model(status: lacking).showsOrganizationPicker)
}

@Test func a804_picksProject() {
    var status = PWMoveInStatus()
    status.lacks = [a804Lack(.project, "A folder fitfight is in the projects folder of build-box: choose its project, or move it away.")]
    #expect(a804Model(status: status).showsProjectPicker)
    var clone = PWMoveInStatus()
    clone.lacks = [a804Lack(.project, "Clone https://github.com/marc/fitfight on build-box first.")]
    #expect(!a804Model(status: clone).showsProjectPicker, "only for a folder that exists")
    #expect(!a804Model().showsProjectPicker)
}

@Test func a804_keptSharedLine() {
    var model = a804Model()
    #expect(model.keptSharedText.isEmpty, "no shared folder checked")
    model.checkedShared = ["data"]
    #expect(!model.keptSharedText.isEmpty)
    var status = PWMoveInStatus()
    status.willClone = true
    var cloned = a804Model(status: status)
    cloned.checkedShared = ["data"]
    #expect(cloned.keptSharedText.isEmpty, "a new clone has no shared folder yet")
}

@Test func a804_cancelUntilFinish() {
    var model = a804Model()
    #expect(!model.canCancel, "before Move, Cancel closes the sheet")
    model.phase = .moving
    for (phase, cancel) in [
        (MovePhase.checking, true), (.preparing, true), (.carrying, true), (.finishing, false), (.finishingSource, false), (.cancelling, false),
    ] {
        model.progress = MoveProgress(moveID: "m", phase: phase, sent: 10, total: 40)
        #expect(model.canCancel == cancel, "\(phase)")
    }
    model.progress = MoveProgress(moveID: "m", phase: .carrying, sent: 10, total: 40)
    #expect(model.fraction == 0.25)
    model.phase = .done
    model.progress = nil
    #expect(!model.canCancel && model.fraction == nil)
    #expect(model.doneText == "Moved. The old copy stays on home-mac until you remove it.")
    #expect(a804Model().doneText.isEmpty)
}

/// A host for the controller: a source preview and a target check, with
/// every `move_in_begin` kept.
private actor A804Host: MoveHost {
    private(set) var begins: [(organizationID: String, projectID: String, checkOnly: Bool)] = []
    private let status: PWMoveInStatus

    init(status: PWMoveInStatus = PWMoveInStatus()) {
        self.status = status
    }

    func previewMove(workspaceID: String) async throws -> PWMovePreview { a804Preview() }
    func moveInBegin(manifest: PWMoveManifest, organizationID: String, projectID: String, checkOnly: Bool) async throws -> PWMoveInStatus {
        begins.append((organizationID, projectID, checkOnly))
        return status
    }
    func moveOutPrepare(workspaceID: String, targetHostID: String, includeShared: [String], fullBundle: Bool) async throws -> PWMoveManifest {
        throw CommandError(code: .internal, message: "not in this test")
    }
    func moveRead(moveID: String, file: String, offset: UInt64) async throws -> PWMoveChunk {
        throw CommandError(code: .internal, message: "not in this test")
    }
    func moveOutFinish(moveID: String) async throws -> PWWorkspace { throw CommandError(code: .internal, message: "not in this test") }
    func moveCancel(moveID: String) async throws { throw CommandError(code: .internal, message: "not in this test") }
    func moveWrite(moveID: String, file: String, offset: UInt64, data: Data) async throws -> PWMoveWritten {
        throw CommandError(code: .internal, message: "not in this test")
    }
    func moveInFinish(moveID: String) async throws -> PWWorkspace { throw CommandError(code: .internal, message: "not in this test") }
}

@MainActor @Test func a804_controllerChecksWithThePicks() async throws {
    let source = A804Host()
    var status = PWMoveInStatus()
    status.lacks = [a804Lack(.project, "A folder fitfight is in the projects folder of build-box: choose its project, or move it away.")]
    let target = A804Host(status: status)
    let controller = MoveController(runner: MoveRunner())
    controller.host = { recordID -> (any MoveHost)? in
        switch recordID {
        case "rec-source": return source
        case "rec-target": return target
        default: return nil
        }
    }
    var work = WorkState()
    work.organizations = [a804Organization("org-source", "Personal")]
    var git = PWProject()
    git.projectID = "proj-git"
    git.name = "fitfight"
    git.kind = .git
    var folder = PWProject()
    folder.projectID = "proj-folder"
    folder.kind = .folder
    work.projects = [git, folder]
    controller.work = { $0 == "rec-target" ? work : nil }
    controller.open(
        workspaceID: a804Workspace, workspaceName: "tie-break", source: MoveEnd(recordID: "rec-source", hostID: "host-s", name: "home-mac"),
        target: MoveEnd(recordID: "rec-target", hostID: "host-t", name: "build-box"))
    try await a804Until("the check") { controller.sheet?.phase == .ready }
    let sheet = try #require(controller.sheet)
    #expect(sheet.organizationID == "org-source", "the same ID")
    #expect(sheet.projects.map(\.projectID) == ["proj-git"], "the picker holds projects of kind GIT only")
    #expect(sheet.showsProjectPicker && sheet.checkedShared.isEmpty)
    var begins = await target.begins
    #expect(begins.count == 1 && begins[0].checkOnly && begins[0].organizationID == "org-source" && begins[0].projectID.isEmpty)

    // A pick asks again, with it.
    controller.send(.pickProject("proj-git"))
    try await a804Until("the second check") { await target.begins.count == 2 }
    begins = await target.begins
    #expect(begins[1].checkOnly && begins[1].projectID == "proj-git")
    // A box of a folder that cannot travel stays off.
    controller.send(.toggleShared("assets"))
    controller.send(.toggleShared("data"))
    #expect(controller.sheet?.checkedShared == ["data"])
    controller.close()
    #expect(controller.sheet == nil)
}

/// Waits for `condition`, looking every 5 ms; gives up after 30 seconds and
/// 200 looks, never on the clock alone. Card A943: in the whole suite,
/// hundreds of tests share the main actor, and a look of these tests came
/// back from its 5 ms sleep only 34 to 68 seconds later. The controller's
/// work waits in that same queue: it had no turn yet, so the 30 seconds ran
/// out after one or two looks, with nothing sent to the hosts. Each look is
/// a turn of the main actor, so the controller has had its turns too by the
/// 200th; alone, the 30 seconds come first.
@MainActor
func a804Until(_ what: String, _ condition: @MainActor () async -> Bool) async throws {
    let start = ContinuousClock.now
    var looks = 0
    while !(await condition()) {
        looks += 1
        let waited = ContinuousClock.now - start
        guard waited < .seconds(30) || looks < 200 else {
            Issue.record("never: \(what) (\(looks) looks in \(waited))")
            return
        }
        try await Task.sleep(for: .milliseconds(5))
    }
}

@MainActor @Test func a804_theSheetFollowsTheModel() throws {
    var status = PWMoveInStatus()
    status.lacks = [a804Lack(.disk, "build-box needs 3 GB free for this move.")]
    let sheet = MoveSheet(model: a804Model(status: status))
    let window = host(sheet, size: MoveSheet.size)
    defer { window.close() }
    sheet.layoutSubtreeIfNeeded()
    #expect(!isOn(sheet, MoveSheetID.move) && isOn(sheet, MoveSheetID.cancel))
    #expect(text(sheet, MoveSheetID.lack(0)) == "build-box needs 3 GB free for this move.")
    #expect(isOn(sheet, MoveSheetID.shared("data")) && !isOn(sheet, MoveSheetID.shared("assets")))
    #expect((find(sheet, MoveSheetID.shared("data")) as? NSButton)?.state == .off)
    let seen = Seen<MoveSheetAction>()
    sheet.onAction = { seen.actions.append($0) }
    (find(sheet, MoveSheetID.shared("data")) as? NSButton)?.performClick(nil)
    #expect(seen.actions == [.toggleShared("data")])
    #expect((find(sheet, MoveSheetID.shared("data")) as? NSButton)?.state == .off, "the model decides, not the click")
    #expect(cutLabels(sheet).isEmpty, "\(cutLabels(sheet))")
    _ = try shoot(sheet, size: MoveSheet.size, as: "a804-move.png")

    var moving = a804Model()
    moving.phase = .moving
    moving.progress = MoveProgress(moveID: "m", phase: .carrying, sent: 12_000_000, total: 48_000_000)
    sheet.model = moving
    sheet.layoutSubtreeIfNeeded()
    #expect(isShown(sheet, MoveSheetID.bar) && !isOn(sheet, MoveSheetID.move))
    _ = try shoot(sheet, size: MoveSheet.size, as: "a804-moving.png")
}
