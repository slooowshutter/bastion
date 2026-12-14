import BastionKit
import SwiftUI
import os

/// The identity of a recorded call and the one changed file its typed title named.
/// A step never carries a command, raw tool input, or file contents into the sheet.
struct PhoneStepFile: Equatable, Sendable {
    let item: String
    let turn: String
    let timestamp: UInt64
    let revision: Int
    let kind: PhoneStep.Kind
    let reference: String
    let file: BNDiffEntry
    let base: String
    let mergeBase: String

    private static func safe(_ path: String) -> Bool {
        guard PhoneChangesSource.valid(path), let parsed = ChatRows.relativeFile(path), parsed.line == nil,
              parsed.path.utf8.elementsEqual(path.utf8), !EnvFile.isEnvFile(path.lowercased()), !ToolCallText.sensitive(path)
        else { return false }
        return !path.lowercased().unicodeScalars.split(separator: "/").contains { component in
            let part = String(component)
            return ToolCallText.sensitive(part) || part.hasPrefix(".") || part.contains("credential") || part.contains("secret") ||
                part.hasSuffix(".pem") || part.hasSuffix(".key") || part.hasSuffix(".p12") ||
                part.hasPrefix("id_rsa") || part.hasPrefix("id_ed25519")
        }
    }

    private static func eligible(_ entry: ChatEntry) -> Bool {
        guard !entry.isStreaming, !entry.turnID.isEmpty, entry.tsMs > 0,
              case .item(let item) = entry.body, item.kind == .toolCall,
              item.toolKind == .read || item.toolKind == .edit, item.status == .completed,
              !item.redacted, !item.synthetic, !item.textCut, !item.inputCut, !item.outputCut, item.parentItemID.isEmpty,
              item.inputJson != #"{"cut":true}"#, !ToolCallText.sensitive(item.inputJson), !ToolCallText.sensitive(item.output)
        else { return false }
        return true
    }

    /// Keep Markdown and copy behaviour in the ordinary chat unchanged. Only the
    /// eligible tools are folded here with Mac-style file references enabled.
    static func links(in state: ChatState, diff: BNWorkspaceDiff) -> [String: Self] {
        let entries = state.entries.filter(eligible)
        guard !entries.isEmpty, !diff.base.isEmpty, !diff.mergeBase.isEmpty, diff.skipped.isEmpty else { return [:] }
        do {
            try diff.checkForStep()
        } catch {
            let log = Logger(subsystem: "com.marclamy.bastion", category: "phone-changes")
            log.error("Cannot link steps to changes: \(String(describing: error), privacy: .private)")
            return [:]
        }
        let files = Dictionary(uniqueKeysWithValues: diff.files.map { ($0.path, $0) })
        let renamed = Set(diff.files.lazy.filter { $0.status == .renamed }.map(\.oldPath))
        let candidates = Dictionary(grouping: entries, by: \.id)
        var tools = ChatState()
        tools.entries = entries
        let observations = LoadedToolCall.Observations(in: state)
        let rows = ChatRows.make(tools, nestedRuns: [], timeZone: .current, locale: .current, agents: [], fileReferences: true)
        var links: [String: Self] = [:]
        for case .tools(let group) in rows {
            for line in group.lines {
                guard observations[line] != nil, let entry = candidates[line.id]?.first, case .item(let value) = entry.body,
                      let ref = line.fileReference, let path = ChatRows.relativeFile(ref)?.path, safe(path),
                      path == ref || (files[ref] == nil && !renamed.contains(ref)),
                      let file = files[path], file.path.utf8.elementsEqual(path.utf8),
                      !file.binary, file.hasAdded, file.hasRemoved, file.added > 0 || file.removed > 0,
                      file.status == .modified || file.status == .added,
                      file.status != .added || file.removed == 0 else { continue }
                links[line.id] = Self(item: line.id, turn: entry.turnID, timestamp: entry.tsMs, revision: value.hashValue,
                                      kind: .of(verb: line.verb), reference: ref, file: file,
                                      base: diff.base, mergeBase: diff.mergeBase)
            }
        }
        return links
    }

    func matches(_ step: PhoneStep) -> Bool {
        step.observed && step.status == .done && step.kind == kind && !step.redacted && !step.outputCut
            && item.utf8.elementsEqual(step.id.utf8) && reference.utf8.elementsEqual(step.preview.utf8)
    }

    func matches(in state: ChatState) -> Bool {
        let claims = state.entries.filter { entry in
            if entry.id == item { return true }
            guard case .item(let value) = entry.body else { return false }
            return value.itemID == item
        }
        guard claims.count == 1, let row = claims.first, Self.eligible(row),
              row.id.utf8.elementsEqual(item.utf8), row.turnID.utf8.elementsEqual(turn.utf8), row.tsMs == timestamp,
              case .item(let value) = row.body, value.hashValue == revision, value.itemID.utf8.elementsEqual(item.utf8),
              value.title.utf8.elementsEqual(reference.utf8) else { return false }
        return value.toolKind == .read ? kind == .read : kind == .edit
    }

    private static var unavailable: PhoneCreateError {
        PhoneCreateError(message: "This file’s changes are no longer available. Open Changes again.")
    }

    /// The bound read has already validated the returned list, including old and skipped paths.
    func matches(_ diff: BNWorkspaceDiff) -> Bool {
        !diff.cut && diff.skipped.isEmpty && diff.base.utf8.elementsEqual(base.utf8)
            && diff.mergeBase.utf8.elementsEqual(mergeBase.utf8)
            && (reference == file.path || !diff.files.contains(where: { $0.path == reference || $0.oldPath == reference }))
            && diff.files.first(where: { $0.path.utf8.elementsEqual(file.path.utf8) }) == file
    }

    func changes(_ reply: BNFileDiff) throws -> PhoneFileChanges {
        guard !reply.cut, reply.path.utf8.elementsEqual(file.path.utf8),
              !ToolCallText.hasPrivateContent(reply.text) else { throw Self.unavailable }
        let hunks = try PhoneFileChanges.parse(reply.text)
        var added = 0, removed = 0
        for hunk in hunks {
            let plus = hunk.lines.count(where: { $0.kind == .added })
            let minus = hunk.lines.count(where: { $0.kind == .removed })
            let shared = hunk.lines.count(where: { $0.kind == .context })
            guard hunk.newCount == shared + plus, hunk.oldCount == shared + minus else { throw Self.unavailable }
            added += plus
            removed += minus
        }
        guard added == file.added, removed == file.removed else { throw Self.unavailable }
        return PhoneFileChanges(hunks: hunks, cut: false)
    }

    struct Owner: Equatable, Sendable {
        let chat: PhoneAgentCalls.ID
        let machine: PhoneMachineLink.ID
        let sequence: UInt64
        let oldest: UInt64
        let branch: Data
        let session: Data

        @MainActor init?(_ model: PhoneModel, values: ChatValues) {
            guard !values.running, !ChatScreen.isWaiting(values), let calls = PhoneAgentCalls(model, values: values),
                  calls.id.parent.isEmpty, BastionID.isValid(calls.id.workspace), calls.id.epoch != nil,
                  calls.id.created > 0, calls.id.projectCreated > 0, calls.id.chatCreated > 0,
                  let link = PhoneMachineLink(calls.id.ref.recordID, hosts: model.hosts, connection: calls.connection,
                                              generation: calls.id.generation),
                  link.host.work.projects.first(where: { $0.projectID == calls.id.project })?.kind == .git,
                  let state = model.chat?.state, state.lastSeq > 0, state.approvals.isEmpty, state.queue.isEmpty,
                  state.sessionState == .idle || state.sessionState == .exited,
                  link.host.work.chats.first(where: { $0.chatID == calls.id.ref.chatID })?.lastSeq == state.lastSeq
            else { return nil }
            chat = calls.id
            machine = link.id
            sequence = state.lastSeq
            oldest = state.oldestSeq
            branch = Data(chat.branch.utf8)
            session = Data(chat.session.utf8)
        }
    }

    struct Visit: Sendable {
        let id: UUID
        let file: BNDiffEntry
        let read: @Sendable () async throws -> PhoneFileChanges
    }

    struct Source: Sendable {
        let owner: Owner
        let current: @MainActor @Sendable () -> (connection: Connection, state: ChatState)?

        @MainActor init?(_ model: PhoneModel, values: ChatValues) {
            guard let owner = Owner(model, values: values) else { return nil }
            self.owner = owner
            current = { [weak model] in
                let chat = owner.chat
                guard let model, let values = PhoneRoot.chatValues(of: model, recordID: chat.ref.recordID, workspaceID: chat.workspace),
                      Owner(model, values: values) == owner, let state = model.chat?.state,
                      let connection = model.connection(ofRecord: chat.ref.recordID) else { return nil }
                return (connection, state)
            }
        }

        @MainActor func entry(
            for link: PhoneStepFile, preview: PhoneChangesEntry, visit: UUID,
            visible: @escaping @MainActor @Sendable () -> Bool
        ) -> PhoneChangesEntry? {
            let key = preview.id
            let machine = owner.machine
            guard key.workspaceID == owner.chat.workspace, key.recordID == owner.chat.ref.recordID,
                  let live = current(), link.matches(in: live.state), preview.source() != nil else { return nil }
            let connection = live.connection
            let active: @MainActor @Sendable () -> PhoneChangesSource? = {
                guard visible(), let latest = current(), link.matches(in: latest.state),
                      let source = preview.source(), source.connectionID == machine.source.connection else { return nil }
                return source
            }
            // Refresh and retry repeat the entire check. No command can fall back to another Mac.
            let step = Visit(id: visit, file: link.file) {
                guard await active() != nil else { throw PhoneStepFile.unavailable }
                let diff = try await connection.diffWorkspace(workspaceID: key.workspaceID, generation: machine.commandGeneration,
                                                              expectedHostID: machine.source.hostID)
                guard link.matches(diff), await active() != nil else { throw PhoneStepFile.unavailable }
                let reply = try await connection.diffFile(workspaceID: key.workspaceID, path: link.file.path,
                                                          generation: machine.commandGeneration, expectedHostID: machine.source.hostID)
                let changes = try link.changes(reply)
                guard await active() != nil else { throw PhoneStepFile.unavailable }
                return changes
            }
            return PhoneChangesEntry(id: key, step: step, source: active)
        }
    }
}

struct PhoneStepFileLinks: Sendable {
    let files: [String: PhoneStepFile]
    let open: @MainActor @Sendable (PhoneStepFile) -> Void
}

extension EnvironmentValues {
    @Entry var phoneStepFiles: PhoneStepFileLinks?
}
