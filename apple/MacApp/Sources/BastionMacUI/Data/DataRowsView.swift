import BastionKit
import SwiftUI

struct DataRowsView: View {
    @ObservedObject var model: DataModel
    var inspecting: Binding<Bool>?

    var body: some View {
        VStack(spacing: 0) {
            if model.filterOpen, let columns = model.object?.columns, !columns.isEmpty {
                DataFilterBar(model: model, columns: columns)
            }
            if let result = model.rows {
                DataResultGrid(result: result, model: model, inspecting: inspecting)
                    .id(model.sortColumn).id(model.descending).id(model.filters)
                DataExportBar(model: model, result: result)
                if let row = model.rowIndex, let column = model.columnIndex,
                   result.rows.indices.contains(row), result.columns.indices.contains(column) {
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
    @State private var draft: [BNDataFilter] = []
    @FocusState private var focused: Int?

    private let operators: [BNDataFilterOp] = [.equal, .notEqual, .less, .greater, .contains, .startsWith, .isNull, .notNull]

    var body: some View {
        VStack(spacing: 6) {
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(draft.indices, id: \.self) { i in condition(i) }
                }
            }
            .frame(height: min(174, max(0, CGFloat(draft.count) * 36 - 6)))
            HStack(spacing: 12) {
                Button { add() } label: { Label("Add a condition", systemImage: "plus") }
                    .disabled(draft.count >= Limits.dataFiltersMax)
                Spacer(minLength: 0)
                Button("Clear") {
                    draft.removeAll()
                    if !model.filters.isEmpty { model.apply([]) }
                }
                Button { apply() } label: {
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
        .padding(.horizontal, 16).padding(.bottom, 12).padding(.top, 4)
        .onAppear {
            draft = model.filters
            if draft.isEmpty { add() }
        }
        .onExitCommand { model.filterOpen = false }
    }

    private func condition(_ i: Int) -> some View {
        let filter = draft[i]
        return HStack(spacing: 6) {
            Text(i == 0 ? "Where" : "And").foregroundStyle(DataLook.mute).frame(width: 44, alignment: .leading)
            Menu {
                ForEach(columns, id: \.name) { column in
                    Button(column.name) { draft[i].column = column.name }
                }
            } label: { menuLabel(filter.column) }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            .frame(maxWidth: 170).accessibilityLabel("Column")
            Menu {
                ForEach(operators, id: \.rawValue) { op in
                    Button(label(op)) {
                        draft[i].op = op
                        if !needsValue(op) { draft[i].value = "" }
                    }
                }
            } label: { menuLabel(label(filter.op)) }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            .frame(width: 108).accessibilityLabel("Operator")
            if needsValue(filter.op) {
                TextField("Value", text: $draft[i].value).textFieldStyle(.plain)
                    .padding(.horizontal, 10).frame(height: 30)
                    .background(DataLook.wash, in: RoundedRectangle(cornerRadius: 8))
                    .focused($focused, equals: i)
                    .onSubmit { apply() }
            } else {
                Spacer(minLength: 0)
            }
            Button { draft.remove(at: i) } label: {
                Image(systemName: "xmark").foregroundStyle(DataLook.mute).frame(width: 24, height: 24)
            }.accessibilityLabel("Remove this condition")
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
        draft.contains { $0.value.utf8.count > Limits.dataFilterValueMaxBytes || $0.value.utf8.contains(0) }
    }

    private func add() {
        guard let column = columns.first, draft.count < Limits.dataFiltersMax else { return }
        draft.append(.with { $0.column = column.name; $0.op = .equal })
        focused = draft.count - 1
    }

    private func apply() {
        if !invalid { model.apply(draft) }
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
                    value(cell, column: rows.columns[j])
                    DataLook.line.frame(height: 1).padding(.horizontal, 16)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: title(row, columns: rows.columns, index: i))
                            .font(DataLook.ui(14, .semibold)).lineLimit(1)
                        Text("\(model.object?.name ?? "") row").foregroundStyle(DataLook.mute)
                    }
                    .padding(16)
                    ForEach(rows.columns.indices, id: \.self) { index in
                        if row.cells.indices.contains(index) {
                            Button { model.selectCell(row: i, column: index) } label: {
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

    private func value(_ cell: BNDataCell, column: BNDataResultColumn) -> some View {
        let json = ["json", "jsonb"].contains(column.type.lowercased())
        return VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 8) {
                Text(verbatim: column.name).font(DataLook.ui(15, .semibold))
                Text(verbatim: column.type).font(DataLook.mono()).foregroundStyle(DataLook.mute)
            }
            if cell.cut {
                HStack {
                    Text("\(cell.text.utf8.count) of \(cell.bytes) bytes").foregroundStyle(DataLook.mute)
                    Spacer()
                    if model.canShowAll {
                        Button("Show all") { model.showAll() }
                            .disabled(model.busy).accessibilityIdentifier("data.showAll")
                    }
                }
            }
            Group {
                if cell.isNull {
                    Text("NULL").italic().foregroundStyle(DataLook.faint)
                } else {
                    Text(verbatim: json && !cell.cut ? formatted(cell.text) : cell.text + (cell.cut ? "…" : ""))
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
