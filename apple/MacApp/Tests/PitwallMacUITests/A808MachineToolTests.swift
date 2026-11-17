import Foundation
import PitwallKit
import Testing
import os

@testable import PitwallMacUI

// Acceptance tests of card A808: `MachineTool` runs the tool as a child
// process (CONTRACTS-8.md 4.5, 5.5). The tool here is a small shell script
// in a temporary folder that prints lines of 4.5 and ends with a status: a
// real child process, so the reading of the pipes is what is tested. Each
// test first calls a function of A808, so before the card it stops at
// `notBuilt("A808")`.

private let a808Device = "6f1c2d3e-4b5a-4c6d-8e7f-90a1b2c3d4e5"
private let a808Token = String(repeating: "5e", count: 32)

/// A folder for one test, removed at its end by the caller.
private func a808Folder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("pw-a808-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// A script that writes its arguments, one per line, to `args` in its
/// folder, prints `stdout` and `stderr`, and ends with `status`.
private func a808Tool(in folder: URL, stdout: [String], stderr: [String] = [], status: Int32 = 0) throws -> URL {
    func printed(_ lines: [String], to stream: String) -> String {
        lines.map { line in
            let quoted = "'" + line.replacingOccurrences(of: "'", with: "'\\''") + "'"
            return "printf '%s\\n' \(quoted)\(stream)"
        }.joined(separator: "\n")
    }
    let args = folder.appendingPathComponent("args").path
    let script = """
        #!/bin/sh
        for arg in "$@"; do printf '%s\\n' "$arg"; done > '\(args)'
        \(printed(stdout, to: ""))
        \(printed(stderr, to: " >&2"))
        exit \(status)
        """
    let url = folder.appendingPathComponent("pitwall")
    try script.write(to: url, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    return url
}

/// The log of one tool.
private final class A808Log: Sendable {
    private let lines = OSAllocatedUnfairLock(initialState: [String]())
    var all: [String] { lines.withLock { $0 } }
    var add: @Sendable (String) -> Void { { line in self.lines.withLock { $0.append(line) } } }
}

/// Every line of a run, and how it ended.
private func a808Collect(_ tool: MachineTool, _ command: MachineCommand) async -> (lines: [MachineLine], error: (any Error)?) {
    var lines: [MachineLine] = []
    do {
        for try await line in tool.run(command) { lines.append(line) }
        return (lines, nil)
    } catch {
        return (lines, error)
    }
}

private let a808Check = #"{"kind":"check","name":"git","ok":true,"required":true,"value":"git version 2.43.0","text":"","command":""}"#
private let a808End = #"{"kind":"end","ready":true,"os":"linux","arch":"arm64","host_name":"build-box","address":"100.64.0.7","engine":""}"#
private let a808Credential = #"{"kind":"credential","name":"build-box","url":"ws://100.64.0.7:7433/v1/socket","device_id":""# + a808Device
    + #"","token":""# + a808Token + #""}"#

@Test func a808_arguments() {
    #expect(MachineCommand.probe(sshName: "build-box", update: false).arguments == ["machine", "probe", "build-box"])
    #expect(MachineCommand.probe(sshName: "build-box", update: true).arguments == ["machine", "probe", "build-box", "--update"])
    #expect(
        MachineCommand.install(sshName: "marc@build-box", update: false, deviceName: "Marc's MacBook").arguments
            == ["machine", "install", "marc@build-box", "--device-name", "Marc's MacBook"])
    #expect(MachineCommand.install(sshName: "build-box", update: true, deviceName: nil).arguments == ["machine", "install", "build-box", "--update"])
    #expect(MachineCommand.remove(sshName: "build-box").arguments == ["machine", "remove", "build-box"])
}

@Test func a808_runsWithArguments() async throws {
    let folder = try a808Folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let program = try a808Tool(in: folder, stdout: [a808Check, a808End], stderr: ["probing build-box"])
    let log = A808Log()
    let run = await a808Collect(MachineTool(program: program, log: log.add), .probe(sshName: "build-box", update: true))
    #expect(run.error == nil, "\(String(describing: run.error))")
    // Each argument as one argument: a name with a space stays whole.
    let args = try String(contentsOf: folder.appendingPathComponent("args"), encoding: .utf8).split(separator: "\n").map(String.init)
    #expect(args == ["machine", "probe", "build-box", "--update"])
    // The lines in order, read.
    #expect(run.lines.count == 2)
    if case .check(let check)? = run.lines.first {
        #expect(check.name == "git" && check.ok)
    } else {
        Issue.record("the first line is not the check")
    }
    if case .end(let end)? = run.lines.last {
        #expect(end.ready && end.address == "100.64.0.7")
    } else {
        Issue.record("the last line is not the end")
    }
    // The standard error of the tool is the log of the app.
    #expect(log.all.contains { $0.contains("probing build-box") })

    // A device name with a space and a quote is one argument.
    let again = await a808Collect(MachineTool(program: program, log: log.add), .install(sshName: "build-box", update: false, deviceName: "Marc's Mac"))
    #expect(again.error == nil)
    let installArgs = try String(contentsOf: folder.appendingPathComponent("args"), encoding: .utf8).split(separator: "\n").map(String.init)
    #expect(installArgs == ["machine", "install", "build-box", "--device-name", "Marc's Mac"])
}

@Test func a808_credentialNotLogged() async throws {
    let folder = try a808Folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    // A credential, and a broken line that holds the token too.
    let broken = #"{"kind":"credential","token":""# + a808Token + #"","#
    let program = try a808Tool(in: folder, stdout: [a808Credential, broken], stderr: ["installing"])
    let log = A808Log()
    let run = await a808Collect(MachineTool(program: program, log: log.add), .install(sshName: "build-box", update: false, deviceName: "Mac"))
    #expect(run.error == nil)
    guard run.lines.count == 1, case .credential(let credential) = run.lines[0] else {
        Issue.record("one credential line: \(run.lines.count)")
        return
    }
    #expect(credential.token == a808Token && credential.deviceID == a808Device)
    #expect(!log.all.isEmpty, "the run is logged")
    for line in log.all {
        #expect(!line.contains(a808Token), "the token is never logged")
        #expect(!line.contains(String(a808Token.prefix(16))), "nor a part of it")
        #expect(!line.contains("\"kind\""), "no line of the standard output is logged")
    }
}

@Test func a808_exitStatusFails() async throws {
    let folder = try a808Folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let notReady = #"{"kind":"end","ready":false,"os":"linux","arch":"arm64","host_name":"build-box","address":"100.64.0.7","engine":""}"#
    let program = try a808Tool(in: folder, stdout: [a808Check, notReady], status: 1)
    let run = await a808Collect(MachineTool(program: program, log: { _ in }), .probe(sshName: "build-box", update: false))
    // The lines came first, then the status.
    #expect(run.lines.count == 2)
    #expect(run.error as? MachineToolError == .exited(status: 1))

    let three = try a808Tool(in: folder, stdout: [], status: 3)
    let other = await a808Collect(MachineTool(program: three, log: { _ in }), .remove(sshName: "build-box"))
    #expect(other.lines.isEmpty && other.error as? MachineToolError == .exited(status: 3))
}

@Test func a808_cannotStartFails() async throws {
    let folder = try a808Folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let missing = folder.appendingPathComponent("no-such-tool")
    let run = await a808Collect(MachineTool(program: missing, log: { _ in }), .probe(sshName: "build-box", update: false))
    guard case .cannotStart? = run.error as? MachineToolError else {
        Issue.record("not cannotStart: \(String(describing: run.error))")
        return
    }
    #expect(run.lines.isEmpty)
}

@Test func a808_unknownLinesLeftOut() async throws {
    let folder = try a808Folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let program = try a808Tool(in: folder, stdout: ["not json", #"{"kind":"later"}"#, a808Check])
    let log = A808Log()
    let run = await a808Collect(MachineTool(program: program, log: log.add), .probe(sshName: "build-box", update: false))
    #expect(run.error == nil && run.lines.count == 1)
    #expect(!log.all.contains { $0.contains("not json") }, "a line that does not read is logged by its length only")
}
