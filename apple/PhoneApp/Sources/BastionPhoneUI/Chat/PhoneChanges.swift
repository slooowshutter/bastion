import BastionKit
import Foundation
import Observation
import os

struct PhoneChangesEntry: Identifiable {
    let id: PhoneGitKey
    var step: PhoneStepFile.Visit?
    let source: @MainActor () -> PhoneChangesSource?

    static func available(_ key: PhoneGitKey, on hosts: [PhoneHost]) -> Bool {
        target(key, on: hosts) != nil
    }

    private static func target(_ key: PhoneGitKey, on hosts: [PhoneHost]) -> BNWorkspace? {
        guard hosts.count(where: { $0.id == key.recordID }) == 1, let host = hosts.first(where: { $0.id == key.recordID }),
            PhoneMachineRow.link(of: host) == .connected, !host.catchingUp,
            host.work.workspaces.count(where: { $0.workspaceID == key.workspaceID }) == 1,
            let workspace = host.work.workspaces.first(where: { $0.workspaceID == key.workspaceID }),
            workspace.workspaceID.utf8.elementsEqual(key.workspaceID.utf8),
            workspace.state == .ready, workspace.movedMs == 0, workspace.archivedMs == 0,
            workspace.movedToHostID.isEmpty,
            host.work.projects.count(where: { $0.projectID == workspace.projectID }) == 1,
            PhoneArchiveTarget(workspace, on: host) != nil
        else { return nil }
        return workspace
    }

    struct Scope: Equatable, Sendable {
        let machine: PhoneMachineLink.ID
        let workspace: PhoneGitKey
        let created: UInt64
        let projectCreated: UInt64
        let project, organization, origin, base, branch: Data
        let watch: ObjectIdentifier?
        let chat, session: Data?
        let chatCreated: UInt64?

        @MainActor init?(_ model: PhoneModel, _ key: PhoneGitKey, on link: PhoneMachineLink) {
            // A pending move keeps Ship details visible but must retire live diff reads.
            guard link.id.epoch != nil, link.id.commandGeneration > 0,
                  let target = PhoneChangesEntry.target(key, on: model.hosts), target.moveID.isEmpty,
                  !target.branch.isEmpty, !target.projectID.isEmpty,
                  let row = link.host.work.projects.first(where: { $0.projectID == target.projectID }),
                  row.projectID.utf8.elementsEqual(target.projectID.utf8) else { return nil }
            machine = link.id
            workspace = key
            created = target.createdMs
            projectCreated = row.createdMs
            project = Data(row.projectID.utf8)
            organization = Data(row.organizationID.utf8)
            origin = Data(row.originURL.utf8)
            base = Data(row.settings.baseBranch.utf8)
            branch = Data(target.branch.utf8)
            // Ship can open Changes without watching any chat.
            let watched = model.chatRecordID == key.recordID ? model.chat : nil
            if let watched, watched.state.chat.workspaceID == key.workspaceID || link.host.work.chats.contains(where: {
                $0.chatID == watched.chatID && $0.workspaceID == key.workspaceID
            }) {
                let matches = link.host.work.chats.filter { $0.chatID == watched.chatID }
                guard !model.chatCatchingUp, matches.count == 1, let tab = matches.first,
                      tab.chatID.utf8.elementsEqual(watched.chatID.utf8),
                      tab.workspaceID.utf8.elementsEqual(key.workspaceID.utf8),
                      watched.state.chat.chatID.utf8.elementsEqual(tab.chatID.utf8),
                      watched.state.chat.workspaceID.utf8.elementsEqual(key.workspaceID.utf8),
                      watched.state.chat.createdMs == tab.createdMs,
                      watched.state.chat.nativeSessionID.utf8.elementsEqual(tab.nativeSessionID.utf8) else { return nil }
                watch = ObjectIdentifier(watched)
                chat = Data(tab.chatID.utf8)
                session = Data(tab.nativeSessionID.utf8)
                chatCreated = tab.createdMs
            } else {
                watch = nil
                chat = nil
                session = nil
                chatCreated = nil
            }
        }
    }

    @MainActor
    static func live(_ model: PhoneModel, _ key: PhoneGitKey) -> Self? {
        let review = PhoneReviewSource(model: model, key: key)
        guard let link = review.shipLink, let scope = Scope(model, key, on: link) else { return nil }
        let connection = link.connection
        let watched = model.chat
        let generation = scope.machine.commandGeneration
        let host = scope.machine.source.hostID
        let current: @MainActor @Sendable () -> Bool = {
            guard let now = review.shipLink, now.connection === connection,
                  scope.watch == nil || model.chat === watched else { return false }
            return Scope(model, key, on: now) == scope
        }
        return Self(id: key) {
            guard current() else { return nil }
            return PhoneChangesSource(
                key: key, connectionID: ObjectIdentifier(connection), scope: scope,
                machine: PhoneRoot.hostName(of: model, recordID: key.recordID),
                history: { PhoneBranchCheck.live(model, key) },
                list: {
                    let reply = try await connection.readChanges(workspaceID: key.workspaceID, generation: generation, expectedHostID: host)
                    guard case .diff(let list) = reply else { throw PhoneChangesSource.unavailable }
                    return list
                },
                file: { path, oldPath in
                    let reply = try await connection.readChanges(workspaceID: key.workspaceID, path: path, oldPath: oldPath,
                                                                 generation: generation, expectedHostID: host)
                    guard case .fileDiff(let file) = reply else { throw PhoneChangesSource.unavailable }
                    return file
                }).bound(to: current)
        }
    }
}

struct PhoneChangesSource: Sendable {
    let key: PhoneGitKey
    var connectionID: ObjectIdentifier?
    var scope: PhoneChangesEntry.Scope?
    let machine: String
    var history: (@MainActor @Sendable () -> PhoneBranchCheck?)?
    let list: @Sendable () async throws -> BNWorkspaceDiff
    let file: @Sendable (String, String) async throws -> BNFileDiff

    static var unavailable: PhoneCreateError {
        PhoneCreateError(message: "The workspace or connection changed. Reopen Changes.")
    }

    // A sheet or card may retain the original callbacks after the current
    // source disappears. Check the visit at both ends of each read.
    func bound(to current: @escaping @MainActor @Sendable () -> Bool) -> Self {
        let check: @MainActor @Sendable () throws -> Void = {
            try Task.checkCancellation()
            guard current() else { throw Self.unavailable }
        }
        return Self(key: key, connectionID: connectionID, scope: scope, machine: machine,
                    history: { current() ? history?() : nil },
                    list: {
                        try await check()
                        let value = try await list()
                        try await check()
                        return value
                    },
                    file: { path, old in
                        try await check()
                        let value = try await file(path, old)
                        try await check()
                        return value
                    })
    }

    static func valid(_ path: String) -> Bool {
        BNWorkspaceDiff.validStepPath(path)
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
