import BastionKit
import SwiftUI

/// Only names from both the browser and the verified completion index. Keep this
/// projection for the schema revision, not a second copy of the object metadata.
struct DataWorkbenchSchema {
    let revision: UUID
    struct Table {
        let name: String
        let columns: [String]
    }

    private(set) var tables: [Table] = []
    private var names = Set<String>()

    @MainActor static func current(_ model: DataModel) -> Bool {
        model.page == .console && model.currentDiscovery && !model.cut && model.schema?.cut == false
            && model.currentNavigation(grid: model.gridID, revision: model.structureID)
            && model.connectionState(model.selectedID) == .open
    }

    @MainActor init?(_ model: DataModel, catalog: DataSQLSuggestion.Catalog) {
        guard Self.current(model), model.structureID == catalog.id, model.selected?.kind == catalog.kind else { return nil }
        revision = catalog.id
        let index = catalog.completions
        let start = NSRange(location: 0, length: 0)
        for space in model.browserNamespaces where Self.visible(space.name) {
            let visible = Set(space.objects.map(\.name))
            guard let matches = index.choices(namespace: space.name, relation: nil, prefix: "", range: start) else { continue }
            for item in matches.items where visible.contains(item.name) && Self.visible(item.name) {
                let name = "\(space.name).\(item.name)"
                let key = name.lowercased()
                let fields = index.choices(namespace: nil, relation: key, prefix: "", range: start)
                let columns = fields?.items.compactMap { field -> String? in
                    guard let column = field.column, Self.visible(field.name, type: column.type) else { return nil }
                    names.insert("\(key).\(field.folded)")
                    return field.name
                } ?? []
                names.insert(key)
                tables.append(Table(name: name, columns: columns))
            }
        }
    }

    private static func visible(_ name: String, type: String = "") -> Bool {
        !ToolCallText.sensitive(name) && !ToolCallText.sensitive(type)
            && (type.isEmpty || DataIndexActivity.valid(type))
            && !DataExport.isPrivate(.with { $0.name = name; $0.type = type })
    }

    func allows(_ scope: String, _ name: String) -> Bool {
        names.contains("\(scope).\(name)".lowercased())
    }

    func allows(_ edit: DataSQLSuggestion.Edit) -> Bool {
        guard Self.visible(edit.old) else { return false }
        if edit.kind == .alias { return Self.visible(edit.name) && names.contains(edit.namespace.lowercased()) }
        return allows(edit.namespace, edit.name)
    }

    func matching(_ text: String) -> [Table] {
        guard !text.isEmpty else { return tables }
        return tables.compactMap { table in
            if table.name.localizedCaseInsensitiveContains(text) { return table }
            let columns = table.columns.filter { $0.localizedCaseInsensitiveContains(text) }
            return columns.isEmpty ? nil : Table(name: table.name, columns: columns)
        }
    }
}

struct DataConsoleWorkbench: View {
    let schema: DataWorkbenchSchema
    @State private var search = ""
    @State private var expanded = Set<String>()

    var body: some View {
        let matches = schema.matching(search)
        VStack(spacing: 8) {
            DataSearchField(prompt: "Filter tables and columns", text: $search)
                .accessibilityIdentifier("data.console.workbench.search")
                .onExitCommand { search = "" }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if matches.isEmpty {
                        Text(search.isEmpty ? "No visible tables" : "No matching names")
                            .foregroundStyle(DataLook.mute)
                    }
                    ForEach(matches, id: \.name) { table in
                        let open = !search.isEmpty || expanded.contains(table.name)
                        Button {
                            if !expanded.insert(table.name).inserted { expanded.remove(table.name) }
                        } label: {
                            HStack {
                                Image(systemName: open ? "chevron.down" : "chevron.right")
                                Text(verbatim: table.name).font(DataLook.mono())
                            }
                            .frame(maxWidth: .infinity, minHeight: DataLook.row, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .disabled(!search.isEmpty || table.columns.isEmpty)
                        .accessibilityLabel(Text(verbatim: table.name))
                        .accessibilityValue(open ? "Expanded" : "Collapsed")
                        .accessibilityIdentifier("data.console.workbench.table")
                        if open {
                            ForEach(table.columns, id: \.self) { name in
                                Text(verbatim: name).font(DataLook.mono()).foregroundStyle(DataLook.soft)
                                    .padding(.leading, 16).frame(minHeight: DataLook.row)
                                    .accessibilityIdentifier("data.console.workbench.column")
                            }
                        }
                    }
                }
            }
        }
        .padding(8)
    }
}
