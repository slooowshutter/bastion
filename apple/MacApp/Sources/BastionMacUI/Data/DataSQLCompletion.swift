import BastionKit
import Foundation

/// A proposal is tied to a single caret in the loaded, verified catalog.
struct DataSQLCompletion: Identifiable {
    let id = UUID()
    let source: DataSQLSuggestion.Source
    let link: Connection
    let generation: Int
    let choices: Choices
    var index: Int

    struct Choices {
        let range: NSRange
        let items: ArraySlice<Item>

        func highlightedName(at index: Int) -> AttributedString {
            // Only bare ASCII names enter this index. The editor's replacement
            // length is the prefix length, even after a non-ASCII SQL literal.
            var title = AttributedString(items[index].name)
            if range.length > 0, let end = title.characters.index(title.startIndex, offsetBy: range.length,
                                                                  limitedBy: title.endIndex) {
                title[..<end].inlinePresentationIntent = .stronglyEmphasized
            }
            return title
        }
    }

    struct Item {
        let name: String
        let folded: String
        let scope: String
        let column: BNDataColumn?
        let table: BNDataObject?

        var summary: String {
            if let column {
                var parts = [column.type.isEmpty ? "No declared type" : column.type]
                if column.keyPosition > 0 { parts.append("Primary key") }
                parts.append(column.nullable ? "Nullable" : "Not null")
                return parts.joined(separator: " · ")
            }
            guard let table else { return "" }
            let n = table.columns.count
            let columns = n == 1 ? "1 column" : "\(n.formatted()) columns"
            return table.hasEstimate_p ? "\(columns) · About \(table.rowEstimate.formatted()) rows" : columns
        }

        var comment: String {
            let text = column?.comment ?? table?.comment ?? ""
            return ToolCallText.sensitive(text) ? "" : text
        }

        var reportedDefault: String? {
            guard let column, !column.defaultValue.allSatisfy(\.isWhitespace) else { return nil }
            let displayed = DataEnumCatalog.displayedDefault(column)
            // A masking notice from Structure is not a SQL expression.
            return displayed.utf8.elementsEqual(column.defaultValue.utf8) ? displayed : nil
        }
    }

    /// Indexed once alongside spelling suggestions. A prefix selects a slice;
    /// navigation does not walk the schema or make a copy of the matches.
    struct Index {
        private var tables: [String: [Item]] = [:]
        private var columns: [String: [Item]] = [:]
        private(set) var columnNames: [String: Set<String>] = [:]
        private var unique: [String: String] = [:]

        mutating func add(_ object: BNDataObject, in namespace: String, kind: BNDataKind) {
            guard object.kind == .table || object.kind == .foreignTable, !object.columns.isEmpty else { return }
            let space = namespace.lowercased()
            let table = object.name.lowercased()
            let scope = "\(namespace).\(object.name)"
            var names = Set<String>()
            var positions = Set<UInt32>()
            var fields: [Item] = []
            for field in object.columns {
                let name = field.name.lowercased()
                guard !name.isEmpty, names.insert(name).inserted, !field.type.isEmpty || kind == .sqlite,
                      !name.unicodeScalars.contains(where: { $0.properties.isBidiControl }),
                      !field.type.unicodeScalars.contains(where: { $0.properties.isBidiControl }),
                      field.keyPosition == 0 || positions.insert(field.keyPosition).inserted else { return }
                if DataSQLFormatter.bareTableName(field.name), kind == .sqlite || name == field.name {
                    fields.append(Item(name: field.name, folded: name, scope: scope, column: field, table: nil))
                }
            }
            guard Int(positions.max() ?? 0) == positions.count else { return }
            let relation = "\(space).\(table)"
            columns[relation] = fields.sorted { $0.folded < $1.folded }
            // A prefix can offer a subset. A spelling change requires every field
            // to have a trustworthy, directly usable name.
            if fields.count == names.count, kind != .sqlite || (space == "main" && object.kind == .table),
               object.columns.allSatisfy({ field in
                   (field.type.isEmpty || !field.type.allSatisfy(\.isWhitespace))
                       && !field.type.unicodeScalars.contains { $0.properties.generalCategory == .control }
               }) {
                columnNames[relation] = names
            }
            tables[space, default: []].append(Item(name: object.name, folded: table, scope: namespace, column: nil, table: object))
        }

        mutating func finish(known: [String: Set<String>]) {
            var global: [Item] = []
            for space in tables.keys {
                tables[space]?.sort { $0.folded < $1.folded }
                for table in tables[space] ?? [] where known[table.folded]?.count == 1 {
                    unique[table.folded] = space
                    global.append(table)
                }
            }
            tables[""] = global.sorted { $0.folded < $1.folded }
        }

        func relation(_ name: String, in namespace: String?) -> String? {
            let table = name.lowercased()
            guard let space = namespace?.lowercased() ?? unique[table] else { return nil }
            let id = "\(space).\(table)"
            return columns[id] == nil ? nil : id
        }

        static func implicitNames(sqlite: Bool) -> Set<String> {
            sqlite ? ["rowid", "_rowid_", "oid", "rank", "docid"]
                : ["tableoid", "oid", "ctid", "xmin", "xmax", "cmin", "cmax"]
        }

        func columnEdit(_ old: String, range: NSRange, relation: String, sqlite: Bool) -> DataSQLSuggestion.Edit? {
            // SQLite virtual tables may also accept the table name as a hidden field.
            let implicit = Self.implicitNames(sqlite: sqlite)
            let folded = old.lowercased()
            guard !implicit.contains(folded), !sqlite || !relation.hasSuffix(".\(folded)"),
                  columnNames[relation]?.contains(folded) == false,
                  let fields = columns[relation] else { return nil }
            let name = Array(folded.utf8)
            var match: Item?
            for field in fields where abs(field.folded.utf8.count - name.count) <= 1 {
                guard DataSQLSuggestion.Catalog.oneEdit(name, Array(field.folded.utf8)) else { continue }
                guard match == nil, !implicit.contains(field.folded) else { return nil }
                match = field
            }
            guard let match else { return nil }
            return .init(range: range, old: old, name: match.name, namespace: match.scope, kind: .column)
        }

        func choices(namespace: String?, relation: String?, prefix: String, range: NSRange) -> Choices? {
            let candidates: [Item]?
            if let relation { candidates = columns[relation] }
            else { candidates = tables[namespace?.lowercased() ?? ""] }
            guard let candidates else { return nil }
            func lower(_ value: String) -> Int {
                var low = 0, high = candidates.count
                while low < high {
                    let mid = low + (high - low) / 2
                    if candidates[mid].folded < value { low = mid + 1 } else { high = mid }
                }
                return low
            }
            let text = prefix.lowercased()
            let start = lower(text)
            // Only bare ASCII names enter this index. A complete identifier
            // should leave ordinary Return and Tab alone.
            guard start < candidates.count, candidates[start].folded != text else { return nil }
            let end = lower(text + "\u{7f}")
            guard start < end else { return nil }
            return Choices(range: range, items: candidates[start..<end])
        }
    }
}
