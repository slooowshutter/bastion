import BastionKit
import SwiftUI

struct DataStructureNotes: View {
    let table: BNDataStructure
    let namespace: String
    let kind: BNDataKind
    var activity: DataIndexActivity? = nil
    let jump: (DataStructureSection) -> Void

    struct Note: Identifiable {
        let id: String
        let part: DataStructureSection
        let text: String
    }

    var notes: [Note] {
        let object = table.object
        guard table.hasObject, kind == .postgres || kind == .sqlite,
              !namespace.isEmpty, !object.name.isEmpty else { return [] }
        var result: [Note] = []
        if kind == .postgres {
            let indexes = activity ?? DataIndexActivity(table, kind: kind)
            let count = indexes.entries.values.count { $0.scans == 0 }
            if count > 0 {
                let subject = count == 1 ? "One index" : "\(count.formatted()) indexes"
                result.append(Note(id: "data.structure.indexes.zero", part: .indexes,
                    text: "\(subject) recorded 0 scans in the statistics period. Earlier use is unknown."))
            }
        }
        guard object.kind == .table else { return result }
        if kind == .postgres && !table.rowSecurity {
            result.append(Note(id: "data.structure.rls.warning", part: .policies,
                text: "Row level security is off. Depending on their grants, roles may be able to read or change every row."))
        }
        if DataIndexActivity.noPrimary(table) {
            result.append(Note(id: "data.structure.noKey", part: .keys, text: "No primary key is declared. The grid is read only."))
        }
        let cascades = table.keysIn.contains { key in
            key.onDelete == "CASCADE" && key.toName.utf8.elementsEqual(object.name.utf8)
                && key.toNamespace.utf8.elementsEqual(namespace.utf8) && !key.fromName.isEmpty && !key.fromNamespace.isEmpty
                && !key.fromColumns.isEmpty && key.fromColumns.count == key.toColumns.count
                && key.fromColumns.allSatisfy { !$0.isEmpty }
                && key.toColumns.allSatisfy { name in object.columns.contains { $0.name.utf8.elementsEqual(name.utf8) } }
        }
        if cascades {
            result.append(Note(id: "data.structure.cascade", part: .keys,
                text: "Deleting a row here can also delete matching rows through ON DELETE CASCADE."))
        }
        let n = table.triggers.count
        if n > 0, table.triggers.allSatisfy({ !$0.name.isEmpty }) {
            result.append(Note(id: "data.structure.triggers", part: .triggers,
                text: n == 1 ? "One trigger is defined on this table." : "\(n.formatted()) triggers are defined on this table."))
        }
        return result
    }

    var body: some View {
        let items = notes
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Worth knowing").font(DataLook.ui(13, .semibold)).accessibilityAddTraits(.isHeader)
                ForEach(items) { note in
                    Button { jump(note.part) } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            if note.part == .policies { Image(systemName: "exclamationmark.triangle") }
                            Text(verbatim: note.text).fixedSize(horizontal: false, vertical: true)
                            Image(systemName: "arrow.down").font(DataLook.ui(10))
                        }
                        .foregroundStyle(note.part == .policies ? DataLook.amber : DataLook.soft)
                        .multilineTextAlignment(.leading).contentShape(Rectangle())
                    }
                    .accessibilityLabel(Text(verbatim: note.text))
                    .accessibilityHint("Show \(note.part.rawValue)")
                    .accessibilityIdentifier(note.id)
                }
            }
        }
    }
}
