import BastionKit
import Foundation

/// A Structure link can know the destination table without knowing all
/// its columns. In that case the table still opens, without a highlight.
struct DataColumnReveal: Equatable {
    let indices: [Int]

    @MainActor
    init?(_ model: DataModel, key: BNDataForeignKey, outgoing: Bool, position: Int?) {
        let catalog = model.browserNamespaces
        guard let source = Self.source(model, in: catalog),
              let pair = Self.columns(model, key: key, outgoing: outgoing, source: source, in: catalog) else { return nil }
        if let position {
            guard pair.remote.indices.contains(position) else { return nil }
            indices = [pair.remote[position]]
        } else {
            indices = pair.remote
        }
    }

    @MainActor private static func source(_ model: DataModel, in catalog: [BNDataNamespace]) -> BNDataObject? {
        guard !model.cut, model.schema?.cut == false, model.connectionState(model.selectedID) == .open,
              let source = model.object, source.kind == .table,
              model.catalogTable(namespace: model.namespace, name: source.name, in: catalog) == source else { return nil }
        return source
    }

    @MainActor private static func columns(
        _ model: DataModel, key: BNDataForeignKey, outgoing: Bool, source: BNDataObject, in catalog: [BNDataNamespace]
    ) -> (local: [Int], remote: [Int], target: BNDataObject)? {
        let local = outgoing ? key.fromColumns : key.toColumns
        let remote = outgoing ? key.toColumns : key.fromColumns
        let space = outgoing ? key.toNamespace : key.fromNamespace
        let name = outgoing ? key.toName : key.fromName
        guard (outgoing ? key.fromNamespace : key.toNamespace).utf8.elementsEqual(model.namespace.utf8),
              (outgoing ? key.fromName : key.toName).utf8.elementsEqual(source.name.utf8),
              let target = model.catalogTable(namespace: space, name: name, in: catalog), target.kind == .table,
              !local.isEmpty, local.count == remote.count,
              let from = positions(local, in: source), let to = positions(remote, in: target) else { return nil }
        return (from, to, target)
    }

    private static func positions(_ names: [String], in table: BNDataObject) -> [Int]? {
        guard Set(names).count == names.count else { return nil }
        var offsets: [String: Int] = [:]
        for (index, column) in table.columns.enumerated() {
            guard offsets.updateValue(index, forKey: column.name) == nil else { return nil }
        }
        var result: [Int] = []
        for name in names {
            guard DataIndexActivity.valid(name), !ToolCallText.sensitive(name), let index = offsets[name],
                  table.columns[index].name.utf8.elementsEqual(name.utf8) else { return nil }
            result.append(index)
        }
        return result
    }

    /// A column can be a foreign key even when this page has no rows.
    /// Only use the structure already loaded for the displayed table.
    @MainActor static func foreignKeyHints(in model: DataModel) -> [Int: String] {
        guard model.page == .rows, model.rowColumns != nil else { return [:] }
        return loadedKeyHints(in: model)
    }

    @MainActor static func loadedKeyHints(in model: DataModel) -> [Int: String] {
        guard let table = model.currentStructure, !table.keysOut.isEmpty, !model.busy, model.error == nil,
              model.currentNavigation(grid: model.gridID, revision: model.structureID) else { return [:] }
        let catalog = model.browserNamespaces
        guard let source = source(model, in: catalog), source.name.utf8.elementsEqual(table.object.name.utf8) else { return [:] }

        func visible(_ column: BNDataColumn) -> Bool {
            !DataExport.isPrivate(.with { $0.name = column.name; $0.type = column.type })
        }
        func identifier(_ name: String) -> String {
            name.wholeMatch(of: /[a-z_][a-z0-9_]*/) == nil ? Connection.quotedDataName(name) : name
        }
        let names = Dictionary(grouping: table.keysOut, by: \.name)
        let routes = Dictionary(grouping: table.keysOut) { $0.fromColumns + [$0.toNamespace, $0.toName] + $0.toColumns }
        var hints: [Int: String] = [:]
        for group in routes.values {
            guard group.count == 1, let key = group.first,
                  key.name.isEmpty ? model.selected?.kind == .sqlite : names[key.name]?.count == 1 && DataIndexActivity.valid(key.name),
                  [key.toNamespace, key.toName].allSatisfy({ DataIndexActivity.valid($0) && !ToolCallText.sensitive($0) }),
                  let (local, remote, target) = columns(model, key: key, outgoing: true, source: source, in: catalog),
                  local.allSatisfy({ visible(source.columns[$0]) }), remote.allSatisfy({ visible(target.columns[$0]) }) else { continue }
            for (index, partner) in zip(local, remote) {
                let path = [key.toNamespace, key.toName, target.columns[partner].name].map(identifier).joined(separator: ".")
                hints[index] = hints[index] == nil ? "Points to \(path)" : "Foreign key"
            }
        }
        return hints
    }
}
