import SwiftUI

extension DataJSONShape.Field {
    var scalarCount: Int { frequencies.reduce(0) { $0 + $1.rows.count } }

    var frequencySummary: String? {
        guard !frequencies.isEmpty else { return nil }
        let total = scalarCount
        if total == 1 { return "Only one value to compare" }
        if frequencies.count == 1 { return "All \(total) values match" }
        if frequencies.count == total { return "All \(total) values are distinct" }
        return "\(frequencies.count) distinct values"
    }
}

struct DataJSONValueGroups: View {
    let field: DataJSONShape.Field
    let index: Int
    let objectCount: Int
    let current: () -> Bool
    let inspect: (Int) -> Void
    @State private var expanded = false
    @State private var selected: Int?

    private var prefix: String { "data.shape.values.\(index)" }

    var body: some View {
        Button {
            guard current() else { return }
            expanded.toggle()
            selected = nil
        } label: {
            Label("Value frequencies", systemImage: expanded ? "chevron.down" : "chevron.right")
        }
        .accessibilityIdentifier(prefix)
        .accessibilityValue(expanded ? "Expanded" : "Collapsed")
        if expanded, let summary = field.frequencySummary {
            let total = field.scalarCount
            Text(verbatim: "Strings, numbers or booleans in \(total) of \(objectCount) loaded objects")
            Text(verbatim: summary).font(DataLook.ui(13, .semibold))
                .accessibilityIdentifier(prefix + ".summary")
            Text("Values are hidden. Types and number spellings count separately.")
                .foregroundStyle(DataLook.soft)
            LazyVStack(alignment: .leading, spacing: 6) {
                ForEach(field.frequencies.indices, id: \.self) { i in
                    bar(i, frequency: field.frequencies[i], total: total)
                }
            }
        }
    }

    @ViewBuilder private func bar(_ i: Int, frequency: DataJSONShape.Frequency, total: Int) -> some View {
        let id = "\(prefix).\(i)"
        let name = "Group \(i + 1) · \(frequency.kind.rawValue)"
        let count = frequency.rows.count
        Button {
            guard current() else { return }
            selected = selected == i ? nil : i
        } label: {
            HStack {
                Text(verbatim: name)
                Spacer()
                Text(verbatim: "\(count)/\(total)").monospacedDigit()
                Image(systemName: selected == i ? "chevron.up" : "chevron.down")
            }
            .padding(6).contentShape(Rectangle())
            .background {
                GeometryReader { box in
                    DataLook.selected.frame(width: box.size.width * CGFloat(count) / CGFloat(total))
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: "\(name), \(count) of \(total) values"))
        .accessibilityValue(selected == i ? "Expanded" : "Collapsed")
        .accessibilityHint("Show or hide matching rows")
        .accessibilityIdentifier(id)
        if selected == i {
            ForEach(Array(frequency.rows), id: \.self) { row in
                Button("Inspect row \(row + 1)") {
                    guard expanded, selected == i, frequency.rows.contains(row) else { return }
                    inspect(row)
                }
                .accessibilityIdentifier("\(id).row.\(row)")
            }
        }
    }
}
