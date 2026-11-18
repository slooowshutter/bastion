import Foundation
import PitwallKit
import Testing
import os

@testable import PitwallMacUI

// Extra tests of card A808: pipes that fill, last line, cancel, stdin.

private func extraFolder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("pw-a808x-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func extraScript(in folder: URL, body: String) throws -> URL {
    let url = folder.appendingPathComponent("pitwall")
    try "#!/bin/sh\n\(body)\n".write(to: url, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    return url
}

private final class ExtraLog: Sendable {
    private let lines = OSAllocatedUnfairLock(initialState: [String]())
    var all: [String] { lines.withLock { $0 } }
    var add: @Sendable (String) -> Void { { line in self.lines.withLock { $0.append(line) } } }
}

private func extraCollect(_ tool: MachineTool) async -> (lines: [MachineLine], error: (any Error)?) {
    var lines: [MachineLine] = []
    do {
        for try await line in tool.run(.probe(sshName: "box", update: false)) { lines.append(line) }
        return (lines, nil)
    } catch {
        return (lines, error)
    }
}

private let extraEnd = #"{"kind":"end","ready":true,"os":"linux","arch":"arm64","host_name":"b","address":"100.64.0.7","engine":""}"#

@Test func a808_longLine() async throws {
    let folder = try extraFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let pad = String(repeating: "x", count: 100_000)
    let line = #"{"kind":"check","name":"git","ok":true,"required":true,"value":"\#(pad)","text":"","command":""}"#
    let program = try extraScript(in: folder, body: "printf '%s\\n' '\(line)'")
    let run = await extraCollect(MachineTool(program: program, log: { _ in }))
    #expect(run.error == nil)
    if case .check(let check)? = run.lines.first { #expect(check.value.count == 100_000) } else { Issue.record("no check line") }
}

@Test func a808_lastLineWithoutEnd() async throws {
    let folder = try extraFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let program = try extraScript(in: folder, body: "printf '%s' '\(extraEnd)'")
    let run = await extraCollect(MachineTool(program: program, log: { _ in }))
    #expect(run.error == nil && run.lines.count == 1)
}

@Test func a808_bothPipesFill() async throws {
    let folder = try extraFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let body = """
        i=0
        while [ $i -lt 1024 ]; do
          printf '%063d\\n' 0 >&2
          printf '%s\\n' '\(extraEnd)'
          i=$((i+1))
        done
        """
    let program = try extraScript(in: folder, body: body)
    let log = ExtraLog()
    let run = await extraCollect(MachineTool(program: program, log: log.add))
    #expect(run.error == nil && run.lines.count == 1024)
    #expect(log.all.filter { $0.count == 63 }.count == 1024)
}

@Test func a808_cancelEndsProcess() async throws {
    let folder = try extraFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let pidFile = folder.appendingPathComponent("pid").path
    let program = try extraScript(in: folder, body: "echo $$ > '\(pidFile)'\nexec sleep 30")
    let tool = MachineTool(program: program, log: { _ in })
    let task = Task { for try await _ in tool.run(.probe(sshName: "box", update: false)) {} }
    var pid: Int32 = 0
    for _ in 0..<100 {
        if let text = try? String(contentsOfFile: pidFile, encoding: .utf8), let value = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)) {
            pid = value
            break
        }
        try await Task.sleep(for: .milliseconds(50))
    }
    #expect(pid > 0)
    task.cancel()
    var gone = false
    for _ in 0..<100 {
        if kill(pid, 0) != 0 { gone = true; break }
        try await Task.sleep(for: .milliseconds(50))
    }
    #expect(gone, "the process is gone after the cancel")
}

@Test func a808_standardInputEmpty() async throws {
    let folder = try extraFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let program = try extraScript(in: folder, body: "n=$(cat | wc -c)\nif [ \"$n\" -eq 0 ]; then printf '%s\\n' '\(extraEnd)'; fi")
    let run = await extraCollect(MachineTool(program: program, log: { _ in }))
    #expect(run.error == nil && run.lines.count == 1)
}
