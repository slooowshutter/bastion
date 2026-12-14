import BastionKit
import SwiftUI

struct DataRowsView: View {
    @ObservedObject var model: DataModel
    var inspecting: Binding<Bool>?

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
                    DataFilterBar(model: model, columns: columns)
                }
            }
            if let result = model.rows {
                DataResultGrid(result: result, model: model, inspecting: inspecting)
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
    @ObservedObject var model: DataModel
    let columns: [BNDataColumn]
    @State private var draft: [DataRowFilter] = []
    @State private var version = UUID()
    @State private var appliedID: UUID?
    @FocusState private var focused: UUID?

    var body: some View {
        let source = model.filterSource
        let edit = version
        return VStack(spacing: 6) {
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
                Button("Clear") {
                    guard current(source, edit) else { return }
                    if model.filters.isEmpty { reset() }
                    else { model.apply([], from: source) { reset() } }
                }
                Button { apply(source, edit) } label: {
                    Text("Apply  ↩").font(DataLook.ui(12.5, .medium)).foregroundStyle(DataLook.work)
                        .padding(.horizontal, 12).frame(height: 28)
                        .background(DataLook.text, in: RoundedRectangle(cornerRadius: 8))
                }
                .disabled(invalid).accessibilityLabel("Apply").accessibilityIdentifier("data.apply")
            }
            .foregroundStyle(DataLook.soft)
            if invalid {
                Text("Use at most \(Limits.dataFilterValueMaxBytes) bytes per value, with no NUL characters.")
                    .foregroundStyle(DataLook.mute)
            }
        }
        .disabled(!model.acceptsFilters(from: source))
        .padding(.horizontal, 16).padding(.bottom, 12).padding(.top, 4)
        .onAppear {
            reset()
            if draft.isEmpty { add() }
        }
        .onChange(of: model.filterID) { _, id in
            // External resets, including the grid's empty state, replace the draft.
            if appliedID != id { reset() }
        }
        .onExitCommand { model.filterOpen = false }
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
        draft = model.filters.map { DataRowFilter(applied: $0, condition: $0) }
        appliedID = model.filterID
        focused = nil
        version = UUID()
    }

    private func add() {
        guard let column = columns.first, draft.count < Limits.dataFiltersMax else { return }
        let row = DataRowFilter(applied: nil, condition: .with { $0.column = column.name; $0.op = .equal })
        draft.append(row)
        focused = row.id
        version = UUID()
    }

    private func update(_ id: UUID, source: DataRowFilterSource, change: (inout BNDataFilter) -> Void) {
        guard model.acceptsFilters(from: source), let index = draft.firstIndex(where: { $0.id == id }) else { return }
        // TextField can publish the same value again when Return commits it.
        var condition = draft[index].condition
        change(&condition)
        guard !DataRowFilter.same(condition, draft[index].condition) else { return }
        draft[index].condition = condition
        version = UUID()
    }

    private func apply(_ source: DataRowFilterSource, _ edit: UUID) {
        guard current(source, edit), !invalid else { return }
        model.apply(draft.map(\.condition), from: source) { reset() }
    }

    private func remove(_ row: DataRowFilter, source: DataRowFilterSource, edit: UUID) {
        guard current(source, edit), let index = draft.firstIndex(where: { $0.id == row.id }) else { return }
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

    var body: some View {
        ScrollView {
            if let cell = model.cell, let i = model.rowIndex, let j = model.columnIndex,
               let rows = model.rows, rows.rows.indices.contains(i), rows.columns.indices.contains(j) {
                let row = rows.rows[i]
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
                            Button { [revision = model.gridID] in
                                if revision == model.gridID { model.selectCell(row: i, column: index) }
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
                            .accessibilityAddTraits(index == j ? .isSelected : [])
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

    private func value(_ cell: BNDataCell, column: BNDataResultColumn, metadata: BNDataColumn?) -> some View {
        let json = ["json", "jsonb"].contains(column.type.lowercased())
        let type = metadata?.type ?? ""
        let time = DataCellPresentation.time(cell, type: type)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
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
                    if model.canShowAll {
                        Button("Show all") { [revision = model.gridID, row = model.rowIndex, index = model.columnIndex] in
                            if revision == model.gridID, row == model.rowIndex, index == model.columnIndex { model.showAll() }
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
            Group {
                if cell.isNull {
                    Text("NULL").italic().foregroundStyle(DataLook.faint)
                } else {
                    Text(verbatim: json && !cell.cut && !cell.text.isEmpty ? formatted(cell.text) : cell.text + (cell.cut ? "…" : ""))
                        .font(json ? DataLook.mono() : DataLook.ui(13)).textSelection(.enabled)
                }
            }
            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(DataLook.wash, in: RoundedRectangle(cornerRadius: 8))
        }
        .padding(.horizontal, 16).padding(.vertical, 24)
    }

    private func formatted(_ raw: String) -> String {
        do {
            let value = try JSONSerialization.jsonObject(with: Data(raw.utf8), options: .fragmentsAllowed)
            let data = try JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .withoutEscapingSlashes, .fragmentsAllowed])
            return String(decoding: data, as: UTF8.self)
        } catch {
            // SQLite permits plain text even in a column declared JSON.
            return raw + "\n\n" + error.localizedDescription
        }
    }
}
