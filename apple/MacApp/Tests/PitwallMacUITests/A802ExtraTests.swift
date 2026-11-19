import AppKit
import Foundation
import PitwallKit
import Testing

@testable import PitwallMacUI

// Extra tests of card A802: what the acceptance tests do not reach, and the
// pictures of every state of the sheet (`apple/MacApp/.build/shots/a802-*.png`).

private let extraDevice = "6f1c2d3e-4b5a-4c6d-8e7f-90a1b2c3d4e5"
private let extraToken = String(repeating: "7c", count: 32)

private func extraFolder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("pw-a802x-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func check(_ name: String, ok: Bool, required: Bool = true, value: String = "", text: String = "", command: String = "") -> MachineLine {
    .check(MachineCheck(name: name, ok: ok, required: required, value: value, text: text, command: command))
}

private func end(ready: Bool, address: String = "100.64.0.7") -> MachineLine {
    .end(MachineEnd(ready: ready, os: "linux", arch: "arm64", hostName: "build-box", address: address, engine: ""))
}

private func step(_ name: String, _ state: MachineStepState, text: String = "", command: String = "") -> MachineLine {
    .step(MachineStep(name: name, state: state, text: text, command: command))
}

private func credential(address: String = "100.64.0.7", name: String = "build-box") throws -> MachineCredential {
    let url = try #require(URL(string: "ws://\(address):7433/v1/socket"))
    return MachineCredential(name: name, url: url, deviceID: extraDevice, token: extraToken)
}

/// The tool, scripted, as in the acceptance tests.
@MainActor
private final class Tool {
    var answers: [MachineCommand: (lines: [MachineLine], error: (any Error)?)] = [:]
    private(set) var commands: [MachineCommand] = []

    var run: AddMachineController.Run {
        { [unowned self] command in
            self.commands.append(command)
            let answer = self.answers[command] ?? ([], nil)
            return AsyncThrowingStream { continuation in
                for line in answer.lines { continuation.yield(line) }
                continuation.finish(throwing: answer.error)
            }
        }
    }
}

@MainActor
private func controller(_ tool: Tool, folder: URL) -> AddMachineController {
    AddMachineController(
        hostsFile: folder.appendingPathComponent("hosts.json"), tokens: FileTokenStore(url: folder.appendingPathComponent("tokens.json")),
        deviceName: "Marc's MacBook", run: tool.run)
}

private let probeCommand = MachineCommand.probe(sshName: "build-box", update: false)

// MARK: The controller

@MainActor @Test func a802_secondCheckClearsTheFirst() async throws {
    let folder = try extraFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let tool = Tool()
    tool.answers[probeCommand] = ([check("ssh", ok: true), check("git", ok: false), end(ready: false)], MachineToolError.exited(status: 1))
    let controller = controller(tool, folder: folder)
    controller.setName("build-box")
    await controller.check()
    #expect(controller.model.rows.map(\.id) == ["ssh", "git"])
    tool.answers[probeCommand] = ([check("ssh", ok: true), end(ready: true)], nil)
    await controller.check()
    #expect(controller.model.rows.map(\.id) == ["ssh"], "the checks of the first probe are gone")
    #expect(controller.model.end?.ready == true && controller.model.canInstall)
}

@MainActor @Test func a802_aNewNameForgetsTheProbe() async throws {
    let folder = try extraFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let tool = Tool()
    tool.answers[probeCommand] = ([check("ssh", ok: true), end(ready: true)], nil)
    let controller = controller(tool, folder: folder)
    controller.setName("build-box")
    await controller.check()
    #expect(controller.model.canInstall)
    controller.setName("build-box ")
    #expect(controller.model.phase == .checked, "a space is the same name")
    controller.setName("mini")
    #expect(controller.model.phase == .editing && !controller.model.canInstall)
    #expect(controller.model.checks.isEmpty && controller.model.end == nil && controller.model.existing == nil)
    await controller.install()
    #expect(tool.commands == [probeCommand], "Install does nothing after a new name")
}

@MainActor @Test func a802_aToolThatDoesNotStartFails() async throws {
    let folder = try extraFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let tool = Tool()
    tool.answers[probeCommand] = ([], MachineToolError.cannotStart("no such file"))
    let controller = controller(tool, folder: folder)
    controller.setName("build-box")
    await controller.check()
    #expect(controller.model.phase == .failed)
    #expect(controller.model.error == "Pitwall could not start its install tool. Install the app again.", "a fixed sentence, the cause goes to the log")
    #expect(!controller.model.canInstall && controller.model.canCheck, "the owner can try again")
}

@MainActor @Test func a802_anInstallThatDoesNotStartFailsWithItsCause() async throws {
    let folder = try extraFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let tool = Tool()
    tool.answers[probeCommand] = ([end(ready: true)], nil)
    tool.answers[.install(sshName: "build-box", update: false, deviceName: "Marc's MacBook")] = ([], MachineToolError.cannotStart("denied"))
    let controller = controller(tool, folder: folder)
    controller.setName("build-box")
    await controller.check()
    await controller.install()
    #expect(controller.model.phase == .failed && controller.model.error.contains("could not start"))
    #expect(controller.model.canInstall, "a second install goes on (5.1)")
}

@MainActor @Test func a802_aStatusWithoutAFailedStepFails() async throws {
    let folder = try extraFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let tool = Tool()
    tool.answers[probeCommand] = ([end(ready: true)], nil)
    tool.answers[.install(sshName: "build-box", update: false, deviceName: "Marc's MacBook")] = ([step("root", .ok)], MachineToolError.exited(status: 2))
    let controller = controller(tool, folder: folder)
    controller.setName("build-box")
    await controller.check()
    await controller.install()
    #expect(controller.model.phase == .failed && controller.model.error.contains("2"))
}

@MainActor @Test func a802_aSecondInstallGoesOn() async throws {
    let folder = try extraFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let tool = Tool()
    let command = MachineCommand.install(sshName: "build-box", update: false, deviceName: "Marc's MacBook")
    tool.answers[probeCommand] = ([end(ready: true)], nil)
    tool.answers[command] = ([step("root", .ok), step("install", .fail, text: "A chat still runs.")], MachineToolError.exited(status: 1))
    let controller = controller(tool, folder: folder)
    controller.setName("build-box")
    await controller.check()
    await controller.install()
    #expect(controller.model.phase == .failed)
    tool.answers[command] = ([step("root", .ok), step("install", .ok), .credential(try credential())], nil)
    await controller.install()
    #expect(controller.model.phase == .installed && controller.model.steps.map(\.state) == [.ok, .ok])
    #expect(controller.model.error.isEmpty && controller.model.record?.name == "build-box")
}

@MainActor @Test func a802_nothingRunsWhileItRuns() async throws {
    let folder = try extraFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    var model = AddMachineModel()
    model.sshName = "build-box"
    model.phase = .checking
    #expect(!model.canCheck && !model.canInstall)
    model.phase = .installed
    model.apply(end(ready: true))
    #expect(!model.canInstall, "after an install ended")
    #expect(model.canCheck, "a new machine may follow")
}

// MARK: The record

@Test func a802_everyColorTaken() throws {
    let folder = try extraFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let hosts = folder.appendingPathComponent("hosts.json")
    let tokens = FileTokenStore(url: folder.appendingPathComponent("tokens.json"))
    var colors: [String] = []
    for index in 0..<Pairing.colors.count {
        let record = try Pairing.addMachine(try credential(address: "100.64.0.\(10 + index)", name: "m\(index)"), hostsFile: hosts, tokens: tokens)
        colors.append(record.colorHex)
    }
    #expect(colors == Pairing.colors, "the next free color, in order")
    let fifth = try Pairing.addMachine(try credential(address: "100.64.0.99", name: "m4"), hostsFile: hosts, tokens: tokens)
    #expect(fifth.colorHex == Pairing.colors[0], "every color taken: the list again from its first, as addHost picks")
    #expect(try HostRecordFile(url: hosts).load().count == Pairing.colors.count + 1)

    // A color that was freed in the middle is the next one.
    let folder2 = try extraFolder()
    defer { try? FileManager.default.removeItem(at: folder2) }
    let hosts2 = folder2.appendingPathComponent("hosts.json")
    let tokens2 = FileTokenStore(url: folder2.appendingPathComponent("tokens.json"))
    for index in [0, 2] {
        let url = try #require(URL(string: "ws://100.64.0.\(50 + index):7433/v1/socket"))
        var records = try HostRecordFile(url: hosts2).load()
        records.append(HostRecord(id: PitwallID.make(), name: "k\(index)", shortName: "k", colorHex: Pairing.colors[index], endpoint: .webSocket(url: url), deviceID: extraDevice))
        try HostRecordFile(url: hosts2).save(records)
    }
    let middle = try Pairing.addMachine(try credential(address: "100.64.0.60", name: "mid"), hostsFile: hosts2, tokens: tokens2)
    #expect(middle.colorHex == Pairing.colors[1])
}

@Test func a802_aKnownAddressKeepsItsRecord() throws {
    let folder = try extraFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let hosts = folder.appendingPathComponent("hosts.json")
    let tokens = FileTokenStore(url: folder.appendingPathComponent("tokens.json"))
    let url = try #require(URL(string: "ws://100.64.0.7:7433/v1/socket"))
    let known = HostRecord(
        id: PitwallID.make(), name: "Old name", shortName: "Old", colorHex: "#a78bfa", endpoint: .webSocket(url: url),
        deviceID: PitwallID.make())
    try HostRecordFile(url: hosts).save([known])
    try tokens.setToken("old", forHost: known.id)
    let record = try Pairing.addMachine(try credential(name: "new name"), hostsFile: hosts, tokens: tokens)
    #expect(record.id == known.id && record.name == "Old name" && record.shortName == "Old" && record.colorHex == "#a78bfa")
    #expect(record.deviceID == extraDevice)
    #expect(try tokens.token(forHost: known.id) == extraToken)
    #expect(try HostRecordFile(url: hosts).load() == [record], "one record, not two")
}

@Test func a802_machineRecordAndShortName() throws {
    let url = try #require(URL(string: "ws://100.64.0.7:7433/v1/socket"))
    let remote = HostRecord(id: "a", name: "A", shortName: "A", colorHex: "#fff", endpoint: .webSocket(url: url), deviceID: extraDevice)
    let local = HostRecord(id: "l", name: "This Mac", shortName: "This", colorHex: "#fff", endpoint: .local(socketPath: "/tmp/x.sock"), deviceID: extraDevice)
    #expect(Pairing.machineRecord(address: "100.64.0.7", in: [local, remote]) == remote)
    #expect(Pairing.machineRecord(address: "", in: [local, remote]) == nil)
    #expect(Pairing.machineRecord(address: "100.64.0.70", in: [remote]) == nil)
    #expect(Pairing.shortName(of: "mini") == "mini" && Pairing.shortName(of: "") == "")
}

// MARK: The view

@MainActor
private func textField(in root: NSView, showing text: String) -> NSTextField? {
    if let field = root as? NSTextField, field.stringValue == text { return field }
    for child in root.subviews {
        if let hit = textField(in: child, showing: text) { return hit }
    }
    return nil
}

@MainActor @Test func a802_aLongTextWraps() throws {
    let long =
        "Nobody is logged in to the desktop of build-box. The engine runs in the desktop session (ARCHITECTURE.md 4.3): log in there once, and turn on automatic login."
    var model = AddMachineModel()
    model.sshName = "build-box"
    model.phase = .checked
    model.apply(check("desktop", ok: false, text: long))
    model.apply(check("git", ok: false, text: "git 2.30 or later is needed on build-box.", command: "sudo apt install git"))
    model.apply(end(ready: false))
    let sheet = AddMachineSheet(model: model)
    let window = host(sheet, size: AddMachineSheet.size)
    defer { window.close() }
    sheet.layoutSubtreeIfNeeded()
    let label = try #require(textField(in: sheet, showing: long))
    let row = try #require(find(sheet, AddMachineID.row("desktop")))
    #expect(label.frame.height >= Theme.Sheet.textLineHeight * 2, "on more than one line")
    #expect(label.frame.maxY <= row.bounds.height && label.frame.maxX <= row.bounds.width, "inside its row")
    #expect(label.maximumNumberOfLines == 0 && label.lineBreakMode == .byWordWrapping)
    #expect(cutLabels(sheet).isEmpty, "no label cuts its text: \(cutLabels(sheet))")
}

@MainActor @Test func a802_noCopyWithoutACommand() throws {
    var model = AddMachineModel()
    model.phase = .checked
    model.apply(check("icloud", ok: false, text: "iCloud syncs Desktop and Documents on build-box."))
    model.apply(check("git", ok: false, text: "git is needed.", command: "sudo apt install git"))
    model.apply(check("ssh", ok: true, value: "ok", command: "ssh build-box true"))
    #expect(model.rows.map(\.showsCopy) == [false, true, false])
    let sheet = AddMachineSheet(model: model)
    let window = host(sheet, size: AddMachineSheet.size)
    defer { window.close() }
    #expect(find(sheet, AddMachineID.copy("icloud")) == nil && find(sheet, AddMachineID.copy("ssh")) == nil)
    #expect(find(sheet, AddMachineID.copy("git")) != nil)
}

@MainActor @Test func a802_theFieldAndTheButtonsSendActions() throws {
    var model = AddMachineModel()
    model.sshName = "build-box"
    let sheet = AddMachineSheet(model: model)
    let window = host(sheet, size: AddMachineSheet.size)
    defer { window.close() }
    let seen = Seen<AddMachineAction>()
    sheet.onAction = { seen.actions.append($0) }
    let field = try #require(find(sheet, AddMachineID.name) as? NSTextField)
    #expect(field.stringValue == "build-box")
    field.stringValue = "mini"
    sheet.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
    #expect(press(sheet, AddMachineID.check) && press(sheet, AddMachineID.close))
    #expect(!press(sheet, AddMachineID.install), "off")
    #expect(seen.actions == [.typed("mini"), .check, .close])
    #expect(sheet.model.sshName == "build-box", "the view changes nothing by itself")
}

// MARK: The pictures

@MainActor private func picture(_ model: AddMachineModel, _ name: String) throws {
    let sheet = AddMachineSheet(model: model)
    let size = NSSize(width: AddMachineSheet.size.width, height: sheet.fittingHeight())
    let window = host(sheet, size: size)
    defer { window.close() }
    sheet.layoutSubtreeIfNeeded()
    let png = try shoot(sheet, size: size, as: name)
    #expect(png.count > 1000)
    #expect(cutLabels(sheet).isEmpty, "\(name): a cut label: \(cutLabels(sheet))")
    let shown = shownText(sheet)
    #expect(!shown.contains(extraToken), "no token in a picture")
}

private func probed(_ checks: [MachineLine], ready: Bool) -> AddMachineModel {
    var model = AddMachineModel()
    model.sshName = "build-box"
    model.phase = .checked
    for line in checks { model.apply(line) }
    model.apply(end(ready: ready))
    return model
}

private let allChecksOK: [MachineLine] = [
    check("ssh", ok: true, value: "ok"),
    check("system", ok: true, value: "linux arm64"),
    check("tailscale", ok: true, value: "running"),
    check("tailnet", ok: true, value: "100.64.0.7"),
    check("root", ok: true, value: "missing sudo"),
    check("disk", ok: true, value: "212 GB free"),
    check("systemd", ok: true, value: "yes"),
    check("linger", ok: true, value: "sudo"),
    check("git", ok: true, value: "2.43.0"),
    check("gh", ok: true, value: "2.45.0"),
    check("claude", ok: true, required: false, value: "1.0.30"),
    check("codex", ok: false, required: false, text: "codex is not on the PATH of the engine on build-box. Install it there to use it."),
    check("curl", ok: true, required: false, value: "8.5.0"),
    check("engine", ok: true, required: false, value: "Pitwall build 8a1c2f0 is there: install updates it."),
]

@MainActor @Test func a802_pictureEditing() throws {
    var model = AddMachineModel()
    model.sshName = ""
    try picture(model, "a802-editing.png")
    model.sshName = "build-box"
    try picture(model, "a802-editing-typed.png")
}

@MainActor @Test func a802_pictureChecking() throws {
    var model = AddMachineModel()
    model.sshName = "build-box"
    model.phase = .checking
    model.apply(check("ssh", ok: true, value: "ok"))
    model.apply(check("system", ok: true, value: "linux arm64"))
    try picture(model, "a802-checking.png")
}

@MainActor @Test func a802_pictureNotReady() throws {
    let model = probed(
        [
            check("ssh", ok: true, value: "ok"),
            check("system", ok: true, value: "linux arm64"),
            check("tailscale", ok: false, text: "Tailscale is not connected on build-box.", command: "sudo tailscale up"),
            check("tailnet", ok: true, value: "100.64.0.7"),
            check("root", ok: false, text: "/opt/pitwall is missing, and sudo needs a password there.", command: "sudo mkdir -p /opt/pitwall && sudo chown $USER /opt/pitwall"),
            check("disk", ok: true, value: "212 GB free"),
            check("systemd", ok: true, value: "yes"),
            check("linger", ok: false, text: "The services of marc would stop when marc logs out of build-box.", command: "sudo loginctl enable-linger $USER"),
            check("git", ok: false, text: "git 2.30 or later is needed on build-box.", command: "sudo apt install git"),
            check("gh", ok: false, text: "gh is needed on build-box: the engine finds git and gh together.", command: "sudo apt install gh"),
            check("codex", ok: false, required: false, text: "codex is not on the PATH of the engine on build-box. Install it there to use it."),
        ], ready: false)
    try picture(model, "a802-not-ready.png")
}

@MainActor @Test func a802_pictureSshFails() throws {
    var lines: [MachineLine] = [
        check("ssh", ok: false, text: "Pitwall cannot reach build-box with SSH. `ssh build-box` must work in a terminal with a key, with no password.", command: "ssh build-box true")
    ]
    for name in ["system", "tailscale", "tailnet", "root", "disk", "systemd", "linger", "git", "gh"] {
        lines.append(check(name, ok: false, text: "Not checked: the machine did not answer."))
    }
    var model = AddMachineModel()
    model.sshName = "build-box"
    model.phase = .checked
    for line in lines { model.apply(line) }
    try picture(model, "a802-ssh-fails.png")
}

@MainActor @Test func a802_pictureReady() throws {
    try picture(probed(allChecksOK, ready: true), "a802-ready.png")
}

@MainActor @Test func a802_pictureInstalling() throws {
    var model = probed(allChecksOK, ready: true)
    model.phase = .installing
    model.checks = []
    for line in [step("probe", .ok), step("root", .ok), step("copy", .ok), step("install", .run)] { model.apply(line) }
    try picture(model, "a802-installing.png")
}

@MainActor @Test func a802_pictureFailedStep() throws {
    var model = probed(allChecksOK, ready: true)
    model.phase = .failed
    for line in [
        step("probe", .ok), step("root", .ok), step("copy", .ok),
        step(
            "install", .fail, text: "A chat of build-box still runs a turn. Install again with --now to stop it.",
            command: "pitwall machine install build-box --now"),
    ] { model.apply(line) }
    model.error = "The install stopped at the step “install”."
    try picture(model, "a802-failed-step.png")
}

@MainActor @Test func a802_pictureFailedToStart() throws {
    var model = AddMachineModel()
    model.sshName = "build-box"
    model.phase = .failed
    model.error = "Pitwall could not start its install tool. Install the app again."
    try picture(model, "a802-failed-start.png")
}

@MainActor @Test func a802_pictureInstalled() throws {
    var model = probed(allChecksOK, ready: true)
    model.phase = .installed
    for line in [step("probe", .ok), step("root", .ok), step("copy", .ok), step("install", .ok), step("credential", .ok)] { model.apply(line) }
    let url = try #require(URL(string: "ws://100.64.0.7:7433/v1/socket"))
    model.record = HostRecord(id: PitwallID.make(), name: "build-box", shortName: "build-bo", colorHex: "#f59e0b", endpoint: .webSocket(url: url), deviceID: extraDevice)
    try picture(model, "a802-installed.png")
}

@MainActor @Test func a802_pictureUpdate() throws {
    var model = probed(
        [check("ssh", ok: true, value: "ok"), check("system", ok: true, value: "linux arm64"), check("engine", ok: true, required: false, value: "Pitwall build 8a1c2f0 is there: install updates it.")],
        ready: true)
    let url = try #require(URL(string: "ws://100.64.0.7:7433/v1/socket"))
    model.existing = HostRecord(id: PitwallID.make(), name: "build-box", shortName: "build-bo", colorHex: "#f59e0b", endpoint: .webSocket(url: url), deviceID: extraDevice)
    try picture(model, "a802-update-ready.png")
}

// MARK: The checks of the lead (19 Nov)

@MainActor @Test func a802_aHostileCredentialChangesNothing() async throws {
    let folder = try extraFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let hosts = folder.appendingPathComponent("hosts.json")
    let tokens = FileTokenStore(url: folder.appendingPathComponent("tokens.json"))
    let tool = Tool()
    let install = MachineCommand.install(sshName: "build-box", update: false, deviceName: "Marc's MacBook")
    tool.answers[probeCommand] = ([end(ready: true)], nil)
    // The machine names the address of another host.
    tool.answers[install] = ([step("credential", .ok), .credential(try credential(address: "100.64.0.99"))], nil)
    let controller = AddMachineController(hostsFile: hosts, tokens: tokens, deviceName: "Marc's MacBook", run: tool.run)
    var added: [HostRecord] = []
    controller.added = { added.append($0) }
    controller.setName("build-box")
    await controller.check()
    await controller.install()
    #expect(controller.model.phase == .failed && !controller.model.error.isEmpty)
    let written = try HostRecordFile(url: hosts).load()
    #expect(written.isEmpty && added.isEmpty && controller.model.record == nil)

    // The function alone: a record of the probed address stays as it is.
    let url = try #require(URL(string: "ws://100.64.0.7:7433/v1/socket"))
    let known = HostRecord(id: PitwallID.make(), name: "Known", shortName: "Known", colorHex: "#f59e0b", endpoint: .webSocket(url: url), deviceID: extraDevice)
    try HostRecordFile(url: hosts).save([known])
    try tokens.setToken("old", forHost: known.id)
    #expect(throws: Pairing.PairingError.self) {
        try Pairing.addMachine(try credential(address: "100.64.0.99"), expectedAddress: "100.64.0.7", hostsFile: hosts, tokens: tokens)
    }
    let kept = try HostRecordFile(url: hosts).load()
    let keptToken = try tokens.token(forHost: known.id)
    #expect(kept == [known] && keptToken == "old")

    // An update whose machine hands over a credential of another address.
    tool.answers[probeCommand] = ([end(ready: true)], nil)
    try HostRecordFile(url: hosts).save([known])
    let update = MachineCommand.install(sshName: "build-box", update: true, deviceName: nil)
    tool.answers[update] = ([.credential(try credential(address: "100.64.0.99"))], nil)
    let second = AddMachineController(hostsFile: hosts, tokens: tokens, deviceName: "Marc's MacBook", run: tool.run)
    second.setName("build-box")
    await second.check()
    await second.install()
    let after = try tokens.token(forHost: known.id)
    #expect(second.model.phase == .failed && after == "old")
}

@MainActor @Test func a802_aBadNameIsRefusedBeforeCheck() throws {
    var model = AddMachineModel()
    for bad in ["my host", "user@host:22", "-oProxyCommand=x", "a/b", "héllo", String(repeating: "a", count: 254)] {
        model.sshName = bad
        #expect(!model.canCheck && model.nameProblem == "pitwall: not an SSH name", "\(bad)")
    }
    for good in ["build-box", "user@build-box", "host.example_1", String(repeating: "a", count: 253)] {
        model.sshName = good
        #expect(model.canCheck && model.nameProblem.isEmpty, "\(good)")
    }
    model.sshName = "my host"
    let sheet = AddMachineSheet(model: model)
    let window = host(sheet, size: AddMachineSheet.size)
    defer { window.close() }
    #expect(!isOn(sheet, AddMachineID.check))
    #expect(shownText(sheet).contains("pitwall: not an SSH name"))
}

@MainActor @Test func a802_aProbeWithNoLinesIsNotABlankSheet() async throws {
    let folder = try extraFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let tool = Tool()
    tool.answers[probeCommand] = ([], MachineToolError.exited(status: 2))
    let controller = controller(tool, folder: folder)
    controller.setName("build-box")
    await controller.check()
    #expect(controller.model.phase == .failed && controller.model.error.contains("status 2") && !controller.model.canInstall)
}

@MainActor @Test func a802_aFailedReadOfTheHostsTurnsInstallOff() async throws {
    let folder = try extraFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    try "not json".write(to: folder.appendingPathComponent("hosts.json"), atomically: true, encoding: .utf8)
    let tool = Tool()
    tool.answers[probeCommand] = ([check("ssh", ok: true), end(ready: true)], nil)
    let controller = controller(tool, folder: folder)
    controller.setName("build-box")
    await controller.check()
    #expect(controller.model.phase == .failed && !controller.model.canInstall)
}

@MainActor @Test func a802_theSummaryAndTheIcons() throws {
    var model = AddMachineModel()
    model.phase = .checked
    model.apply(check("ssh", ok: true, value: "ok"))
    #expect(model.checkSummary.isEmpty)
    model.apply(check("root", ok: false, text: "x"))
    model.apply(check("gh", ok: false, text: "y"))
    model.apply(check("codex", ok: false, required: false, text: "z"))
    #expect(model.checkSummary == "2 checks need you: root, gh")
    var one = AddMachineModel()
    one.apply(check("gh", ok: false, text: "y"))
    #expect(one.checkSummary == "1 check needs you: gh")
    let sheet = AddMachineSheet(model: model)
    let window = host(sheet, size: AddMachineSheet.size)
    defer { window.close() }
    #expect(text(sheet, AddMachineID.summary) == "2 checks need you: root, gh" && isShown(sheet, AddMachineID.summary))
    func icon(_ id: String) -> NSImageView? { find(sheet, id)?.subviews.compactMap { $0 as? NSImageView }.first }
    #expect(icon(AddMachineID.row("ssh"))?.accessibilityLabel() == "ssh: Passed")
    #expect(icon(AddMachineID.row("root"))?.accessibilityLabel() == "root: Failed")
    #expect(icon(AddMachineID.row("codex"))?.accessibilityLabel() == "codex: Optional, not found")
}

@MainActor @Test func a802_theMainButtonIsAtTheRight() throws {
    var model = probed(allChecksOK, ready: true)
    model.sshName = "build-box"
    let sheet = AddMachineSheet(model: model)
    let window = host(sheet, size: AddMachineSheet.size)
    defer { window.close() }
    let install = try #require(find(sheet, AddMachineID.install))
    let close = try #require(find(sheet, AddMachineID.close))
    #expect(install.frame.maxX == sheet.bounds.width - Theme.Sheet.padding && close.frame.maxX < install.frame.minX)
    #expect(sheet.fittingHeight() <= AddMachineSheet.size.height)
    #expect(AddMachineSheet(model: AddMachineModel()).fittingHeight() < AddMachineSheet.size.height - 150, "a start is short")
}

@MainActor @Test func a802_theTokenIsInNoPicture() async throws {
    let folder = try extraFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let tool = Tool()
    tool.answers[probeCommand] = ([end(ready: true)], nil)
    tool.answers[.install(sshName: "build-box", update: false, deviceName: "Marc's MacBook")] = ([step("credential", .ok), .credential(try credential())], nil)
    let controller = controller(tool, folder: folder)
    controller.setName("build-box")
    await controller.check()
    await controller.install()
    #expect(controller.model.phase == .installed)
    try picture(controller.model, "a802-installed-real.png")
}
