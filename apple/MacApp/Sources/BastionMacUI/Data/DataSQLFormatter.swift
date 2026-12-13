import BastionKit
import Foundation

/// Edit only known words and clause boundaries. SQL literals and comments
/// carry their original scalars, including whitespace and line endings.
struct DataSQLFormatter {
    enum Failure: String, Error {
        case selection = "Select a statement or put the cursor on one."
        case boundary = "Select the whole statement, including its quotes and comments."
        case incomplete = "Check for unfinished clauses, quotes, comments or brackets."
        case unsupported = "Format supports one SQL query at a time."
        case size = "This draft is too large to format."
        case nul = "SQL cannot contain a NUL character."
    }

    struct Change {
        let range: NSRange
        let sql: String
    }

    static func format(_ document: String, selection: NSRange, kind: BNDataKind) throws -> Change {
        guard kind == .postgres || kind == .sqlite else { throw Failure.unsupported }
        guard document.utf8.count <= Limits.dataSqlMaxBytes else { throw Failure.size }
        guard !document.utf8.contains(0) else { throw Failure.nul }
        guard let statement = DataStatement(document, selection: selection),
              let range = Range(statement.range, in: document) else { throw Failure.selection }
        let scalars = document.unicodeScalars
        let start = scalars.distance(from: scalars.startIndex, to: range.lowerBound)
        let end = start + statement.sql.unicodeScalars.count
        var formatter = Self(text: Array(scalars), sqlite: kind == .sqlite)
        let sql = try formatter.layout(start..<end)
        guard document.utf8.count - statement.sql.utf8.count + sql.utf8.count <= Limits.dataSqlMaxBytes else {
            throw Failure.size
        }
        return Change(range: statement.range, sql: sql)
    }

    private let text: [Unicode.Scalar]
    private let sqlite: Bool
    private var cursor = 0

    private struct Token {
        let range: Range<Int>
        var key: String
    }

    private func peek(_ ahead: Int = 0) -> Unicode.Scalar? {
        cursor + ahead < text.count ? text[cursor + ahead] : nil
    }

    private func string(_ range: Range<Int>) -> String {
        var value = ""
        value.unicodeScalars.append(contentsOf: text[range])
        return value
    }

    private func letter(_ c: Unicode.Scalar) -> Bool {
        !c.isASCII || c == "_" || ("A"..."Z").contains(c) || ("a"..."z").contains(c)
    }

    private func name(_ c: Unicode.Scalar) -> Bool {
        letter(c) || ("0"..."9").contains(c)
    }

    private mutating func quote(_ end: Unicode.Scalar, escapes: Bool = false) throws {
        cursor += 1
        while let c = peek() {
            cursor += 1
            if c == end {
                if c != "]", c != ")", peek() == c { cursor += 1 } else { return }
            } else if escapes && c == "\\" {
                guard peek() != nil else { throw Failure.incomplete }
                cursor += 1
            }
        }
        throw Failure.incomplete
    }

    private mutating func blockComment() throws {
        cursor += 2
        var depth = 1
        while let c = peek() {
            if c == "*", peek(1) == "/" {
                cursor += 2
                depth -= 1
                if depth == 0 { return }
            } else if c == "/", peek(1) == "*" {
                guard !sqlite else { throw Failure.unsupported }
                cursor += 2
                depth += 1
            } else {
                cursor += 1
            }
        }
        throw Failure.incomplete
    }

    private mutating func dollar() throws {
        let start = cursor
        cursor += 1
        if let c = peek(), ("0"..."9").contains(c) {
            while let digit = peek(), ("0"..."9").contains(digit) { cursor += 1 }
            return
        }
        while let c = peek(), name(c) { cursor += 1 }
        if sqlite {
            guard cursor > start + 1, peek() != "$" else { throw Failure.unsupported }
            while peek() == ":", peek(1) == ":" {
                cursor += 2
                while let c = peek(), name(c) { cursor += 1 }
            }
            if peek() == "(" { try quote(")") }
            return
        }
        guard peek() == "$" else { throw Failure.incomplete }
        cursor += 1
        let delimiter = text[start..<cursor]
        // A tag has no internal dollar sign, so failed candidates cannot overlap inside it.
        while let c = peek() {
            if c == "$", text[cursor...].starts(with: delimiter) {
                cursor += delimiter.count
                return
            }
            cursor += 1
        }
        throw Failure.incomplete
    }

    // A nil key is a comment. An empty one is an opaque operand.
    private mutating func read(_ c: Unicode.Scalar) throws -> String? {
        let start = cursor
        if c == "-", peek(1) == "-" {
            while let value = peek(), value != "\n", sqlite || value != "\r" { cursor += 1 }
            return nil
        }
        if c == "/", peek(1) == "*" {
            try blockComment()
            return nil
        }
        if c == "'" || c == "\"" || (sqlite && c == "\u{60}") {
            try quote(c)
        } else if !sqlite, c == "E" || c == "e", peek(1) == "'" {
            cursor += 1
            try quote("'", escapes: true)
        } else if sqlite, c == "[" {
            try quote("]")
        } else if c == "$" {
            try dollar()
        } else if c == ":", peek(1) == ":" {
            cursor += 2
            return "::"
        } else if c == ":" || c == "@" || c == "?" {
            cursor += 1
            while let next = peek(), name(next) || next == "$" { cursor += 1 }
        } else if letter(c) {
            while let next = peek(), name(next) || next == "$" { cursor += 1 }
            if text[start..<cursor].allSatisfy(\.isASCII) { return string(start..<cursor).uppercased() }
        } else if ("0"..."9").contains(c) {
            while let next = peek(), name(next) { cursor += 1 }
        } else {
            guard c != "\\", c != "\u{60}" else { throw Failure.unsupported }
            cursor += 1
            return String(c)
        }
        return ""
    }

    // Eligibility for the plan action, not authorization. The host still applies
    // both Postgres lexical modes and the read-only transaction to the query.
    static func explain(_ document: String, selection: NSRange) throws -> DataStatement {
        guard document.utf8.count <= Limits.dataSqlMaxBytes, !document.utf8.contains(0),
              let statement = DataStatement(document, selection: selection), let range = Range(statement.range, in: document),
              DataExplainRequest.prefix.utf8.count + statement.sql.utf8.count <= Limits.dataSqlMaxBytes,
              !statement.sql.unicodeScalars.contains(where: {
                  $0.properties.isBidiControl || ($0.properties.generalCategory == .control && !$0.properties.isWhitespace)
              }) else { throw Failure.selection }
        let scalars = document.unicodeScalars
        let start = scalars.distance(from: scalars.startIndex, to: range.lowerBound)
        let end = start + statement.sql.unicodeScalars.count
        var scanner = Self(text: Array(scalars), sqlite: false)
        let tokens = try scanner.scan(start..<end, raw: true)
        let reads: Set<String> = ["SELECT", "TABLE", "VALUES"]
        guard let first = tokens.first, reads.contains(first.key) || first.key == "WITH" else { throw Failure.unsupported }
        var read = false
        var brackets: [String] = []
        for (index, token) in tokens.enumerated() {
            switch token.key {
            case ";", "INSERT", "UPDATE", "DELETE", "MERGE", "INTO", "COPY", "LOCK", "SHARE",
                 "SET", "RESET", "EXPLAIN", "EXECUTE", "CALL", "DO", "CREATE", "ALTER", "DROP":
                throw Failure.unsupported
            case "(": brackets.append(")")
            case "[": brackets.append("]")
            case ")", "]": guard brackets.popLast() == token.key else { throw Failure.incomplete }
            default:
                if reads.contains(token.key), brackets.isEmpty {
                    guard index + 1 < tokens.count else { throw Failure.incomplete }
                    if read {
                        let skip = ["ALL", "DISTINCT"].contains(tokens[index - 1].key) ? 2 : 1
                        guard index >= skip, ["UNION", "INTERSECT", "EXCEPT"].contains(tokens[index - skip].key)
                        else { throw Failure.unsupported }
                    }
                    read = true
                }
            }
        }
        guard read, brackets.isEmpty else { throw Failure.incomplete }
        return statement
    }

    private mutating func scan(_ bounds: Range<Int>, raw: Bool = false) throws -> [Token] {
        var tokens: [Token] = []
        // Start at the document's beginning so a selection inside a multiline
        // literal or comment can never turn its contents into executable syntax.
        while cursor < bounds.upperBound, let c = peek() {
            if c.isASCII && c.properties.isWhitespace { cursor += 1; continue }
            let start = cursor
            let key = try read(c)
            // A plain backslash string can have different boundaries with
            // standard_conforming_strings off. Also reject a dollar tag
            // swallowed by a parameter token, even before the selection.
            if raw && ((c == "'" && text[start..<cursor].contains("\\"))
                || ((c == "@" || c == "?" || c == ":") && text[start..<cursor].contains("$"))) {
                throw Failure.unsupported
            }
            if cursor <= bounds.lowerBound { continue }
            guard start >= bounds.lowerBound, cursor <= bounds.upperBound else { throw Failure.boundary }
            if let key { tokens.append(Token(range: start..<cursor, key: key)) }
        }
        if tokens.last?.key == ";" { tokens.removeLast() }
        guard !tokens.isEmpty else { throw Failure.selection }
        if raw { return tokens }
        for i in tokens.indices {
            let previous = i > 0 ? tokens[i - 1].key : ""
            let next = i + 1 < tokens.count ? tokens[i + 1].key : ""
            if previous == "." || previous == "::" || next == "." { tokens[i].key = "" }
        }
        return tokens
    }

    private static let words: Set<String> = [
        "SELECT", "FROM", "WHERE", "JOIN", "LEFT", "RIGHT", "INNER", "OUTER", "FULL", "CROSS", "NATURAL",
        "ON", "USING", "AND", "OR", "NOT", "IN", "IS", "NULL", "AS", "GROUP", "BY", "ORDER", "HAVING",
        "LIMIT", "OFFSET", "DISTINCT", "UNION", "ALL", "EXCEPT", "INTERSECT", "INSERT", "INTO", "VALUES",
        "UPDATE", "SET", "DELETE", "RETURNING", "WITH", "RECURSIVE", "CASE", "WHEN", "THEN", "ELSE", "END",
        "EXISTS", "BETWEEN", "LIKE", "ILIKE", "ASC", "DESC", "NULLS", "FIRST", "LAST", "TRUE", "FALSE",
        "INTERVAL", "CAST", "EXPLAIN", "ANALYZE", "CONFLICT", "DO", "NOTHING", "LATERAL", "FILTER", "OVER",
        "PARTITION", "WINDOW", "FETCH", "NEXT", "ROWS", "ONLY", "ARRAY", "MATERIALIZED", "GLOB", "REGEXP",
    ]

    static func bareTableName(_ name: String) -> Bool {
        guard let first = name.unicodeScalars.first, !("0"..."9").contains(first),
              name.unicodeScalars.allSatisfy({ $0.isASCII && ($0 == "_" || $0.properties.isAlphabetic || ("0"..."9").contains($0)) })
        else { return false }
        let word = name.uppercased()
        return !words.contains(word) && !["TABLE", "USER", "VIEW", "INDEX", "TABLESAMPLE"].contains(word)
    }

    static func suggestion(
        _ document: String, selection: NSRange, kind: BNDataKind, catalog: DataSQLSuggestion.Catalog
    ) throws -> DataSQLSuggestion.Edit? {
        guard kind == .postgres || kind == .sqlite, document.utf8.count <= Limits.dataSqlMaxBytes,
              !document.utf8.contains(0), !document.unicodeScalars.contains(where: { $0.properties.isBidiControl }),
              let statement = DataStatement(document, selection: selection), let range = Range(statement.range, in: document),
              document[..<range.lowerBound].allSatisfy(\.isWhitespace), document[range.upperBound...].allSatisfy(\.isWhitespace)
        else { return nil }
        let scalars = document.unicodeScalars
        let start = scalars.distance(from: scalars.startIndex, to: range.lowerBound)
        var scanner = Self(text: Array(scalars), sqlite: kind == .sqlite)
        let tokens = try scanner.scan(start..<(start + statement.sql.unicodeScalars.count), raw: true)
        func key(_ i: Int) -> String { tokens.indices.contains(i) ? tokens[i].key : "" }
        guard key(0) == "SELECT",
              !["WHERE", "JOIN", "ON", "GROUP", "ORDER", "HAVING", "AND", "OR", "AS", "LIMIT", "=", ",", "."]
                .contains(key(tokens.count - 1)) else { return nil }
        var unknown: (name: String, space: String?, token: Token)?
        var stack: [String] = []
        var from = false
        var ended = false
        for i in tokens.indices.dropFirst() {
            switch tokens[i].key {
            case ";", "SELECT", "WITH", "UNION", "INTERSECT", "EXCEPT", "INTO", "INSERT", "DELETE", "UPDATE": return nil
            case "(": stack.append(")")
            case "[": stack.append("]")
            case ")", "]": guard stack.popLast() == key(i) else { return nil }
            case "WHERE", "GROUP", "HAVING", "ORDER", "OFFSET", "FETCH", "LIMIT":
                if stack.isEmpty { ended = true }
            case "," where stack.isEmpty && from && !ended: return nil
            case "FROM", "JOIN":
                guard stack.isEmpty else { continue }
                guard !ended, i > 1, key(i - 1) != "DISTINCT", key(i) == "FROM" ? !from : from else { return nil }
                from = true
                var nameIndex = i + 1
                var space: String?
                guard bareTableName(key(nameIndex)) else { return nil }
                if key(nameIndex + 1) == "." {
                    space = key(nameIndex)
                    nameIndex += 2
                }
                guard bareTableName(key(nameIndex)) else { return nil }
                if nameIndex + 1 < tokens.count {
                    let next = key(nameIndex + 1)
                    guard bareTableName(next) || ["AS", "JOIN", "LEFT", "RIGHT", "INNER", "OUTER", "FULL", "CROSS", "NATURAL",
                                                   "ON", "USING", "WHERE", "GROUP", "HAVING", "ORDER", "OFFSET", "FETCH", "LIMIT"].contains(next)
                    else { return nil }
                }
                let name = scanner.string(tokens[nameIndex].range)
                guard !catalog.contains(name, in: space) else { continue }
                guard unknown == nil else { return nil }
                unknown = (name, space, tokens[nameIndex])
            default: break
            }
        }
        guard stack.isEmpty, let unknown else { return nil }
        let lower = scalars.index(scalars.startIndex, offsetBy: unknown.token.range.lowerBound)
        let upper = scalars.index(lower, offsetBy: unknown.token.range.count)
        let edit = NSRange(lower..<upper, in: document)
        return catalog.replacement(for: unknown.name, in: unknown.space, range: edit)
    }

    private mutating func layout(_ bounds: Range<Int>) throws -> String {
        let tokens = try scan(bounds)
        func key(_ i: Int) -> String { tokens.indices.contains(i) ? tokens[i].key : "" }
        let starts: Set<String> = ["WITH", "SELECT", "VALUES", "INSERT", "UPDATE", "DELETE", "EXPLAIN"]
        let clauses: Set<String> = ["WHERE", "HAVING", "LIMIT", "OFFSET", "UNION", "EXCEPT", "INTERSECT",
                                    "RETURNING", "WINDOW", "SET", "VALUES", "FETCH"]
        let joins: Set<String> = ["LEFT", "RIGHT", "INNER", "OUTER", "FULL", "CROSS", "NATURAL"]
        guard starts.contains(key(0)) else { throw Failure.unsupported }
        let last = key(tokens.count - 1)
        guard tokens.count > 1, !clauses.contains(last), !starts.contains(last),
              !["FROM", "JOIN", "ON", "GROUP", "ORDER", "BY", "AND", "OR", "AS", "BETWEEN", "NOT", "IN", "IS",
                "=", ">", "<", "+", "-", "/", "|", ",", ".", "::"].contains(last) else { throw Failure.incomplete }

        let newline = text.firstIndex(of: "\n").map { $0 > 0 && text[$0 - 1] == "\r" } == true ? "\r\n" : "\n"
        var stack: [String] = []
        var between = 0
        var predicate = false
        var result = ""
        var end = bounds.lowerBound
        for (i, token) in tokens.enumerated() {
            let word = token.key
            let previous = key(i - 1)
            let next = key(i + 1)
            var indent: String?
            if word == ";" { throw Failure.unsupported }
            if stack.isEmpty, i > 0 {
                let join = !joins.contains(previous) && (word == "JOIN" || joins.contains(word) &&
                    (next == "JOIN" || key(i + 2) == "JOIN" || key(i + 3) == "JOIN"))
                let clause = clauses.contains(word) || join || (word == "FROM" && previous != "DISTINCT") ||
                    ((word == "GROUP" || word == "ORDER") && next == "BY") || (word == "ON" && next == "CONFLICT") ||
                    (word == "SELECT" && (previous == ")" || previous == "ALL" || previous == "UNION"))
                if word == "BETWEEN" {
                    between += 1
                } else if word == "AND", between > 0 {
                    between -= 1
                } else if clause {
                    guard between == 0, previous != "WHERE", previous != "AND", previous != "OR" else { throw Failure.incomplete }
                    predicate = word == "WHERE" || word == "HAVING"
                    indent = ""
                } else if predicate, word == "AND" || word == "OR" {
                    indent = "  "
                }
            }

            switch word {
            case "(": stack.append(")")
            case "[": stack.append("]")
            case "CASE": stack.append("END")
            case ")", "]", "END":
                guard stack.popLast() == word else { throw Failure.incomplete }
            default: break
            }

            let gap = end..<token.range.lowerBound
            if let indent {
                // Leave comments and their terminating newline intact.
                if let comment = text[gap].lastIndex(where: { !$0.properties.isWhitespace }) {
                    let after = text[(comment + 1)..<gap.upperBound]
                    if let line = after.lastIndex(where: { $0 == "\r" || $0 == "\n" }) {
                        result += string(end..<(line + 1))
                    } else {
                        result += string(gap) + newline
                    }
                } else {
                    result += newline
                }
                result += indent
            } else {
                result += string(gap)
            }
            result += Self.words.contains(word) ? word : string(token.range)
            end = token.range.upperBound
        }
        guard stack.isEmpty, between == 0 else { throw Failure.incomplete }
        return result + string(end..<bounds.upperBound)
    }
}
