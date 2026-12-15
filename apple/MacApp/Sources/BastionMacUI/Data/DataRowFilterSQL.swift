import BastionKit
import Foundation

/// A reversible spelling of row filters. Only the typed conditions leave the editor.
struct DataRowFilterSQL {
    enum Failure: String, Error {
        case column = "Use an exact column name from this table. Put unusual names in double quotes."
        case syntax = "Use comparisons and IS NULL or IS NOT NULL, joined by AND. Use the console for other expressions."
        case value = "Put values in single quotes. Double any apostrophes inside a value."
        case slash = "Use an E string with doubled backslashes for PostgreSQL."
        case match = "Edit contains and starts with as conditions. SQL patterns can match different rows."
        case size = "This filter exceeds the SQL, condition count or value size limit."
        case unsupported = "This filter contains unsupported characters or no longer matches the current schema."
        case empty = "Enter a condition. Use Clear in Conditions to remove all filters."
        case changed = "The database or table changed. Reopen the filter before applying."
    }

    private let kind: BNDataKind
    private let columns: [String: BNDataColumn]

    init(kind: BNDataKind, columns: [BNDataColumn]) throws(Failure) {
        guard kind == .postgres || kind == .sqlite, !columns.isEmpty else { throw .unsupported }
        self.kind = kind
        var known: [String: BNDataColumn] = [:]
        for column in columns {
            let name = column.name
            guard !name.isEmpty, Self.safe(name), !column.type.isEmpty || kind == .sqlite,
                  known.updateValue(column, forKey: kind == .sqlite ? name.lowercased() : name) == nil else { throw .column }
        }
        self.columns = known
    }

    private static func safe(_ text: String) -> Bool {
        !text.utf8.contains(0) && !text.unicodeScalars.contains { $0.properties.isBidiControl }
    }

    func render(_ filters: [BNDataFilter]) throws(Failure) -> String {
        guard filters.count <= Limits.dataFiltersMax else { throw .size }
        var clauses: [String] = []
        for filter in filters {
            let name = Connection.quotedDataName(filter.column)
            let op: String
            switch filter.op {
            case .equal: op = "="
            case .notEqual: op = "<>"
            case .greater: op = ">"
            case .less: op = "<"
            case .contains, .startsWith: throw .match
            case .isNull, .notNull:
                clauses.append(name + (filter.op == .isNull ? " IS NULL" : " IS NOT NULL"))
                continue
            default: throw .unsupported
            }
            guard filter.value.utf8.count <= Limits.dataFilterValueMaxBytes else { throw .size }
            let escaped = kind == .postgres && filter.value.utf8.contains(0x5C)
            var value = filter.value.replacingOccurrences(of: "'", with: "''", options: .literal)
            if escaped { value = value.replacingOccurrences(of: "\\", with: "\\\\", options: .literal) }
            clauses.append("\(name) \(op) \(escaped ? "E" : "")'\(value)'")
        }
        if clauses.isEmpty { return "" }
        let text = "WHERE " + clauses.joined(separator: "\n  AND ")
        guard try parse(text).elementsEqual(filters, by: DataRowFilter.same) else { throw .unsupported }
        return text
    }

    func parse(_ text: String) throws(Failure) -> [BNDataFilter] {
        guard text.utf8.count <= Limits.dataSqlMaxBytes else { throw .size }
        guard Self.safe(text) else { throw .unsupported }
        var input = Input(rest: text.unicodeScalars[...])
        input.spaces()
        if input.word("WHERE") { input.spaces() }
        guard !input.rest.isEmpty else { throw .empty }

        var filters: [BNDataFilter] = []
        repeat {
            guard filters.count < Limits.dataFiltersMax else { throw .size }
            let quoted = input.take("\"")
            let name = quoted ? try input.quoted("\"") : input.identifier()
            guard quoted || DataSQLFormatter.bareTableName(name),
                  let column = columns[kind == .sqlite || !quoted ? name.lowercased() : name],
                  (quoted ? name : name.lowercased()).utf8.elementsEqual(column.name.utf8)
                    || (!quoted && kind == .sqlite && column.name.unicodeScalars.allSatisfy(\.isASCII))
            else { throw .column }

            var filter = BNDataFilter()
            filter.column = column.name
            input.spaces()
            if input.word("IS") {
                input.spaces()
                filter.op = input.word("NOT") ? .notNull : .isNull
                input.spaces()
                guard input.word("NULL") else { throw .syntax }
            } else {
                if input.take("=") { filter.op = .equal }
                else if input.take("<") { filter.op = input.take(">") ? .notEqual : .less }
                else if input.take(">") { filter.op = .greater }
                else if input.take("!"), input.take("=") { filter.op = .notEqual }
                else { throw .syntax }
                input.spaces()
                let escaped = kind == .postgres && (input.take("E") || input.take("e"))
                guard input.take("'") else { throw .value }
                filter.value = try input.quoted("'", escaped: escaped)
                if kind == .postgres, !escaped, filter.value.utf8.contains(0x5C) { throw .slash }
                guard filter.value.utf8.count <= Limits.dataFilterValueMaxBytes else { throw .size }
            }
            filters.append(filter)
            input.spaces()
            if input.rest.isEmpty { break }
            guard input.word("AND") else { throw .syntax }
            input.spaces()
        } while true
        return filters
    }

    // Consume scalars, including doubled delimiters, without normalizing any value.
    private struct Input {
        var rest: Substring.UnicodeScalarView

        mutating func spaces() {
            while let next = rest.first, next.isASCII && next.properties.isWhitespace { rest.removeFirst() }
        }

        mutating func take(_ scalar: Unicode.Scalar) -> Bool {
            guard rest.first == scalar else { return false }
            rest.removeFirst()
            return true
        }

        mutating func identifier() -> String {
            let name = rest.prefix { $0.isASCII && ($0.properties.isAlphabetic || $0 == "_" || ("0"..."9").contains($0)) }
            rest = rest[name.endIndex...]
            return String(name)
        }

        mutating func word(_ expected: String) -> Bool {
            let original = rest
            if identifier().uppercased() == expected { return true }
            rest = original
            return false
        }

        mutating func quoted(_ delimiter: Unicode.Scalar, escaped: Bool = false) throws(Failure) -> String {
            var value = ""
            while let scalar = rest.popFirst() {
                if scalar == delimiter, !take(delimiter) { return value }
                if escaped, scalar == "\\", !take("\\") { throw .slash }
                value.unicodeScalars.append(scalar)
            }
            throw .syntax
        }
    }
}
