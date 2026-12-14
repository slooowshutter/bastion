import BastionKit
import SwiftUI

struct DataColumnTouches {
    struct Fact: Equatable {
        let title: String
        let text: String
    }

    /// The same table and column names can recur on a replacement host.
    struct Source: Equatable {
        let column: Int
        let grid: UUID
        let revision: UUID
        let picker: UUID

        @MainActor func current(in model: DataModel) -> Bool {
            model.pickerID == picker && model.page == .structure && !model.busy &&
            model.failures[model.selectedID] == nil && model.currentNavigation(grid: grid, revision: revision)
        }

        @MainActor func inspect(in model: DataModel) -> DataColumnTouches? {
            guard current(in: model), let table = model.currentStructure, let kind = model.selected?.kind,
                  model.catalogTable(namespace: model.namespace, name: table.object.name, in: model.browserNamespaces) == table.object
            else { return nil }
            return DataColumnTouches(table, kind: kind, namespace: model.namespace, column: column)
        }
    }

    private(set) var keys: [Fact] = []
    private(set) var matches: [Fact] = []
    private(set) var incomplete = false

    init?(_ table: BNDataStructure, kind: BNDataKind, namespace: String, column: Int) {
        let columns = table.object.columns
        guard kind == .postgres || kind == .sqlite, columns.indices.contains(column) else { return nil }
        let item = columns[column]
        let fold: (String) -> String = { name in kind == .sqlite ? name.lowercased() : name }
        let fields = Dictionary(grouping: columns, by: { fold($0.name) })
        func valid(_ name: String) -> Bool {
            !name.isEmpty && !name.unicodeScalars.contains {
                $0.properties.isBidiControl || CharacterSet.controlCharacters.contains($0)
            }
        }
        func local(_ name: String) -> Bool {
            guard valid(name), let group = fields[fold(name)], group.count == 1 else { return false }
            return group[0].name.utf8.elementsEqual(name.utf8)
        }
        guard valid(namespace), valid(table.object.name), local(item.name) else { return nil }
        let hidden = DataExport.isPrivate(.with { $0.name = item.name; $0.type = item.type })
        func display(_ value: String) -> String {
            hidden ? "Sensitive content hidden." : ToolCallText.safe(value)
        }
        if item.keyPosition > 0 {
            let primary = columns.filter { $0.keyPosition > 0 }.sorted { $0.keyPosition < $1.keyPosition }
            if primary.enumerated().allSatisfy({ Int($1.keyPosition) == $0 + 1 && local($1.name) }) {
                let name = table.primaryKeyName.isEmpty ? "" : " · " + ToolCallText.safe(table.primaryKeyName)
                keys.append(Fact(title: "Primary key" + name, text: display(primary.map(\.name).joined(separator: ", "))))
            } else {
                incomplete = true
            }
        }
        for (outgoing, constraints) in [(true, table.keysOut), (false, table.keysIn)] {
            for key in constraints {
                let here = outgoing ? key.fromColumns : key.toColumns
                guard here.contains(item.name) else { continue }
                let there = outgoing ? key.toColumns : key.fromColumns
                let space = outgoing ? key.toNamespace : key.fromNamespace
                let other = outgoing ? key.toName : key.fromName
                guard (outgoing ? key.fromNamespace : key.toNamespace).utf8.elementsEqual(namespace.utf8),
                      (outgoing ? key.fromName : key.toName).utf8.elementsEqual(table.object.name.utf8),
                      valid(space), valid(other), here.count == there.count, here.allSatisfy(local), there.allSatisfy(valid),
                      Set(here.map(fold)).count == here.count, Set(there.map(fold)).count == there.count else {
                    incomplete = true
                    continue
                }
                let direction = outgoing ? "Outgoing to" : "Incoming from"
                let pairs = zip(key.fromColumns, key.toColumns).map { "\($0) → \($1)" }.joined(separator: ", ")
                var lines = [key.name, pairs].filter { !$0.isEmpty }
                if !key.onUpdate.isEmpty { lines.append("ON UPDATE \(key.onUpdate)") }
                if !key.onDelete.isEmpty { lines.append("ON DELETE \(key.onDelete)") }
                keys.append(Fact(title: "\(direction) " + display("\(space).\(other)"), text: display(lines.joined(separator: "\n"))))
            }
        }
        func inspect(_ title: String, name: String, sql: String, index: Bool = false) {
            do {
                guard try DataSQLFormatter.mentions(item.name, in: sql, kind: kind, index: index) else { return }
                let label = name.isEmpty ? title : "\(title) · \(ToolCallText.safe(name))"
                matches.append(Fact(title: label, text: display(sql)))
            } catch {
                // A definition can be absent, truncated or outside the supported SQL syntax.
                incomplete = true
            }
        }
        for index in table.indexes { inspect("Index", name: index.name, sql: index.definition, index: true) }
        for check in table.checks { inspect("Check", name: check.name, sql: check.definition) }
        for policy in table.policies {
            if !policy.using.isEmpty { inspect("Policy USING", name: policy.name, sql: policy.using) }
            if !policy.withCheck.isEmpty { inspect("Policy WITH CHECK", name: policy.name, sql: policy.withCheck) }
        }
    }
}

struct DataColumnTouchesView: View {
    let details: DataColumnTouches?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("What touches it").font(DataLook.ui(13, .semibold)).accessibilityAddTraits(.isHeader)
            if let details {
                facts(details.keys)
                if !details.matches.isEmpty {
                    Text("SQL definition matches").font(DataLook.ui(13, .semibold)).accessibilityAddTraits(.isHeader)
                    Text("These definitions mention this name.").foregroundStyle(DataLook.mute)
                    facts(details.matches)
                } else if details.keys.isEmpty {
                    Text("No confirmed matches in the loaded structure.").foregroundStyle(DataLook.mute)
                }
                if details.incomplete {
                    Text("Some details couldn’t be verified.").foregroundStyle(DataLook.mute)
                }
            } else {
                Text("This column couldn’t be verified.").foregroundStyle(DataLook.mute)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(DataLook.wash, in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("data.structure.touches.details")
    }

    private func facts(_ items: [DataColumnTouches.Fact]) -> some View {
        ForEach(items.indices, id: \.self) { i in
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: items[i].title).font(DataLook.ui(13, .medium))
                Text(verbatim: items[i].text).font(DataLook.mono()).foregroundStyle(DataLook.soft)
                    .textSelection(.enabled)
            }
        }
    }
}
