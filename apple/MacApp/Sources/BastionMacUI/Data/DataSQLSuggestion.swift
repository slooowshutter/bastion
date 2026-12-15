import BastionKit
import Foundation

struct DataSQLSuggestion: Identifiable {
    let id = UUID()
    let source: Source
    let edit: Edit
    let link: Connection
    let generation: Int

    struct Edit: Equatable {
        enum Kind: String { case table = "Table", column = "Column", alias = "Alias" }

        let range: NSRange
        let old: String
        let name: String
        let namespace: String
        let kind: Kind

        var isColumn: Bool { kind == .column }

        var explanation: String {
            switch kind {
            case .alias: "Did you mean \(name), the alias for \(namespace), instead of \(old)?"
            case .column: "Did you mean \(name) instead of \(old) in \(namespace)?"
            case .table: "\(old) isn’t in the loaded schema. Did you mean \(namespace).\(name)?"
            }
        }

        func matches(error: NSRange?) -> Bool {
            error == nil || (kind == .table && error == range)
        }
    }

    struct Source: Equatable {
        let owner: ObjectIdentifier
        let page: UUID
        let schema: UUID
        let revision: UUID
        let selection: NSRange
        let database: BNDataConnection
        let error: NSRange?

        @MainActor init?(_ model: DataModel, selection: NSRange?) {
            guard let selection, model.page == .console, model.browsing, model.currentDiscovery,
                  !model.busy, !model.cut, model.schema?.cut == false, let database = model.selected,
                  database.kind == .postgres || database.kind == .sqlite, !database.connectionID.isEmpty,
                  model.connections.filter({ $0.connectionID == database.connectionID }).count == 1,
                  model.connectionState(model.selectedID) == .open else { return nil }
            owner = ObjectIdentifier(model)
            page = model.gridID
            schema = model.structureID
            revision = model.exportID
            self.selection = selection
            self.database = database
            if let result = model.console, result.hasError, let statement = model.consoleStatement,
               statement.matchesDocument(model.sql) {
                guard model.errorSchemaID == schema, database.kind == .postgres, result.error.code == "42P01",
                      result.error.position <= statement.sql.unicodeScalars.count,
                      let range = statement.errorRange(result.error.position, in: model.sql) else { return nil }
                error = range
            } else {
                error = nil
            }
        }
    }

    // Built once per complete schema. At most one unknown relation is
    // compared, and only with names within one byte of its length.
    struct Catalog {
        let id: UUID
        let kind: BNDataKind
        private struct Table {
            let namespace: String
            let name: String
            let folded: String
            let kind: BNDataObjectKind
        }
        private(set) var completions = DataSQLCompletion.Index()
        private(set) var namespaces: Set<String> = []
        private var known: [String: Set<String>] = [:]
        private var lengths: [Int: [Table]] = [:]

        init?(_ schema: BNDataSchema, id: UUID, kind: BNDataKind) {
            guard !schema.cut, kind == .postgres || kind == .sqlite else { return nil }
            self.id = id
            self.kind = kind
            let supportsCompletion = kind == .postgres ? schema.server.hasPrefix("PostgreSQL ") : schema.server.hasPrefix("SQLite ")
            var count = 0
            for namespace in schema.namespaces {
                let key = namespace.name.lowercased()
                guard !key.isEmpty, namespaces.insert(key).inserted else { return nil }
                for object in namespace.objects {
                    count += 1
                    let name = object.name.lowercased()
                    guard count <= Limits.dataSchemaObjectsMax, !name.isEmpty,
                          known[name, default: []].insert(key).inserted else { return nil }
                    guard DataSQLFormatter.bareTableName(object.name),
                          DataSQLFormatter.bareTableName(namespace.name),
                          kind == .sqlite || (name == object.name && key == namespace.name) else { continue }
                    let table = Table(namespace: key, name: object.name, folded: name, kind: object.kind)
                    lengths[name.utf8.count, default: []].append(table)
                    if supportsCompletion { completions.add(object, in: namespace.name, kind: kind) }
                }
            }
            completions.finish(known: known)
        }

        func contains(_ name: String, in namespace: String?) -> Bool {
            guard let spaces = known[name.lowercased()] else { return false }
            return namespace.map { spaces.contains($0.lowercased()) } ?? true
        }

        func replacement(for old: String, in namespace: String?, range: NSRange) -> Edit? {
            let name = Array(old.lowercased().utf8)
            let space = namespace?.lowercased()
            var found: Table?
            for length in (name.count - 1)...(name.count + 1) {
                for table in lengths[length] ?? [] {
                    if let space, table.namespace != space { continue }
                    guard Self.oneEdit(name, Array(table.folded.utf8)) else { continue }
                    guard found == nil, table.kind == .table || table.kind == .foreignTable else { return nil }
                    found = table
                }
            }
            guard let found else { return nil }
            return Edit(range: range, old: old, name: found.name, namespace: found.namespace, kind: .table)
        }

        static func oneEdit(_ a: [UInt8], _ b: [UInt8]) -> Bool {
            let (short, long) = a.count < b.count ? (a, b) : (b, a)
            var i = 0
            while i < short.count, short[i] == long[i] { i += 1 }
            if i == short.count { return long.count != short.count }
            if short.count == long.count { i += 1 }
            return short.dropFirst(i).elementsEqual(long.dropFirst(i + long.count - short.count))
        }
    }
}
