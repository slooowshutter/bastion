import AppKit
import Foundation
import PitwallKit
import Testing
import os

@testable import PitwallMacUI

// Acceptance tests of card A802: "Add a machine" (CONTRACTS-8.md 5.5). The
// tool is scripted: `run` gives the lines that the tool would print for
// each command, and keeps every command, so the sheet, the record and the
// token are tested with no SSH. Each test first calls a function of A802,
// so before the card it stops at `notBuilt("A802")`.

private let a802Device = "6f1c2d3e-4b5a-4c6d-8e7f-90a1b2c3d4e5"
private let a802Token = String(repeating: "7c", count: 32)

private func a802Folder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("pw-a802-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func a802Check(_ name: String, ok: Bool, required: Bool = true, value: String = "", text: String = "", command: String = "") -> MachineLine {
    .check(MachineCheck(name: name, ok: ok, required: required, value: value, text: text, command: command))
}

private func a802End(ready: Bool, address: String = "100.64.0.7") -> MachineLine {
    .end(MachineEnd(ready: ready, os: "linux", arch: "arm64", hostName: "build-box", address: address, engine: ""))
}

private func a802Step(_ name: String, _ state: MachineStepState, text: String = "") -> MachineLine {
    .step(MachineStep(name: name, state: state, text: text, command: ""))
}

private func a802Credential() throws -> MachineLine {
    let url = try #require(URL(string: "ws://100.64.0.7:7433/v1/socket"))
    return .credential(MachineCredential(name: "build-box", url: url, deviceID: a802Device, token: a802Token))
}

/// The tool, scripted: the lines and the end of each command, and every
/// command in order.
@MainActor
private final class A802Tool {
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

/// A token store that checks, at each token it is given, that the record
/// of that host is not in the file yet (5.5: the token first).
private final class A802Tokens: TokenStore, Sendable {
    private let hostsFile: URL
    private let state = OSAllocatedUnfairLock(initialState: (tokens: [String: String](), recordFirst: [String]()))

    init(hostsFile: URL) {
        self.hostsFile = hostsFile
    }

    var recordFirst: [String] { state.withLock { $0.recordFirst } }

    func token(forHost hostID: String) throws -> String? { state.withLock { $0.tokens[hostID] } }

    func setToken(_ token: String?, forHost hostID: String) throws {
        let there = try HostRecordFile(url: hostsFile).load().contains { $0.id == hostID && $0.deviceID == a802Device }
        state.withLock { value in
            if there { value.recordFirst.append(hostID) }
            value.tokens[hostID] = token
        }
    }
}

@MainActor
private func a802Controller(_ tool: A802Tool, hostsFile: URL, tokens: any TokenStore) -> AddMachineController {
    AddMachineController(hostsFile: hostsFile, tokens: tokens, deviceName: "Marc's MacBook", run: tool.run)
}

@Test func a802_checksShowCommands() {
    var model = AddMachineModel()
    model.apply(a802Check("ssh", ok: true, value: "ok"))
    model.apply(
        a802Check(
            "tailscale", ok: false, value: "missing", text: "Tailscale is not connected on build-box.", command: "sudo tailscale up"))
    model.apply(a802Check("icloud", ok: false, text: "iCloud syncs Desktop and Documents on build-box."))
    model.apply(a802Check("codex", ok: false, required: false, text: "codex is not on the PATH of the engine on build-box."))
    let rows = model.rows
    #expect(rows.map(\.id) == ["ssh", "tailscale", "icloud", "codex"], "in the order of the tool")
    #expect(rows[0].ok && !rows[0].showsCopy && rows[0].text == "ok", "a passing check: its value, no Copy")
    #expect(rows[1].text == "Tailscale is not connected on build-box." && rows[1].command == "sudo tailscale up" && rows[1].showsCopy)
    #expect(!rows[2].showsCopy, "no command, nothing to copy")
    #expect(!rows[3].required && !rows[3].ok)
}

@MainActor @Test func a802_copyGivesTheCommand() throws {
    let folder = try a802Folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let tool = A802Tool()
    let controller = a802Controller(tool, hostsFile: folder.appendingPathComponent("hosts.json"), tokens: FileTokenStore(url: folder.appendingPathComponent("tokens.json")))
    var copied: [String] = []
    controller.copy = { copied.append($0) }
    controller.send(.copy("sudo loginctl enable-linger $USER"))
    #expect(copied == ["sudo loginctl enable-linger $USER"])
}

@MainActor @Test func a802_installOffUntilReady() async throws {
    let folder = try a802Folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    var model = AddMachineModel()
    #expect(!model.canCheck, "no name")
    model.sshName = "  "
    #expect(!model.canCheck)
    model.sshName = "build-box"
    #expect(model.canCheck && !model.canInstall)
    model.phase = .checked
    model.apply(a802Check("tailscale", ok: false))
    model.apply(a802End(ready: false))
    #expect(!model.canInstall, "not ready")
    model.apply(a802End(ready: true))
    #expect(model.canInstall)
    model.phase = .installing
    #expect(!model.canInstall && !model.canCheck, "nothing while the tool runs")

    // Through the controller: the probe gives the lines, Install follows the end.
    let tool = A802Tool()
    tool.answers[.probe(sshName: "build-box", update: false)] = ([a802Check("ssh", ok: true), a802End(ready: false)], MachineToolError.exited(status: 1))
    let controller = a802Controller(tool, hostsFile: folder.appendingPathComponent("hosts.json"), tokens: FileTokenStore(url: folder.appendingPathComponent("tokens.json")))
    controller.setName("build-box")
    await controller.check()
    #expect(controller.model.phase == .checked && !controller.model.canInstall && controller.model.error.isEmpty, "a probe that is not ready is no failure")
    await controller.install()
    #expect(tool.commands == [.probe(sshName: "build-box", update: false)], "Install does nothing while it is off")
}

@MainActor @Test func a802_tokenBeforeRecord() async throws {
    let folder = try a802Folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let hosts = folder.appendingPathComponent("hosts.json")
    let tokens = A802Tokens(hostsFile: hosts)

    // The function alone.
    let credential = try a802Credential()
    guard case .credential(let value) = credential else { return }
    let record = try Pairing.addMachine(value, hostsFile: hosts, tokens: tokens)
    #expect(tokens.recordFirst.isEmpty, "the token came before the record")
    #expect(try tokens.token(forHost: record.id) == a802Token)
    #expect(record.name == "build-box" && record.shortName == "build-bo" && record.deviceID == a802Device)
    #expect(record.endpoint == .webSocket(url: value.url))
    #expect(Pairing.colors.contains(record.colorHex))
    #expect(try HostRecordFile(url: hosts).load() == [record])
    let written = try String(contentsOf: hosts, encoding: .utf8)
    #expect(!written.contains(a802Token), "the token is not in the record file")

    // The short name: the first word, at most 8 characters.
    #expect(Pairing.shortName(of: "Studio Mac mini") == "Studio")
    #expect(Pairing.shortName(of: "verylongmachinename") == "verylong")

    // A second machine gets the next free color.
    let other = MachineCredential(
        name: "mini", url: try #require(URL(string: "ws://100.64.0.9:7433/v1/socket")), deviceID: PitwallID.make(), token: a802Token)
    let second = try Pairing.addMachine(other, hostsFile: hosts, tokens: tokens)
    #expect(second.colorHex != record.colorHex && second.id != record.id)

    // A URL that is not the socket of a host: nothing is written.
    let bad = MachineCredential(name: "x", url: try #require(URL(string: "http://100.64.0.10:7433/v1/socket")), deviceID: a802Device, token: a802Token)
    #expect(throws: Pairing.PairingError.self) { try Pairing.addMachine(bad, hostsFile: hosts, tokens: tokens) }
    #expect(try HostRecordFile(url: hosts).load().count == 2)
}

@MainActor @Test func a802_installAddsTheRecord() async throws {
    let folder = try a802Folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let hosts = folder.appendingPathComponent("hosts.json")
    let tokens = A802Tokens(hostsFile: hosts)
    let tool = A802Tool()
    tool.answers[.probe(sshName: "build-box", update: false)] = ([a802Check("ssh", ok: true), a802End(ready: true)], nil)
    let credential = try a802Credential()
    tool.answers[.install(sshName: "build-box", update: false, deviceName: "Marc's MacBook")] = (
        [a802Step("probe", .run), a802Step("probe", .ok), a802Step("root", .ok), a802Step("credential", .ok), credential], nil
    )
    let controller = AddMachineController(hostsFile: hosts, tokens: tokens, deviceName: "Marc's MacBook", run: tool.run)
    var added: [HostRecord] = []
    controller.added = { added.append($0) }
    controller.setName("build-box")
    await controller.check()
    #expect(controller.model.canInstall)
    await controller.install()
    #expect(tool.commands.last == .install(sshName: "build-box", update: false, deviceName: "Marc's MacBook"))
    #expect(controller.model.phase == .installed)
    #expect(controller.model.steps.map(\.name) == ["probe", "root", "credential"], "one entry for each step, its last state")
    #expect(controller.model.steps.first?.state == .ok)
    let record = try #require(controller.model.record)
    #expect(added == [record])
    #expect(try tokens.token(forHost: record.id) == a802Token && tokens.recordFirst.isEmpty)
    #expect(!String(describing: controller.model).contains(a802Token), "the token never reaches the model")
}

@MainActor @Test func a802_updateKeepsRecord() async throws {
    let folder = try a802Folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let hosts = folder.appendingPathComponent("hosts.json")
    let tokens = FileTokenStore(url: folder.appendingPathComponent("tokens.json"))
    let url = try #require(URL(string: "ws://100.64.0.7:7433/v1/socket"))
    let known = HostRecord(id: PitwallID.make(), name: "Build box", shortName: "Build", colorHex: "#34d399", endpoint: .webSocket(url: url), deviceID: a802Device)
    try HostRecordFile(url: hosts).save([known])
    try tokens.setToken("old-token", forHost: known.id)
    #expect(Pairing.machineRecord(address: "100.64.0.7", in: [known]) == known)
    #expect(Pairing.machineRecord(address: "100.64.0.8", in: [known]) == nil)

    let tool = A802Tool()
    // The first probe finds the address of the record: it runs again with --update.
    tool.answers[.probe(sshName: "build-box", update: false)] = ([a802Check("desktop", ok: false), a802End(ready: false)], MachineToolError.exited(status: 1))
    tool.answers[.probe(sshName: "build-box", update: true)] = ([a802Check("ssh", ok: true), a802End(ready: true)], nil)
    tool.answers[.install(sshName: "build-box", update: true, deviceName: nil)] = ([a802Step("install", .ok)], nil)
    let controller = a802Controller(tool, hostsFile: hosts, tokens: tokens)
    var added: [HostRecord] = []
    controller.added = { added.append($0) }
    controller.setName("build-box")
    await controller.check()
    #expect(controller.model.existing == known)
    #expect(controller.model.rows.map(\.id) == ["ssh"], "the lines of the probe with --update")
    #expect(controller.model.canInstall)
    #expect(controller.model.installCommand(deviceName: "Marc's MacBook") == .install(sshName: "build-box", update: true, deviceName: nil))
    await controller.install()
    #expect(
        tool.commands == [
            .probe(sshName: "build-box", update: false), .probe(sshName: "build-box", update: true),
            .install(sshName: "build-box", update: true, deviceName: nil),
        ])
    // The record and its token are as they were.
    #expect(try HostRecordFile(url: hosts).load() == [known])
    #expect(try tokens.token(forHost: known.id) == "old-token")
    #expect(controller.model.record == known && added == [known])
}

@MainActor @Test func a802_failedStepShows() async throws {
    let folder = try a802Folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let tool = A802Tool()
    tool.answers[.probe(sshName: "build-box", update: false)] = ([a802End(ready: true)], nil)
    tool.answers[.install(sshName: "build-box", update: false, deviceName: "Marc's MacBook")] = (
        [a802Step("root", .ok), a802Step("install", .fail, text: "A chat of build-box still runs a turn. Install again with --now to stop it.")],
        MachineToolError.exited(status: 1)
    )
    let hosts = folder.appendingPathComponent("hosts.json")
    let controller = a802Controller(tool, hostsFile: hosts, tokens: FileTokenStore(url: folder.appendingPathComponent("tokens.json")))
    controller.setName("build-box")
    await controller.check()
    await controller.install()
    #expect(controller.model.phase == .failed)
    #expect(controller.model.steps.last?.state == .fail)
    #expect(controller.model.record == nil && controller.model.loginHint.isEmpty)
    #expect(try HostRecordFile(url: hosts).load().isEmpty, "no record without a credential")
}

@MainActor @Test func a802_loginHint() async throws {
    let folder = try a802Folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let tool = A802Tool()
    tool.answers[.probe(sshName: "build-box", update: false)] = ([a802End(ready: true)], nil)
    let credential = try a802Credential()
    tool.answers[.install(sshName: "build-box", update: false, deviceName: "Marc's MacBook")] = ([credential], nil)
    let controller = a802Controller(
        tool, hostsFile: folder.appendingPathComponent("hosts.json"), tokens: FileTokenStore(url: folder.appendingPathComponent("tokens.json")))
    var opened: [HostRecord] = []
    controller.openTerminal = { opened.append($0) }
    #expect(controller.model.loginHint.isEmpty)
    controller.setName("build-box")
    await controller.check()
    await controller.install()
    #expect(controller.model.loginHint == "Log in to Claude in a terminal of build-box: run `claude` and follow its login.")
    controller.send(.openTerminal)
    #expect(opened.map(\.name) == ["build-box"])
}

@MainActor @Test func a802_menuItemOpensTheSheet() throws {
    var opened = 0
    let menu = HostChipMenu.addMachineItem(to: nil) { opened += 1 }
    let index = try #require(menu.items.firstIndex { $0.identifier?.rawValue == HostChipMenuID.addMachine })
    #expect(menu.items[index].title == "Add a machine…" && menu.items[index].isEnabled)
    menu.performActionForItem(at: index)
    #expect(opened == 1)
}

@MainActor @Test func a802_theSheetFollowsTheModel() throws {
    var model = AddMachineModel()
    model.sshName = "build-box"
    model.phase = .checked
    model.apply(a802Check("ssh", ok: true, value: "ok"))
    model.apply(a802Check("linger", ok: false, text: "The services of marc would stop when marc logs out of build-box.", command: "sudo loginctl enable-linger $USER"))
    model.apply(a802End(ready: false))
    let sheet = AddMachineSheet(model: model)
    let window = host(sheet, size: AddMachineSheet.size)
    defer { window.close() }
    sheet.layoutSubtreeIfNeeded()
    #expect(isOn(sheet, AddMachineID.check) && !isOn(sheet, AddMachineID.install))
    #expect(text(sheet, AddMachineID.command("linger")) == "sudo loginctl enable-linger $USER")
    #expect(isShown(sheet, AddMachineID.copy("linger")) && !isShown(sheet, AddMachineID.copy("ssh")))
    let seen = Seen<AddMachineAction>()
    sheet.onAction = { seen.actions.append($0) }
    (find(sheet, AddMachineID.copy("linger")) as? NSButton)?.performClick(nil)
    #expect(seen.actions == [.copy("sudo loginctl enable-linger $USER")])
    _ = try shoot(sheet, size: AddMachineSheet.size, as: "a802-checks.png")
}
