import Foundation

extension Connection {
    /// Finds connections in the workspace without opening a database.
    public func listDataConnections(_ request: BNListDataConnections) async throws -> BNDataConnectionList {
        guard case .dataConnections(let list) = try await dataCommand(.listDataConnections(request)) else { throw Self.otherKind }
        return list
    }

    public func readDataSchema(_ request: BNReadDataSchema) async throws -> BNDataSchema {
        guard case .dataSchema(let schema) = try await dataCommand(.readDataSchema(request)) else { throw Self.otherKind }
        return schema
    }

    public func readDataStructure(_ request: BNReadDataStructure) async throws -> BNDataStructure {
        guard case .dataStructure(let structure) = try await dataCommand(.readDataStructure(request)) else { throw Self.otherKind }
        return structure
    }

    public func readDataRows(_ request: BNReadDataRows) async throws -> BNDataResult {
        guard case .dataResult(let page) = try await dataCommand(.readDataRows(request)) else { throw Self.otherKind }
        return page
    }

    /// A statement error travels in the result. A command error is thrown.
    public func runDataQuery(_ request: BNRunDataQuery) async throws -> BNDataResult {
        guard case .dataResult(let result) = try await dataCommand(.runDataQuery(request)) else { throw Self.otherKind }
        return result
    }

    public func readDataCell(_ request: BNReadDataCell) async throws -> BNDataResult {
        guard case .dataResult(let cell) = try await dataCommand(.readDataCell(request)) else { throw Self.otherKind }
        return cell
    }

    public func stopDataRun(_ request: BNStopDataRun) async throws {
        guard case .done = try await dataCommand(.stopDataRun(request)) else { throw Self.otherKind }
    }

    private func dataCommand(_ command: BNCommand.OneOf_Body) async throws -> BNCommandResult.OneOf_Result {
        guard connectionVersion != 1 else { throw CommandError(code: .invalidArgument, message: "This command needs protocol 2.") }
        return try await result(of: command)
    }

    /// Quotes one identifier from the schema, including any dots in the name.
    public static func quotedDataName(_ name: String) -> String {
        let escaped = name.replacingOccurrences(of: "\"", with: "\"\"", options: .literal)
        return "\"\(escaped)\""
    }

    public static func dataCountSQL(namespace: String, name: String) -> String {
        "SELECT count(*) FROM \(quotedDataName(namespace)).\(quotedDataName(name))"
    }
}
