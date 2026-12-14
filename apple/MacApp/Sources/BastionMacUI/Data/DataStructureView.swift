import BastionKit
import SwiftUI

enum DataStructureSection: String, CaseIterable {
    case columns = "Columns", keys = "Keys", indexes = "Indexes", checks = "Checks"
    case triggers = "Triggers", policies = "Policies", size = "Size on disk", definition = "Definition"

    func count(_ table: BNDataStructure) -> Int {
        switch self {
        case .columns: table.object.columns.count
        case .keys:
            table.keysIn.count + table.keysOut.count + (table.object.columns.contains { $0.keyPosition > 0 } ? 1 : 0)
        case .indexes: table.indexes.count
        case .checks: table.checks.count
        case .triggers: table.triggers.count
        case .policies: table.policies.count
        case .size: table.hasSize_p ? 1 : 0
        case .definition: table.definition.contains { !$0.isWhitespace } ? 1 : 0
        }
    }

    static func visible(in table: BNDataStructure, including part: Self? = nil) -> [Self] {
        allCases.filter { $0 == part || $0.count(table) > 0 }
    }
}

struct DataStructureView: View {
    @ObservedObject var model: DataModel
    var writeDefinition: @MainActor (String) -> Bool = { DataDefinition.copy($0, to: .general) }

    var body: some View {
        if let table = model.currentStructure {
            DataStructureDocument(model: model, table: table, target: model.structureTarget,
                                  activity: DataIndexActivity(table, kind: model.selected?.kind),
                                  writeDefinition: writeDefinition)
                .id(model.structureID)
        } else if let object = model.object, model.structure?.object == object {
            // Workspace search uses the current selection, not the previous host’s metadata.
            VStack(alignment: .leading, spacing: 16) {
                Text("Refresh the schema to read the structure again.").foregroundStyle(DataLook.mute)
                DataStructureCodeView(model: model, search: model.structureCode, name: object.name, revision: model.gridID)
            }
            .padding(20)
        }
    }

    /// format_type can qualify a type and quote either identifier.
    static func enumLabels(in schema: BNDataSchema?, namespace: String) -> [String: [String]] {
        DataEnumCatalog(schema?.namespaces ?? []).labels(in: namespace)
    }

    static func policyRoles(_ policy: BNDataPolicy) -> String? {
        guard !policy.roles.isEmpty, policy.roles.allSatisfy({ role in
            !role.isEmpty && !role.unicodeScalars.contains { $0.properties.isBidiControl || CharacterSet.controlCharacters.contains($0) }
        }) else { return nil }
        return policy.roles.map { $0 == "public" ? "PUBLIC" : Connection.quotedDataName($0) }.joined(separator: ", ")
    }

    static func policySummary(_ policy: BNDataPolicy) -> String? {
        guard let roles = policyRoles(policy) else { return nil }
        let action: String
        switch policy.command {
        case "SELECT": action = "reading rows"
        case "INSERT": action = "adding rows"
        case "UPDATE": action = "changing rows"
        case "DELETE": action = "deleting rows"
        case "ALL": action = "reading, adding, changing and deleting rows"
        default: return nil
        }
        return "This policy covers \(action) for \(roles)."
    }
}

private struct DataStructureDocument: View {
    @ObservedObject var model: DataModel
    let table: BNDataStructure
    let target: DataModel.StructureTarget?
    let activity: DataIndexActivity
    let writeDefinition: @MainActor (String) -> Bool
    @State private var current: DataStructureSection?
    @State private var lastHeight: CGFloat = 0
    @State private var activeEnum: DataEnumSelection?
    @State private var touches: (source: DataColumnTouches.Source, details: DataColumnTouches?)?

    private struct ColumnAnchor: Hashable { let index: Int }

    var body: some View {
        GeometryReader { box in
            let wide = box.size.width >= 780
            let padding: CGFloat = wide ? 40 : 20
            let gap: CGFloat = wide ? 48 : 16
            let outline: CGFloat = wide ? 148 : 122
            let available = max(0, box.size.width - 2 * padding - outline - gap)
            let width = min(820, max(500, available))
            let spacing: CGFloat = 40
            // An empty section is shown only when explicitly requested.
            let parts = DataStructureSection.visible(in: table, including: target?.part)
            ScrollViewReader { reader in
                HStack(alignment: .top, spacing: gap) {
                    ScrollView([.horizontal, .vertical]) {
                        VStack(alignment: .leading, spacing: spacing) {
                            header(definitionWidth: min(width, available))
                            DataStructureCodeView(model: model, search: model.structureCode,
                                                  name: table.object.name, revision: model.gridID)
                                .frame(width: min(width, available), alignment: .leading)
                            VStack(alignment: .leading, spacing: spacing) {
                                ForEach(parts, id: \.self) { part in
                                    VStack(alignment: .leading, spacing: 14) {
                                        HStack(spacing: 10) {
                                            Text(part.rawValue).font(DataLook.ui(14, .semibold))
                                                .accessibilityAddTraits(.isHeader)
                                                .accessibilityIdentifier("data.structure.heading.\(part.rawValue)")
                                            if part != .size && part != .definition {
                                                Text("\(part.count(table))").foregroundStyle(DataLook.mute)
                                            }
                                        }
                                        let keyless = part == .keys && DataIndexActivity.noPrimary(table)
                                        if keyless {
                                            Text("No primary key is declared. The grid is read only.").foregroundStyle(DataLook.mute)
                                                .accessibilityIdentifier("data.structure.primary.none")
                                        }
                                        if part.count(table) > 0 {
                                            let wraps = part == .definition || part == .keys || part == .indexes
                                            content(part, width: wraps ? min(width, available) : width)
                                        } else if !keyless {
                                            Text("No entries in \(part.rawValue).").foregroundStyle(DataLook.mute)
                                        }
                                    }
                                    .id(part)
                                    .onGeometryChange(for: CGFloat?.self) { part == parts.last ? $0.size.height : nil } action: { height in
                                        if let height { lastHeight = height }
                                    }
                                    // The gap before a heading belongs to that part. Only publish boundary crossings.
                                    .onGeometryChange(for: Bool.self) { proxy in
                                        let frame = proxy.frame(in: .scrollView)
                                        return frame.maxY > 0 && (part == parts.first || frame.minY <= spacing)
                                    } action: { active in
                                        if active { current = part }
                                    }
                                }
                            }
                        }
                        .frame(width: width, alignment: .leading)
                        // Leave enough scroll room for the last short part to reach the top.
                        .padding(.top, 16).padding(.bottom, max(80, box.size.height - lastHeight))
                    }
                    .frame(maxWidth: width)
                    .task(id: target?.id) {
                        guard let target else { return }
                        await Task.yield()
                        guard !Task.isCancelled, model.structureTarget == target else { return }
                        if let index = target.column {
                            reader.scrollTo(ColumnAnchor(index: index), anchor: .topLeading)
                        } else {
                            reader.scrollTo(target.part, anchor: .topLeading)
                        }
                    }
                    VStack(spacing: 2) {
                        ForEach(DataStructureSection.allCases, id: \.self) { part in
                            let count = part.count(table)
                            let selected = part == (current ?? parts.first)
                            Button {
                                reader.scrollTo(part, anchor: .topLeading)
                            } label: {
                                HStack {
                                    Text(part.rawValue)
                                    Spacer(minLength: 4)
                                    Text("\(count)").monospacedDigit()
                                        .foregroundStyle(selected ? DataLook.soft : DataLook.faint)
                                }
                                .foregroundStyle(selected ? DataLook.text : DataLook.mute)
                                .padding(.horizontal, 10).frame(height: 28)
                                .background(selected ? DataLook.wash : .clear, in: RoundedRectangle(cornerRadius: 8))
                                .contentShape(Rectangle())
                            }
                            .disabled(count == 0 && target?.part != part)
                            .accessibilityLabel(Text(part.rawValue))
                            .accessibilityValue(Text("\(count)"))
                            .accessibilityIdentifier("data.structure.part.\(part.rawValue)")
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                    .frame(width: outline).padding(.top, 92)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Parts of the table")
                }
                .padding(.horizontal, padding)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .font(DataLook.ui()).foregroundStyle(DataLook.text).buttonStyle(.plain)
    }

    private var kind: String {
        switch table.object.kind {
        case .table: "Table"
        case .foreignTable: "Foreign table"
        case .view: "View"
        case .materializedView: "Materialized view"
        default: "Object"
        }
    }

    private func bytes(_ value: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: value), countStyle: .memory)
    }

    private func header(definitionWidth: CGFloat) -> some View {
        let object = table.object
        return VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: "\(kind) in \(model.namespace)").foregroundStyle(DataLook.mute)
            Text(verbatim: object.name).font(DataLook.ui(19, .semibold)).textSelection(.enabled)
            if !object.comment.isEmpty {
                Text(verbatim: object.comment).font(DataLook.ui(14)).foregroundStyle(DataLook.soft)
                    .textSelection(.enabled)
            }
            if let storage = DataDefinition.storage(for: object.kind) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(storage).foregroundStyle(DataLook.soft)
                    if DataStructureSection.definition.count(table) == 0 {
                        Text("No definition was returned for this view.").foregroundStyle(DataLook.mute)
                    }
                }
                .frame(width: definitionWidth, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            }
            let postgresTable = object.kind == .table && model.selected?.kind == .postgres
            HStack(spacing: 24) {
                if object.kind != .view {
                    HStack(spacing: 8) {
                        if let count = model.count {
                            DataCountLabel(summary: "Exactly \(count) \(count == "1" ? "row" : "rows")",
                                           elapsedMs: model.countElapsedMs)
                                .accessibilityIdentifier("data.structure.count")
                        } else if object.hasEstimate_p {
                            Text("About \(object.rowEstimate.formatted()) \(object.rowEstimate == 1 ? "row" : "rows")")
                        }
                        if model.canCountStructure { DataCountAction(model: model) }
                    }
                }
                if table.hasSize_p { Text("\(bytes(table.totalBytes)) on disk") }
                if postgresTable {
                    HStack(spacing: 7) {
                        Circle().fill(table.rowSecurity ? DataLook.green : DataLook.amber).frame(width: 7, height: 7)
                        Text(table.rowSecurity ? "Row level security on" : "Row level security off")
                        if table.rowSecurity && table.rowSecurityForced { Text("Forced") }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("data.structure.rls")
                }
            }
            .foregroundStyle(DataLook.mute)
            if let source = model.selected {
                DataStructureNotes(table: table, namespace: model.namespace, kind: source.kind, activity: activity) {
                    [grid = model.gridID, revision = model.structureID] part in
                    model.showStructureFact(part, grid: grid, revision: revision)
                }
                .frame(width: definitionWidth, alignment: .leading)
            }
        }
    }

    @ViewBuilder private func content(_ part: DataStructureSection, width: CGFloat) -> some View {
        switch part {
        case .columns:
            columns(width: width)
        case .keys:
            keys.frame(width: width, alignment: .leading)
        case .indexes:
            ForEach(table.indexes.indices, id: \.self) { i in
                let index = table.indexes[i]
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(verbatim: index.name).font(DataLook.mono(12.5))
                        if index.primary { Text("Primary").foregroundStyle(DataLook.mute) }
                        if index.unique { Text("Unique").foregroundStyle(DataLook.mute) }
                    }
                    if let entry = activity.entries[i] {
                        DataIndexActivityView(entry: entry, fraction: activity.fraction(at: i), index: i)
                    } else if model.selected?.kind == .postgres {
                        Text("Index activity not reported.").foregroundStyle(DataLook.mute)
                    }
                    if !index.definition.isEmpty { sql(index.definition) }
                }
                .frame(width: width, alignment: .leading)
            }
        case .checks, .triggers:
            let items = part == .checks ? table.checks : table.triggers
            ForEach(items.indices, id: \.self) { i in
                HStack(alignment: .top) {
                    Text(verbatim: items[i].name).frame(width: width * 0.38, alignment: .leading)
                    sql(items[i].definition)
                }
            }
        case .policies:
            ForEach(table.policies.indices, id: \.self) { i in
                let policy = table.policies[i]
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: policy.name).font(DataLook.ui(13, .medium))
                    if let summary = DataStructureView.policySummary(policy) {
                        Text(verbatim: summary).foregroundStyle(DataLook.soft)
                            .accessibilityIdentifier("data.structure.policy.\(i)")
                    }
                    let mode = policy.permissive ? "PERMISSIVE" : "RESTRICTIVE"
                    if let roles = DataStructureView.policyRoles(policy) {
                        sql("AS \(mode) FOR \(policy.command) TO \(roles)")
                    } else {
                        sql("AS \(mode) FOR \(policy.command)")
                        Text("Roles unavailable.").foregroundStyle(DataLook.mute)
                    }
                    if !policy.using.isEmpty { sql("USING \(policy.using)") }
                    if !policy.withCheck.isEmpty { sql("WITH CHECK \(policy.withCheck)") }
                }
                .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .background(DataLook.wash, in: RoundedRectangle(cornerRadius: 10))
            }
        case .size:
            size
        case .definition:
            if model.selected?.kind == .sqlite {
                DataAgentBar(model: model, result: nil).frame(width: width, alignment: .leading)
            }
            if table.object.kind == .view || table.object.kind == .materializedView {
                if let source = model.selected, model.object == table.object {
                    DataDefinition(model: model, table: table, source: source, revision: model.gridID, write: writeDefinition)
                        .id(model.gridID)
                        .frame(width: width, alignment: .leading)
                }
            } else {
                sql(table.definition).padding(14).frame(maxWidth: .infinity, alignment: .leading)
                    .background(DataLook.wash, in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    private func sql(_ text: String) -> some View {
        Text(verbatim: text).font(DataLook.mono()).foregroundStyle(DataLook.soft)
            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
    }

    private func columns(width: CGFloat) -> some View {
        let catalog = DataEnumCatalog(model.selected?.kind == .postgres ? model.browserNamespaces : [])
        let nameWidth = width * 0.36
        let typeWidth = width * 0.24
        let nullWidth = max(90, width * 0.125)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Text("Name").frame(width: nameWidth, alignment: .leading)
                Text("Type").frame(width: typeWidth, alignment: .leading)
                Text("Can be NULL").frame(width: nullWidth, alignment: .leading)
                Text("Default")
            }
            .font(DataLook.ui(12)).foregroundStyle(DataLook.mute).padding(.bottom, 8)
            ForEach(table.object.columns.indices, id: \.self) { i in
                let column = table.object.columns[i]
                let source = DataColumnTouches.Source(column: i, grid: model.gridID, revision: model.structureID, picker: model.pickerID)
                HStack(alignment: .top, spacing: 0) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            disclosure(source, name: column.name)
                            Text(verbatim: column.name).font(DataLook.mono(12.5)).textSelection(.enabled)
                            if column.keyPosition > 0 {
                                Image(systemName: "key").font(DataLook.ui(11)).foregroundStyle(DataLook.soft)
                                    .accessibilityLabel("Primary key")
                            }
                        }
                        if !column.comment.isEmpty {
                            Text(verbatim: column.comment).foregroundStyle(DataLook.mute).textSelection(.enabled)
                        }
                        ForEach(table.keysOut.indices, id: \.self) { k in
                            let key = table.keysOut[k]
                            if let position = key.fromColumns.firstIndex(where: { $0.utf8.elementsEqual(column.name.utf8) }) {
                                HStack(spacing: 5) {
                                    Text("Points to").foregroundStyle(DataLook.mute)
                                    link(key, index: k, outgoing: true, position: position)
                                }
                            }
                        }
                    }
                    .padding(.trailing, 10).frame(width: nameWidth, alignment: .leading)
                    columnType(column.type, index: i, catalog: catalog)
                        .padding(.trailing, 10).frame(width: typeWidth, alignment: .leading)
                    Text(column.nullable ? "Yes" : "No")
                        .foregroundStyle(column.nullable ? DataLook.soft : DataLook.faint)
                        .frame(width: nullWidth, alignment: .leading)
                    Text(DataDefinition.highlighted(DataEnumCatalog.displayedDefault(column)))
                        .font(DataLook.mono()).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                .frame(width: width, alignment: .leading)
                .padding(.vertical, 12)
                .background(target?.column == i ? DataLook.wash : .clear, in: RoundedRectangle(cornerRadius: 8))
                .id(ColumnAnchor(index: i))
                if let touches, touches.source == source, source.current(in: model) {
                    DataColumnTouchesView(details: touches.details)
                }
                if let selection = activeEnum, selection.column == i, selection.grid == model.gridID,
                   selection.picker == model.pickerID, model.currentNavigation(grid: selection.grid, revision: selection.revision) {
                    DataEnumDetails(selection: selection) { index in
                        guard activeEnum?.id == selection.id, model.showEnumUse(index, in: selection) else { return }
                        activeEnum = nil
                    }
                }
            }
        }
    }

    private func disclosure(_ source: DataColumnTouches.Source, name: String) -> some View {
        let open = touches?.source == source
        let toggle = {
            guard source.current(in: model) else { return }
            activeEnum = nil
            touches = open ? nil : (source, source.inspect(in: model))
        }
        return Button(action: toggle) {
            Image(systemName: open ? "chevron.down" : "chevron.right")
                .font(DataLook.ui(11, .medium)).foregroundStyle(DataLook.mute)
                .frame(width: 16, height: 16).contentShape(Rectangle())
        }
        .disabled(model.busy || model.failures[model.selectedID] != nil)
        .focusable()
        .onKeyPress(.return) { toggle(); return .handled }
        .help("What touches it")
        .accessibilityLabel(Text(verbatim: "What touches it, \(ToolCallText.safe(name))"))
        .accessibilityValue(open ? "Expanded" : "Collapsed")
        .accessibilityIdentifier("data.structure.touches.\(source.column)")
    }

    @ViewBuilder private func columnType(_ type: String, index: Int, catalog: DataEnumCatalog) -> some View {
        let title = Text(verbatim: type).font(DataLook.mono()).foregroundStyle(DataLook.soft)
        if catalog.resolve(type, in: model.namespace) != nil {
            let open = activeEnum?.column == index && activeEnum?.picker == model.pickerID
            Button { [grid = model.gridID, revision = model.structureID, picker = model.pickerID] in
                guard grid == model.gridID, revision == model.structureID, picker == model.pickerID else { return }
                touches = nil
                activeEnum = open ? nil : model.enumSelection(column: index, grid: grid, revision: revision, picker: picker)
            } label: {
                title.underline(color: DataLook.faint)
            }
            .disabled(model.busy || model.failures[model.selectedID] != nil)
            .accessibilityLabel(Text(verbatim: "\(open ? "Hide" : "Show") enum \(type)"))
            .accessibilityIdentifier("data.structure.enum")
        } else {
            title
        }
    }

    private func link(_ key: BNDataForeignKey, index: Int, outgoing: Bool, position: Int? = nil) -> some View {
        let namespace = outgoing ? key.toNamespace : key.fromNamespace
        let table = outgoing ? key.toName : key.fromName
        let names = outgoing ? key.toColumns : key.fromColumns
        let columns = position.map { names.indices.contains($0) ? names[$0] : "" } ?? names.joined(separator: ", ")
        let prefix = namespace == model.namespace || namespace.isEmpty ? "" : namespace + "."
        let label = prefix + table + (columns.isEmpty ? "" : "." + columns)
        return Button { [grid = model.gridID, revision = model.structureID] in
            model.showStructureKey(index, outgoing: outgoing, position: position, grid: grid, revision: revision)
        } label: {
            HStack(spacing: 3) {
                Text(verbatim: label).font(DataLook.mono()).underline(color: DataLook.faint)
                Image(systemName: "arrow.up.right").font(DataLook.ui(9)).foregroundStyle(DataLook.mute)
            }
        }
        .accessibilityLabel(Text(verbatim: label))
        .accessibilityIdentifier("data.structure.link")
    }

    private var keys: some View {
        let primary = table.object.columns.filter { $0.keyPosition > 0 }.sorted { $0.keyPosition < $1.keyPosition }
        return Grid(alignment: .topLeading, horizontalSpacing: 42, verticalSpacing: 18) {
            if !primary.isEmpty {
                GridRow {
                    Text("Primary key").foregroundStyle(DataLook.mute)
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(verbatim: primary.map(\.name).joined(separator: ", ")).font(DataLook.mono())
                            Text(verbatim: table.primaryKeyName).foregroundStyle(DataLook.mute)
                        }
                        if let index = activity.primary, index.scans != nil {
                            Text(verbatim: "Its index recorded \(index.scanSummary).")
                                .foregroundStyle(DataLook.soft)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("data.structure.primary.scans")
                        }
                    }
                }
            }
            ForEach(table.keysOut.indices, id: \.self) { i in
                foreignKey(table.keysOut[i], outgoing: true, index: i)
            }
            ForEach(table.keysIn.indices, id: \.self) { i in
                foreignKey(table.keysIn[i], outgoing: false, index: i)
            }
        }
    }

    private func foreignKey(_ key: BNDataForeignKey, outgoing: Bool, index: Int) -> some View {
        let from = key.fromColumns.joined(separator: ", ")
        let to = key.toColumns.joined(separator: ", ")
        return GridRow {
            Text(index == 0 ? (outgoing ? "Points to" : "Pointed at by") : "").foregroundStyle(DataLook.mute)
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    if outgoing { sql(from) } else { link(key, index: index, outgoing: false) }
                    Image(systemName: "arrow.right").font(DataLook.ui(11)).foregroundStyle(DataLook.faint)
                    if outgoing { link(key, index: index, outgoing: true) } else { sql(to) }
                }
                Text(verbatim: "ON UPDATE \(key.onUpdate)   ON DELETE \(key.onDelete)")
                    .font(DataLook.mono(11.5)).foregroundStyle(DataLook.mute)
                if let effect = DataKeyEffects.deletion(key, outgoing: outgoing, table: table, namespace: model.namespace) {
                    Text(verbatim: effect).foregroundStyle(DataLook.soft)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier(outgoing ? "data.keys.outgoing.delete" : "data.keys.incoming.delete")
                }
            }
            .help(key.name)
        }
    }

    private var size: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("\(bytes(table.totalBytes)) on disk").font(DataLook.ui(14, .medium))
            if table.totalBytes > 0 {
                GeometryReader { box in
                    HStack(spacing: 0) {
                        DataLook.soft.frame(width: box.size.width * CGFloat(table.tableBytes) / CGFloat(table.totalBytes))
                        DataLook.faint.frame(width: box.size.width * CGFloat(table.indexBytes) / CGFloat(table.totalBytes))
                    }
                }
                .frame(height: 8).background(DataLook.wash).clipShape(Capsule())
            }
            HStack(spacing: 20) {
                Text("Table   \(bytes(table.tableBytes))")
                Text("Indexes   \(bytes(table.indexBytes))")
            }
            .foregroundStyle(DataLook.soft)
        }
    }
}
