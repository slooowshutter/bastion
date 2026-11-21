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

// The lead (20 Nov): `TOOL_OUTPUT_MAX_BYTES` is the line limit of the
// machine tool on the client too (CONTRACTS-8.md section 12, S8c). This test
// was written before S8c and sent a line of 100,000 bytes that it expected
// whole; the contract drops a line over the limit. A long line under the
// limit comes whole, one over it is dropped, and the next line still reads.
@Test(.timeLimit(.minutes(1))) func a808_longLine() async throws {
    let folder = try extraFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let under = String(repeating: "x", count: Limits.toolOutputMaxBytes - 1_000)
    let over = String(repeating: "y", count: Limits.toolOutputMaxBytes + 1_000)
    let check = { (pad: String) in #"{"kind":"check","name":"git","ok":true,"required":true,"value":"\#(pad)","text":"","command":""}"# }
    let program = try extraScript(in: folder, body: "printf '%s\\n' '\(check(under))' '\(check(over))' '\(check("z"))'")
    let run = await extraCollect(MachineTool(program: program, log: { _ in }))
    #expect(run.error == nil)
    let values = run.lines.compactMap { line -> Int? in if case .check(let check) = line { return check.value.count }; return nil }
    #expect(values == [under.count, 1], "the line over the limit is dropped, the next one reads")
}

@Test(.timeLimit(.minutes(1))) func a808_lastLineWithoutEnd() async throws {
    let folder = try extraFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let program = try extraScript(in: folder, body: "printf '%s' '\(extraEnd)'")
    let run = await extraCollect(MachineTool(program: program, log: { _ in }))
    #expect(run.error == nil && run.lines.count == 1)
}

@Test(.timeLimit(.minutes(1))) func a808_bothPipesFill() async throws {
    let folder = try extraFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let body = """
        i=0
        while [ $i -lt 4096 ]; do
          printf '%063d\\n' 0 >&2
          printf '%s\\n' '\(extraEnd)'
          i=$((i+1))
        done
        """
    let program = try extraScript(in: folder, body: body)
    let log = ExtraLog()
    let run = await extraCollect(MachineTool(program: program, log: log.add))
    #expect(run.error == nil && run.lines.count == 4096)
    #expect(log.all.filter { $0.count == 63 }.count == 4096)
}

@Test(.timeLimit(.minutes(1))) func a808_cancelEndsProcess() async throws {
    let folder = try extraFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let pidFile = folder.appendingPathComponent("pid").path
    let childFile = folder.appendingPathComponent("child").path
    // The tool has a child, as the real one has (ssh).
    let program = try extraScript(in: folder, body: "sleep 30 &\necho $! > '\(childFile)'\necho $$ > '\(pidFile)'\nwait")
    let tool = MachineTool(program: program, log: { _ in })
    let task = Task { for try await _ in tool.run(.probe(sshName: "box", update: false)) {} }
    func pidIn(_ path: String) -> Int32? {
        (try? String(contentsOfFile: path, encoding: .utf8)).flatMap { Int32($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }
    var pids: (Int32, Int32)?
    for _ in 0..<100 {
        if let tool = pidIn(pidFile), let child = pidIn(childFile) { pids = (tool, child); break }
        try await Task.sleep(for: .milliseconds(50))
    }
    let (toolPid, childPid) = try #require(pids)
    task.cancel()
    var gone = false
    for _ in 0..<100 {
        if kill(toolPid, 0) != 0 && kill(childPid, 0) != 0 { gone = true; break }
        try await Task.sleep(for: .milliseconds(50))
    }
    #expect(gone, "the tool and its child are gone after the cancel")
    _ = await task.result
}

@Test(.timeLimit(.minutes(1))) func a808_stdoutLineOverCapDropped() async throws {
    let folder = try extraFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    // 1 MB with no line end, then a whole line: the long one is dropped, the run ends.
    let program = try extraScript(in: folder, body: "head -c 1048576 /dev/zero | tr '\\0' x\nprintf '\\n%s\\n' '\(extraEnd)'")
    let log = ExtraLog()
    let run = await extraCollect(MachineTool(program: program, log: log.add))
    #expect(run.error == nil && run.lines.count == 1)
    #expect(log.all.filter { $0.contains("dropped") }.count == 1)
    #expect(log.all.allSatisfy { $0.count < 200 }, "no long line reaches the log")
}

@Test(.timeLimit(.minutes(1))) func a808_stderrKeepsLastBytes() async throws {
    let folder = try extraFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let program = try extraScript(in: folder, body: "head -c 1048576 /dev/zero | tr '\\0' x >&2\nprintf 'END' >&2")
    let log = ExtraLog()
    let run = await extraCollect(MachineTool(program: program, log: log.add))
    #expect(run.error == nil)
    let kept = log.all.filter { $0.hasSuffix("END") }
    #expect(kept.count == 1 && kept[0].utf8.count == 65_536)
}

@Test(.timeLimit(.minutes(1))) func a808_standardInputEmpty() async throws {
    let folder = try extraFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let program = try extraScript(in: folder, body: "n=$(cat | wc -c)\nif [ \"$n\" -eq 0 ]; then printf '%s\\n' '\(extraEnd)'; fi")
    let run = await extraCollect(MachineTool(program: program, log: { _ in }))
    #expect(run.error == nil && run.lines.count == 1)
}
