import BastionKit
import Foundation

enum DataKeyEffects {
    static func deletion(_ key: BNDataForeignKey, outgoing: Bool, table: BNDataStructure, namespace: String) -> String? {
        let local = outgoing ? key.fromColumns : key.toColumns
        let remote = outgoing ? key.toColumns : key.fromColumns
        guard table.hasObject, table.object.kind == .table, DataIndexActivity.valid(namespace),
              DataIndexActivity.valid(table.object.name),
              (outgoing ? key.fromName : key.toName).utf8.elementsEqual(table.object.name.utf8),
              (outgoing ? key.fromNamespace : key.toNamespace).utf8.elementsEqual(namespace.utf8),
              DataIndexActivity.valid(outgoing ? key.toName : key.fromName),
              DataIndexActivity.valid(outgoing ? key.toNamespace : key.fromNamespace),
              !local.isEmpty, local.count == remote.count, remote.allSatisfy(DataIndexActivity.valid),
              Set(local).count == local.count, Set(remote).count == remote.count,
              local.allSatisfy({ name in
                  DataIndexActivity.valid(name) && table.object.columns.count(where: { $0.name.utf8.elementsEqual(name.utf8) }) == 1
              }) else { return nil }

        let subject = outgoing ? "Deleting the referenced row" : "Deleting a row here"
        let target = outgoing ? "matching rows here" : "rows that reference it"
        switch key.onDelete {
        case "CASCADE":
            return "\(subject) can also delete \(target)."
        case "SET NULL", "SET DEFAULT":
            let value = key.onDelete == "SET NULL" ? "NULL" : "their defaults"
            return "\(subject) can set foreign key values in \(target) to \(value)."
        case "RESTRICT":
            return outgoing ? "Rows here can block deletion of the referenced row."
                : "References to a row here can block its deletion."
        case "NO ACTION":
            return outgoing ? "Deleting the referenced row fails if rows here still reference it when checked."
                : "Deleting a row here fails if other rows still reference it when checked."
        default: return nil
        }
    }
}
