import SwiftUI

struct DataJSONGrid: View {
    let group: DataJSONShape.Group
    let selected: Int?
    let current: () -> Bool
    let inspect: (Int) -> Void
    @State private var column: Int?

    var body: some View {
        let rows = Array(group.documents)
        Text("Loaded SQL rows only. Values are hidden.")
            .foregroundStyle(DataLook.soft)
            .fixedSize(horizontal: false, vertical: true)
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Inspect").foregroundStyle(DataLook.soft).frame(height: DataGridKeys.header)
                ForEach(rows, id: \.self) { row in
                    Button("Row \(row + 1)") { inspect(row) }
                        .controlSize(.small).monospacedDigit()
                        .accessibilityAddTraits(selected == row ? .isSelected : [])
                        .frame(height: DataLook.row)
                        .accessibilityLabel("Inspect document in row \(row + 1)")
                        .accessibilityIdentifier("data.shape.grid.row.\(row)")
                }
            }
            .fixedSize()
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(group.fields.indices, id: \.self) { index in
                        fieldColumn(index, rows: rows)
                    }
                }
                .scrollTargetLayout()
            }
            .frame(height: DataGridKeys.header + CGFloat(rows.count) * DataLook.row)
            .scrollPosition(id: $column, anchor: .leading)
            .focusable()
            .onKeyPress(keys: [.leftArrow, .rightArrow]) { key in
                guard key.modifiers.isEmpty, current() else { return .ignored }
                let next = (column ?? 0) + (key.key == .rightArrow ? 1 : -1)
                guard group.fields.indices.contains(next) else { return .ignored }
                column = next
                return .handled
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Field types in loaded documents")
        }
    }

    private func fieldColumn(_ index: Int, rows: [Int]) -> some View {
        let field = group.fields[index]
        let title = field.quotedName
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title).font(DataLook.mono())
                    .truncationMode(.middle).help(Text(verbatim: title))
                if field.mixed {
                    Text("Mixed types").foregroundStyle(DataLook.amber)
                        .accessibilityIdentifier("data.shape.grid.mixed.\(index)")
                }
            }
            .frame(height: DataGridKeys.header)
            ForEach(rows, id: \.self) { row in
                if let kind = group.kind(row: row, column: index) {
                    Text(verbatim: kind.rawValue)
                        .foregroundStyle(kind == .missing ? DataLook.mute : DataLook.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(height: DataLook.row)
                        .background(selected == row ? DataLook.selected : DataLook.wash)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text(verbatim: "Row \(row + 1), \(title), \(kind.rawValue)"))
                        .accessibilityIdentifier("data.shape.grid.cell.\(index).\(row)")
                }
            }
        }
        .lineLimit(1)
        .frame(width: DataLook.column, alignment: .leading)
    }
}
