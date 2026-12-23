import AppKit
import BastionKit
import SwiftUI

/// The console and Rows share the grid. Only a table has sort, selection and paging.
struct DataResultGrid: View {
    let result: BNDataResult
    private let model: DataModel?
    private let columns: [BNDataColumn]?
    private let selectedRow: Int?
    private let selectedColumn: Int?
    private let busy: Bool
    private let revision: UUID?
    private let selectedRows: IndexSet
    private let revealed: [Int]
    private let foreignKeyHints: [Int: String]
    private let inspecting: Binding<Bool>?
    private let imageRevision: UUID?
    private let inspect: ((Int?) -> Void)?
    @Binding private var pinnedTable: UUID?
    @State private var pinVisit: UUID?
    @State private var preview: (revision: UUID, row: Int, column: Int)?
    @StateObject private var keys = DataGridKeys()
    @State private var hovered: Int?
    @State private var previousY: CGFloat?
    @State private var pageRequestedAt: Int?
    @Namespace private var viewport

    init(result: BNDataResult, model: DataModel? = nil, inspecting: Binding<Bool>? = nil,
         imageRevision: UUID? = nil, inspect: ((Int?) -> Void)? = nil,
         pinnedTable: Binding<UUID?> = .constant(nil)) {
        self._pinnedTable = pinnedTable
        self.inspect = inspect
        self.result = result
        self.imageRevision = imageRevision
        self.model = model
        columns = model?.rows?.columns == result.columns ? model?.rowColumns : nil
        selectedRow = model?.rowIndex
        selectedColumn = model?.columnIndex
        busy = model?.busy == true
        revision = model?.gridID
        selectedRows = model?.selectedRows ?? []
        revealed = columns == nil ? [] : model?.columnReveal?.indices ?? []
        if let model, columns != nil, !result.hasError {
            foreignKeyHints = DataColumnReveal.foreignKeyHints(in: model)
        } else {
            foreignKeyHints = [:]
        }
        self.inspecting = inspecting
    }

    var body: some View {
        if let model {
            GeometryReader { box in
                let gutter = numberWidth(in: box.size.width)
                let pinned = pinnedTable == model.structureID
                VStack(spacing: 0) {
                    grid(gutter: pinned ? gutter : 0)
                    if let progress = model.rowProgress {
                        HStack(spacing: 0) {
                            Text(verbatim: progress)
                                .font(DataLook.ui(12)).monospacedDigit().foregroundStyle(DataLook.mute)
                                .lineLimit(1).help(Text(verbatim: progress))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .accessibilityIdentifier("data.rows.progress")
                            if result.columns.count > 1, columns != nil {
                                pinButton(model, pinned: pinned, fits: gutter > 0)
                            }
                        }
                        .padding(.horizontal, 12).frame(minHeight: DataLook.row)
                    }
                }
                .onAppear { pinVisit = UUID() }
                .onDisappear { pinVisit = nil }
                // Keep the enclosing Rows identifier from replacing the footer's identifiers.
                .accessibilityElement(children: .contain)
            }
        } else {
            grid(gutter: 0)
        }
    }

    private func numberWidth(in width: CGFloat) -> CGFloat {
        guard columns != nil, result.columns.count > 1 else { return 0 }
        let digits = String(result.rows.count) as NSString
        let font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        let gutter = ceil(digits.size(withAttributes: [.font: font]).width) + DataGridKeys.leading
        // There must be room for at least one full, unobscured scrolling column.
        return width >= gutter + DataLook.column * 2 + DataGridKeys.leading ? gutter : 0
    }

    private func pinButton(_ model: DataModel, pinned: Bool, fits: Bool) -> some View {
        let schema = model.structureID
        let title = pinned ? "Unpin first column" : "Pin first column"
        return Button { [pinVisit] in
            guard pinVisit != nil, pinVisit == self.pinVisit, schema == model.structureID,
                  keys.model === model, keys.revision == revision, DataGridKeys.available(keys),
                  revision == model.gridID, !model.busy, model.rowProgress != nil,
                  (pinnedTable == schema) == pinned, fits || pinned else { return }
            self.pinVisit = UUID()
            pinnedTable = pinned ? nil : schema
        } label: {
            Image(systemName: pinned && fits ? "pin.fill" : "pin")
                .frame(width: DataLook.row, height: DataLook.row).contentShape(Rectangle())
        }
        .foregroundStyle(pinned && fits ? DataLook.text : DataLook.mute)
        .accessibilityLabel(Text(verbatim: title))
        .accessibilityIdentifier("data.rows.pinFirst")
        .disabled(busy || (!fits && !pinned))
        .help(fits ? title : "Widen the grid to keep the first column visible.")
    }

    private func grid(gutter: CGFloat) -> some View {
        let space = viewport
        return GeometryReader { box in
            let leading = gutter > 0 ? gutter : DataGridKeys.leading
            let width = max(box.size.width, CGFloat(result.columns.count) * DataLook.column + leading)
            ScrollView([.horizontal, .vertical]) {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    Section {
                        ForEach(result.rows.indices, id: \.self) { i in
                            row(i, gutter: gutter).frame(width: width, alignment: .leading)
                        }
                        if result.rows.isEmpty {
                            if let model, !model.filters.isEmpty {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text("No rows match this filter").foregroundStyle(DataLook.mute)
                                    Button("Clear the filter") {
                                        guard revision == model.gridID, !model.busy else { return }
                                        model.apply([])
                                    }
                                    .disabled(busy).accessibilityIdentifier("data.filter.reset")
                                }
                                .padding(16)
                            } else {
                                Text("No rows").foregroundStyle(DataLook.mute).padding(16)
                            }
                        } else if let model, result.more {
                            Button("More") { if revision == model.gridID { model.more() } }
                                .disabled(busy).padding(12)
                                .accessibilityIdentifier("data.more")
                        }
                    } header: {
                        header(gutter: gutter).frame(width: width, alignment: .leading).background(DataLook.work)
                    }
                }
                .frame(width: width, alignment: .leading)
                .frame(minHeight: box.size.height, alignment: .topLeading)
                .background {
                    if let model, let revision {
                        DataGridResponder(keys: keys, model: model, revision: revision, inspecting: inspecting, numberWidth: gutter)
                            .onReceive(model.inspectorMoves) { step in
                                guard step.grid == revision, step.revision == model.structureID else { return }
                                keys.revealCell(row: step.row, column: step.column, revision: revision)
                            }
                            .onChange(of: gutter) {
                                previousY = nil
                                Task { @MainActor in
                                    await Task.yield()
                                    guard keys.numberWidth == gutter, model.gridID == revision else { return }
                                    if let selectedRow, let selectedColumn {
                                        keys.revealCell(row: selectedRow, column: selectedColumn, revision: revision)
                                    } else if let column = revealed.first {
                                        keys.revealColumn(column, revision: revision)
                                    }
                                }
                            }
                            .task(id: revision) {
                                guard let column = revealed.first else { return }
                                await Task.yield()
                                if !Task.isCancelled { keys.revealColumn(column, revision: revision) }
                            }
                    }
                }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(space)) } action: { frame in
                    // A lazy stack can create its last row offscreen. Wait for actual downward
                    // movement to the bottom, including when a short first page fits on screen.
                    defer { previousY = frame.minY }
                    guard let model, revision == model.gridID, !keys.scrolledByKeyboard,
                          result.more, !model.busy, !model.isRunning,
                          let previousY, frame.minY < previousY, frame.minY < 0,
                          frame.maxY <= box.size.height, pageRequestedAt != result.rows.count else { return }
                    pageRequestedAt = result.rows.count
                    model.more()
                }
            }
            .defaultScrollAnchor(.topLeading)
            .coordinateSpace(name: space)
        }
        .overlay {
            if let preview, preview.revision == imageRevision,
               result.columns.indices.contains(preview.column), result.rows.indices.contains(preview.row),
               result.rows[preview.row].cells.indices.contains(preview.column) {
                let cell = result.rows[preview.row].cells[preview.column]
                ScrollView {
                    DataImagePreview(source: .cell(cell, result.columns[preview.column])) { self.preview = nil }
                        .id([preview.row, preview.column]).id(preview.revision).padding(12)
                }
                .background(DataLook.work)
            }
        }
    }

    /// The overlay owns column zero when pinned. Its full-width parent stays in the
    /// viewport, including when the lazy stack retires distant scrolling columns.
    private func strip<Cell: View>(row: Int?, gutter: CGFloat, @ViewBuilder cell: @escaping (Int) -> Cell) -> some View {
        let first = gutter > 0 ? 1 : 0
        let selected = row.map { selectedRows.contains($0) } ?? false
        let fill = selected ? DataLook.selected : (row != nil && row == hovered ? DataLook.wash : Color.clear)
        return LazyHStack(spacing: 0) {
            ForEach(first..<result.columns.count, id: \.self) { column in cell(column) }
        }
        .padding(.leading, gutter > 0 ? gutter + DataLook.column : DataGridKeys.leading)
        .overlay(alignment: .leading) {
            if gutter > 0 {
                GeometryReader { proxy in
                    HStack(spacing: 0) {
                        Text(verbatim: row.map { String($0 + 1) } ?? "")
                            .font(.system(size: NSFont.smallSystemFontSize)).monospacedDigit()
                            .foregroundStyle(DataLook.mute)
                            .frame(width: gutter).accessibilityHidden(true)
                        cell(0)
                    }
                    .frame(height: proxy.size.height)
                    .background(fill).background(DataLook.work)
                    .overlay(alignment: .trailing) { DataLook.line.frame(width: 1).allowsHitTesting(false) }
                    .offset(x: -proxy.frame(in: .named(viewport)).minX)
                }
            }
        }
    }

    private func header(gutter: CGFloat) -> some View {
        strip(row: nil, gutter: gutter) { i in
            let column = result.columns[i]
            if let model {
                let comment = columns?[i].comment ?? ""
                let resetting = model.sortColumn == column.name && model.descending
                let action = resetting ? "Restore default order" : "Sort by \(column.name)"
                let reference = revealed.firstIndex(of: i).map { "Referenced column \($0 + 1) of \(revealed.count)" }
                let foreign = foreignKeyHints[i]
                Button {
                    guard revision == model.gridID else { return }
                    model.sort(column.name)
                } label: {
                    title(column, primary: (columns?[i].keyPosition ?? 0) > 0, foreign: foreign != nil)
                        .background(reference == nil ? Color.clear : DataLook.selected)
                        .overlay(alignment: .bottom) {
                            if reference != nil { Color(Theme.style.accent).frame(height: 3) }
                        }
                }
                .help([reference, comment.isEmpty ? nil : comment, foreign, action].compactMap { $0 }.joined(separator: "\n"))
                .accessibilityHint(Text(verbatim: reference ?? ""))
                .accessibilityIdentifier("data.sort.\(i)")
            } else if let inspect {
                Button {
                    guard preview?.revision != imageRevision else { return }
                    inspect(i)
                } label: {
                    title(column, profile: true)
                }
                .help("Profile this column using only loaded rows")
                .accessibilityLabel("Profile column \(i + 1)")
                .accessibilityIdentifier("data.profile.column.\(i)")
            } else {
                title(column)
            }
        }
        .frame(height: DataGridKeys.header)
        .overlay(alignment: .bottom) { DataLook.line.frame(height: 1) }
    }

    private func title(_ column: BNDataResultColumn, primary: Bool = false,
                       foreign: Bool = false, profile: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                if profile {
                    Image(systemName: "chart.bar").font(.system(size: 11)).foregroundStyle(DataLook.soft)
                }
                if primary {
                    Image(systemName: "key").font(.system(size: 10)).foregroundStyle(DataLook.amber)
                        .accessibilityLabel("Primary key")
                }
                if foreign {
                    Image(systemName: "arrow.up.right").font(.system(size: 10)).foregroundStyle(DataLook.mute)
                        .accessibilityLabel("Foreign key")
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
        .frame(width: DataLook.column, height: DataGridKeys.header, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func row(_ i: Int, gutter: CGFloat) -> some View {
        let active = selectedRow == i
        let selected = selectedRows.contains(i)
        return strip(row: i, gutter: gutter) { j in
            if let revision {
                Button {
                    keys.pick(row: i, column: j, revision: revision, modifiers: NSApp.currentEvent?.modifierFlags ?? [])
                } label: {
                    value(i, j).overlay {
                        if active && selectedColumn == j {
                            RoundedRectangle(cornerRadius: 5).strokeBorder(DataLook.mute, lineWidth: 1.5).padding(2)
                        }
                    }
                }
                .disabled(!result.rows[i].cells.indices.contains(j))
                .accessibilityLabel("Row \(i + 1), \(result.columns[j].name) \(result.columns[j].type)")
                .accessibilityValue(spokenCell(i, j))
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("data.cell.\(i).\(j)")
            } else if let imageRevision, !result.hasError, result.rows[i].cells.indices.contains(j),
                      DataImage.Source.cell(result.rows[i].cells[j], result.columns[j]).candidate {
                let show = {
                    inspect?(nil)
                    preview = (imageRevision, i, j)
                }
                value(i, j).textSelection(.enabled)
                    .overlay(alignment: .trailing) {
                        if hovered == i {
                            Button("View as Image", systemImage: "photo", action: show)
                                .labelStyle(.iconOnly).padding(4).background(DataLook.work)
                                .help("View as Image").accessibilityIdentifier("data.image.open.\(i).\(j)")
                        }
                    }
                    .accessibilityAction(named: "View as Image", show)
            } else {
                value(i, j).textSelection(.enabled)
            }
        }
        .frame(height: DataLook.row)
        .background(selected ? DataLook.selected : hovered == i ? DataLook.wash : .clear)
        .overlay(alignment: .bottom) { DataLook.line.opacity(0.5).frame(height: 1) }
        .onHover { hovered = $0 ? i : nil }
    }

    private func spokenCell(_ i: Int, _ j: Int) -> String {
        let cells = result.rows[i].cells
        guard cells.indices.contains(j) else { return "Unavailable" }
        if cells[j].isNull { return "NULL" }
        if !cells[j].cut && cells[j].text.isEmpty { return "Empty string" }
        return DataCellLabel.singleLine(cells[j])
    }

    private func value(_ i: Int, _ j: Int) -> some View {
        let cells = result.rows[i].cells
        let cell = cells.indices.contains(j) ? cells[j] : nil
        let type = columns?[j].type ?? ""
        let numeric = cell.map { DataCellPresentation.numeric($0, type: type) } ?? false
        return HStack {
            if let cell {
                DataCellLabel(cell: cell, type: result.columns[j].type, time: DataCellPresentation.time(cell, type: type))
            }
        }
        .padding(.horizontal, 8)
        .frame(width: DataLook.column, height: DataLook.row, alignment: numeric ? .trailing : .leading)
        .contentShape(Rectangle())
    }
}

struct DataCellLabel: View {
    let cell: BNDataCell
    let type: String
    var time: DataCellPresentation.Time?

    var body: some View {
        if cell.isNull {
            Text("NULL").italic().foregroundStyle(DataLook.faint)
        } else if let time {
            Text(verbatim: time.local).lineLimit(1).help("UTC \(time.utc)\nOriginal \(cell.text)")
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
