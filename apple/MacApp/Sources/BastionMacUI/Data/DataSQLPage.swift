import BastionKit
import SwiftUI

struct DataSQLPage: View {
    @ObservedObject var model: DataModel
    let writeDefinition: @MainActor (String) -> Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if model.browsing, model.page == .sql, let source = model.selected,
                   let table = model.currentStructure {
                    HStack(spacing: 10) {
                        Text(verbatim: source.name).lineLimit(1)
                        DataTagMark(tag: source.tag).fixedSize()
                    }
                    Text(verbatim: "\(model.namespace).\(table.object.name)")
                        .font(DataLook.ui(19, .semibold)).textSelection(.enabled)
                    definition(table, source: source)
                } else {
                    Text("This definition is no longer current. Reopen the table to read it.")
                        .foregroundStyle(DataLook.mute)
                }
            }
            .frame(maxWidth: 920, alignment: .leading)
            .padding(.horizontal, 20).padding(.vertical, 16)
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder private func definition(_ table: BNDataStructure, source: BNDataConnection) -> some View {
        if let title = title(for: table.object.kind, on: source.kind) {
            Text(title).font(DataLook.ui(14, .semibold)).accessibilityAddTraits(.isHeader)
            if DataStructureSection.definition.count(table) > 0 {
                VStack(alignment: .leading, spacing: 8) {
                    if source.kind == .sqlite {
                        DataAgentBar(model: model, result: nil)
                    }
                    DataDefinition(model: model, table: table, source: source, revision: model.gridID, write: writeDefinition)
                }
                .id(model.structureID)
            } else {
                Text("The host returned no definition for this object.").foregroundStyle(DataLook.mute)
            }
        } else if source.kind == .postgres && (table.object.kind == .table || table.object.kind == .foreignTable) {
            Text("For Postgres, the host returns view definitions only. It doesn’t supply a CREATE statement for this table.")
                .foregroundStyle(DataLook.mute)
        } else {
            Text("No SQL definition is available for this object or server.").foregroundStyle(DataLook.mute)
        }
    }

    private func title(for object: BNDataObjectKind, on server: BNDataKind) -> String? {
        switch (server, object) {
        case (.sqlite, .table), (.sqlite, .view): "SQLite CREATE statement"
        case (.postgres, .view): "Postgres view SELECT"
        case (.postgres, .materializedView): "Postgres materialized view SELECT"
        default: nil
        }
    }
}
