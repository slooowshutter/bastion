import BastionKit
import SwiftUI

/// The console and Rows share the grid. Only a table has sort, selection and paging.
struct DataResultGrid: View {
    let result: BNDataResult
    private let model: DataModel?
    private let selectedRow: Int?
    private let selectedColumn: Int?
    private let busy: Bool
    @State private var hovered: Int?
    @State private var previousY: CGFloat?
    @State private var pageRequestedAt: Int?
    @Namespace private var viewport

    init(result: BNDataResult, model: DataModel? = nil) {
        self.result = result
        self.model = model
        selectedRow = model?.rowIndex
        selectedColumn = model?.columnIndex
        busy = model?.busy == true
    }

    var body: some View {
        let space = viewport
        GeometryReader { box in
            let width = max(box.size.width, CGFloat(result.columns.count) * DataLook.column + 16)
            ScrollView([.horizontal, .vertical]) {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    Section {
                        ForEach(result.rows.indices, id: \.self) { i in
                            row(i).frame(width: width, alignment: .leading)
                        }
                        if result.rows.isEmpty {
                            Text("No rows").foregroundStyle(DataLook.mute).padding(16)
                        } else if let model, result.more {
                            Button("More") { model.more() }
                                .disabled(busy).padding(12)
                                .accessibilityIdentifier("data.more")
                        }
                    } header: {
                        header.frame(width: width, alignment: .leading).background(DataLook.work)
                    }
                }
                .frame(width: width, alignment: .leading)
                .frame(minHeight: box.size.height, alignment: .topLeading)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(space)) } action: { frame in
                    // A lazy stack can create its last row offscreen. Wait for actual downward
                    // movement to the bottom, including when a short first page fits on screen.
                    defer { previousY = frame.minY }
                    guard let model, result.more, !model.busy, !model.isRunning,
                          let previousY, frame.minY < previousY, frame.minY < 0,
                          frame.maxY <= box.size.height, pageRequestedAt != result.rows.count else { return }
                    pageRequestedAt = result.rows.count
                    model.more()
                }
            }
            .defaultScrollAnchor(.topLeading)
            .coordinateSpace(name: space)
        }
    }

    private var header: some View {
        LazyHStack(spacing: 0) {
            ForEach(result.columns.indices, id: \.self) { i in
                let column = result.columns[i]
                if let model {
                    Button { model.sort(column.name) } label: { title(column) }
                        .help("Sort by \(column.name)")
                } else {
                    title(column)
                }
            }
        }
        .padding(.leading, 16).frame(height: 40)
        .overlay(alignment: .bottom) { DataLook.line.frame(height: 1) }
    }

    private func title(_ column: BNDataResultColumn) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                if model?.object?.columns.contains(where: { $0.name == column.name && $0.keyPosition != 0 }) == true {
                    Image(systemName: "key").font(.system(size: 10)).foregroundStyle(DataLook.amber)
                        .accessibilityLabel("Primary key")
                }
                Text(verbatim: column.name).font(DataLook.ui(12.5, .medium))
                if let model, model.sortColumn == column.name {
                    Image(systemName: model.descending ? "arrow.down" : "arrow.up").font(.system(size: 10))
                }
            }
            if !column.type.isEmpty {
                Text(verbatim: column.type).font(DataLook.mono(11)).foregroundStyle(DataLook.mute)
            }
        }
        .lineLimit(1).padding(.horizontal, 8)
        .frame(width: DataLook.column, height: 40, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func row(_ i: Int) -> some View {
        let active = selectedRow == i
        return LazyHStack(spacing: 0) {
            ForEach(result.columns.indices, id: \.self) { j in
                if let model {
                    Button { model.selectCell(row: i, column: j) } label: {
                        value(i, j).overlay {
                            if active && selectedColumn == j {
                                RoundedRectangle(cornerRadius: 5).strokeBorder(DataLook.mute, lineWidth: 1.5).padding(2)
                            }
                        }
                    }
                    .accessibilityAddTraits(active && selectedColumn == j ? .isSelected : [])
                } else {
                    value(i, j).textSelection(.enabled)
                }
            }
        }
        .padding(.leading, 16).frame(height: DataLook.row)
        .background(active ? DataLook.selected : hovered == i ? DataLook.wash : .clear)
        .overlay(alignment: .bottom) { DataLook.line.opacity(0.5).frame(height: 1) }
        .onHover { hovered = $0 ? i : nil }
    }

    private func value(_ i: Int, _ j: Int) -> some View {
        let cells = result.rows[i].cells
        return HStack {
            if cells.indices.contains(j) {
                DataCellLabel(cell: cells[j], type: result.columns[j].type)
            }
        }
        .padding(.horizontal, 8)
        .frame(width: DataLook.column, height: DataLook.row, alignment: .leading)
        .contentShape(Rectangle())
    }
}

struct DataCellLabel: View {
    let cell: BNDataCell
    let type: String

    var body: some View {
        if cell.isNull {
            Text("NULL").italic().foregroundStyle(DataLook.faint)
        } else {
            let code = ["uuid", "json", "jsonb", "boolean"].contains(type.lowercased())
            Text(verbatim: Self.singleLine(cell))
                .font(code ? DataLook.mono() : DataLook.ui())
                .foregroundStyle(code ? DataLook.soft : DataLook.text)
                .lineLimit(1).truncationMode(.tail)
        }
    }

    static func singleLine(_ cell: BNDataCell) -> String {
        let separators = CharacterSet.controlCharacters.union(.newlines)
        let text = cell.text.components(separatedBy: separators).joined(separator: " ")
        return cell.cut ? text + "…" : text
    }
}
