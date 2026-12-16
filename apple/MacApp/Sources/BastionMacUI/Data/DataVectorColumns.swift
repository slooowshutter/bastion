import BastionKit
import SwiftUI

struct DataVectorColumns: View {
    struct Column: Identifiable {
        let source: DataColumnTouches.Source
        let name: String
        let dimensions: Int32?
        let nullable: Bool
        let index: String?

        var id: Int { source.column }

        var description: String {
            let size = dimensions.map { $0 == 1 ? "1 dimension" : "\($0) dimensions" } ?? "Dimensions unknown"
            return size + (nullable ? " · NULL allowed" : " · NOT NULL")
        }

        var value: String { description + (index.map { ", " + $0 } ?? "") }

        @MainActor func current(in model: DataModel) -> Bool {
            source.current(in: model) && model.error == nil && !model.cut && model.schema?.cut == false
                && model.selected?.kind == .postgres && model.connectionState(model.selectedID) == .open
        }
    }

    let model: DataModel
    let columns: [Column]
    let reveal: (DataColumnTouches.Source, DataColumnTouches) -> Void
    @State private var expanded: DataColumnTouches.Source?

    var body: some View {
        if let first = columns.first, first.current(in: model) {
            let open = expanded == first.source
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    guard first.current(in: model) else { return }
                    expanded = open ? nil : first.source
                } label: {
                    Label("Vectors (\(columns.count))", systemImage: open ? "chevron.down" : "chevron.right")
                        .font(DataLook.ui(13, .medium))
                }
                .accessibilityIdentifier("data.structure.vectors")
                .accessibilityValue(open ? "Expanded" : "Collapsed")
                if open {
                    Text("Declared column types in this structure.").foregroundStyle(DataLook.mute)
                    ForEach(columns) { column in
                        Button {
                            guard expanded == first.source, column.current(in: model),
                                  let details = column.source.inspect(in: model) else { return }
                            reveal(column.source, details)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(verbatim: column.name).font(DataLook.mono())
                                    Image(systemName: "arrow.down").accessibilityHidden(true)
                                }
                                Text(verbatim: column.description).foregroundStyle(DataLook.soft)
                                if let index = column.index {
                                    Text(verbatim: index).font(DataLook.mono()).foregroundStyle(DataLook.soft)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }
                        .help("Show what touches this column")
                        .accessibilityIdentifier("data.structure.vector.\(column.id)")
                        .accessibilityLabel(Text(verbatim: "Show what touches \(column.name)"))
                        .accessibilityValue(Text(verbatim: column.value))
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(DataLook.wash, in: RoundedRectangle(cornerRadius: 8))
        }
    }

    static func declarations(in model: DataModel, activity: DataIndexActivity) -> [Column] {
        guard model.selected?.kind == .postgres, let table = model.currentStructure, table.object.kind == .table,
              table.object.columns.contains(where: { $0.type.hasPrefix("vector") }),
              let schema = model.schema, !schema.cut, !model.cut, model.error == nil,
              model.connectionState(model.selectedID) == .open,
              let object = model.catalogTable(namespace: model.namespace, name: table.object.name, in: model.browserNamespaces),
              object == table.object, visible(model.namespace), visible(object.name) else { return [] }

        // An unqualified type can come from another schema on the search path.
        let enums = Set(schema.namespaces.flatMap { $0.enums.map(\.name) })
        guard !enums.contains("vector") else { return [] }
        let columns = Dictionary(grouping: object.columns, by: \.name)
        let keys = Dictionary(grouping: table.indexActivity.flatMap(\.keys), by: { $0 })
        return object.columns.indices.compactMap { position in
            let column = object.columns[position]
            let dimensions: Int32?
            if column.type == "vector" {
                dimensions = nil
            } else if let match = column.type.wholeMatch(of: /vector\(([1-9][0-9]*)\)/), let size = Int32(match.1) {
                dimensions = size
            } else {
                return nil
            }
            let source = DataColumnTouches.Source(column: position, grid: model.gridID,
                                                  revision: model.structureID, picker: model.pickerID)
            guard source.current(in: model), columns[column.name]?.count == 1, visible(column.name),
                  !enums.contains(column.type),
                  table.object.columns[position].name.utf8.elementsEqual(column.name.utf8) else { return nil }
            let index = keys[column.name]?.count == 1 ? indexHint(column.name, table: table, activity: activity) : nil
            return Column(source: source, name: column.name, dimensions: dimensions, nullable: column.nullable, index: index)
        }
    }

    private static func visible(_ name: String) -> Bool {
        DataIndexActivity.valid(name) && !ToolCallText.sensitive(name) && !DataExport.isPrivate(.with { $0.name = name })
    }

    private static func indexHint(_ column: String, table: BNDataStructure, activity: DataIndexActivity) -> String? {
        // pg_get_indexdef can also report expressions. Only name an exact, simple key.
        guard DataSQLFormatter.bareTableName(column), column == column.lowercased(),
              let (i, entry) = activity.entries.first(where: { $0.value.keys == [column] }),
              table.indexes.indices.contains(i), !table.indexes[i].primary,
              visible(table.indexes[i].name), visible(entry.method), DataSQLFormatter.bareTableName(entry.method)
        else { return nil }
        return "Index \(table.indexes[i].name) · \(entry.method)"
    }
}
