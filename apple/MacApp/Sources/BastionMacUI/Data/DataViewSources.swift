import BastionKit
import SwiftUI

@MainActor
struct DataViewSources {
    private let owner: ObjectIdentifier
    private let host: String
    private let workspace: String
    private let source: BNDataConnection
    private let grid: UUID
    private let revision: UUID
    private let page: DataPage
    let links: [BNDataViewSource]

    init?(_ model: DataModel, table: BNDataStructure, source: BNDataConnection, grid: UUID) {
        owner = ObjectIdentifier(model)
        host = model.hostID
        workspace = model.workspaceID
        self.source = source
        self.grid = grid
        revision = model.structureID
        page = model.page
        links = table.viewSources
        guard !links.isEmpty, source.kind == .postgres, page == .structure || page == .sql,
              table.object.kind == .view || table.object.kind == .materializedView,
              DataStructureSection.definition.count(table) > 0, current(model),
              let loaded = model.currentStructure, loaded == table,
              loaded.definition.utf8.elementsEqual(table.definition.utf8),
              loaded.object.name.utf8.elementsEqual(table.object.name.utf8),
              model.object?.name.utf8.elementsEqual(table.object.name.utf8) == true else { return nil }

        let catalog = model.browserNamespaces
        guard model.catalogTable(namespace: model.namespace, name: table.object.name, in: catalog) == table.object else {
            return nil
        }
        // Keep the list complete and in the host's order. Swift considers canonically
        // equivalent spellings equal, but PostgreSQL can address them separately.
        let spaces = Dictionary(grouping: catalog, by: \.name)
        var objects: [String: [String: [BNDataObject]]] = [:]
        var seen = Set<[String]>()
        for (link, fact) in zip(links, loaded.viewSources) {
            guard link.namespace.utf8.elementsEqual(fact.namespace.utf8), link.name.utf8.elementsEqual(fact.name.utf8),
                  link.namespace != model.namespace || link.name != table.object.name,
                  seen.insert([link.namespace, link.name]).inserted,
                  DataIndexActivity.valid(link.namespace), DataIndexActivity.valid(link.name),
                  !ToolCallText.sensitive(link.namespace), !ToolCallText.sensitive(link.name),
                  let matches = spaces[link.namespace], matches.count == 1, let space = matches.first,
                  space.name.utf8.elementsEqual(link.namespace.utf8) else { return nil }
            if objects[space.name] == nil { objects[space.name] = Dictionary(grouping: space.objects, by: \.name) }
            guard let group = objects[space.name]?[link.name], group.count == 1, let object = group.first,
                  object.name.utf8.elementsEqual(link.name.utf8) else { return nil }
            switch object.kind {
            case .table, .view, .materializedView, .foreignTable: break
            default: return nil
            }
        }
    }

    private func current(_ model: DataModel) -> Bool {
        ObjectIdentifier(model) == owner && model.hostID.utf8.elementsEqual(host.utf8)
            && model.workspaceID.utf8.elementsEqual(workspace.utf8)
            && model.currentNavigation(grid: grid, revision: revision) && model.page == page && !model.busy
            // A cached workspace must reopen its schema on the new connection
            // before it can have an open catalog and a current Structure reply.
            && !model.cut && model.schema?.cut == false
            && model.connectionState(model.selectedID) == .open && model.selected == source
            && model.selectedID.utf8.elementsEqual(source.connectionID.utf8)
    }

    @discardableResult
    func open(_ index: Int, in model: DataModel) -> Bool {
        // Replacing either the schema or the Structure reply retires the captured revision.
        guard links.indices.contains(index), current(model) else { return false }
        let link = links[index]
        return model.showTable(namespace: link.namespace, name: link.name, grid: grid, revision: revision)
    }
}

struct DataViewSourceLinks: View {
    let model: DataModel
    let sources: DataViewSources

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Reads").foregroundStyle(DataLook.soft)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: DataLook.column), alignment: .leading)], spacing: 6) {
                ForEach(sources.links.indices, id: \.self) { index in
                    let link = sources.links[index]
                    let label = "\(Connection.quotedDataName(link.namespace)).\(Connection.quotedDataName(link.name))"
                    Button {
                        sources.open(index, in: model)
                    } label: {
                        Text(verbatim: label).font(DataLook.mono()).underline()
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    }
                    .buttonStyle(.plain)
                    .help("Open \(label) in Rows")
                    .accessibilityLabel(Text(verbatim: "Open \(label) in Rows"))
                    .accessibilityIdentifier("data.definition.source.\(index)")
                }
            }
        }
    }
}
