import BastionKit
import SwiftUI

struct RedisKeyGrid: Hashable {
    enum Column: String, CaseIterable { case name, type, lifetime, memory }
    private enum Lifetime: Comparable { case expiring(Int64), persistent }

    var column: Column = .name
    var descending = false
    private(set) var prefix = Data()
    private(set) var separator: RedisKeySeparator
    private var parents: [Int] = []
    // Re-entering the same folder must not revive a delayed key action.
    private var visit = UUID()

    var parent: Data { Data(prefix.prefix(parents.last ?? 0)) }

    init(separator: RedisKeySeparator = .init()) {
        self.separator = separator
    }

    mutating func regroup(_ separator: RedisKeySeparator) {
        self.separator = separator
        move(to: Data())
    }

    mutating func move(to next: Data) {
        if next.isEmpty {
            parents.removeAll()
        } else if next == parent {
            parents.removeLast()
        } else {
            guard next.count > prefix.count, next.starts(with: prefix), separator.isFolder(next) else { return }
            // Tree rows compress single-folder chains. Return to the actual previous level.
            parents.append(prefix.count)
        }
        prefix = next
        visit = UUID()
    }

    mutating func select(_ next: Column) {
        descending = next == column && !descending
        column = next
        visit = UUID()
    }

    // Unknowns stay last in either direction. A tie always uses the raw name,
    // including binary keys and Unicode spellings that compare equal as text.
    static func precedes<T: Comparable>(_ a: Data, _ b: Data, by left: T?, _ right: T?, descending: Bool) -> Bool {
        if let left, let right, left != right { return descending ? left > right : left < right }
        if (left == nil) != (right == nil) { return left != nil }
        return a.lexicographicallyPrecedes(b)
    }

    @MainActor func rows(keys: [Data], measurements: [Data: BNRedisMeasurement]) -> [RedisKeyTree.Row] {
        let names = Set(keys.filter { $0.starts(with: prefix) })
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

struct RedisGridFolders<Content: View>: View {
    let grid: RedisKeyGrid
    let folders: [RedisKeyTree.Folder]
    let count: Int
    let total: Int
    let content: Content
    let select: @MainActor (Data) -> Void
    @FocusState private var focused: Data?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            breadcrumb
            if folders.isEmpty {
                content
            } else {
                GeometryReader { proxy in
                    let compact = proxy.size.width < DataLook.column + DataLook.sidebar
                    let layout = compact ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
                    layout {
                        rail(compact: compact)
                        content
                    }
                }
            }
        }
    }

    private var breadcrumb: some View {
        HStack(spacing: 6) {
            Button("All") { select(Data()) }
                .disabled(grid.prefix.isEmpty)
                .accessibilityLabel("Show all loaded keys")
                .accessibilityIdentifier("data.redis.grid.all")
            if !grid.prefix.isEmpty {
                Button { select(grid.parent) } label: { Image(systemName: "chevron.up") }
                    .accessibilityLabel("Go up one folder")
                    .accessibilityIdentifier("data.redis.grid.up")
                let label = RedisKeyDetail.label(grid.prefix)
                Text(verbatim: label).font(DataLook.mono()).lineLimit(1).truncationMode(.middle)
                    .help(Text(verbatim: label))
                    .accessibilityIdentifier("data.redis.grid.path")
            }
            Spacer(minLength: 0)
            Text("\(count.formatted()) of \(total.formatted()) loaded")
                .foregroundStyle(DataLook.soft).monospacedDigit().fixedSize()
                .accessibilityIdentifier("data.redis.grid.count")
        }
        .buttonStyle(.bordered).controlSize(.small)
        .padding(.horizontal, 12).frame(height: DataLook.row)
    }

    static func destination(_ key: KeyEquivalent, from index: Int, count: Int) -> Int? {
        guard (0..<count).contains(index) else { return nil }
        switch key {
        case .leftArrow, .upArrow: return max(0, index - 1)
        case .rightArrow, .downArrow: return min(count - 1, index + 1)
        case .home: return 0
        case .end: return count - 1
        default: return nil
        }
    }

    private func rail(compact: Bool) -> some View {
        ScrollViewReader { reader in
            ScrollView(compact ? .horizontal : .vertical) {
                if compact {
                    LazyHStack(spacing: 0) { buttons }
                } else {
                    LazyVStack(spacing: 0) { buttons }
                }
            }
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .home, .end, .return]) { key in
                guard key.modifiers.isEmpty, let id = focused, let index = folders.firstIndex(where: { $0.id == id })
                else { return .ignored }
                if key.key == .return {
                    select(id)
                } else if let next = Self.destination(key.key, from: index, count: folders.count) {
                    let target = folders[next].id
                    reader.scrollTo(target)
                    focused = target
                }
                return .handled
            }
        }
        .frame(width: compact ? nil : DataLook.column, height: compact ? DataLook.row : nil)
        .background(DataLook.wash)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Loaded folders")
    }

    private var buttons: some View {
        ForEach(folders) { folder in
            let label = grid.separator.folderLabel(folder.id, under: grid.prefix)
            Button { select(folder.id) } label: {
                HStack(spacing: 6) {
                    Image(systemName: "folder").foregroundStyle(DataLook.soft)
                    Text(verbatim: label).font(DataLook.mono()).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    Text(verbatim: folder.count.formatted()).monospacedDigit().foregroundStyle(DataLook.soft)
                }
                .padding(.horizontal, 8)
                .frame(width: DataLook.column, height: DataLook.row)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusable()
            .focused($focused, equals: folder.id)
            .accessibilityLabel(Text(verbatim: "\(label), \(folder.count) loaded \(folder.count == 1 ? "key" : "keys")"))
            .accessibilityIdentifier("data.redis.grid.folder")
            .id(folder.id)
        }
    }
}
