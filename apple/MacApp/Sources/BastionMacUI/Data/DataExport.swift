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
    let omittedHeaders: Int
    let omittedCells: Int
    let visibleCuts: Int
    var omitted: Bool { omittedHeaders > 0 || omittedCells > 0 }

    init(_ result: BNDataResult, as format: Format) throws {
        try self.init(result, as: format, forChat: false)
    }

    init(_ result: BNDataResult, as format: Format, forChat: Bool) throws {
        guard !result.hasError, !result.columns.isEmpty else { throw Failure.invalidResult }
        var cut = false
        var hiddenHeaders = 0, hiddenCells = 0, visibleCuts = 0
        func omit(_ text: String) -> Bool {
            Self.hasPrivateContent(text) || (forChat && Self.unsafeForChat(text))
        }
        let privateColumns = result.columns.map { Self.isPrivate($0) || (forChat && omit($0.name)) }
        let names = result.columns.map { column in
            if omit(column.name) {
                hiddenHeaders += 1
                return "[omitted]"
            }
            return column.name
        }
        let rows: [[String?]] = try result.rows.map { row in
            guard row.cells.count == names.count else { throw Failure.invalidResult }
            return row.cells.enumerated().map { index, cell -> String? in
                guard !cell.isNull else { return nil }
                // Keep the original export warning for any cut, even if masking wins in the preview.
                if cell.cut { cut = true }
                if privateColumns[index] || cell.text.utf8.count > Limits.dataCellMaxBytes || omit(cell.text) {
                    hiddenCells += 1
                    return "[omitted]"
                }
                guard cell.cut else { return cell.text }
                visibleCuts += 1
                return cell.text + "…"
            }
        }
        shortened = cut
        omittedHeaders = hiddenHeaders
        omittedCells = hiddenCells
        self.visibleCuts = visibleCuts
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

    static func isPrivate(_ column: BNDataResultColumn) -> Bool {
        let type = column.type.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if type.contains(/^(?:bytea|blob|binary|varbinary|image)\b/) { return true }
        let key = column.name.replacingOccurrences(of: #"([a-z0-9])([A-Z])"#, with: "$1_$2", options: .regularExpression)
            .replacingOccurrences(of: #"[\s.-]+"#, with: "_", options: .regularExpression)
        // Ask the same secret-name classifier the environment editor uses.
        if EnvFile.shown(EnvVar(line: 1, end: 1, key: key, value: "value"), template: false).hidden { return true }
        return key.contains(/(?i)(?:api_?key|authorization|base64|(?:file|image|binary)_(?:body|data|bytes|content))/)
    }

    static func unsafeForChat(_ text: String) -> Bool {
        ToolCallText.unsafeForChat(text)
    }

    static func hasPrivateContent(_ text: String) -> Bool {
        ToolCallText.hasPrivateContent(text)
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
