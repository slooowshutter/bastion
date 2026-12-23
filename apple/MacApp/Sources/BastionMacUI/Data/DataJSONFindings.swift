import BastionKit
import SwiftUI

extension DataJSONShape {
    struct Finding: Identifiable, Equatable, Sendable {
        enum Category: String, CaseIterable {
            case mixed = "Mixed types", missing = "Often missing", null = "Often null"
            case same = "Always the same", different = "Always different"
        }

        let category: Category
        let group: Int
        let index: Int
        let kinds: [Kind]
        let count: Int
        var id: String { "\(category).\(group).\(index)" }

        static func classify(_ field: Field, group: Int, index: Int, total: Int,
                             distinct: Int, suppressMissing: Bool) -> [Self] {
            var result = [Self]()
            func add(_ category: Category, _ kinds: [Kind], _ count: Int) {
                result.append(Self(category: category, group: group, index: index, kinds: kinds, count: count))
            }
            let present = field.rows.values.reduce(0) { $0 + $1.count }
            let all = Kind.allCases.filter { field.rows[$0] != nil }
            if field.mixed { add(.mixed, all, present) }
            let missing = total - present
            if !suppressMissing && missing * 100 >= total * Limits.dataFindingPercent {
                add(.missing, [.missing], missing)
            }
            if let nulls = field.rows[.null]?.count, nulls * 100 >= total * Limits.dataFindingPercent {
                add(.null, [.null], nulls)
            }
            let scalars = all.filter { $0 == .string || $0 == .number || $0 == .boolean }
            let values = scalars.reduce(0) { $0 + (field.rows[$1]?.count ?? 0) }
            if values >= 2 {
                if distinct == 1 { add(.same, scalars, values) }
                if distinct == values { add(.different, scalars, values) }
            }
            return result
        }

        func path(in sample: DataJSONShape) -> String {
            let name = sample.groups[group].fields[index].name
            return sample.path(to: group) + "[\"" + RedisStringPreview.escaped(name, key: true) + "\"]"
        }
    }
}

struct DataJSONFindings: View {
    let sample: DataJSONShape
    @Binding var expanded: Bool
    let select: (DataJSONShape.Finding) -> Void

    var body: some View {
        if !sample.findings.isEmpty {
            Button {
                expanded.toggle()
            } label: {
                Label("Findings in this sample", systemImage: expanded ? "chevron.down" : "chevron.right")
            }
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            .accessibilityIdentifier("data.shape.findings")
            if expanded {
                Text("Each count uses loaded objects at that path. “Often” means at least \(Limits.dataFindingPercent)%.")
                Text("Comparisons use only strings, numbers and booleans. Types and number spellings count, so 1 and 1.0 differ.")
                    .foregroundStyle(DataLook.soft)
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(DataJSONShape.Finding.Category.allCases, id: \.self) { category in
                        if let findings = sample.findings[category] {
                            Text(verbatim: "\(category.rawValue) · \(findings.count)")
                                .font(DataLook.ui(13, .semibold))
                                .accessibilityAddTraits(.isHeader)
                            ForEach(findings) { item in row(item) }
                        }
                    }
                }
                Text("Every field").font(DataLook.ui(13, .semibold)).accessibilityAddTraits(.isHeader)
            }
        }
    }

    private func row(_ item: DataJSONShape.Finding) -> some View {
        let group = sample.groups[item.group]
        let field = group.fields[item.index]
        let total = group.documents.count
        let share = Double(item.count) / Double(total)
        let proportion = share.formatted(.percent.precision(.fractionLength(0...1)))
        let types = item.kinds.map { kind in
            "\(kind.rawValue) \(field.matches(kind, in: group.documents).count)"
        }.joined(separator: " · ")
        let path = item.path(in: sample)
        let fact = "\(item.count) of \(total) objects · \(proportion)"
        return Button { select(item) } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: path).font(DataLook.mono())
                    .foregroundStyle(item.category == .mixed ? DataLook.amber : DataLook.text)
                Text(verbatim: fact).monospacedDigit()
                Text(verbatim: types).foregroundStyle(DataLook.soft)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(6).frame(maxWidth: .infinity, alignment: .leading)
            .background {
                GeometryReader { box in
                    DataLook.selected.frame(width: box.size.width * share)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: "\(item.category.rawValue), \(path), \(fact), \(types)"))
        .accessibilityHint("Show matching rows in this sample")
        .accessibilityIdentifier("data.shape.finding." + item.id)
    }
}
