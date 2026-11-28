import AppKit
import BastionKit

// Card A926. Part 8's screens on the fixture's dock window, for the
// pictures (`BastionApp --fixture --move-sheet`, `--add-machine`,
// `--moved-rows`): the move sheet, "Add a machine" and the old copy sheet
// over the window, as the app shows them (`SheetOverlay(dialog:size:)`),
// and the list with a workspace that moves and one that moved. Sample
// texts only: no host, no tool, no token.

extension DockWindowController {
    /// The move sheet over the window, taking "Standings tie-break" from
    /// Home Mac to This Mac. `state`: "ready" (every part of the sheet, the
    /// default), "looking", "organization" (a clone, its picker), "moving",
    /// "done" or "failed".
    public func showMoveSample(_ state: String?) {
        let view = MoveSheet(model: DockPartEightSample.move(state ?? "ready"))
        view.onAction = { [weak self] action in
            if action == .close || action == .cancel { self?.closeSample() }
        }
        showSample(view, size: MoveSheet.size)
    }

    /// "Add a machine" over the window. `state`: "start", "ready" (a probe
    /// that passed, the default), "failing" (checks that need the owner,
    /// each command with its "Copy"), "installing" or "installed".
    /// Card A3101 (`--machines-menu`): the menu of the machine item of the
    /// status bar, open, as a click opens it.
    public func showMachinesMenu() {
        root.layoutSubtreeIfNeeded()
        root.statusBar?.openMenu(of: .host, animated: false)
    }

    public func showAddMachineSample(_ state: String?) {
        let view = AddMachineSheet(model: DockPartEightSample.addMachine(state ?? "ready"))
        view.onAction = { [weak self] action in
            if action == .close { self?.closeSample() }
        }
        showSample(view, size: AddMachineSheet.size)
    }

    /// The list with "Conductor IDE rebuild" moving to This Mac and "Strava
    /// TOS workaround" moved there. `sheet`: "old-copy" opens "Remove the old
    /// copy…" of the moved one, "old-copy-changed" its second question with
    /// the name typed twice ("Remove" on).
    public func showMovedRowsSample(_ sheet: String?) {
        guard let work else { return }
        let hosts = work.hosts
        work.hosts = {
            hosts().map { host in
                guard host.chip.id == Fixture.workHostID else { return host }
                var state = host.work
                for index in state.workspaces.indices {
                    switch state.workspaces[index].workspaceID {
                    case DockPartEightSample.movingID:
                        state.workspaces[index].state = .moving
                        state.workspaces[index].step = .moveOut
                        state.workspaces[index].movedToHostID = DockPartEightSample.targetHostID
                    case DockPartEightSample.movedID:
                        state.workspaces[index].state = .moved
                        state.workspaces[index].movedToHostID = DockPartEightSample.targetHostID
                    default:
                        break
                    }
                }
                return WorkHost(chip: host.chip, work: state)
            }
        }
        work.hostName = { $0 == DockPartEightSample.targetHostID ? "This Mac" : nil }
        workShell?.render()
        guard let sheet, sheet.hasPrefix("old-copy") else { return }
        var model = OldCopyModel(kind: .oldCopy, workspaceID: DockPartEightSample.movedID, workspaceName: "Strava TOS workaround", hostName: "Home Mac")
        if sheet == "old-copy-changed" {
            model.typed = model.workspaceName
            model.refused(CommandError(code: .failedPrecondition, message: "the old copy changed after the move: 3 files"))
            model.typedAgain = model.workspaceName
        }
        let view = OldCopyView(model: model)
        view.onAction = { [weak self, weak view] action in
            guard let view else { return }
            switch action {
            case .typed(let text): view.model.typed = text
            case .typedAgain(let text): view.model.typedAgain = text
            case .cancel, .remove: self?.closeSample()
            }
        }
        showSample(view, size: NSSize(width: OldCopyView.size.width, height: view.neededHeight))
    }

    /// Puts a sample dialog over the window, as the app does.
    private func showSample(_ view: NSView, size: NSSize) {
        guard let work, let workShell else { return }
        let overlay = SheetOverlay(dialog: view, size: size)
        overlay.onCancel = { [weak self] in self?.closeSample() }
        // The work leaves a sheet that is not its own in place.
        let other = work.chatSheetIsOpen
        work.chatSheetIsOpen = { [weak workShell] in other() || (workShell?.window?.contentView?.subviews.contains { $0 === overlay } ?? false) }
        workShell.setSheet(overlay)
        window?.makeFirstResponder(overlay)
    }

    private func closeSample() {
        workShell?.setSheet(nil)
    }
}

/// The sample models of part 8's sheets.
@MainActor
enum DockPartEightSample {
    /// The workspaces of the fixture that move and moved, and the host that
    /// they go to (This Mac).
    static let movingID = "ws-ide-rebuild"
    static let movedID = "ws-strava"
    static let targetHostID = "host-this"

    static func move(_ state: String) -> MoveSheetModel {
        var model = MoveSheetModel()
        model.workspaceName = "Standings tie-break"
        model.sourceName = "Home Mac"
        model.targetName = "This Mac"
        var preview = BNMovePreview()
        preview.bytes = 48_400_000
        var data = BNMoveSharedFolder()
        data.path = "data/fixtures"
        data.bytes = 12_300_000
        data.files = 40
        var assets = BNMoveSharedFolder()
        assets.path = "assets/video"
        assets.bytes = 9_000_000_000
        assets.files = 200_000
        assets.tooLarge = true
        preview.shared = [data, assets]
        preview.stays = [lost("node_modules/", 312_000_000), lost("web/.next/", 88_000_000), lost("vendor/strava-sdk/", 2_100_000)]
        preview.runningChats = ["Review before merge"]
        preview.liveTerminals = ["tests"]
        preview.newSessionChats = ["Tie badge copy"]
        preview.head.organizationID = "o2"
        preview.head.organizationName = "Fitfight"
        var status = BNMoveInStatus()
        var fitfight = BNOrganization()
        fitfight.organizationID = "o2"
        fitfight.name = "Fitfight"
        var personal = BNOrganization()
        personal.organizationID = "o1"
        personal.name = "Personal"
        model.organizations = [fitfight, personal]
        model.phase = .ready
        switch state {
        case "looking":
            model.phase = .looking
            return model
        case "organization":
            status.willClone = true
            preview.shared = []
            preview.runningChats = []
            preview.liveTerminals = []
        case "moving":
            model.phase = .moving
            model.checkedShared = ["data/fixtures"]
            model.progress = MoveProgress(moveID: "m-sample", phase: .carrying, sent: 36_200_000, total: 60_700_000)
        case "done":
            model.phase = .done
        case "failed":
            model.phase = .failed
            model.progress = MoveProgress(moveID: "m-sample", phase: .carrying, sent: 12_000_000, total: 60_700_000)
            model.error = "The package is not complete. The workspace stays in Moving on Home Mac: try again, or cancel the move."
        default:
            model.checkedShared = ["data/fixtures"]
        }
        model.check = MoveCheck(preview: preview, status: status)
        return model
    }

    private static func lost(_ path: String, _ bytes: UInt64) -> BNLostFile {
        var lost = BNLostFile()
        lost.path = path
        lost.bytes = bytes
        lost.why = .ignored
        return lost
    }

    static func addMachine(_ state: String) -> AddMachineModel {
        var model = AddMachineModel()
        model.sshName = state == "start" ? "" : "build-box"
        guard state != "start" else { return model }
        model.phase = .checked
        let failing = state == "failing"
        let checks: [MachineCheck] = [
            check("ssh", value: "ok"),
            check("system", value: "linux arm64"),
            check("tailscale", value: "running"),
            check("tailnet", value: "100.64.0.7"),
            failing
                ? check("root", ok: false, text: "/opt/bastion is missing, and sudo needs a password there.", command: "sudo mkdir -p /opt/bastion && sudo chown $USER /opt/bastion")
                : check("root", value: "missing, sudo"),
            check("disk", value: "212 GB free"),
            check("systemd", value: "yes"),
            failing
                ? check("linger", ok: false, text: "The services of marc would stop when marc logs out of build-box.", command: "sudo loginctl enable-linger $USER")
                : check("linger", value: "sudo"),
            check("git", value: "2.43.0"),
            failing ? check("gh", ok: false, text: "gh is needed on build-box: the engine finds git and gh together.", command: "sudo apt install gh") : check("gh", value: "2.45.0"),
            check("claude", required: false, value: "2.1.322"),
            check("codex", ok: false, required: false, text: "codex is not on the PATH of the engine on build-box. Install it there to use it."),
        ]
        for line in checks { model.apply(.check(line)) }
        model.apply(.end(MachineEnd(ready: !failing, os: "linux", arch: "arm64", hostName: "build-box", address: "100.64.0.7", engine: "")))
        switch state {
        case "installing":
            model.phase = .installing
            for step in [step("probe", .ok), step("root", .ok), step("copy", .ok), step("install", .run)] { model.apply(.step(step)) }
        case "installed":
            model.phase = .installed
            for step in [step("probe", .ok), step("root", .ok), step("copy", .ok), step("install", .ok), step("credential", .ok)] { model.apply(.step(step)) }
            if let url = URL(string: "ws://100.64.0.7:7433/v1/socket") {
                model.record = HostRecord(id: "rec-sample", name: "build-box", shortName: "build", colorHex: "#f59e0b", endpoint: .webSocket(url: url), deviceID: "device-sample")
            }
        default:
            break
        }
        return model
    }

    private static func check(_ name: String, ok: Bool = true, required: Bool = true, value: String = "", text: String = "", command: String = "") -> MachineCheck {
        MachineCheck(name: name, ok: ok, required: required, value: value, text: text, command: command)
    }

    private static func step(_ name: String, _ state: MachineStepState) -> MachineStep {
        MachineStep(name: name, state: state, text: "", command: "")
    }
}
