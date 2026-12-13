import Foundation
import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

private let a3119Key = PhoneGitKey(recordID: "home", workspaceID: "work")
private let a3119Rename = BNDiffEntry.with {
    $0.status = .renamed
    $0.oldPath = "Sources/Old.swift"
    $0.path = "Sources/Renamed.swift"
    $0.added = 1
    $0.removed = 1
}
private let a3119Header = "@@ -9,3 +14,4 @@ func greet()"
private let a3119Text = """
    diff --git a/Sources/Old.swift b/Sources/Renamed.swift
    \(a3119Header)
     func greet() {
    -    print("Hello")
    +    print("Hello, world")
    """

@MainActor
@Test func a3119_gitWithoutGitHubWorksAndOtherTargetsStayHidden() {
    var host = NeedsYouChiefSample.host
    host.record.id = a3119Key.recordID
    host.work.chief = ChiefState()
    host.work.projects = [.with { $0.projectID = "p"; $0.kind = .git }]
    host.work.workspaces = [.with { $0.workspaceID = a3119Key.workspaceID; $0.projectID = "p"; $0.state = .ready }]
    #expect(PhoneChangesEntry.available(a3119Key, on: [host]))
    #expect(!PhoneChangesEntry.available(.init(recordID: "other", workspaceID: "work"), on: [host]))
    #expect(!PhoneChangesEntry.available(.init(recordID: "home", workspaceID: "other"), on: [host]))
    host.catchingUp = true
    #expect(!PhoneChangesEntry.available(a3119Key, on: [host]))
    host.catchingUp = false
    host.work.projects[0].kind = .folder
    #expect(!PhoneChangesEntry.available(a3119Key, on: [host]))
    host.work.projects[0].kind = .git
    host.work.projects[0].chief = true
    #expect(!PhoneChangesEntry.available(a3119Key, on: [host]))
    host.work.projects[0].chief = false
    for state in [BNWorkspaceState.moved, .moving, .archived, .archiving, .restoring, .failed] {
        host.work.workspaces[0].state = state
        #expect(!PhoneChangesEntry.available(a3119Key, on: [host]))
    }
}

@Test func a3119_renamedFileUsesBothPathsPreservesHeaderAndNumbersInAPartialHunk() async throws {
    let source = PhoneChangesSource(key: a3119Key, machine: "Home", list: { BNWorkspaceDiff() }) { path, old in
        #expect(path == a3119Rename.path && old == a3119Rename.oldPath)
        return .with { $0.path = path; $0.text = a3119Text; $0.cut = true }
    }
    let result = try await source.diff(a3119Rename)
    let hunk = try #require(result.hunks.first)
    #expect(result.cut && hunk.header == a3119Header && result.columns == 2)
    #expect(hunk.lines.map(\.kind) == [.context, .removed, .added])
    #expect(hunk.lines.map(\.newLine) == [14, nil, 15])
    #expect(hunk.lines.map(\.oldLine) == [9, 10, nil])
    #expect(hunk.lines.last?.text == "    print(\"Hello, world\")")
}

@Test func a3119_binaryAndInvalidPathsNeverReachTheConnection() async throws {
    let source = PhoneChangesSource(key: a3119Key, machine: "Home", list: { BNWorkspaceDiff() }) { _, _ in
        Issue.record("An unreadable file reached diff_file")
        return BNFileDiff()
    }
    var file = a3119Rename
    file.binary = true
    let binary = try await source.diff(file)
    #expect(binary.hunks.isEmpty)
    file.binary = false
    for path in ["", "/tmp/file", "a/.Git/config", "../file", "a//b", "./file", "file\n", "a\0b"] {
        file.oldPath = path
        await #expect(throws: PhoneCreateError.self) { try await source.diff(file) }
    }
    #expect(throws: PhoneCreateError.self) {
        try PhoneFileChanges.parse("@@ -\(Int.max),1 +1,1 @@\n-text")
    }
}

@Test func a3119_deletedEmptyAndMismatchedFiles() async throws {
    let file = BNDiffEntry.with { $0.status = .deleted; $0.path = "a file"; $0.oldPath = "unexpected" }
    let source = PhoneChangesSource(key: a3119Key, machine: "Home", list: { BNWorkspaceDiff() }) { path, old in
        #expect(path == file.path && old.isEmpty)
        return .with { $0.path = path }
    }
    let empty = try await source.diff(file)
    #expect(empty.hunks.isEmpty && !empty.cut)
    let stale = PhoneChangesSource(key: a3119Key, machine: "Home", list: { BNWorkspaceDiff() }) { _, _ in
        .with { $0.path = "another file"; $0.text = a3119Text }
    }
    await #expect(throws: PhoneCreateError.self) { try await stale.diff(file) }
}

@MainActor
@Test func a3119_retryWinsAgainstSlowResponsesAndCancellation() async throws {
    typealias Load = PhoneChangesLoad<BNWorkspaceDiff>
    #expect(Load.slowHint(machine: "Home", waited: 0) == nil)
    #expect(Load.slowHint(machine: "Home", waited: Limits.slowHintAfter)?.contains("approval on Home") == true)
    let read = Load()
    let started = AsyncStream<Void>.makeStream()
    let resume = AsyncStream<Void>.makeStream()
    let old = Task {
        await read.read(machine: "Home") {
            started.continuation.finish()
            for await _ in resume.stream {}
            return .with { $0.base = "old" }
        }
    }
    for await _ in started.stream {}
    #expect(read.result == nil)
    await read.read(machine: "Home") { throw CommandError(code: .failedPrecondition, message: "No common commit") }
    if case .failure(let failure) = read.result {
        #expect(failure.message == "No common commit")
    } else {
        Issue.record("Missing git error")
    }
    await read.read(machine: "Home") { .with { $0.base = "latest" } }
    resume.continuation.finish()
    await old.value
    #expect(try read.result?.get().base == "latest")
    let cancelled = Task {
        await read.read(machine: "Home") {
            Issue.record("A cancelled request started")
            return BNWorkspaceDiff()
        }
    }
    cancelled.cancel()
    await cancelled.value
    #expect(try read.result?.get().base == "latest")
}

#if os(macOS)
import AppKit

@MainActor
@Test func a3119_expandTheFileAtNormalLargeAndNarrowSizes() async throws {
    let source = PhoneChangesSource(key: a3119Key, machine: "Home Mac", list: {
        .with { list in
            list.base = "origin/main"
            list.files = [a3119Rename, .with { $0.path = "Assets/Preview.png"; $0.status = .added; $0.binary = true }]
            list.added = 5
            list.removed = 3
            list.cut = true
            list.skipped = [.with { $0.path = "Data/archive.zip"; $0.bytes = 90_000_000 }]
        }
    }, file: { path, _ in
        .with {
            $0.path = path
            $0.text = a3119Text + "\n }\n@@ -105 +110,2 @@\n-Bye\n+Goodbye"
            $0.cut = true
        }
    })
    let sheet = PhoneChangesSheet(entry: PhoneChangesEntry(id: source.key) { source })
    let sizes: [(String, DynamicTypeSize, CGFloat)] = [
        ("normal", .large, PhoneSnapshot.points.width), ("large", PhoneTheme.largestTextSize, PhoneSnapshot.points.width),
        ("narrow", PhoneTheme.largestTextSize, 320)
    ]
    for (name, size, width) in sizes {
        let (window, view) = PhoneSnapshot.laidOutView(of: sheet.frame(width: width), dynamicTypeSize: size)
        defer { withExtendedLifetime(window) {} }
        func node(_ id: String) async throws -> A3012Node {
            for _ in 0..<100 {
                await Task.yield()
                view.layoutSubtreeIfNeeded()
                if let node = a3012Nodes(view).first(where: { $0.id == id }) { return node }
            }
            return try #require(a3012Nodes(view).first { $0.id == id })
        }
        let row = try await node("changes.file.0")
        _ = try await node("changes.skipped.0")
        #expect(row.press())
        _ = try await node("changes.diff")
        if let folder = ProcessInfo.processInfo.environment["A3119_SHOTS"], !folder.isEmpty {
            let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let png = try #require(bitmap.representation(using: .png, properties: [:]))
            let path = URL(fileURLWithPath: folder, isDirectory: true)
            try png.write(to: path.appendingPathComponent("changes-\(name).png"))
        }
    }
}
#endif
