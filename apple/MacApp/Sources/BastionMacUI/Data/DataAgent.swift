import BastionKit
import Foundation

enum DataAgentError: String, Error {
    case production = "Production data may contain personal information. You can’t send it from here because Bastion can’t verify the provider and model."
    case source = "Refresh the connection list and open a verified Local or Remote database."
    case destination = "Select an idle chat with a known agent and model on this connected machine."
    case rows = "Select at least one row to attach."
    case redisName = "Only plain, nonsensitive Redis key names can be attached."
    case changed = "The result, selection or chat changed. Preview again."
    case definition = "Only a complete CREATE definition without comments, sensitive values or string literals can be attached."
    case invalid = "The displayed result is incomplete or too large to attach."
    case duplicate = "This chat already has a Data attachment. Remove it before adding another."
}

/// Keep destination checks independent of transient activity such as read receipts.
struct DataAgentTarget: Equatable {
    let chat: ShownChat
    let link: ObjectIdentifier
    let machine: String
    let title: String
    let created: UInt64
    let session: String
    let agent: BNAgent
    let account: String
    let model: String
    let revision: UUID?
}

struct DataAgentFile: Sendable {
    let name: String
    let label: String
    let mediaType: String
    let text: String
    let disclosure: String
    let previewCounts: String?

    static func isProduction(_ tag: BNDataTag, sources: [BNDataSource]) -> Bool {
        tag == .production || sources.contains {
            $0.key.localizedCaseInsensitiveContains("prod") || $0.path.localizedCaseInsensitiveContains("prod")
        }
    }

    init(result: BNDataResult, selected: IndexSet?) throws {
        let count = result.rows.count
        var shown = result
        if let selected {
            guard selected.count <= Limits.dataPageRows else { throw DataAgentError.invalid }
            guard !selected.isEmpty, selected.allSatisfy(result.rows.indices.contains) else { throw DataAgentError.rows }
            shown.rows = selected.map { result.rows[$0] }
        } else if count > Limits.dataQueryRowsMax {
            throw DataAgentError.invalid
        }
        guard !shown.rows.isEmpty, !shown.hasError, !shown.columns.isEmpty else { throw DataAgentError.invalid }
        let export = try DataExport(shown, as: .markdown, forChat: true)
        guard export.text.utf8.count <= Limits.attachmentMaxBytes else { throw DataAgentError.invalid }
        let rows = "\(shown.rows.count) \(shown.rows.count == 1 ? "row" : "rows")"
        label = (selected == nil ? "Query result" : "Selection") + " · \(rows)"
        name = selected == nil ? "query-result.md" : "selected-rows.md"
        text = export.text
        mediaType = "text/markdown"
        var notes = [selected == nil ? "Displayed result only." : "\(shown.rows.count) of \(count) displayed rows."]
        if result.more { notes.append("More rows excluded.") }
        if !result.notice.isEmpty { notes.append("The database reported a notice. Other results may be missing.") }
        if export.shortened { notes.append("Long values shortened.") }
        if export.omitted { notes.append("Sensitive or binary values masked as [omitted].") }
        disclosure = notes.joined(separator: " ")

        var counts: [String] = []
        if export.omittedCells > 0 {
            counts.append("\(export.omittedCells) \(export.omittedCells == 1 ? "cell" : "cells") omitted")
        }
        if export.omittedHeaders > 0 {
            counts.append("\(export.omittedHeaders) \(export.omittedHeaders == 1 ? "header" : "headers") omitted")
        }
        if export.visibleCuts > 0 {
            counts.append("\(export.visibleCuts) \(export.visibleCuts == 1 ? "cell" : "cells") shortened")
        }
        previewCounts = counts.isEmpty ? nil : counts.joined(separator: " · ")
    }

    static func safeRedisName(_ name: String) -> Bool {
        !name.contains(/(?i)(?:^|[.:_-])(?:sk[-_]|gh[pousr]_|github_pat_|xox[baprs]-|eyJ[\w-]+\.)/) &&
            !name.contains(/(?i)(?:^|[.:_-])(?:\.?env|pass(?:word|wd)?|pwd|token|key|auth|authorization|access|secret|credentials?|cookie|session|signature|dsn|api[_-]?key|bearer|private)(?:[.:_-]|$)/) &&
            !DataExport.unsafeForChat(name) && !DataExport.hasPrivateContent(name) &&
            !name.split(separator: ":").contains(where: { DataExport.hasPrivateContent(String($0)) })
    }

    init(redis key: BNRedisKey, count: UInt64?, source: BNRedisSource) throws {
        guard !Self.isProduction(source.tag, sources: [source.source]) else { throw DataAgentError.production }
        guard source.tag == .local || source.tag == .remote, source.hasSource,
              !source.source.key.isEmpty, !source.source.path.isEmpty, !source.sourceID.isEmpty,
              key.request.target.sourceID == source.sourceID else { throw DataAgentError.source }

        let bytes = key.request.key
        guard !bytes.isEmpty, bytes.count <= Limits.dataCellMaxBytes,
              let name = String(bytes: bytes, encoding: .utf8),
              name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "._-:".contains($0)) }),
              name.split(separator: ":", omittingEmptySubsequences: false).allSatisfy({ part in
                  guard let first = part.first else { return false }
                  return (first.isLetter || first.isNumber) && part.caseInsensitiveCompare(source.host) != .orderedSame
              }),
              Self.safeRedisName(name)
        else { throw DataAgentError.redisName }

        let type = switch key.kind {
        case "string", "hash", "list", "set", "stream": key.kind
        case "zset": "sorted set"
        case "ReJSON-RL": "JSON"
        default: throw DataAgentError.changed
        }
        var summary = name + ": " + type
        if let size = key.sizeLabel(count: count) { summary += ", " + size }
        guard summary.utf8.count <= Limits.attachmentMaxBytes else { throw DataAgentError.invalid }
        self.name = "redis-key.txt"
        label = "Redis key"
        mediaType = "text/plain"
        text = summary
        disclosure = "Only this key label. No values, connection details or live access."
        previewCounts = nil
    }

    init(definition: String, kind: BNDataObjectKind) throws {
        guard definition.utf8.count <= Limits.dataResultBytes,
              (kind == .table && definition.contains(/(?i)^\s*create\s+table\s+\S/) && definition.contains(/\([\s\S]+\)/))
                || (kind == .view && definition.contains(/(?i)^\s*create\s+view\s+\S/) && definition.contains(/(?i)\bas\s+\S/)),
              !definition.contains(/--|\/\*|'|;(?=\s*\S)/),
              !DataExport.hasPrivateContent(definition), !DataExport.unsafeForChat(definition)
        else { throw DataAgentError.definition }
        name = "definition.sql"
        label = "CREATE \(kind == .table ? "TABLE" : "VIEW")"
        mediaType = "text/plain"
        text = definition
        disclosure = "Complete definition from the database. No rows included."
        previewCounts = nil
    }
}

/// Consent belongs to one displayed result and one chat, on this particular connection.
@MainActor
final class DataAgentProposal: Identifiable {
    let file: DataAgentFile
    let target: DataAgentTarget
    let generation: Int
    private weak var controller: ChatController?
    private weak var link: Connection?
    private weak var source: DataModel?
    private let current: @MainActor () -> Bool
    private enum Decision { case waiting, approved, cancelled }
    private var decision = Decision.waiting

    private init(file: DataAgentFile, target: DataAgentTarget, generation: Int, controller: ChatController,
                 link: Connection, source: DataModel, current: @escaping @MainActor () -> Bool) {
        self.file = file
        self.target = target
        self.generation = generation
        self.controller = controller
        self.link = link
        self.source = source
        self.current = current
    }

    // While the shape preview or upload is in flight, returning to the same
    // chat cannot revive consent. A chat behind Data may have no watch.
    private struct ShapeVisit: Equatable {
        let workspaceCreated: UInt64
        let choice: UUID?
        let watch: UUID?

        @MainActor init?(_ target: ShownChat, in chat: ChatController) {
            guard let selection = chat.selection(), selection.hostID == target.hostID,
                  selection.workspace.workspaceID == target.workspaceID else { return nil }
            let pane = chat.slots[target.chatID]
            let followed = chat.follows.chats[ChatKey(hostID: target.hostID, chatID: target.chatID)]
            if let pane, pane.chat != target || followed != nil { return nil }
            if let followed, followed.chat != target { return nil }
            workspaceCreated = selection.workspace.createdMs
            choice = chat.chatChoices[target.workspaceID]
            watch = pane?.approvalVisit ?? followed?.approvalVisit
        }
    }

    static func prepare(_ model: DataModel, shape: DataShapeAttachment? = nil) async throws -> DataAgentProposal {
        guard let source = model.selected else { throw DataAgentError.source }
        guard !DataAgentFile.isProduction(source.tag, sources: source.sources) else { throw DataAgentError.production }
        guard model.currentDiscovery, !model.selectedID.isEmpty, model.connectionState(model.selectedID) == .open,
              model.connections.filter({ $0.connectionID == model.selectedID }).count == 1,
              source.tag == .local || source.tag == .remote, source.kind == .sqlite || source.kind == .postgres
        else { throw DataAgentError.source }
        guard !model.busy, model.error == nil else { throw DataAgentError.changed }
        let render: @Sendable () throws -> DataAgentFile
        let rows = model.selectedRows
        guard shape == nil || model.page == .rows else { throw DataAgentError.changed }
        switch model.page {
        case .rows:
            if let shape {
                let sample = shape.report.shape, source = shape.report.source, group = shape.group
                render = { try DataAgentFile(shape: sample, group: group, filtered: source.filtered, more: source.more) }
            } else {
                guard let result = model.rows, model.object != nil, !rows.isEmpty else { throw DataAgentError.rows }
                render = { try DataAgentFile(result: result, selected: rows) }
            }
        case .console:
            guard let result = model.console, model.stoppedQuery == nil, model.consoleStatement?.matchesDocument(model.sql) == true
            else { throw DataAgentError.changed }
            render = { try DataAgentFile(result: result, selected: nil) }
        case .structure, .sql:
            guard source.kind == .sqlite, let table = model.currentStructure else { throw DataAgentError.definition }
            render = { try DataAgentFile(definition: table.definition, kind: table.object.kind) }
        }
        guard let chat = model.attachmentChat(), let target = chat.dataTarget(), target.chat.hostID == model.hostID,
              target.chat.workspaceID == model.workspaceID, let link = chat.connection(model.hostID)
        else { throw DataAgentError.destination }
        let revision = model.exportID, structure = model.structureID
        let analyzed = shape?.report.attachmentGeneration(on: link)
        let visit = shape.flatMap { _ in ShapeVisit(target.chat, in: chat) }
        let current: @MainActor () -> Bool = { [weak model, weak chat, weak link] in
            guard let model, let chat, let link, model.attachmentChat() === chat else { return false }
            if let shape {
                guard let visit, visit == ShapeVisit(target.chat, in: chat),
                      analyzed != nil, model.explainConnection() === link, shape.report.source == model.documentSource,
                      shape.current(shape.report.id, shape.group) else { return false }
            }
            return model.browsing && !model.busy && model.error == nil && model.currentDiscovery
                && model.hostID == target.chat.hostID && model.workspaceID == target.chat.workspaceID
                && model.exportID == revision && model.structureID == structure && model.selectedRows == rows
                && chat.dataTarget() == target
        }
        guard !Task.isCancelled, current() else { throw DataAgentError.changed }
        guard await link.connectionVersion == Limits.protocolVersion else { throw DataAgentError.destination }
        guard !Task.isCancelled, current() else { throw DataAgentError.changed }
        guard let epoch = await link.chatActionGeneration else { throw DataAgentError.destination }
        guard !Task.isCancelled, current(), analyzed == nil || epoch == analyzed else { throw DataAgentError.changed }
        let worker = Task.detached(operation: render)
        let file = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
        guard !Task.isCancelled, current(), await link.chatActionGeneration == epoch, !Task.isCancelled, current()
        else { throw DataAgentError.changed }
        return DataAgentProposal(file: file, target: target, generation: epoch, controller: chat, link: link, source: model, current: current)
    }

    static func prepare(_ model: DataModel, redis: RedisBrowserModel, revision: UUID) async throws -> DataAgentProposal {
        guard !model.browsing, !model.busy, redis.revision == revision,
              let key = redis.detail, let source = redis.selected else { throw DataAgentError.changed }
        let file = try DataAgentFile(redis: key, count: redis.entryCount, source: source)
        guard let chat = model.attachmentChat(), let target = chat.dataTarget(), target.chat.hostID == model.hostID,
              target.chat.workspaceID == model.workspaceID, let link = chat.connection(model.hostID),
              let epoch = redis.keyUpload(revision, workspaceID: model.workspaceID, connection: link)
        else { throw DataAgentError.destination }
        let current: @MainActor () -> Bool = { [weak model, weak chat, weak redis, weak link] in
            guard let model, let chat, let redis, let link else { return false }
            return !model.busy && !model.browsing && model.hostID == target.chat.hostID
                && model.workspaceID == target.chat.workspaceID && model.attachmentChat() === chat
                && redis.keyUpload(revision, workspaceID: model.workspaceID, connection: link) == epoch
                && chat.dataTarget() == target
        }
        guard await link.chatActionGeneration == epoch, await link.connectionVersion == Limits.protocolVersion,
              !Task.isCancelled, current() else { throw DataAgentError.changed }
        return DataAgentProposal(file: file, target: target, generation: epoch, controller: chat, link: link, source: model, current: current)
    }

    func cancel() { decision = .cancelled }

    func confirm(from model: DataModel) async throws {
        guard decision == .waiting else { throw DataAgentError.changed }
        decision = .approved
        guard source === model, let controller, let link, !Task.isCancelled, current(),
              await link.chatActionGeneration == generation, !Task.isCancelled, decision == .approved,
              model.attachmentChat() === controller, current() else { throw DataAgentError.changed }
        try controller.attachData(file, to: target, generation: generation, current: current)
    }
}
