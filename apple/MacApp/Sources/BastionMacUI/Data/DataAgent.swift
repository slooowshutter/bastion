import BastionKit
import Foundation

enum DataAgentError: String, Error {
    case production = "Production data can contain personal details. Bastion can’t verify the receiving provider and model, so attachment is blocked."
    case source = "Refresh the connection list and open a verified Local or Remote database."
    case destination = "Select an idle chat with a known agent and model on this connected machine."
    case rows = "Select at least one row to attach."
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

    init(result: BNDataResult, selected: IndexSet?) throws {
        let count = result.rows.count
        var shown = result
        if let selected {
            guard !selected.isEmpty, selected.allSatisfy(result.rows.indices.contains) else { throw DataAgentError.rows }
            shown.rows = selected.map { result.rows[$0] }
        }
        guard !shown.rows.isEmpty, count <= (selected == nil ? Limits.dataQueryRowsMax : Limits.dataPageRows),
              !shown.hasError, !shown.columns.isEmpty else { throw DataAgentError.invalid }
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

    static func prepare(_ model: DataModel) async throws -> DataAgentProposal {
        guard let source = model.selected else { throw DataAgentError.source }
        guard source.tag != .production,
              !source.sources.contains(where: { $0.key.localizedCaseInsensitiveContains("prod") || $0.path.localizedCaseInsensitiveContains("prod") })
        else { throw DataAgentError.production }
        guard model.currentDiscovery, !model.selectedID.isEmpty, model.connectionState(model.selectedID) == .open,
              model.connections.filter({ $0.connectionID == model.selectedID }).count == 1,
              source.tag == .local || source.tag == .remote, source.kind == .sqlite || source.kind == .postgres
        else { throw DataAgentError.source }
        guard !model.busy, model.error == nil else { throw DataAgentError.changed }
        let render: @Sendable () throws -> DataAgentFile
        let rows = model.selectedRows
        switch model.page {
        case .rows:
            guard let result = model.rows, model.object != nil, !rows.isEmpty else { throw DataAgentError.rows }
            render = { try DataAgentFile(result: result, selected: rows) }
        case .console:
            guard let result = model.console, model.stoppedQuery == nil, model.consoleStatement?.matchesDocument(model.sql) == true
            else { throw DataAgentError.changed }
            render = { try DataAgentFile(result: result, selected: nil) }
        case .structure:
            guard source.kind == .sqlite, let table = model.currentStructure else { throw DataAgentError.definition }
            render = { try DataAgentFile(definition: table.definition, kind: table.object.kind) }
        case .sql:
            throw DataAgentError.definition
        }
        guard let chat = model.attachmentChat(), let target = chat.dataTarget(), target.chat.hostID == model.hostID,
              target.chat.workspaceID == model.workspaceID, let link = chat.connection(model.hostID)
        else { throw DataAgentError.destination }
        let revision = model.exportID, structure = model.structureID
        let current: @MainActor () -> Bool = { [weak model, weak chat] in
            guard let model, let chat else { return false }
            return model.browsing && !model.busy && model.error == nil && model.currentDiscovery
                && model.hostID == target.chat.hostID && model.workspaceID == target.chat.workspaceID
                && model.exportID == revision && model.structureID == structure && model.selectedRows == rows
                && chat.dataTarget() == target
        }
        guard let epoch = await link.chatActionGeneration, await link.connectionVersion == Limits.protocolVersion
        else { throw DataAgentError.destination }
        let file = try await Task.detached(operation: render).value
        guard await link.chatActionGeneration == epoch, !Task.isCancelled, current(), model.attachmentChat() === chat
        else { throw DataAgentError.changed }
        return DataAgentProposal(file: file, target: target, generation: epoch, controller: chat, link: link, source: model, current: current)
    }

    func cancel() { decision = .cancelled }

    func confirm(from model: DataModel) async throws {
        guard decision == .waiting else { throw DataAgentError.changed }
        decision = .approved
        guard source === model, let controller, let link, await link.chatActionGeneration == generation, !Task.isCancelled,
              decision == .approved, model.attachmentChat() === controller, current() else { throw DataAgentError.changed }
        try controller.attachData(file, to: target, generation: generation, current: current)
    }
}
