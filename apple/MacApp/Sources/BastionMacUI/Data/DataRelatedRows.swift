import BastionKit
import SwiftUI

struct DataKeySelection: Equatable {
    let grid: UUID
    let revision: UUID
    let row: Int
    let column: Int
}

extension DataModel {
    func outgoingKeys(from selection: DataKeySelection) -> [BNDataForeignKey] {
        guard selection == keySelection, let keys = currentStructure?.keysOut else { return [] }
        // SQLite reports unnamed constraints. The entire ordered route, not
        // just the target table, distinguishes two keys on the same cell.
        var names: [String: Int] = [:]
        var routes: [[String]: Int] = [:]
        func route(_ key: BNDataForeignKey) -> [String] {
            key.fromColumns + [key.toNamespace, key.toName] + key.toColumns
        }
        for key in keys {
            if !key.name.isEmpty { names[key.name, default: 0] += 1 }
            routes[route(key), default: 0] += 1
        }
        return keys.filter { key in
            (key.name.isEmpty ? selected?.kind == .sqlite : names[key.name] == 1) &&
                routes[route(key)] == 1 && relatedTarget(key, from: selection) != nil
        }
    }

    func relatedTarget(_ key: BNDataForeignKey, from selection: DataKeySelection) -> (BNDataObject, [BNDataFilter])? {
        guard selection == keySelection, let object, let source = rowColumns, let rows, let kind = selected?.kind,
              key.fromNamespace.utf8.elementsEqual(namespace.utf8), key.fromName.utf8.elementsEqual(object.name.utf8),
              key.fromColumns.contains(where: { $0.utf8.elementsEqual(source[selection.column].name.utf8) }),
              key.fromColumns.count <= Limits.dataFiltersMax, key.fromColumns.count == key.toColumns.count,
              Set(key.fromColumns).count == key.fromColumns.count, Set(key.toColumns).count == key.toColumns.count,
              let table = catalogTable(namespace: key.toNamespace, name: key.toName, in: browserNamespaces),
              table.kind == .table, Set(table.columns.map(\.name)).count == table.columns.count,
              !ToolCallText.sensitive(key.toNamespace), !ToolCallText.sensitive(key.toName) else { return nil }

        var conditions: [BNDataFilter] = []
        for (from, to) in zip(key.fromColumns, key.toColumns) {
            guard !to.isEmpty, !ToolCallText.sensitive(from), !ToolCallText.sensitive(to),
                  let i = source.firstIndex(where: { $0.name.utf8.elementsEqual(from.utf8) }),
                  let target = table.columns.first(where: { $0.name.utf8.elementsEqual(to.utf8) }),
                  !DataExport.isPrivate(rows.columns[i]),
                  !DataExport.isPrivate(.with { $0.name = to; $0.type = target.type }) else { return nil }
            let cell = rows.rows[selection.row].cells[i]
            guard !cell.isNull, !cell.cut, !cell.text.isEmpty, cell.bytes == cell.text.utf8.count,
                  cell.bytes <= Limits.dataFilterValueMaxBytes, !cell.text.utf8.contains(0),
                  !ToolCallText.sensitive(cell.text),
                  Self.supportedKey(cell.text, from: source[i].type, to: target.type, kind: kind) else { return nil }
            conditions.append(.with { $0.column = to; $0.op = .equal; $0.value = cell.text })
        }
        return (table, conditions)
    }

    // Only lossless, same-type identifiers. Do not convert a formatted value
    // or a display placeholder into a predicate.
    private static func supportedKey(_ value: String, from: String, to: String, kind: BNDataKind) -> Bool {
        let type = from.lowercased()
        guard type == to.lowercased() else { return false }
        switch type {
        case "uuid": return kind == .postgres && UUID(uuidString: value) != nil
        case "smallint": return Int16(value).map { String($0) == value } ?? false
        case "integer" where kind == .postgres: return Int32(value).map { String($0) == value } ?? false
        case "integer", "bigint": return Int64(value).map { String($0) == value } ?? false
        case "text":
            return value.wholeMatch(of: /[A-Za-z0-9_][A-Za-z0-9_.-]*/) != nil
                && !["hidden", "redacted", "omitted", "masked"].contains(value.lowercased())
        default: return false
        }
    }
}

struct DataRelatedRows: View {
    @ObservedObject var model: DataModel
    var inspectorIsCurrent: (@MainActor () -> Bool)?

    private func identifier(_ name: String) -> String {
        name.wholeMatch(of: /[a-z_][a-z0-9_]*/) == nil ? Connection.quotedDataName(name) : name
    }

    var body: some View {
        if let selection = model.keySelection {
            if model.currentStructure == nil, inspectorIsCurrent == nil {
                Button {
                    model.loadForeignKeys(selection)
                } label: {
                    Label("Load foreign keys", systemImage: "link")
                }
                .help("Read this table’s structure to check the selected cell")
                .accessibilityLabel("Load foreign keys")
                .accessibilityIdentifier("data.related.load")
                .foregroundStyle(DataLook.soft)
                .padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: DataLook.row, alignment: .leading)
            } else {
                let keys = model.outgoingKeys(from: selection)
                if !keys.isEmpty, inspectorIsCurrent != nil {
                    VStack(alignment: .leading, spacing: 12) {
                        links(keys, from: selection)
                    }
                } else if !keys.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            links(keys, from: selection)
                        }
                        .padding(.horizontal, 12)
                    }
                    .frame(height: DataLook.row)
                }
            }
        }
    }

    private func links(_ keys: [BNDataForeignKey], from selection: DataKeySelection) -> some View {
        let inspector = inspectorIsCurrent != nil
        let layout = inspector ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 6))
        return ForEach(keys.indices, id: \.self) { i in
            let key = keys[i]
            let title = "\(inspector ? "Open in" : "Follow") \(identifier(key.toNamespace)).\(identifier(key.toName))"
            let from = key.fromColumns.map { identifier($0) }.joined(separator: ", ")
            let to = key.toColumns.map { identifier($0) }.joined(separator: ", ")
            Button {
                if let inspectorIsCurrent, !inspectorIsCurrent() { return }
                model.followForeignKey(key, from: selection)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.up.right")
                    layout {
                        Text(verbatim: title)
                        Text(verbatim: "\(from) → \(to)").foregroundStyle(DataLook.mute)
                    }
                }
            }
            .accessibilityLabel(Text(verbatim: "\(title), \(from) to \(to)"))
            .accessibilityIdentifier(inspector ? "data.cell.related.open" : "data.related.open")
        }
    }
}
