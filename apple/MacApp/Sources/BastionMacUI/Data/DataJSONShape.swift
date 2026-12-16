import BastionKit
import Foundation

/// Only field names and row numbers outlive the scan.
struct DataJSONShape: Sendable {
    enum Failure: String, Error {
        case changed = "The table or selection changed. Select the column again."
        case limit = "These rows exceed the analysis limit. Filter the table to a smaller result."
    }

    enum Kind: String, CaseIterable {
        case string = "String", number = "Number", boolean = "Boolean", object = "Object", array = "Array"
        case null = "JSON null", missing = "Missing"

        init(token: String) {
            switch token.first {
            case "\"": self = .string
            case "t", "f": self = .boolean
            case "{": self = .object
            case "[": self = .array
            case "n": self = .null
            default: self = .number
            }
        }
    }

    enum Omission: String, CaseIterable, Error {
        case sqlNull = "SQL NULL", cut = "Partial", masked = "Masked or sensitive"
        case invalid = "Invalid", nonobject = "Not an object", duplicate = "Duplicate fields"
    }

    struct Field {
        let name: String
        var children: Int?
        var rows: [Kind: IndexSet] = [:]
        var mixed: Bool { rows.count > 1 }

        func matches(_ kind: Kind, in documents: IndexSet) -> IndexSet {
            if kind != .missing { return rows[kind] ?? [] }
            return rows.values.reduce(documents) { $0.subtracting($1) }
        }
    }

    struct Group {
        let parent: Int?
        let name: String
        var documents = IndexSet()
        var fields: [Field] = []
    }

    let total: Int
    private(set) var omitted: [Omission: Int] = [:]
    private(set) var groups = [Group(parent: nil, name: "")]
    var documents: IndexSet { groups[0].documents }
    var fields: [Field] { groups[0].fields }

    func path(to index: Int) -> String {
        var parts = [String]()
        var group = groups[index]
        while let parent = group.parent {
            parts.append("[\"" + RedisStringPreview.escaped(group.name, key: true) + "\"]")
            group = groups[parent]
        }
        return "$" + parts.reversed().joined()
    }

    init(_ cells: [BNDataCell]) throws {
        guard cells.count <= Limits.dataPageRows else { throw Failure.limit }
        total = cells.count
        var positions = [[Data: Int]()]
        var bytes = Limits.dataResultBytes
        var nodes = Limits.dataSchemaObjectsMax
        for (row, cell) in cells.enumerated() {
            try Task.checkCancellation()
            let size = cell.text.utf8.count
            guard size <= Limits.dataCellMaxBytes, size <= bytes else { throw Failure.limit }
            bytes -= size
            do {
                let found = try Self.scan(cell, nodes: &nodes)
                groups[0].documents.insert(row)
                var trail = [0]
                for (depth, name, kind) in found {
                    while trail.count > depth { trail.removeLast() }
                    // Only objects extend the trail. Fields inside arrays are
                    // validated but do not count as fields of the document.
                    guard depth == trail.count, let parent = trail.last else { continue }
                    // Swift String equality would merge canonically equivalent JSON names.
                    let key = Data(name.utf8)
                    let position = positions[parent][key] ?? groups[parent].fields.count
                    if position == groups[parent].fields.count {
                        positions[parent][key] = position
                        groups[parent].fields.append(Field(name: name))
                    }
                    groups[parent].fields[position].rows[kind, default: []].insert(row)
                    if kind == .object {
                        let child = groups[parent].fields[position].children ?? groups.count
                        if child == groups.count {
                            groups[parent].fields[position].children = child
                            groups.append(Group(parent: parent, name: name))
                            positions.append([:])
                        }
                        groups[child].documents.insert(row)
                        trail.append(child)
                    }
                }
            } catch let reason as Omission {
                omitted[reason, default: 0] += 1
            }
        }
    }

    private static func masked(_ text: String) -> Bool {
        DataExport.hasPrivateContent(text) || DataExport.unsafeForChat(text)
            || text.contains(/(?i)\[(?:hidden|redacted|masked|omitted)\]|•••|\*\*\*/)
    }

    private static func scan(_ cell: BNDataCell, nodes: inout Int) throws -> [(Int, String, Kind)] {
        if cell.isNull { throw Omission.sqlNull }
        if cell.cut { throw Omission.cut }
        guard cell.bytes == cell.text.utf8.count else { throw Omission.invalid }
        guard !masked(cell.text) else { throw Omission.masked }
        let tree = RedisJSONTree(bytes: Data(cell.text.utf8))
        guard tree.display != .text, tree.rows.count <= nodes else { throw Failure.limit }
        nodes -= tree.rows.count
        guard let root = tree.rows.first else { throw Omission.invalid }
        guard root.value.first == "{" else { throw Omission.nonobject }
        let decoder = JSONDecoder()
        func decode(_ raw: String) throws -> String {
            do { return try decoder.decode(String.self, from: Data(raw.utf8)) }
            catch { throw Omission.invalid }
        }
        var parents = [Set<Data>]()
        var fields = [(Int, String, Kind)]()
        for item in tree.rows {
            // Validate every object, including objects nested inside arrays.
            while parents.count > item.depth { parents.removeLast() }
            if let raw = item.name, raw.first == "\"" {
                let name = try decode(raw)
                let parent = item.depth - 1
                guard parents.indices.contains(parent), parents[parent].insert(Data(name.utf8)).inserted else { throw Omission.duplicate }
                guard !masked(name), !ToolCallText.sensitive(name), !DataExport.isPrivate(.with { $0.name = name })
                else { throw Omission.masked }
                fields.append((item.depth, name, Kind(token: item.value)))
            }
            if item.value.first == "\"", masked(try decode(item.value)) { throw Omission.masked }
            if item.children > 0 { parents.append([]) }
        }
        return fields
    }
}

extension DataJSONShape {
    struct Source: Equatable {
        let owner: ObjectIdentifier
        let discovery: UUID
        let visit: UUID
        let grid: DataRowFilterSource
        let column: Int
        let filtered: Bool
        let more: Bool
    }

    @MainActor
    struct Report {
        let id = UUID()
        let source: Source
        let shape: DataJSONShape
        private weak var link: Connection?
        private let generation: Int

        init(model: DataModel, source: Source) async throws {
            guard source == model.documentSource, let connection = model.explainConnection(),
                  let epoch = await connection.chatActionGeneration,
                  await connection.connectionVersion == Limits.protocolVersion, source == model.documentSource,
                  connection === model.explainConnection(), let result = model.rows else { throw Failure.changed }
            try Task.checkCancellation()
            guard result.rows.count <= Limits.dataPageRows else { throw Failure.limit }
            let cells = try result.rows.map { row in
                guard row.cells.count == result.columns.count, row.cells.indices.contains(source.column) else { throw Failure.changed }
                return row.cells[source.column]
            }
            self.source = source
            link = connection
            generation = epoch
            let worker = Task.detached { try DataJSONShape(cells) }
            shape = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
            guard try await current(model) else { throw Failure.changed }
        }

        func current(_ model: DataModel) async throws -> Bool {
            guard let connection = model.explainConnection(), connection === link,
                  await connection.chatActionGeneration == generation else { return false }
            try Task.checkCancellation()
            return connection === model.explainConnection() && source == model.documentSource
        }
    }
}
