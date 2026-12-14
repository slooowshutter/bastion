import BastionKit
import Foundation
import Observation
import os

struct PhoneChangesEntry: Identifiable {
    let id: PhoneGitKey
    let source: @MainActor () -> PhoneChangesSource?

    static func available(_ key: PhoneGitKey, on hosts: [PhoneHost]) -> Bool {
        target(key, on: hosts) != nil
    }

    private static func target(_ key: PhoneGitKey, on hosts: [PhoneHost]) -> PhoneArchiveTarget? {
        guard hosts.count(where: { $0.id == key.recordID }) == 1, let host = hosts.first(where: { $0.id == key.recordID }),
            PhoneMachineRow.link(of: host) == .connected, !host.catchingUp,
            host.work.workspaces.count(where: { $0.workspaceID == key.workspaceID }) == 1,
            let workspace = host.work.workspaces.first(where: { $0.workspaceID == key.workspaceID }),
            workspace.state == .ready, host.work.projects.count(where: { $0.projectID == workspace.projectID }) == 1
        else { return nil }
        return PhoneArchiveTarget(workspace, on: host)
    }

    @MainActor
    static func live(_ model: PhoneModel, _ key: PhoneGitKey) -> Self? {
        guard let shown = target(key, on: model.hosts), model.connection(ofRecord: key.recordID) != nil else { return nil }
        // Resolve the connection again while the sheet is up. A reconnect
        // or a workspace move must not leave the previous diff on screen.
        return Self(id: key) {
            guard target(key, on: model.hosts) == shown, let connection = model.connection(ofRecord: key.recordID) else { return nil }
            return PhoneChangesSource(
                key: key, connectionID: ObjectIdentifier(connection), machine: PhoneRoot.hostName(of: model, recordID: key.recordID),
                history: { PhoneBranchCheck.live(model, key) },
                list: { try await connection.diffWorkspace(workspaceID: key.workspaceID) },
                file: { path, oldPath in
                    try await connection.diffFile(workspaceID: key.workspaceID, path: path, oldPath: oldPath)
                })
        }
    }
}

struct PhoneChangesSource: Sendable {
    let key: PhoneGitKey
    var connectionID: ObjectIdentifier?
    let machine: String
    var history: (@MainActor @Sendable () -> PhoneBranchCheck?)?
    let list: @Sendable () async throws -> BNWorkspaceDiff
    let file: @Sendable (String, String) async throws -> BNFileDiff

    static func valid(_ path: String) -> Bool {
        !path.isEmpty && !path.unicodeScalars.contains { $0.properties.generalCategory == .control || $0.properties.isBidiControl }
            && path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy {
                !$0.isEmpty && $0 != "." && $0 != ".." && $0.lowercased() != ".git"
            }
    }

    func diff(_ entry: BNDiffEntry) async throws -> PhoneFileChanges {
        guard !entry.binary else { return PhoneFileChanges(hunks: [], cut: false) }
        let oldPath = entry.status == .renamed ? entry.oldPath : ""
        guard Self.valid(entry.path), entry.status != .renamed || Self.valid(oldPath) else {
            throw PhoneCreateError(message: "The Mac returned an invalid file path. Refresh Changes.")
        }
        try Task.checkCancellation()
        let reply = try await file(entry.path, oldPath)
        try Task.checkCancellation()
        guard reply.path.utf8.elementsEqual(entry.path.utf8) else {
            throw PhoneCreateError(message: "The Mac returned a different file. Refresh Changes.")
        }
        return PhoneFileChanges(hunks: try PhoneFileChanges.parse(reply.text), cut: reply.cut)
    }
}

struct PhoneFileChanges: Sendable {
    enum Row: Sendable {
        case heading(Int)
        case line(Int, Int)
    }

    let hunks: [DiffHunk]
    let cut: Bool
    let columns: Int
    let rows: [Row]

    init(hunks: [DiffHunk], cut: Bool) {
        self.hunks = hunks
        self.cut = cut
        let last = hunks.reduce(0) { largest, hunk in
            let old = hunk.lines.last { $0.oldLine != nil }?.oldLine ?? 0
            let new = hunk.lines.last { $0.newLine != nil }?.newLine ?? 0
            return max(largest, old, new)
        }
        columns = String(last).count
        // A single hunk can contain the entire file. Give the lazy stack one
        // position per line, indexed once on the same task as the parser.
        var index: [Row] = []
        for (h, hunk) in hunks.enumerated() {
            index.append(.heading(h))
            for line in hunk.lines.indices { index.append(.line(h, line)) }
        }
        rows = index
    }

    static func parse(_ text: String) throws -> [DiffHunk] {
        // UnifiedDiff builds Int line numbers and increments them. Leave
        // room for every possible line before passing it untrusted headers.
        let bound = Int.max - text.utf8.count
        let digit = UInt8(ascii: "0")...UInt8(ascii: "9")
        for line in text.utf8.split(separator: UInt8(ascii: "\n")) where line.starts(with: "@@ -".utf8) {
            let range = line.dropFirst("@@ -".utf8.count).prefix { $0 != UInt8(ascii: "@") }
            for field in range.split(whereSeparator: { !digit.contains($0) }) {
                guard let number = Int(String(decoding: field, as: UTF8.self)), number <= bound else {
                    throw PhoneCreateError(message: "The Mac returned an invalid diff header.")
                }
            }
        }
        return UnifiedDiff.parse(text)
    }
}

/// One pending read of a list or file. Neither a retry nor dismissal
/// waits for a previous connection to finish.
@MainActor @Observable
final class PhoneChangesLoad<Value: Sendable> {
    private(set) var result: Result<Value, PhoneCreateError>?
    private(set) var started = Date()
    private var current = UUID()

    func read(machine: String, _ operation: @Sendable () async throws -> Value) async {
        guard !Task.isCancelled else { return }
        let mine = UUID()
        current = mine
        started = Date()
        result = nil
        do {
            let value = try await operation()
            guard current == mine, !Task.isCancelled else { return }
            result = .success(value)
        } catch {
            guard current == mine, !Task.isCancelled else { return }
            let log = Logger(subsystem: "com.marclamy.bastion", category: "phone-changes")
            log.error("Reading changes failed: \(String(describing: error), privacy: .private)")
            result = .failure(PhoneCreateError.of(error, host: machine))
        }
    }

    static func slowHint(machine: String, waited: TimeInterval) -> String? {
        guard waited >= Limits.slowHintAfter else { return nil }
        return "No answer from git for \(Int(waited)) s. macOS may be waiting for an approval on \(machine)."
    }
}
