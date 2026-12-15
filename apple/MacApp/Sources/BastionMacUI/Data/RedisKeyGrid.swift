import BastionKit
import SwiftUI

struct RedisKeyGrid: Hashable {
    enum Column: String, CaseIterable { case name, type, lifetime, memory }
    private enum Lifetime: Comparable { case expiring(Int64), persistent }

    var column: Column = .name
    var descending = false

    mutating func select(_ next: Column) {
        descending = next == column && !descending
        column = next
    }

    // Unknowns stay last in either direction. A tie always uses the raw name,
    // including binary keys and Unicode spellings that compare equal as text.
    static func precedes<T: Comparable>(_ a: Data, _ b: Data, by left: T?, _ right: T?, descending: Bool) -> Bool {
        if let left, let right, left != right { return descending ? left > right : left < right }
        if (left == nil) != (right == nil) { return left != nil }
        return a.lexicographicallyPrecedes(b)
    }

    @MainActor func rows(keys: [Data], measurements: [Data: BNRedisMeasurement]) -> [RedisKeyTree.Row] {
        let names = Set(keys)
        func sorted<T: Comparable>(_ value: (BNRedisMeasurement) -> T?) -> [RedisKeyTree.Row] {
            let entries = names.map { key in
                (key, measurements[key].flatMap { $0.kind == "none" ? nil : value($0) })
            }
            return entries.sorted {
                Self.precedes($0.0, $1.0, by: $0.1, $1.1, descending: descending)
            }.map { .key($0.0) }
        }

        switch column {
        case .name:
            return names.sorted {
                descending ? $1.lexicographicallyPrecedes($0) : $0.lexicographicallyPrecedes($1)
            }.map(RedisKeyTree.Row.key)
        case .type:
            return sorted { RedisMeasurementView.title($0.kind) }
        case .memory:
            return sorted { $0.hasMemoryBytes ? $0.memoryBytes : nil }
        case .lifetime:
            return sorted { row -> Lifetime? in
                guard row.hasTtlMs, row.ttlMs >= -1 else { return nil }
                return row.ttlMs == -1 ? .persistent : .expiring(row.ttlMs)
            }
        }
    }

    @MainActor func controls(select: @escaping @MainActor (Column) -> Void) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 12) {
                ForEach(Column.allCases, id: \.self) { field in
                    let title = field.rawValue.capitalized
                    let active = field == column
                    Button { select(field) } label: {
                        HStack(spacing: 4) {
                            Text(verbatim: title)
                            if active { Image(systemName: descending ? "arrow.down" : "arrow.up") }
                        }
                        .frame(height: DataLook.row)
                    }
                    .foregroundStyle(active ? DataLook.text : DataLook.soft)
                    .accessibilityLabel("Sort by " + title)
                    .accessibilityValue(active ? (descending ? "Descending" : "Ascending") : "Unsorted")
                    .accessibilityAddTraits(active ? .isSelected : [])
                    .accessibilityIdentifier("data.redis.grid." + field.rawValue)
                }
            }
            .padding(.horizontal, 12)
        }
        .fixedSize(horizontal: false, vertical: true)
        .background(DataLook.wash)
    }
}
