import BastionKit
import SwiftUI

/// Match the complete spelling returned by format_type. Dots and doubled
/// quotes inside a quoted identifier do not delimit a namespace.
struct DataEnumCatalog {
    struct Item: Equatable {
        let namespace: String
        let name: String
        let labels: [String]
    }

    struct Use {
        let namespace: String
        let object: String
        let column: String
        let index: Int
        let initial: String
    }

    private var qualified: [String: Item] = [:]
    private var local: [String: [String: Item]] = [:]
    private let spaces: [BNDataNamespace]

    init(_ namespaces: [BNDataNamespace]) {
        spaces = Self.unique(namespaces, by: \.name).map { namespaces[$0] }
        for space in spaces {
            for index in Self.unique(space.enums, by: \.name) {
                let type = space.enums[index]
                let item = Item(namespace: space.name, name: type.name, labels: type.labels)
                for name in Self.spellings(type.name) {
                    local[space.name, default: [:]][name] = item
                    for prefix in Self.spellings(space.name) {
                        qualified["\(prefix).\(name)"] = item
                    }
                }
            }
        }
    }

    private static func unique<T>(_ items: [T], by key: KeyPath<T, String>) -> [Int] {
        let groups = Dictionary(grouping: items, by: { $0[keyPath: key] })
        return items.indices.filter {
            let name = items[$0][keyPath: key]
            return !name.isEmpty && groups[name]?.count == 1 &&
                !name.unicodeScalars.contains { $0.properties.isBidiControl || CharacterSet.controlCharacters.contains($0) }
        }
    }

    private static func spellings(_ name: String) -> [String] {
        let quoted = Connection.quotedDataName(name)
        return name.wholeMatch(of: /[a-z_][a-z0-9_$]*/) == nil ? [quoted] : [name, quoted]
    }

    func labels(in namespace: String) -> [String: [String]] {
        qualified.merging(local[namespace] ?? [:]) { first, _ in first }.mapValues { $0.labels.map(ToolCallText.safe) }
    }

    func resolve(_ type: String, in namespace: String) -> Item? {
        // Swift string equality also accepts canonically equivalent Unicode.
        // Postgres identifiers must match the bytes the host actually sent.
        if let index = qualified.index(forKey: type), qualified[index].key.utf8.elementsEqual(type.utf8) {
            return qualified[index].value
        }
        guard let names = local[namespace], let index = names.index(forKey: type),
              names[index].key.utf8.elementsEqual(type.utf8),
              names[index].value.namespace.utf8.elementsEqual(namespace.utf8) else { return nil }
        return names[index].value
    }

    static func displayedDefault(_ column: BNDataColumn) -> String {
        if column.defaultValue.isEmpty { return "" }
        if DataExport.isPrivate(.with { $0.name = column.name; $0.type = column.type }) {
            return "Sensitive content hidden."
        }
        return ToolCallText.safe(column.defaultValue)
    }

    func uses(of item: Item) -> [Use] {
        var uses: [Use] = []
        for space in spaces {
            for position in Self.unique(space.objects, by: \.name) {
                let object = space.objects[position]
                guard [.table, .view, .materializedView, .foreignTable].contains(object.kind) else { continue }
                for index in Self.unique(object.columns, by: \.name) {
                    let column = object.columns[index]
                    guard resolve(column.type, in: space.name) == item else { continue }
                    uses.append(Use(namespace: space.name, object: object.name, column: column.name, index: index,
                                    initial: Self.displayedDefault(column)))
                }
            }
        }
        return uses
    }
}

struct DataEnumSelection {
    let id = UUID()
    let grid: UUID
    let revision: UUID
    let picker: UUID
    let column: Int
    let item: DataEnumCatalog.Item
    let uses: [DataEnumCatalog.Use]
}

struct DataEnumDetails: View {
    let selection: DataEnumSelection
    let open: (Int) -> Void

    var body: some View {
        let item = selection.item
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: "Enum \(item.namespace).\(item.name)").font(DataLook.ui(14, .semibold))
            Text("Labels in comparison order").foregroundStyle(DataLook.mute)
            ForEach(item.labels.indices, id: \.self) { i in
                HStack(spacing: 12) {
                    Text("\(i + 1)").monospacedDigit().foregroundStyle(DataLook.faint)
                    Text(verbatim: item.labels[i].isEmpty ? "''" : ToolCallText.safe(item.labels[i]))
                        .font(DataLook.mono()).textSelection(.enabled)
                }
                .accessibilityElement(children: .combine)
            }
            if item.labels.isEmpty { Text("No labels reported.").foregroundStyle(DataLook.mute) }
            Text("Uses in the loaded schema").font(DataLook.ui(13, .semibold)).padding(.top, 6)
            ForEach(selection.uses.indices, id: \.self) { index in
                let use = selection.uses[index]
                let name = "\(use.namespace).\(use.object).\(use.column)"
                VStack(alignment: .leading, spacing: 4) {
                    Button { open(index) } label: {
                        HStack(spacing: 5) {
                            Text(verbatim: name).font(DataLook.mono()).underline(color: DataLook.faint)
                            Image(systemName: "arrow.up.right").font(DataLook.ui(9)).foregroundStyle(DataLook.mute)
                        }
                    }
                    .accessibilityLabel(Text(verbatim: "Open \(name) in Structure"))
                    .accessibilityIdentifier("data.structure.enum.use")
                    if !use.initial.isEmpty {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("Default").foregroundStyle(DataLook.mute)
                            Text(DataDefinition.highlighted(use.initial))
                                .font(DataLook.mono()).textSelection(.enabled)
                        }
                    }
                }
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(DataLook.wash, in: RoundedRectangle(cornerRadius: 10))
        .padding(.bottom, 10)
    }
}
