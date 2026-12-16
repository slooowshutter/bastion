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
    private var terminator: Int?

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

    private static let excludedFromReads: Set<String> = [
        ";", "INSERT", "UPDATE", "DELETE", "MERGE", "INTO", "COPY", "LOCK", "SHARE",
        "SET", "RESET", "EXPLAIN", "EXECUTE", "CALL", "DO", "CREATE", "ALTER", "DROP",
    ]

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
            guard !excludedFromReads.contains(token.key) else { throw Failure.unsupported }
            switch token.key {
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
        if tokens.last?.key == ";" { terminator = tokens.removeLast().range.lowerBound }
        guard !tokens.isEmpty else { throw Failure.selection }
        if raw { return tokens }
        for i in tokens.indices {
            let previous = i > 0 ? tokens[i - 1].key : ""
            let next = i + 1 < tokens.count ? tokens[i + 1].key : ""
            if previous == "." || previous == "::" || next == "." { tokens[i].key = "" }
        }
        return tokens
    }

    /// Only a literal followed by one simple PostgreSQL type name, optionally schema-qualified.
    static func defaultCast(in sql: String) throws -> NSRange? {
        guard sql.utf8.count <= Limits.dataSqlMaxBytes, sql.contains("::"),
              !sql.unicodeScalars.contains(where: {
                  $0.properties.isBidiControl || ($0.properties.generalCategory == .control && !$0.properties.isWhitespace)
              }) else { return nil }
        var lexer = Self(text: Array(sql.unicodeScalars), sqlite: false)
        let tokens = try lexer.scan(0..<lexer.text.count, raw: true)
        guard let cast = tokens.firstIndex(where: { $0.key == "::" }), cast > 0, let last = tokens.last else { return nil }

        // scan skips comments and a final semicolon. Never include either in a dimmed span.
        var end = 0
        for token in tokens {
            guard lexer.text[end..<token.range.lowerBound].allSatisfy(\.properties.isWhitespace) else { return nil }
            end = token.range.upperBound
        }
        guard lexer.text[end...].allSatisfy(\.properties.isWhitespace) else { return nil }

        func identifier(_ token: Token) -> Bool {
            if lexer.text[token.range.lowerBound] == "\"" { return token.range.count > 2 }
            return bareTableName(lexer.string(token.range))
        }
        let suffix = tokens[(cast + 1)...]
        guard let type = suffix.first, identifier(type),
              suffix.count == 1 || (suffix.count == 3 && tokens[cast + 2].key == "." && identifier(last)) else { return nil }

        let first = tokens[0]
        let value = lexer.text[first.range]
        let quoted = value.first == "'" || value.starts(with: ["E", "'"]) || value.starts(with: ["e", "'"])
            || (value.first == "$" && value.last == "$")
        if cast != 1 || !(quoted || ["TRUE", "FALSE", "NULL"].contains(first.key)) {
            let number = lexer.string(first.range.lowerBound..<tokens[cast - 1].range.upperBound)
            guard number.wholeMatch(of: /[+-]?(?:[0-9]+(?:\.[0-9]+)?|\.[0-9]+)(?:[eE][+-]?[0-9]+)?/) != nil else { return nil }
        }
        let scalars = sql.unicodeScalars
        let lower = scalars.index(scalars.startIndex, offsetBy: tokens[cast].range.lowerBound)
        let upper = scalars.index(scalars.endIndex, offsetBy: end - lexer.text.count)
        return NSRange(lower..<upper, in: sql)
    }

    /// A definition match is lexical only. Ignore declarations before an
    /// index's column list and never guess a binding for a qualified name.
    static func mentions(_ name: String, in sql: String, kind: BNDataKind, index: Bool = false) throws -> Bool {
        guard kind == .postgres || kind == .sqlite, !name.isEmpty,
              sql.utf8.count <= Limits.dataSqlMaxBytes, !sql.unicodeScalars.contains(where: {
                  $0.properties.isBidiControl || ($0.properties.generalCategory == .control && !$0.properties.isWhitespace)
              }) else { throw Failure.unsupported }
        let sqlite = kind == .sqlite
        var lexer = Self(text: Array(sql.unicodeScalars), sqlite: sqlite)
        let tokens = try lexer.scan(0..<lexer.text.count, raw: true)
        var start = 0
        if index {
            guard let first = tokens.firstIndex(where: { $0.key == "(" }) else { throw Failure.incomplete }
            start = first
        }
        let quoted = Connection.quotedDataName(name)
        func matches(_ text: String, _ expected: String) -> Bool {
            if sqlite && text.unicodeScalars.allSatisfy(\.isASCII) && expected.unicodeScalars.allSatisfy(\.isASCII) {
                return text.lowercased().utf8.elementsEqual(expected.lowercased().utf8)
            }
            return text.utf8.elementsEqual(expected.utf8)
        }
        var found = false
        var brackets: [String] = []
        for (i, token) in tokens.enumerated() {
            switch token.key {
            case ";", "SELECT", "WITH", "FROM": throw Failure.unsupported
            case "(": brackets.append(")")
            case "[": brackets.append("]")
            case ")", "]": guard brackets.popLast() == token.key else { throw Failure.incomplete }
            default: break
            }
            guard !found, i >= start else { continue }
            let previous = i > 0 ? tokens[i - 1].key : ""
            let next = i + 1 < tokens.count ? tokens[i + 1].key : ""
            guard ![".", "::", "AS", "COLLATE"].contains(previous), next != ".", next != "(" else { continue }
            let word = lexer.string(token.range)
            if word.hasPrefix("\"") {
                if previous == "&", i >= 2, tokens[i - 2].key == "U" { throw Failure.unsupported }
                found = matches(word, quoted)
            } else if sqlite, word.hasPrefix("[") {
                found = matches(word, "[\(name)]")
            } else if sqlite, word.hasPrefix("\u{60}") {
                found = matches(word, "\u{60}" + name.replacingOccurrences(of: "\u{60}", with: "\u{60}\u{60}") + "\u{60}")
            } else if bareTableName(word) {
                found = matches(word.lowercased(), name)
            }
        }
        guard brackets.isEmpty else { throw Failure.incomplete }
        return found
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
        try advice(document, selection: selection, kind: kind, catalog: catalog, complete: false)?.correction
    }

    struct Advice {
        let correction: DataSQLSuggestion.Edit?
        let choices: DataSQLCompletion.Choices?
        let signature: DataSQLSignature?
    }

    static func advice(
        _ document: String, selection: NSRange, kind: BNDataKind, catalog: DataSQLSuggestion.Catalog,
        complete: Bool = true, explicit: Bool = false
    ) throws -> Advice? {
        guard kind == .postgres || kind == .sqlite, document.utf8.count <= Limits.dataSqlMaxBytes,
              !document.utf8.contains(0), !document.unicodeScalars.contains(where: { $0.properties.isBidiControl }),
              let statement = DataStatement(document, selection: selection), let range = Range(statement.range, in: document),
              document[..<range.lowerBound].allSatisfy(\.isWhitespace), document[range.upperBound...].allSatisfy(\.isWhitespace)
        else { return nil }
        let scalars = document.unicodeScalars
        let start = scalars.distance(from: scalars.startIndex, to: range.lowerBound)
        var scanner = Self(text: Array(scalars), sqlite: kind == .sqlite)
        let tokens = try scanner.scan(start..<(start + statement.sql.unicodeScalars.count), raw: true)
        var choices: DataSQLCompletion.Choices?
        var signature: DataSQLSignature?
        if complete, selection.length == 0, let cursor = Range(selection, in: document)?.lowerBound {
            let caret = scalars.distance(from: scalars.startIndex, to: cursor)
            choices = scanner.completion(tokens, caret: caret,
                                         location: selection.location, explicit: explicit, index: catalog.completions)
            if catalog.kind == kind { signature = scanner.signature(tokens, caret: caret) }
        }
        let edit = choices == nil ? scanner.correction(tokens, document: document, selection: selection, catalog: catalog) : nil
        return Advice(correction: edit, choices: choices, signature: signature)
    }

    // A bare name following a relation can introduce an alias's column list.
    private static let callPrefixes: Set<String> = [
        "SELECT", "VALUES", "ALL", "DISTINCT", "FROM", "JOIN", "LATERAL", "ON", "WHERE", "BY", "HAVING",
        "AND", "OR", "NOT", "WHEN", "THEN", "ELSE", "CASE", "BETWEEN", "LIKE", "ILIKE", "LIMIT", "OFFSET",
        "(", "[", ",", "=", ">", "<", "+", "-", "*", "/", "%", "^", "|", "&", "~", "#"
    ]

    private func signature(_ tokens: [Token], caret: Int) -> DataSQLSignature? {
        guard let first = tokens.first, ["SELECT", "VALUES", "WITH"].contains(first.key),
              caret <= (terminator ?? text.count) else { return nil }
        typealias Frame = (close: String, name: String, argument: Int)
        var stack: [Frame] = []
        var atCaret: [Frame]?
        var next = tokens.endIndex
        var readDepth: Int?
        for (index, token) in tokens.enumerated() {
            guard !Self.excludedFromReads.contains(token.key) else { return nil }
            // Validate the suffix too, but count only commas that the caret has passed.
            if atCaret == nil, token.range.upperBound > caret {
                atCaret = stack
                next = index
            }
            switch token.key {
            case "SELECT", "VALUES":
                if readDepth == nil { readDepth = stack.count }
            case "(":
                let bare = readDepth != nil && index >= 2 && Self.callPrefixes.contains(tokens[index - 2].key)
                stack.append((")", bare ? tokens[index - 1].key : "", 0))
            case "[":
                stack.append(("]", "", 0))
            case ")", "]":
                guard stack.popLast()?.close == token.key else { return nil }
                if let depth = readDepth, stack.count < depth { readDepth = nil }
            case ",":
                if !stack.isEmpty { stack[stack.count - 1].argument += 1 }
            default: break
            }
        }
        let frames = atCaret ?? stack
        for i in frames.indices.reversed() where !frames[i].name.isEmpty {
            let frame = frames[i]
            if let result = DataSQLSignature(frame.name, sqlite: sqlite, argument: frame.argument,
                                             emptySlot: i == frames.indices.last && emptyArgument(tokens, before: next, caret: caret)) {
                return result
            }
        }
        return nil
    }

    // Token gaps can contain comments. Only offer to insert into plain whitespace.
    private func emptyArgument(_ tokens: [Token], before next: Int, caret: Int) -> Bool {
        guard next > 0, ["(", ","].contains(tokens[next - 1].key),
              next == tokens.count || [")", ","].contains(tokens[next].key) else { return false }
        let start = tokens[next - 1].range.upperBound
        let end = next == tokens.count ? (terminator ?? text.count) : tokens[next].range.lowerBound
        return start <= caret && caret <= end && text[start..<end].allSatisfy { $0.isASCII && $0.properties.isWhitespace }
    }

    /// One conservative SELECT. The caret must end a bare prefix or be
    /// just after a dot. An explicit request also accepts FROM/JOIN + space.
    private func completion(
        _ tokens: [Token], caret: Int, location: Int, explicit: Bool, index: DataSQLCompletion.Index
    ) -> DataSQLCompletion.Choices? {
        guard tokens.first?.key == "SELECT", let previous = tokens.lastIndex(where: { $0.range.upperBound <= caret }) else { return nil }
        let last = tokens[previous]
        let gap = text[last.range.upperBound..<caret]
        guard gap.allSatisfy({ $0.isASCII && $0.properties.isWhitespace }),
              previous + 1 == tokens.count || tokens[previous + 1].range.lowerBound > caret else { return nil }
        let typed = gap.isEmpty && Self.bareTableName(last.key)
        guard typed || (gap.isEmpty && last.key == ".") || (explicit && !gap.isEmpty) else { return nil }
        let prefix = typed ? last.key : ""
        let slot = typed ? previous : previous + 1
        var words = tokens.map(\.key)
        if !typed { words.insert("", at: slot) }
        func key(_ i: Int) -> String { words.indices.contains(i) ? words[i] : "" }
        let dotted = key(slot - 1) == "."
        let introducer = key(slot - (dotted ? 3 : 1))
        let qualifier = dotted ? key(slot - 2) : nil
        if let qualifier, !Self.bareTableName(qualifier) { return nil }
        let table = introducer == "FROM" || introducer == "JOIN"
        guard table || (dotted && ["SELECT", "DISTINCT", ",", "WHERE", "AND", "OR", "ON", "=", ">", "<", "BY", "HAVING"].contains(introducer))
        else { return nil }
        // Never reinterpret another scope, a CTE, a function or a compound
        // statement. Quoted and parameter operands remain opaque tokens.
        let boundaries: Set<String> = ["JOIN", "LEFT", "RIGHT", "INNER", "OUTER", "FULL", "CROSS", "NATURAL",
                                       "ON", "WHERE", "GROUP", "HAVING", "ORDER", "OFFSET", "FETCH", "LIMIT"]
        var aliases: [String: String] = [:]
        var from = false
        var ended = false
        for i in words.indices.dropFirst() {
            switch key(i) {
            case ";", "(", ")", "[", "]", "SELECT", "WITH", "UNION", "INTERSECT", "EXCEPT",
                 "INTO", "INSERT", "DELETE", "UPDATE", "RETURNING", "VALUES", "LATERAL": return nil
            case "WHERE", "GROUP", "HAVING", "ORDER", "OFFSET", "FETCH", "LIMIT": ended = true
            case "," where from && !ended: return nil
            case "FROM", "JOIN":
                guard !ended, i > 1, key(i - 1) != "DISTINCT", key(i) == "FROM" ? !from : from else { return nil }
                from = true
                var name = i + 1
                var space: String?
                if key(name + 1) == "." {
                    guard Self.bareTableName(key(name)) else { return nil }
                    space = key(name)
                    name += 2
                }
                if name == slot, table {
                    guard name == words.count - 1 else { return nil }
                    continue
                }
                guard let scope = resolveRelation(at: name, in: space, key: key, index: index),
                      aliases[scope.alias] == nil, scope.next == words.count || boundaries.contains(key(scope.next)) else { return nil }
                aliases[scope.alias] = scope.id
            default: break
            }
        }
        guard from else { return nil }
        let relation = qualifier.flatMap { aliases[$0] }
        guard table || relation != nil else { return nil }
        let length = prefix.utf16.count
        return index.choices(namespace: table ? qualifier : nil, relation: table ? nil : relation,
                             prefix: prefix, range: NSRange(location: location - length, length: length))
    }

    private func resolveRelation(
        at name: Int, in space: String?, key: (Int) -> String, index: DataSQLCompletion.Index
    ) -> (alias: String, id: String, next: Int)? {
        guard Self.bareTableName(key(name)), let relation = index.relation(key(name), in: space) else { return nil }
        var alias = key(name)
        var next = name + 1
        if key(next) == "AS" || Self.bareTableName(key(next)) {
            if key(next) == "AS" { next += 1 }
            guard Self.bareTableName(key(next)) else { return nil }
            alias = key(next)
            next += 1
        }
        return (alias, relation, next)
    }

    // These can yield a value without parentheses or a column lookup.
    private static let valueWords: Set<String> = [
        "CURRENT_DATE", "CURRENT_TIME", "CURRENT_TIMESTAMP", "LOCALTIME", "LOCALTIMESTAMP",
        "CURRENT_USER", "SESSION_USER", "SYSTEM_USER", "CURRENT_ROLE", "CURRENT_CATALOG",
        "CURRENT_SCHEMA", "CURRENT_PATH", "DEFAULT", "UNKNOWN",
    ]

    private func correction(
        _ tokens: [Token], document: String, selection: NSRange, catalog: DataSQLSuggestion.Catalog
    ) -> DataSQLSuggestion.Edit? {
        let scalars = document.unicodeScalars
        func key(_ i: Int) -> String { tokens.indices.contains(i) ? tokens[i].key : "" }
        func range(_ token: Token) -> NSRange {
            let lower = scalars.index(scalars.startIndex, offsetBy: token.range.lowerBound)
            let upper = scalars.index(lower, offsetBy: token.range.count)
            return NSRange(lower..<upper, in: document)
        }
        guard key(0) == "SELECT",
              !["WHERE", "JOIN", "ON", "GROUP", "ORDER", "HAVING", "AND", "OR", "AS", "LIMIT", "=", ",", "."]
                .contains(key(tokens.count - 1)) else { return nil }
        var unknown: (name: String, space: String?, token: Token)?
        var source: (from: Int, name: Int, space: String?)?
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
                guard Self.bareTableName(key(nameIndex)) else { return nil }
                if key(nameIndex + 1) == "." {
                    space = key(nameIndex)
                    nameIndex += 2
                }
                guard Self.bareTableName(key(nameIndex)) else { return nil }
                if nameIndex + 1 < tokens.count {
                    let next = key(nameIndex + 1)
                    guard Self.bareTableName(next) || ["AS", "JOIN", "LEFT", "RIGHT", "INNER", "OUTER", "FULL", "CROSS", "NATURAL",
                                                   "ON", "USING", "WHERE", "GROUP", "HAVING", "ORDER", "OFFSET", "FETCH", "LIMIT"].contains(next)
                    else { return nil }
                }
                if key(i) == "FROM" { source = (i, nameIndex, space) }
                let name = string(tokens[nameIndex].range)
                guard !catalog.contains(name, in: space) else { continue }
                guard unknown == nil else { return nil }
                unknown = (name, space, tokens[nameIndex])
            default: break
            }
        }
        guard stack.isEmpty else { return nil }
        if let unknown {
            return catalog.replacement(for: unknown.name, in: unknown.space, range: range(unknown.token))
        }

        // Only a flat projection from a single relation. Extra clauses, joins
        // and expressions can introduce names outside the loaded column list.
        guard let source, catalog.kind == (sqlite ? .sqlite : .postgres),
              let scope = resolveRelation(at: source.name, in: source.space, key: key, index: catalog.completions),
              scope.next == tokens.count, let fields = catalog.completions.columnNames[scope.id] else { return nil }
        let declaredAlias = scope.next > source.name + 1
        let implicit = DataSQLCompletion.Index.implicitNames(sqlite: sqlite)
        var implicitField = false
        var qualifier: Token?
        var candidate: Token?
        var i = key(1) == "DISTINCT" ? 2 : 1
        let bare = key(i + 1) != "."
        if bare, selection.length != 0 || scope.next != source.name + 1 { return nil }
        while i < source.from {
            if bare {
                guard !Self.valueWords.contains(key(i)), key(i) != scope.alias else { return nil }
            } else {
                if key(i + 3) == "." {
                    guard scope.next == source.name + 1, source.space == key(i), key(i + 1) == "." else { return nil }
                    i += 2
                }
                guard key(i + 1) == "." else { return nil }
                if key(i) != scope.alias {
                    guard declaredAlias, qualifier == nil, selection.length == 0, Self.bareTableName(key(i)) else { return nil }
                    qualifier = tokens[i]
                }
                i += 2
            }
            guard Self.bareTableName(key(i)) else { return nil }
            let field = key(i).lowercased()
            if declaredAlias && (implicit.contains(field) || Self.valueWords.contains(key(i)) || (sqlite && key(i) == key(source.name))) {
                implicitField = true
            }
            if !fields.contains(field) {
                guard candidate == nil else { return nil }
                candidate = tokens[i]
            }
            i += 1
            if i == source.from { break }
            guard key(i) == ",", i + 1 < source.from else { return nil }
            i += 1
        }
        if let qualifier {
            // Every projected column must already resolve. Correct only the
            // qualifier at the caret, never the declaration or a second name.
            let target = range(qualifier)
            guard candidate == nil, !implicitField, target.location <= selection.location, selection.location <= NSMaxRange(target),
                  abs(qualifier.key.utf8.count - scope.alias.utf8.count) <= 1,
                  DataSQLSuggestion.Catalog.oneEdit(Array(qualifier.key.utf8), Array(scope.alias.utf8)) else { return nil }
            for name in [qualifier.key, scope.alias] {
                let folded = name.lowercased()
                guard !Self.valueWords.contains(name), !implicit.contains(folded), !fields.contains(folded),
                      !catalog.contains(name, in: nil), !catalog.namespaces.contains(folded) else { return nil }
            }
            return .init(range: target, old: string(qualifier.range), name: string(tokens[scope.next - 1].range),
                         namespace: scope.id, kind: .alias)
        }
        guard let candidate else { return nil }
        let target = range(candidate)
        // Without a qualifier, only check the word being edited. A table
        // name itself can refer to an entire row.
        if bare {
            guard target.location <= selection.location, selection.location <= NSMaxRange(target),
                  !catalog.contains(candidate.key, in: nil) else { return nil }
        }
        let edit = catalog.completions.columnEdit(string(candidate.range), range: target, relation: scope.id, sqlite: sqlite)
        if bare, let edit, Self.valueWords.contains(edit.name.uppercased()) || catalog.contains(edit.name, in: nil) {
            return nil
        }
        return edit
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
