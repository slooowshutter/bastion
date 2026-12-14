import BastionKit
import Foundation

/// A Structure link can know the destination table without knowing all
/// its columns. In that case the table still opens, without a highlight.
struct DataColumnReveal: Equatable {
    let indices: [Int]

    @MainActor
    init?(_ model: DataModel, key: BNDataForeignKey, outgoing: Bool, position: Int?) {
        let local = outgoing ? key.fromColumns : key.toColumns
        let remote = outgoing ? key.toColumns : key.fromColumns
        let space = outgoing ? key.toNamespace : key.fromNamespace
        let name = outgoing ? key.toName : key.fromName
        let catalog = model.browserNamespaces
        guard !model.cut, model.schema?.cut == false, model.connectionState(model.selectedID) == .open,
              let source = model.object, source.kind == .table,
              (outgoing ? key.fromNamespace : key.toNamespace).utf8.elementsEqual(model.namespace.utf8),
              (outgoing ? key.fromName : key.toName).utf8.elementsEqual(source.name.utf8),
              model.catalogTable(namespace: model.namespace, name: source.name, in: catalog) == source,
              let target = model.catalogTable(namespace: space, name: name, in: catalog), target.kind == .table,
              !local.isEmpty, local.count == remote.count,
              Self.positions(local, in: source) != nil, let found = Self.positions(remote, in: target) else { return nil }
        if let position {
            guard found.indices.contains(position) else { return nil }
            indices = [found[position]]
        } else {
            indices = found
        }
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
}
