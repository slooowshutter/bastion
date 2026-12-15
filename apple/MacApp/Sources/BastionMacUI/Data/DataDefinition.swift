import AppKit
import BastionKit
import SwiftUI

struct DataDefinition: View {
    let model: DataModel
    let table: BNDataStructure
    let source: BNDataConnection
    let revision: UUID
    let write: @MainActor (String) -> Bool
    @State private var feedback: String?

    static func storage(for kind: BNDataObjectKind) -> String? {
        switch kind {
        case .view: "This view runs its query when read and stores no rows."
        case .materializedView: "This materialized view stores the result of its query until the next refresh."
        default: nil
        }
    }

    static func highlighted(_ sql: String) -> AttributedString {
        var result = AttributedString(sql)
        result.foregroundColor = Color(nsColor: Theme.Code.fg)
        let code = Theme.style.code
        let rules = SyntaxRules.spans(sql, language: .sql)
        for span in CodeKind.spans(in: sql, language: .sql, rules: rules) {
            if let range = Range(NSRange(location: span.start, length: span.length), in: result) {
                result[range].foregroundColor = Color(code[span.kind])
            }
        }
        return result
    }

    static func highlightedDefault(_ column: BNDataColumn, kind: BNDataKind?) -> AttributedString {
        let sql = DataEnumCatalog.displayedDefault(column)
        var result = highlighted(sql)
        guard kind == .postgres else { return result }
        do {
            if let cast = try DataSQLFormatter.defaultCast(in: sql), let range = Range(cast, in: result) {
                result[range].foregroundColor = DataLook.mute
            }
        } catch is DataSQLFormatter.Failure {
            // Keep normal SQL colors when the scanner cannot verify a literal and its cast.
            return result
        } catch {
            NSLog("Bastion: checking a column default failed (%@)", String(describing: type(of: error)))
        }
        return result
    }

    static func copy(_ sql: String, to board: NSPasteboard) -> Bool {
        board.prepareForNewContents(with: .currentHostOnly)
        return board.setString(sql, forType: .string)
    }

    private func copyDefinition() {
        // Swift strings may compare equal even if their original UTF-8 bytes differ.
        let message: String
        if model.browsing, model.page == .structure || model.page == .sql, !model.busy, model.gridID == revision,
           model.selected == source, model.object == table.object, let loaded = model.currentStructure,
           loaded.object == table.object, loaded.definition.utf8.elementsEqual(table.definition.utf8),
           DataStructureSection.definition.count(loaded) > 0 {
            message = write(loaded.definition) ? "Definition copied." : "Couldn’t write the definition to the clipboard."
        } else {
            message = "This definition is no longer current."
        }
        feedback = message
        AccessibilityNotification.Announcement(message).post()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(Self.highlighted(table.definition))
                .font(DataLook.mono()).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .background(DataLook.wash, in: RoundedRectangle(cornerRadius: 10))
                .accessibilityLabel(model.page == .sql ? "SQL definition" : "View definition")
                .accessibilityValue(Text(verbatim: table.definition))
            if let sources = DataViewSources(model, table: table, source: source, grid: revision) {
                if model.page == .sql, let storage = Self.storage(for: table.object.kind) {
                    Text(storage).foregroundStyle(DataLook.soft)
                        .fixedSize(horizontal: false, vertical: true)
                }
                DataViewSourceLinks(model: model, sources: sources)
            }
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Button(action: copyDefinition) {
                    Label("Copy definition", systemImage: "doc.on.doc")
                }
                .disabled(model.busy)
                .accessibilityIdentifier("data.definition.copy")
                if let feedback {
                    Text(feedback).foregroundStyle(DataLook.soft)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .onChange(of: table.definition) { feedback = nil }
    }
}
