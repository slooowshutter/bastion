import BastionKit
import Foundation

/// A one-use preview of the command for one editor and one live connection.
struct DataExplainRequest: Identifiable {
    static let prefix = "EXPLAIN (ANALYZE) "
    static let changed = CommandError(code: .failedPrecondition, message: "The query or connection changed. Review the statement again.")

    let id = UUID()
    let statement: DataStatement
    let database: BNDataConnection
    let host: String
    let workspace: String
    let link: Connection
    let generation: Int
    let revision: UUID
    private let owner: ObjectIdentifier
    private let page: UUID
    private let source: UUID

    var sql: String { Self.prefix + statement.sql }

    @MainActor static func target(_ model: DataModel) -> BNDataConnection? {
        guard model.browsing, model.page == .console, model.currentDiscovery,
              !model.hostID.isEmpty, !model.workspaceID.isEmpty, !model.hostName.isEmpty,
              let database = model.selected, !database.connectionID.isEmpty, !database.name.isEmpty,
              database.kind == .postgres, [.local, .remote, .production].contains(database.tag),
              model.connections.filter({ $0.connectionID == database.connectionID }).count == 1,
              model.connectionState(database.connectionID) == .open else { return nil }
        return database
    }

    @MainActor init?(_ model: DataModel, statement: DataStatement) async {
        guard let database = Self.target(model), let link = model.explainConnection() else { return nil }
        self.statement = statement
        self.database = database
        self.link = link
        host = model.hostName
        workspace = model.workspaceID
        owner = ObjectIdentifier(model)
        page = model.gridID
        source = model.structureID
        revision = model.exportID
        guard let epoch = await link.chatActionGeneration, await link.connectionVersion == Limits.protocolVersion else { return nil }
        generation = epoch
    }

    @MainActor func matches(_ model: DataModel) -> Bool {
        ObjectIdentifier(model) == owner && model.workspaceID == workspace && model.hostName == host
            && model.gridID == page && model.structureID == source && Self.target(model) == database
            && model.explainConnection() === link && statement.matchesDocument(model.sql)
    }
}
