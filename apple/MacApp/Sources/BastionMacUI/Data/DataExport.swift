import BastionKit
import Foundation

/// Only the grid's column names and displayed cell values are exported. The
/// query, connection, inspector and host's command metadata stay out of it.
struct DataExport: Sendable {
    enum Format: String, CaseIterable {
        case csv = "Export as CSV"
        case json = "Export as JSON"
        case markdown = "Copy as a Markdown table"
    }

    enum Failure: Error { case invalidResult, notLocal }

    // Name-keyed objects would silently merge columns with the same name.
    private struct Table: Encodable {
        let columns: [String]
        let rows: [[String?]]
    }

    let text: String
    let shortened: Bool
    let omitted: Bool

    init(_ result: BNDataResult, as format: Format) throws {
        try self.init(result, as: format, forChat: false)
    }

    init(_ result: BNDataResult, as format: Format, forChat: Bool) throws {
        guard !result.hasError, !result.columns.isEmpty else { throw Failure.invalidResult }
        var cut = false
        var skipped = false
        func omit(_ text: String) -> Bool {
            Self.hasPrivateContent(text) || (forChat && Self.unsafeForChat(text))
        }
        let privateColumns = result.columns.map { Self.isPrivate($0) || (forChat && omit($0.name)) }
        let names = result.columns.map { column in
            if omit(column.name) {
                skipped = true
                return "[omitted]"
            }
            return column.name
        }
        let rows: [[String?]] = try result.rows.map { row in
            guard row.cells.count == names.count else { throw Failure.invalidResult }
            return row.cells.enumerated().map { index, cell -> String? in
                guard !cell.isNull else { return nil }
                if cell.cut { cut = true }
                if privateColumns[index] || cell.text.utf8.count > Limits.dataCellMaxBytes || omit(cell.text) {
                    skipped = true
                    return "[omitted]"
                }
                return cell.cut ? cell.text + "…" : cell.text
            }
        }
        shortened = cut
        omitted = skipped
        switch format {
        case .json:
            let bytes = try JSONEncoder().encode(Table(columns: names, rows: rows))
            text = String(decoding: bytes, as: UTF8.self)
        case .csv:
            let header = names.map(Self.csv).joined(separator: ",")
            let lines = rows.map { $0.map { Self.csv($0 ?? "") }.joined(separator: ",") }
            text = ([header] + lines).joined(separator: "\r\n")
        case .markdown:
            func line(_ fields: [String]) -> String { "| " + fields.joined(separator: " | ") + " |" }
            let header = [line(names.map(Self.markdown)), line(names.map { _ in "---" })]
            let lines = rows.map { line($0.map { Self.markdown($0 ?? "NULL") }) }
            text = (header + lines).joined(separator: "\n")
        }
    }

    private static func isPrivate(_ column: BNDataResultColumn) -> Bool {
        let type = column.type.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if type.contains(/^(?:bytea|blob|binary|varbinary|image)\b/) { return true }
        let key = column.name.replacingOccurrences(of: #"([a-z0-9])([A-Z])"#, with: "$1_$2", options: .regularExpression)
            .replacingOccurrences(of: #"[\s.-]+"#, with: "_", options: .regularExpression)
        // Ask the same secret-name classifier the environment editor uses.
        if EnvFile.shown(EnvVar(line: 1, end: 1, key: key, value: "value"), template: false).hidden { return true }
        return key.contains(/(?i)(?:api_?key|authorization|base64|(?:file|image|binary)_(?:body|data|bytes|content))/)
    }

    static func unsafeForChat(_ text: String) -> Bool {
        text.contains("://") || text.contains(/(?i)\b(?:password|passwd|secret|token|key|host|dbname|authorization)\s*[:=]/)
            || text.unicodeScalars.contains {
                $0.properties.isBidiControl || ($0.properties.generalCategory == .control && !$0.properties.isWhitespace)
            }
    }

    static func hasPrivateContent(_ text: String) -> Bool {
        // The console's Postgres columns have no types. Check the string
        // representations of bytea and SQLite blobs as well as file signatures.
        if text.contains(/(?i)^\s*(?:\\x[0-9a-f]*|x'[0-9a-f]*'?)\s*$/) { return true }
        if text.contains(/(?i)data:[^,\s]*,|<svg\b|-----BEGIN |(?:^|\s)(?:bearer|basic)\s+\S+/) { return true }
        if text.contains(/iVBORw0KGgo|\/9j\/|R0lGOD|UklGR|JVBERi0|UEsDB/) { return true }
        if text.contains(/(?i)(?:password|passwd|secret|token|(?:api|access|private)[_-]?key|authorization|credentials?)["']?\s*[:=]/) { return true }
        if text.contains(/(?:^|[\s"'])(?:sk[-_]|gh[pousr]_|github_pat_|xox[baprs]-|eyJ[\w-]+\.)/) { return true }
        return text.contains("://") && text.contains(/(?i)[a-z][a-z0-9+.-]*:\/\/[^\s]*@/)
    }

    private static func csv(_ field: String) -> String {
        // Quoting alone does not stop a spreadsheet from evaluating formulas.
        let first = field.unicodeScalars.first {
            !$0.properties.isWhitespace && $0.properties.generalCategory != .control && $0.properties.generalCategory != .format
        }
        let guardFormula = field.first == "\t" || field.first?.isNewline == true ||
            (first.map { "=+-@＝＋－＠".unicodeScalars.contains($0) } ?? false)
        let body = field.replacingOccurrences(of: "\"", with: "\"\"")
        return "\"" + (guardFormula ? "'" : "") + body + "\""
    }

    private static func markdown(_ field: String) -> String {
        var escaped = ""
        for character in field {
            switch character {
            case "<": escaped += "&lt;"
            case ">": escaped += "&gt;"
            case "&": escaped += "&amp;"
            case _ where character.isNewline: escaped += " "
            default:
                if "\\|\u{60}[]()!*_~".contains(character) { escaped += "\\" }
                escaped.append(character)
            }
        }
        return escaped
    }

    func save(to url: URL) throws {
        guard url.isFileURL, (url.host ?? "").isEmpty,
              try url.deletingLastPathComponent().resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal == true
        else { throw Failure.notLocal }
        try Data(text.utf8).write(to: url, options: .atomic)
    }
}
