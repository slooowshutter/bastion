import BastionKit
import SwiftUI

/// Only names from both the browser and the verified completion index. Keep this
/// projection for the schema revision, not a second copy of the object metadata.
struct DataWorkbenchSchema {
    let revision: UUID
    struct Table {
        fileprivate let revision: UUID
        let name: String
        fileprivate let quotedName: String
        fileprivate(set) var columns: [String]
        fileprivate let fields: DataSQLCompletion.Choices?
        fileprivate let kind: BNDataObjectKind
        fileprivate let estimate: UInt64?

        func insertion(column: String?, revision: UUID) -> String? {
            guard self.revision == revision else { return nil }
            guard let column else { return quotedName }
            guard columns.contains(column) else { return nil }
            return Connection.quotedDataName(column)
        }

        func detail(column: String? = nil) -> String? {
            if let column {
                guard columns.contains(column) else { return nil }
                return fields?.items.first { $0.scope == name && $0.name == column }?.summary
            }
            // The completion's table summary counts every field, including hidden ones.
            let title = kind == .foreignTable ? "Foreign table" : "Table"
            guard let estimate else { return title }
            return "\(title) · About \(estimate.formatted()) \(estimate == 1 ? "row" : "rows")"
        }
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
                guard let object = item.table else { continue }
                let name = "\(space.name).\(item.name)"
                let key = name.lowercased()
                let fields = index.choices(namespace: nil, relation: key, prefix: "", range: start)
                let columns = fields?.items.compactMap { field -> String? in
                    guard let column = field.column, Self.visible(field.name, type: column.type) else { return nil }
                    names.insert("\(key).\(field.folded)")
                    return field.name
                } ?? []
                names.insert(key)
                // Postgres reports a signed catalog estimate. SQLite never reports one.
                let reported = catalog.kind == .postgres && object.hasEstimate_p && Int64(exactly: object.rowEstimate) != nil
                let quoted = "\(Connection.quotedDataName(space.name)).\(Connection.quotedDataName(item.name))"
                tables.append(Table(revision: catalog.id, name: name, quotedName: quoted, columns: columns, fields: fields, kind: object.kind,
                                    estimate: reported ? object.rowEstimate : nil))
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
            var match = table
            match.columns = table.columns.filter { $0.localizedCaseInsensitiveContains(text) }
            return match.columns.isEmpty ? nil : match
        }
    }
}

struct DataConsoleWorkbench: View {
    let schema: DataWorkbenchSchema
    let editor: DataSQLEditor
    let source: DataSQLSuggestion.Source?
    let current: @MainActor () -> Bool
    @State private var search = ""
    @State private var expanded = Set<String>()
    @State private var selected: String?
    @State private var visible = false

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
                    ForEach(matches, id: \.name) { table in row(table, filter: search) }
                }
            }
        }
        .padding(8)
        .onAppear { visible = true }
        .onDisappear { visible = false; selected = nil }
        .onChange(of: search) { selected = nil }
    }

    @ViewBuilder private func row(_ table: DataWorkbenchSchema.Table, filter: String) -> some View {
        let open = !filter.isEmpty || expanded.contains(table.name)
        Button {
            guard visible, current(), search == filter else { return }
            if filter.isEmpty, !table.columns.isEmpty, !expanded.insert(table.name).inserted {
                expanded.remove(table.name)
                selected = nil
            } else {
                selected = selected == table.name ? nil : table.name
            }
        } label: {
            HStack {
                if filter.isEmpty, !table.columns.isEmpty {
                    Image(systemName: open ? "chevron.down" : "chevron.right")
                }
                Text(verbatim: table.name).font(DataLook.mono())
            }
            .frame(maxWidth: .infinity, minHeight: DataLook.row, alignment: .leading)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(verbatim: table.name))
        .accessibilityValue(open ? "Expanded" : "Collapsed")
        .accessibilityAddTraits(selected == table.name ? .isSelected : [])
        .accessibilityIdentifier("data.console.workbench.table")
        if selected == table.name { detail(table, key: table.name, filter: filter) }
        if open {
            ForEach(table.columns, id: \.self) { name in
                let key = "\(table.name).\(name)"
                Button {
                    guard visible, current(), filter == search, !search.isEmpty || expanded.contains(table.name) else { return }
                    selected = selected == key ? nil : key
                } label: {
                    Text(verbatim: name).font(DataLook.mono()).foregroundStyle(DataLook.soft)
                        .padding(.leading, 16)
                        .frame(maxWidth: .infinity, minHeight: DataLook.row, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .accessibilityAddTraits(selected == key ? .isSelected : [])
                .accessibilityIdentifier("data.console.workbench.column")
                if selected == key { detail(table, column: name, key: key, filter: filter) }
            }
        }
    }

    @ViewBuilder private func detail(_ table: DataWorkbenchSchema.Table, column: String? = nil, key: String, filter: String) -> some View {
        if let summary = table.detail(column: column) {
            Text(verbatim: summary).foregroundStyle(DataLook.soft)
                .fixedSize(horizontal: false, vertical: true)
                .padding(6).frame(maxWidth: .infinity, alignment: .leading)
                .background(DataLook.selected, in: RoundedRectangle(cornerRadius: 6))
                .accessibilityIdentifier("data.console.workbench.detail")
            if let source {
                WorkbenchInsert(editor: editor, source: source, table: table, column: column) {
                    visible && selected == key && search == filter && current()
                }
                .id(key)
            }
        }
    }
}

private struct WorkbenchInsert: View {
    let editor: DataSQLEditor
    let source: DataSQLSuggestion.Source
    let table: DataWorkbenchSchema.Table
    let column: String?
    let current: @MainActor () -> Bool
    @State private var target: DataSQLEditor.NameTarget?

    var body: some View {
        let shown = target
        Button("Insert at caret") {
            guard let shown, shown.source == source, shown.id == target?.id, current() else { return }
            Task {
                await editor.insertName(shown) { shown.id == target?.id && current() }
            }
        }
        .buttonStyle(.bordered)
        .help("Insert \(column ?? table.name) in the editor, replacing the selected text.")
        .accessibilityIdentifier("data.console.workbench.insert")
        .disabled(shown?.source != source)
        .task(id: source) {
            target = nil
            guard current(), let ready = await editor.nameTarget(source, table: table, column: column),
                  !Task.isCancelled, current() else { return }
            target = ready
        }
        .onDisappear { target = nil }
    }
}
