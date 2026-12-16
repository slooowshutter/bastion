import BastionKit
import SwiftUI

struct DataRowsView: View {
    @ObservedObject var model: DataModel
    var inspecting: Binding<Bool>?
    @State private var pinnedTable: UUID?

    var body: some View {
        VStack(spacing: 0) {
            if model.filterOpen, let columns = model.object?.columns, !columns.isEmpty {
                if model.relatedFilter {
                    HStack {
                        Text("Filtered by foreign key").foregroundStyle(DataLook.mute)
                        Spacer(minLength: 0)
                        Button("Clear filter") { [source = model.filterSource] in
                            guard model.acceptsFilters(from: source, related: true) else { return }
                            model.apply([])
                        }
                        .disabled(model.busy).accessibilityIdentifier("data.related.clear")
                    }
                    .padding(.horizontal, 16).frame(height: DataLook.row)
                } else {
                    DataFilterBar(model: model, columns: columns).id(model.structureID)
                }
            }
            if let result = model.rows {
                DataResultGrid(result: result, model: model, inspecting: inspecting, pinnedTable: $pinnedTable)
                    .id(model.sortColumn).id(model.descending).id(model.filterID)
                DataAgentBar(model: model, result: result)
                if let row = model.rowIndex, let column = model.columnIndex,
                   result.rows.indices.contains(row), result.columns.indices.contains(column) {
                    DataRelatedRows(model: model)
                    HStack {
                        Text("\(model.selectedRows.count) selected").fixedSize()
                        Text("Row \(row + 1), \(result.columns[column].name) \(result.columns[column].type)")
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        Text("Arrows or Tab to move · Space to inspect · Esc to leave").lineLimit(1)
                            .foregroundStyle(DataLook.mute)
                    }
                    .font(DataLook.ui(12)).foregroundStyle(DataLook.soft)
                    .padding(.horizontal, 12).frame(height: DataLook.row)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("data.grid.selection")
                }
            } else {
                Spacer()
            }
        }
        .accessibilityIdentifier("data.rows")
    }
}

private struct DataFilterBar: View {
    private struct Session {
        let id = UUID()
        let source: DataRowFilterSource
        let link: Connection
        let generation: Int
        let codec: DataRowFilterSQL
        var converted: Bool
    }

    @ObservedObject var model: DataModel
    let columns: [BNDataColumn]
    @State private var draft: [DataRowFilter] = []
    @State private var version = UUID()
    @State private var appliedID: UUID?
    @State private var session: Session?
    @State private var sql: String?
    @State private var issue: DataRowFilterSQL.Failure?
    @FocusState private var focused: UUID?

    var body: some View {
        let source = model.filterSource
        let edit = version
        return VStack(spacing: 6) {
            if let sql, let session {
                editor(sql, session: session, source: source, edit: edit)
            } else {
                conditions(source, edit)
            }
            if let issue {
                Text(verbatim: issue.rawValue).foregroundStyle(DataLook.amber)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: issue.rawValue))
                    .accessibilityIdentifier("data.filter.issue")
            }
        }
        .disabled(!model.acceptsFilters(from: source))
        .padding(.horizontal, 16).padding(.bottom, 12).padding(.top, 4)
        .onAppear {
            reset()
            if draft.isEmpty { add() }
        }
        .onDisappear { version = UUID() }
        .onChange(of: model.filterID) { _, id in
            // External resets, including the grid's empty state, replace the draft.
            if appliedID != id { reset() }
        }
        .onExitCommand { model.filterOpen = false }
    }

    @ViewBuilder private func conditions(_ source: DataRowFilterSource, _ edit: UUID) -> some View {
        ScrollView {
            VStack(spacing: 6) {
                ForEach(Array(draft.enumerated()), id: \.element.id) { index, row in
                    condition(row, index: index, source: source, edit: edit)
                }
            }
        }
        .frame(height: min(174, max(0, CGFloat(draft.count) * 36 - 6)))
        HStack(spacing: 12) {
            Button { if current(source, edit) { add() } } label: { Label("Add a condition", systemImage: "plus") }
                .disabled(draft.count >= Limits.dataFiltersMax)
                .accessibilityLabel("Add a condition")
            Spacer(minLength: 0)
            Button("SQL") { startSQL(source, edit) }
                .help("Edit the conditions as a WHERE clause")
                .accessibilityLabel("Write the filter as SQL").accessibilityIdentifier("data.filter.sql")
            Button("Clear") {
                guard current(source, edit), sql == nil else { return }
                if model.filters.isEmpty { reset() }
                else if let session { checked(session, source, edit) { model.apply([], from: source) { reset() } } }
                else { model.apply([], from: source) { reset() } }
            }
            applyButton("Apply  ↩") { apply(source, edit) }.disabled(invalid)
        }
        .foregroundStyle(DataLook.soft)
        if invalid {
            Text("Use at most \(Limits.dataFilterValueMaxBytes) bytes per value, with no NUL characters.")
                .foregroundStyle(DataLook.mute)
        }
    }

    @ViewBuilder private func editor(_ value: String, session: Session, source: DataRowFilterSource, edit: UUID) -> some View {
        DataRowFilterSQLField(value: value) { changed in
            guard self.session?.id == session.id, let sql, !sql.utf8.elementsEqual(changed.utf8) else { return }
            self.sql = changed
            version = UUID()
            issue = nil
        } apply: { text in
            guard self.session?.id == session.id, sql?.utf8.elementsEqual(text.utf8) == true else { return }
            finishSQL(session, source, version, apply: true)
        } cancel: {
            if self.session?.id == session.id { cancelSQL() }
        }
        .id(session.id).frame(height: 78)
        .background(DataLook.wash, in: RoundedRectangle(cornerRadius: 8))
        HStack(spacing: 12) {
            Button("Conditions") { finishSQL(session, source, edit, apply: false) }
                .help("Return to the condition rows without applying")
                .accessibilityIdentifier("data.filter.conditions")
            Button("Cancel") { if current(source, edit) { cancelSQL() } }
                .help("Discard SQL edits")
            Spacer(minLength: 0)
            applyButton("Apply  ⌘↩") { finishSQL(session, source, edit, apply: true) }
        }
        .foregroundStyle(DataLook.soft)
    }

    private func applyButton(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).font(DataLook.ui(12.5, .medium)).foregroundStyle(DataLook.work)
                .padding(.horizontal, 12).frame(height: 28)
                .background(DataLook.text, in: RoundedRectangle(cornerRadius: 8))
        }
        .accessibilityLabel("Apply").accessibilityIdentifier("data.apply")
    }

    private func liveConnection() -> Connection? {
        guard model.currentDiscovery, !model.cut, let schema = model.schema, !schema.cut,
              model.connectionState(model.selectedID) == .open, let kind = model.selected?.kind,
              (kind == .postgres && schema.server.hasPrefix("PostgreSQL ")) ||
                (kind == .sqlite && schema.server.hasPrefix("SQLite ") && model.namespace == "main")
        else { return nil }
        return model.explainConnection()
    }

    private func startSQL(_ source: DataRowFilterSource, _ edit: UUID) {
        guard current(source, edit), sql == nil else { return }
        guard let link = liveConnection(), let kind = model.selected?.kind else { issue = .changed; return }
        do {
            let codec = try DataRowFilterSQL(kind: kind, columns: columns)
            let value = try codec.render(draft.map(\.condition))
            Task {
                let generation = await link.chatActionGeneration
                guard current(source, edit), sql == nil else { return }
                guard let generation, liveConnection() === link else { issue = .changed; return }
                if let session, session.link !== link || session.generation != generation || session.source.grid != source.grid {
                    issue = .changed
                    return
                }
                session = Session(source: source, link: link, generation: generation, codec: codec,
                                  converted: session?.converted == true)
                sql = value
                focused = nil
                issue = nil
                version = UUID()
            }
        } catch { issue = error }
    }

    private func cancelSQL() {
        if session?.converted != true { session = nil }
        sql = nil
        issue = nil
        version = UUID()
    }

    private func checked(_ session: Session, _ source: DataRowFilterSource, _ edit: UUID,
                         perform: @escaping @MainActor () -> Void) {
        guard current(source, edit), self.session?.id == session.id else { return }
        Task {
            let generation = await session.link.chatActionGeneration
            guard current(source, edit), self.session?.id == session.id else { return }
            guard source.grid == session.source.grid, source.schema == session.source.schema,
                  source.panel == session.source.panel, generation == session.generation,
                  liveConnection() === session.link else { issue = .changed; return }
            perform()
        }
    }

    private func finishSQL(_ session: Session, _ source: DataRowFilterSource, _ edit: UUID, apply: Bool) {
        guard current(source, edit), let sql else { return }
        do {
            let filters = try session.codec.parse(sql)
            checked(session, source, edit) {
                if apply {
                    model.apply(filters, from: source) { reset() }
                } else {
                    // Hand edits can reorder or remove applied clauses. No ×
                    // should commit such edits before the owner presses Apply.
                    if !filters.elementsEqual(draft.map(\.condition), by: DataRowFilter.same) {
                        draft = filters.map { DataRowFilter(applied: nil, condition: $0) }
                        self.session?.converted = true
                    }
                    cancelSQL()
                }
            }
        } catch { issue = error }
    }

    private func condition(_ row: DataRowFilter, index: Int, source: DataRowFilterSource, edit: UUID) -> some View {
        let filter = row.condition
        let action = row.applied == nil ? "Discard draft" : row.edited ? "Revert edits to" : "Remove applied"
        let description = "\(action) condition \(index + 1)"
        return HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 0) {
                Text(index == 0 ? "Where" : "And")
                if row.applied == nil || row.edited {
                    Text(row.applied == nil ? "Draft" : "Edited").font(DataLook.ui(11))
                }
            }
            .foregroundStyle(DataLook.mute).frame(width: 44, alignment: .leading)
            Menu {
                ForEach(columns, id: \.name) { column in
                    Button(column.name) { update(row.id, source: source) { $0.column = column.name } }
                }
            } label: { menuLabel(filter.column) }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            .frame(maxWidth: 170).accessibilityLabel("Column")
            Menu {
                ForEach(DataRowFilter.operators, id: \.rawValue) { op in
                    Button(label(op)) {
                        update(row.id, source: source) {
                            $0.op = op
                            if !needsValue(op) { $0.value = "" }
                        }
                    }
                }
            } label: { menuLabel(label(filter.op)) }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            .frame(width: 108).accessibilityLabel("Operator")
            if needsValue(filter.op) {
                TextField("Value", text: Binding(
                    get: { draft.first { $0.id == row.id }?.condition.value ?? "" },
                    set: { value in update(row.id, source: source) { $0.value = value } }
                )).textFieldStyle(.plain)
                    .padding(.horizontal, 10).frame(height: 30)
                    .background(DataLook.wash, in: RoundedRectangle(cornerRadius: 8))
                    .focused($focused, equals: row.id)
                    .onSubmit { apply(source, edit) }
            } else {
                Spacer(minLength: 0)
            }
            Button { remove(row, source: source, edit: edit) } label: {
                Image(systemName: row.edited ? "arrow.uturn.backward" : "xmark")
                    .foregroundStyle(DataLook.mute).frame(width: 24, height: 24)
            }
            .accessibilityLabel(Text(verbatim: description)).help(description)
            .accessibilityIdentifier("data.filter.remove.\(index)")
        }
        .frame(height: 30)
    }

    private func menuLabel(_ text: String) -> some View {
        HStack(spacing: 4) {
            Text(verbatim: text).lineLimit(1)
            Spacer(minLength: 0)
            Image(systemName: "chevron.down").font(.system(size: 9)).foregroundStyle(DataLook.mute)
        }
        .padding(.horizontal, 10).frame(height: 30)
        .background(DataLook.wash, in: RoundedRectangle(cornerRadius: 8))
    }

    private func label(_ op: BNDataFilterOp) -> String {
        switch op {
        case .equal: "equals"
        case .notEqual: "is not"
        case .less: "less than"
        case .greater: "greater than"
        case .contains: "contains"
        case .startsWith: "starts with"
        case .isNull: "is NULL"
        case .notNull: "is not NULL"
        default: "Unknown"
        }
    }

    private func needsValue(_ op: BNDataFilterOp) -> Bool { op != .isNull && op != .notNull }

    private var invalid: Bool {
        draft.contains { $0.condition.value.utf8.count > Limits.dataFilterValueMaxBytes || $0.condition.value.utf8.contains(0) }
    }

    private func current(_ source: DataRowFilterSource, _ edit: UUID) -> Bool {
        version == edit && appliedID == model.filterID && model.acceptsFilters(from: source)
    }

    private func reset() {
        guard !model.relatedFilter else { return }
        session = nil
        sql = nil
        issue = nil
        draft = model.filters.map { DataRowFilter(applied: $0, condition: $0) }
        appliedID = model.filterID
        focused = nil
        version = UUID()
    }

    private func add() {
        guard let column = columns.first, draft.count < Limits.dataFiltersMax else { return }
        issue = nil
        let row = DataRowFilter(applied: nil, condition: .with { $0.column = column.name; $0.op = .equal })
        draft.append(row)
        focused = row.id
        version = UUID()
    }

    private func update(_ id: UUID, source: DataRowFilterSource, change: (inout BNDataFilter) -> Void) {
        guard sql == nil, model.acceptsFilters(from: source), let index = draft.firstIndex(where: { $0.id == id }) else { return }
        // TextField can publish the same value again when Return commits it.
        var condition = draft[index].condition
        change(&condition)
        guard !DataRowFilter.same(condition, draft[index].condition) else { return }
        issue = nil
        draft[index].condition = condition
        version = UUID()
    }

    private func apply(_ source: DataRowFilterSource, _ edit: UUID) {
        guard current(source, edit), sql == nil, !invalid else { return }
        if let session {
            checked(session, source, edit) { model.apply(draft.map(\.condition), from: source) { reset() } }
        } else {
            model.apply(draft.map(\.condition), from: source) { reset() }
        }
    }

    private func remove(_ row: DataRowFilter, source: DataRowFilterSource, edit: UUID) {
        guard current(source, edit), let index = draft.firstIndex(where: { $0.id == row.id }) else { return }
        issue = nil
        guard let applied = row.applied else {
            draft.remove(at: index)
            version = UUID()
            return
        }
        if row.edited {
            draft[index].condition = applied
            version = UUID()
            return
        }
        // Keep all controls in place until the host accepts this exact removal.
        let remaining = draft.filter { $0.id != row.id }
        model.apply(remaining.compactMap(\.applied), from: source) {
            guard version == edit else { return }
            draft = remaining
            appliedID = model.filterID
            version = UUID()
        }
    }
}

struct DataCellInspector: View {
    @ObservedObject var model: DataModel
    var wide = false
    @State private var presentation: UUID?
    @StateObject private var mount = InspectorMount.Marker()

    var body: some View {
        VStack(spacing: 0) {
            if let i = model.rowIndex, let j = model.columnIndex, let rows = model.rows,
               !rows.hasError, rows.rows.indices.contains(i), rows.columns.indices.contains(j),
               rows.rows[i].cells.indices.contains(j) {
                let source = model.filterSource
                HStack(spacing: 8) {
                    Text(verbatim: Self.position(i, rows: rows, filtered: !model.filters.isEmpty))
                        .monospacedDigit().foregroundStyle(DataLook.soft)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("data.cell.position")
                    Spacer(minLength: 0)
                    step(to: i - 1, from: source, previous: true)
                    step(to: i + 1, from: source, previous: false)
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
                .accessibilityElement(children: .contain)
                DataLook.line.frame(height: 1)
            }
            details
        }
        .background(InspectorMount(marker: mount))
        .onAppear { presentation = UUID() }
        .onDisappear {
            if let presentation { model.dismissFullCell(presentation) }
            presentation = nil
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willBeginSheetNotification)) { note in
            guard let window = note.object as? NSWindow, let presentation,
                  window === mount.window || window === mount.window?.parent else { return }
            model.dismissFullCell(presentation)
            self.presentation = UUID()
        }
    }

    private struct InspectorMount: NSViewRepresentable {
        final class Marker: NSView, ObservableObject {
            override func hitTest(_ point: NSPoint) -> NSView? { nil }
            var available: Bool {
                guard let window, !isHiddenOrHasHiddenAncestor, window.attachedSheet == nil,
                      window.parent?.attachedSheet == nil, !window.isMiniaturized else { return false }
                return (window.contentView as? DockRootView)?.hasSheet != true
            }
        }
        let marker: Marker
        func makeNSView(context: Context) -> Marker { marker }
        func updateNSView(_ view: Marker, context: Context) {}
    }

    static func position(_ row: Int, rows: BNDataResult, filtered: Bool) -> String {
        var text = "Row \((row + 1).formatted()) of \(rows.rows.count.formatted()) loaded"
        if filtered { text += " · Filtered" }
        if rows.more { text += " · More available" }
        return text
    }

    private func step(to row: Int, from source: DataRowFilterSource, previous: Bool) -> some View {
        let label = previous ? "Previous row" : "Next row"
        return Button {
            model.stepInspector(to: row, from: source)
        } label: {
            Image(systemName: previous ? "chevron.up" : "chevron.down")
                .frame(width: DataLook.row, height: DataLook.row).contentShape(Rectangle())
        }
        .disabled(!model.canStepInspector(to: row, from: source))
        .help(label).accessibilityLabel(label)
        .accessibilityIdentifier(previous ? "data.cell.previous" : "data.cell.next")
    }

    private var details: some View {
        ScrollView {
            if let cell = model.cell, let i = model.rowIndex, let j = model.columnIndex,
               let rows = model.rows, rows.rows.indices.contains(i), rows.columns.indices.contains(j) {
                let row = rows.rows[i]
                let source = model.filterSource
                let visit = model.inspectorFieldVisit
                VStack(alignment: .leading, spacing: 0) {
                    value(cell, column: rows.columns[j], metadata: model.rowColumns?[j])
                    DataLook.line.frame(height: 1).padding(.horizontal, 16)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: title(row, columns: rows.columns, index: i))
                            .font(DataLook.ui(14, .semibold)).lineLimit(1)
                        Text("\(model.object?.name ?? "") row").foregroundStyle(DataLook.mute)
                    }
                    .padding(16)
                    ForEach(rows.columns.indices, id: \.self) { index in
                        if row.cells.indices.contains(index) {
                            Button { [presentation] in
                                guard let presentation, presentation == self.presentation, let visit else { return }
                                model.inspectField(index, from: source, visit: visit)
                            } label: {
                                HStack(spacing: 8) {
                                    Text(verbatim: rows.columns[index].name).foregroundStyle(DataLook.mute)
                                        .frame(width: 128, alignment: .leading)
                                    DataCellLabel(cell: row.cells[index], type: rows.columns[index].type)
                                    Spacer(minLength: 0)
                                }
                                .lineLimit(1).padding(.horizontal, 8).frame(height: 30)
                                .background(index == j ? DataLook.selected : .clear, in: RoundedRectangle(cornerRadius: 8))
                                .contentShape(Rectangle())
                            }
                            .padding(.horizontal, 8)
                            .disabled(visit == nil || presentation == nil)
                            .accessibilityAddTraits(index == j ? .isSelected : [])
                            .accessibilityIdentifier("data.cell.field.\(index)")
                        }
                    }
                }
            } else {
                VStack(spacing: 6) {
                    Text("Select a cell").font(DataLook.ui(13.5, .medium))
                    Text("Its value and row will appear here.").foregroundStyle(DataLook.mute)
                }
                .padding(.top, 40)
            }
        }
        .id([model.rowIndex, model.columnIndex])
    }

    private func title(_ row: BNDataRow, columns: [BNDataResultColumn], index: Int) -> String {
        for name in ["display_name", "name", "title", "username"] {
            if let j = columns.firstIndex(where: { $0.name == name }), row.cells.indices.contains(j),
               !row.cells[j].isNull, !row.cells[j].text.isEmpty {
                return DataCellLabel.singleLine(row.cells[j])
            }
        }
        return "Row \(index + 1)"
    }

    private func primaryKey(_ metadata: BNDataColumn?) -> Bool {
        guard let metadata, metadata.keyPosition > 0, let selected = model.keySelection,
              model.error == nil, let rows = model.rows, let table = model.object,
              let catalog = model.catalogTable(namespace: model.namespace, name: table.name, in: model.browserNamespaces),
              catalog == table, let columns = DataCellPresentation.columns(catalog, matching: rows),
              columns.indices.contains(selected.column), columns[selected.column] == metadata else { return false }
        let positions = columns.map(\.keyPosition).filter { $0 > 0 }.sorted()
        return positions.enumerated().allSatisfy { Int($1) == $0 + 1 }
    }

    private func value(_ cell: BNDataCell, column: BNDataResultColumn, metadata: BNDataColumn?) -> some View {
        let json = ["json", "jsonb"].contains(column.type.lowercased())
        let type = metadata?.type ?? ""
        let time = DataCellPresentation.time(cell, type: type)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                if primaryKey(metadata) {
                    Image(systemName: "key").foregroundStyle(DataLook.amber)
                        .accessibilityLabel("Primary key").accessibilityIdentifier("data.cell.primary")
                }
                Text(verbatim: column.name).font(DataLook.ui(15, .semibold))
                Text(verbatim: column.type).font(DataLook.mono()).foregroundStyle(DataLook.mute)
            }
            if let metadata, !metadata.comment.isEmpty {
                Text(verbatim: metadata.comment).foregroundStyle(DataLook.soft)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    .accessibilityIdentifier("data.cell.comment")
            }
            if let detail = DataCellPresentation.detail(cell, type: type) {
                HStack {
                    Text(verbatim: detail).foregroundStyle(DataLook.mute)
                        .accessibilityIdentifier("data.cell.detail")
                    Spacer(minLength: 0)
                    if let target = model.fullCell, let presentation {
                        Button("Show all") {
                            guard self.presentation == presentation, mount.available else { return }
                            model.showAll(target, presentation: presentation)
                        }
                        .disabled(model.busy).accessibilityIdentifier("data.showAll")
                    }
                }
            }
            if let time {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: time.local)
                    Text(verbatim: "UTC \(time.utc)").foregroundStyle(DataLook.soft)
                }
                .textSelection(.enabled).accessibilityIdentifier("data.cell.time")
                Text("Original").foregroundStyle(DataLook.mute)
            }
            if json, let source = model.documentSource {
                DataJSONShapeView(model: model, source: source).id(source.visit)
            }
            if let image = model.inspectedImage {
                DataCellImage(model: model, selection: image, wide: wide)
                    .id(image.visit).id(image.cell.grid).id(image.cell.revision)
            }
            Group {
                if cell.isNull {
                    Text("NULL").italic().foregroundStyle(DataLook.faint)
                } else if json, !cell.cut {
                    if metadata != nil, model.page == .rows, model.rows?.hasError == false,
                       model.currentNavigation(grid: model.gridID, revision: model.structureID) {
                        DataJSONCell(cell: cell)
                            .id(model.gridID)
                            .id(model.structureID)
                    } else {
                        Text("Reopen the table to inspect this JSON value.").foregroundStyle(DataLook.mute)
                    }
                } else {
                    Text(verbatim: cell.text + (cell.cut ? "…" : ""))
                        .font(json ? DataLook.mono() : DataLook.ui(13)).textSelection(.enabled)
                }
            }
            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(DataLook.wash, in: RoundedRectangle(cornerRadius: 8))
            if let presentation, let visit = model.inspectorFieldVisit {
                DataRelatedRows(model: model, inspectorIsCurrent: { [source = model.filterSource] in
                    self.presentation == presentation && model.inspectorFieldVisit == visit && model.filterSource == source
                })
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 24)
    }
}

private struct DataCellImage: View {
    let model: DataModel
    let selection: DataGridImage.Selection
    let wide: Bool
    @StateObject private var control = DataGridImage()

    var body: some View {
        let open = Binding(get: { control.isOpen(selection) }, set: { control.present($0, for: selection) })
        // A background directly on the conditional button is dismantled when
        // the inline preview takes its place. Keep the responder with this cell.
        VStack(alignment: .leading, spacing: 0) {
            DataImageButton(source: selection.source, presentation: open)
        }
        .background(Mount(control: control, model: model, selection: selection, wide: wide))
    }

    private struct Mount: NSViewRepresentable {
        let control: DataGridImage
        let model: DataModel
        let selection: DataGridImage.Selection
        let wide: Bool

        func makeNSView(context: Context) -> DataGridImage { control }
        func updateNSView(_ view: DataGridImage, context: Context) {
            view.mount(model, selection: selection, wide: wide)
        }

        static func dismantleNSView(_ view: DataGridImage, coordinator: ()) { view.detach() }
    }
}
