import BastionKit
import Combine
import Foundation

enum DataPage { case rows, structure, sql, console }

/// One workspace's discovery and open schemas. Only explicit actions go beyond discovery.
@MainActor
final class DataModel: ObservableObject {
    typealias Request = @MainActor (BNCommand.OneOf_Body) async throws -> BNCommandResult.OneOf_Result
    static let unexpected = CommandError(code: .internal, message: "The host returned an unexpected database result.")

    var hostID: String { didSet { if !hostID.utf8.elementsEqual(oldValue.utf8) { changeWorkspace() } } }
    var hostName: String
    var workspaceID: String { didSet { if !workspaceID.utf8.elementsEqual(oldValue.utf8) { changeWorkspace() } } }
    let history: DataHistory
    var request: Request {
        willSet { if readingCell || counting || requestedSort != nil || consoleRun != nil { stop() } }
        didSet { discoveryID = nil; resetConnections(); invalidateStructure() }
    }
    var attachmentChat: () -> ChatController? = { nil }
    var explainConnection: () -> Connection? = { nil }
    // A missing resolver means a sample. A missing connection on a live tab never does.
    var cellConnection: (() -> Connection?)? { didSet { retireFullCell() } }
    // A cached connection list might predate a change to the Production tag.
    @Published private(set) var discoveryID: UUID?
    var currentDiscovery: Bool { discoveryID != nil }
    var onCount: ((Int) -> Void)?

    @Published var connections: [BNDataConnection] = [] {
        didSet {
            discoveryID = UUID()
            resetConnections()
            invalidateStructure()
            exportID = UUID()
            onCount?(connections.count)
        }
    }
    @Published var cut = false { didSet { if cut != oldValue { retireFullCell() } } }
    @Published var schemas: [String: BNDataSchema] = [:] { didSet { invalidateStructure() } }
    @Published var failures: [String: String] = [:] {
        didSet {
            pickerID = UUID()
            if failures[selectedID] != nil { retireFullCell() }
        }
    }
    @Published var error: String?
    @Published private(set) var busy = false { didSet { if oldValue != busy { pickerID = UUID() } } }
    private(set) var pickerID = UUID()
    private var openedConnection: String?
    private var unavailable: Set<String> = []
    private(set) var openingID: String?
    private(set) var repeatedFailureID: String?
    @Published var selectedID = "" { didSet { if !selectedID.utf8.elementsEqual(oldValue.utf8) { clearSelection() } } }
    // Typing narrows the grid. Selecting another connection can stop a run.
    @Published var search = "" {
        didSet { if !browsing && search != oldValue { pickerID = UUID() } }
    }
    @Published var tag: BNDataTag = .unspecified { didSet { matchSelection() } }
    @Published var kind = "" { didSet { matchSelection() } }
    @Published var browsing = false { didSet { if !browsing { retireFullCell() } } }
    @Published var namespace = "" { didSet { if !namespace.utf8.elementsEqual(oldValue.utf8) { clearSelection() } } }
    @Published var object: BNDataObject? { didSet { clearSelection() } }
    struct PreviousTable: Identifiable {
        let id = UUID()
        let namespace: String
        let name: String
        let page: DataPage
        let filters: [BNDataFilter]
        let sortColumn: String
        let descending: Bool
        let filterOpen: Bool
        let relatedFilter: Bool

        func matches(_ namespace: String, _ name: String) -> Bool {
            self.namespace.utf8.elementsEqual(namespace.utf8) && self.name.utf8.elementsEqual(name.utf8)
        }
    }
    @Published private(set) var previousTable: PreviousTable?
    @Published private(set) var tableTabs: [PreviousTable] = []
    private var tableInCurrentSchema = false {
        didSet { if !tableInCurrentSchema && !tableTabs.isEmpty { tableTabs = [] } }
    }
    @Published var page: DataPage = .rows {
        didSet {
            guard page != oldValue else { return }
            retireFullCell()
            if counting || consoleRun != nil { stop() }
            structureCode.cancel()
            if page == .console || oldValue == .console {
                clearCells()
            } else {
                gridID = UUID()
                exportID = UUID()
            }
        }
    }
    private(set) var rowColumns: [BNDataColumn]?
    @Published var rows: BNDataResult? {
        didSet {
            clearCells()
            rowColumns = DataCellPresentation.columns(object, matching: rows)
        }
    }
    @Published var sortColumn = "" { didSet { if sortColumn != oldValue { exportID = UUID() } } }
    @Published var descending = false { didSet { if descending != oldValue { exportID = UUID() } } }
    @Published var filters: [BNDataFilter] = [] {
        didSet {
            if !filters.elementsEqual(oldValue, by: DataRowFilter.same) { filterID = UUID(); clearCells() }
            if filters.isEmpty && relatedFilter { relatedFilter = false }
        }
    }
    private(set) var filterID = UUID()
    @Published private(set) var relatedFilter = false
    private var filterPanelID = UUID()
    @Published var filterOpen = false {
        didSet { if filterOpen != oldValue { filterPanelID = UUID() } }
    }
    // Paging and filtering can change the displayed result without changing
    // the total. Keep both facts from the same explicit count response.
    @Published private var exactCount: (rows: String, elapsedMs: UInt32)?
    var count: String? { exactCount?.rows }
    var countElapsedMs: UInt32? { exactCount?.elapsedMs }
    @Published var rowIndex: Int? { didSet { if oldValue != rowIndex { retireFullCell() } } }
    @Published var columnIndex: Int? { didSet { if oldValue != columnIndex { retireFullCell() } } }
    @Published private(set) var selectedRows = IndexSet()
    private(set) var gridID = UUID() { didSet { columnReveal = nil } }
    private(set) var columnReveal: DataColumnReveal?
    @Published private var expandedCell: BNDataCell?
    let structureCode = DataStructureCode()
    var codeSource: () -> DataStructureCode.Source? = { nil } {
        didSet { structureCode.cancel() }
    }
    struct StructureTarget: Equatable {
        let part: DataStructureSection
        var column: Int? = nil
        let id = UUID()
    }

    @Published var structure: BNDataStructure? {
        didSet {
            resetStructureTarget()
            structureReplyID = structureID
        }
    }
    @Published private(set) var structureTarget: StructureTarget?
    @Published private(set) var structureID = UUID() { didSet { columnReveal = nil } }
    private var structureReplyID: UUID?
    var currentStructure: BNDataStructure? {
        guard structureReplyID == structureID, let structure, structure.hasObject, structure.object == object else { return nil }
        return structure
    }
    private var readingStructure: (page: DataPage, target: StructureTarget?)?
    private(set) var exportID = UUID()
    @Published var sql = "" { didSet { if page == .console { exportID = UUID() } } }
    @Published var console: BNDataResult? {
        didSet {
            exportID = UUID()
            errorSchemaID = nil
            if consolePlan != nil { consolePlan = nil }
        }
    }
    private(set) var errorSchemaID: UUID?
    @Published private(set) var consolePlan: DataExplainPlan?
    @Published private(set) var consoleRun: DataConsoleRun?
    @Published private(set) var stoppedQuery: DataConsoleRun.Stop?
    var consoleStatement: DataStatement? { didSet { exportID = UUID() } }

    private var pending: Task<Void, Never>?
    private var drafts: [String: String] = [:]
    private var requestedSort: (column: String, descending: Bool, offset: UInt64)?
    private var ticket = 0
    private var runID: String?
    private var readingCell = false
    private var discovering = false
    private(set) var counting = false
    var isRunning: Bool { runID != nil }

    init(hostID: String, hostName: String, workspaceID: String, history: DataHistory, request: @escaping Request) {
        self.hostID = hostID
        self.hostName = hostName
        self.workspaceID = workspaceID
        self.history = history
        self.request = request
    }

    var selected: BNDataConnection? { connections.first { $0.connectionID == selectedID } }
    var schema: BNDataSchema? { schemas[selectedID] }
    var visibleConnections: [BNDataConnection] { connections.filter { matches($0, tag: tag) } }

    private func databaseHost(_ c: BNDataConnection) -> String {
        guard c.kind == .postgres else { return "" }
        return URLComponents(string: c.address)?.host?.lowercased() ?? ""
    }

    func kindName(_ c: BNDataConnection) -> String {
        if c.kind == .sqlite { return "SQLite" }
        let host = databaseHost(c)
        func inDomain(_ domain: String) -> Bool { host == domain || host.hasSuffix("." + domain) }
        if inDomain("supabase.co") || inDomain("pooler.supabase.com")
            || c.sources.contains(where: { $0.path == "supabase/config.toml" || $0.path.hasSuffix("/supabase/config.toml") }) {
            return "Supabase Postgres"
        }
        return inDomain("neon.tech") ? "Neon" : "Postgres"
    }

    func matches(_ c: BNDataConnection, tag: BNDataTag) -> Bool {
        guard tag == .unspecified || tag == c.tag, kind.isEmpty || kindName(c) == kind else { return false }
        return matchesSearch(c)
    }

    // Each filter counts the choices left by the other filter and the search.
    var homeFilterCounts: (tags: [BNDataTag: Int], kinds: [String: Int]) {
        var tags: [BNDataTag: Int] = [:]
        var kinds: [String: Int] = [:]
        for c in connections {
            guard uniqueConnection(c.connectionID), c.kind == .postgres || c.kind == .sqlite else { continue }
            let name = kindName(c)
            let matches = matchesSearch(c)
            kinds[name, default: 0] += matches && (tag == .unspecified || c.tag == tag) ? 1 : 0
            if matches && (kind.isEmpty || kind == name) {
                tags[.unspecified, default: 0] += 1
                if c.tag != .unspecified { tags[c.tag, default: 0] += 1 }
            }
        }
        return (tags, kinds)
    }

    private func matchesSearch(_ c: BNDataConnection) -> Bool {
        let words = search.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return true }
        // A provider may have its own label (Neon). Keep the underlying kind
        // searchable too, without indexing a login or the full address.
        var fields = [c.name, kindName(c), DataTagMark.name(c.tag), hostName, databaseHost(c)]
        if c.kind == .postgres { fields.append("Postgres") }
        if let server = schemas[c.connectionID]?.server { fields.append(server) }
        for source in c.sources {
            fields.append(source.path)
            if Self.isSourceKey(source.key) { fields.append(source.key) }
        }
        let metadata = fields.joined(separator: " ")
        return words.allSatisfy { metadata.localizedStandardContains(String($0)) }
    }

    static func isSourceKey(_ key: String) -> Bool {
        key.wholeMatch(of: /[A-Za-z_][A-Za-z0-9_.-]*/) != nil
    }

    private func changeWorkspace() {
        discoveryID = nil
        resetConnections()
        clearSelection()
    }

    // A cached schema outlives the session that returned it.
    private func resetConnections() {
        if openingID != nil { stop() }
        repeatedFailureID = nil
        openedConnection = nil
        unavailable.removeAll()
    }

    func connectionState(_ id: String) -> DataConnectionState {
        if failures[id] != nil { return unavailable.contains(id) ? .unavailable : .failed }
        guard schemas[id] != nil else { return .untried }
        return browsing && id == selectedID && openedConnection == id ? .open : .cached
    }

    func homeState(_ id: String) -> String {
        if openingID == id { return failures[id] == nil ? "Connecting…" : "Trying again…" }
        return connectionState(id).rawValue
    }

    func uniqueConnection(_ id: String) -> Bool {
        !id.isEmpty && connections.count(where: { $0.connectionID == id }) == 1
    }

    func openFromHome(_ connection: BNDataConnection, revision: UUID) {
        guard !busy, !browsing, revision == pickerID, !hostID.isEmpty, !workspaceID.isEmpty,
              uniqueConnection(connection.connectionID), visibleConnections.contains(connection) else { return }
        open(connection.connectionID)
    }

    func switchConnection(_ connection: BNDataConnection) {
        let id = connection.connectionID
        if connectionState(id) == .unavailable {
            home()
            // Keep each filter that still lets the failed source appear in the inspector.
            if tag != .unspecified && tag != connection.tag { tag = .unspecified }
            if !kind.isEmpty && kindName(connection) != kind { kind = "" }
            if !matches(connection, tag: tag) { search = "" }
            select(id)
        } else if id != selectedID || connectionState(id) != .open {
            open(id)
        }
    }

    var emptyConnectionsMessage: String {
        if connections.isEmpty { return "No connections found." }
        if search.contains(where: { !$0.isWhitespace }) { return "No connection matches your search." }
        return "No connection matches these filters."
    }

    private func matchSelection() {
        let visible = visibleConnections
        if !visible.contains(where: { $0.connectionID == selectedID }) { select(visible.first?.connectionID ?? "") }
    }

    func select(_ id: String) {
        guard id != selectedID else { return }
        if !discovering { stop() }
        selectedID = id
        error = nil
    }

    func refresh() {
        guard !workspaceID.isEmpty else { return }
        if browsing {
            open(selectedID, refresh: true)
            return
        }
        let list = BNListDataConnections.with { $0.workspaceID = workspaceID }
        discoveryID = nil
        ask(.listDataConnections(list)) { model, answer in
            guard case .dataConnections(let found) = answer else { throw DataModel.unexpected }
            let ids = Set(found.connections.map(\.connectionID))
            model.schemas = model.schemas.filter { ids.contains($0.key) }
            model.failures = model.failures.filter { ids.contains($0.key) }
            model.cut = found.cut
            model.connections = found.connections
            model.matchSelection()
        }
    }

    func open(_ id: String, refresh: Bool = false) {
        guard connections.contains(where: { $0.connectionID == id }) else { return }
        previousTable = nil
        if refresh { tableInCurrentSchema = false }
        if !browsing { select(id) }
        // The engine caches schemas but may have restarted since this connection was last opened.
        let read = BNReadDataSchema.with {
            $0.workspaceID = workspaceID
            $0.connectionID = id
            $0.refresh = refresh
        }
        ask(.readDataSchema(read)) { model, answer in
            guard case .dataSchema(let schema) = answer else { throw DataModel.unexpected }
            model.enter(id, schema: schema)
        }
    }

    private func enter(_ id: String, schema: BNDataSchema) {
        error = nil
        openedConnection = id
        unavailable.remove(id)
        failures[id] = nil
        schemas[id] = schema
        if browsing, selectedID != id { clearConsole() }
        if !browsing || selectedID != id { sql = drafts[id] ?? "" }
        selectedID = id
        clearTable()
        namespace = schema.namespaces.first?.name ?? ""
        browsing = true
    }

    func home() {
        if !discovering { stop() }
        if browsing {
            error = nil
            clearConsole()
        }
        browsing = false
        clearTable()
        matchSelection()
    }

    private func clearConsole() {
        drafts[selectedID] = sql.isEmpty ? nil : sql
        console = nil
        consoleStatement = nil
        sql = ""
    }

    private func clearTable() {
        object = nil
        rows = nil
        sortColumn = ""
        descending = false
        filters = []
        filterOpen = false
        structure = nil
        page = .rows
    }

    func showTable(namespace: String, name: String) {
        showTable(namespace: namespace, name: name, grid: gridID, revision: structureID)
    }

    // The same names may exist on a different host. The grid also changes
    // when leaving a page even if the schema itself is still current.
    func currentTablePicker(grid: UUID, revision: UUID) -> Bool {
        browsing && grid == gridID && revision == structureID &&
        !hostID.isEmpty && !workspaceID.isEmpty && uniqueConnection(selectedID) &&
        selected?.connectionID.utf8.elementsEqual(selectedID.utf8) == true
    }

    func currentNavigation(grid: UUID, revision: UUID) -> Bool {
        currentTablePicker(grid: grid, revision: revision) && openingID == nil &&
        (currentDiscovery || connectionState(selectedID) == .open)
    }

    @discardableResult
    func showTable(namespace: String, name: String, grid: UUID, revision: UUID) -> Bool {
        showTable(namespace: namespace, name: name, grid: grid, revision: revision, reveal: nil)
    }

    func showStructureKey(_ index: Int, outgoing: Bool, position: Int?, grid: UUID, revision: UUID) {
        guard page == .structure, !busy, currentNavigation(grid: grid, revision: revision),
              let table = currentStructure else { return }
        let keys = outgoing ? table.keysOut : table.keysIn
        guard keys.indices.contains(index) else { return }
        let key = keys[index]
        let reveal = DataColumnReveal(self, key: key, outgoing: outgoing, position: position)
        _ = showTable(namespace: outgoing ? key.toNamespace : key.fromNamespace,
                      name: outgoing ? key.toName : key.fromName,
                      grid: grid, revision: revision, reveal: reveal)
    }

    private func showTable(namespace: String, name: String, grid: UUID, revision: UUID,
                           reveal: DataColumnReveal?) -> Bool {
        guard currentNavigation(grid: grid, revision: revision),
              let table = resolveTable(namespace: namespace, name: name) else { return false }
        switchTable(to: table, in: namespace)
        if page == .rows { readRows(reveal: reveal) } else { show(.rows, reveal: reveal) }
        return true
    }

    private var tableSnapshot: PreviousTable? {
        guard tableInCurrentSchema else { return nil }
        return object.map {
            PreviousTable(namespace: self.namespace, name: $0.name, page: page == .console ? .rows : page,
                          filters: filters, sortColumn: sortColumn, descending: descending,
                          filterOpen: filterOpen, relatedFilter: relatedFilter)
        }
    }

    private func switchTable(to table: BNDataObject, in namespace: String, replacingFilters: Bool = false) {
        let previous = tableSnapshot
        if !replacingFilters, previous?.matches(namespace, table.name) == true { return }
        var tabs = tableTabs
        if let previous, let index = tabs.firstIndex(where: { $0.matches(previous.namespace, previous.name) }) {
            // Foreign-key filters contain row values and belong only to Back.
            if previous.relatedFilter { tabs.remove(at: index) }
            else { tabs[index] = previous }
        }
        stop()
        clearTable()
        self.namespace = namespace
        object = table
        tableInCurrentSchema = true
        previousTable = previous
        if !tabs.contains(where: { $0.matches(namespace, table.name) }), let current = tableSnapshot {
            tabs.append(current)
        }
        tableTabs = tabs
    }

    var tableTabSource: DataRowFilterSource? {
        guard page == .rows, tableInCurrentSchema, connectionState(selectedID) == .open,
              currentNavigation(grid: gridID, revision: structureID) else { return nil }
        return filterSource
    }

    func selectTableTab(_ id: UUID, from source: DataRowFilterSource) {
        guard !busy, source == tableTabSource, let tab = tableTabs.first(where: { $0.id == id }),
              !tab.matches(namespace, object?.name ?? ""),
              let table = resolveTable(namespace: tab.namespace, name: tab.name) else { return }
        switchTable(to: table, in: tab.namespace)
        restoreFilters(tab)
        readRows()
    }

    func closeTableTab(_ id: UUID, from source: DataRowFilterSource) {
        guard !busy, source == tableTabSource, let index = tableTabs.firstIndex(where: { $0.id == id }),
              !tableTabs[index].matches(namespace, object?.name ?? "") else { return }
        tableTabs.remove(at: index)
    }

    func backToTable(grid: UUID, revision: UUID) {
        guard !busy, page != .console, currentNavigation(grid: grid, revision: revision),
              let previous = previousTable,
              let table = resolveTable(namespace: previous.namespace, name: previous.name) else { return }
        switchTable(to: table, in: previous.namespace, replacingFilters: true)
        previousTable = nil
        restoreFilters(previous)
        if previous.page == .rows { readRows() }
        else { readStructure(table, destination: previous.page, target: nil) }
    }

    private func restoreFilters(_ previous: PreviousTable) {
        filters = previous.filters
        relatedFilter = previous.relatedFilter
        sortColumn = previous.sortColumn
        descending = previous.descending
        filterOpen = previous.filterOpen
    }

    func showStructureFact(_ part: DataStructureSection, grid: UUID, revision: UUID) {
        guard currentNavigation(grid: grid, revision: revision), page == .structure, currentStructure != nil else { return }
        structureTarget = StructureTarget(part: part)
    }

    func enumSelection(column: Int, grid: UUID, revision: UUID, picker: UUID) -> DataEnumSelection? {
        guard !busy, page == .structure, pickerID == picker,
              currentNavigation(grid: grid, revision: revision), selected?.kind == .postgres, failures[selectedID] == nil,
              let table = currentStructure?.object, table.columns.indices.contains(column),
              catalogTable(namespace: namespace, name: table.name, in: browserNamespaces) == table else { return nil }
        let catalog = DataEnumCatalog(browserNamespaces)
        guard let item = catalog.resolve(table.columns[column].type, in: namespace) else { return nil }
        let uses = catalog.uses(of: item)
        guard uses.contains(where: { $0.namespace == namespace && $0.object == table.name && $0.index == column }) else {
            return nil
        }
        return DataEnumSelection(grid: grid, revision: revision, picker: picker, column: column, item: item, uses: uses)
    }

    @discardableResult
    func showEnumUse(_ index: Int, in selection: DataEnumSelection) -> Bool {
        guard selection.uses.indices.contains(index), !busy, page == .structure, pickerID == selection.picker,
              currentNavigation(grid: selection.grid, revision: selection.revision), currentStructure != nil,
              selected?.kind == .postgres, failures[selectedID] == nil else { return false }
        let use = selection.uses[index]
        guard let table = catalogTable(namespace: use.namespace, name: use.object, in: browserNamespaces),
              table.columns.indices.contains(use.index),
              table.columns[use.index].name.utf8.elementsEqual(use.column.utf8),
              DataEnumCatalog(browserNamespaces).resolve(table.columns[use.index].type, in: use.namespace) == selection.item
        else { return false }
        switchTable(to: table, in: use.namespace)
        readStructure(table, destination: .structure, target: .columns, column: use.index)
        return true
    }

    var browserNamespaces: [BNDataNamespace] {
        guard let schema else { return [] }
        switch selected?.kind {
        case .postgres:
            return schema.namespaces.filter {
                !["pg_catalog", "information_schema", "pg_toast"].contains($0.name)
                    && !$0.name.hasPrefix("pg_temp_") && !$0.name.hasPrefix("pg_toast_temp_")
            }
        case .sqlite:
            return schema.namespaces.filter { $0.name == "main" }.map { namespace in
                var result = namespace
                result.objects.removeAll { $0.name.lowercased().hasPrefix("sqlite_") }
                return result
            }
        default: return []
        }
    }

    func hasNoPrimaryKey(_ table: BNDataObject, in namespace: String) -> Bool {
        guard table.kind == .table, !table.columns.isEmpty, schema?.cut == false,
              table.columns.allSatisfy({ !$0.name.isEmpty && $0.keyPosition == 0 }),
              Set(table.columns.map(\.name)).count == table.columns.count,
              currentNavigation(grid: gridID, revision: structureID),
              catalogTable(namespace: namespace, name: table.name, in: browserNamespaces) == table else { return false }
        if self.namespace == namespace, let details = currentStructure, details.object == table {
            return details.primaryKeyName.isEmpty && !details.indexes.contains(where: \.primary)
        }
        return true
    }

    func catalogTable(namespace: String, name: String, in namespaces: [BNDataNamespace]) -> BNDataObject? {
        guard !namespace.isEmpty, !name.isEmpty, !namespace.utf8.contains(0), !name.utf8.contains(0),
              namespaces.count(where: { $0.name == namespace }) == 1,
              let space = namespaces.first(where: { $0.name.utf8.elementsEqual(namespace.utf8) }),
              space.objects.count(where: { $0.name == name }) == 1 else { return nil }
        return space.objects.first(where: { $0.name.utf8.elementsEqual(name.utf8) })
    }

    private func resolveTable(namespace: String, name: String, in catalog: [BNDataNamespace]? = nil) -> BNDataObject? {
        guard let table = catalogTable(namespace: namespace, name: name, in: catalog ?? browserNamespaces) else {
            error = "No table \(namespace).\(name). Refresh the schema."
            return nil
        }
        return table
    }

    private func invalidateStructure() {
        tableInCurrentSchema = false
        previousTable = nil
        rowColumns = nil
        if exactCount != nil { exactCount = nil }
        if structure == nil { resetStructureTarget() } else { structure = nil }
    }

    private func resetStructureTarget() {
        retireFullCell()
        if counting || requestedSort != nil || consoleRun != nil { stop() }
        structureCode.cancel()
        pickerID = UUID()
        readingStructure = nil
        structureID = UUID()
        if structureTarget != nil { structureTarget = nil }
    }

    func showStructure(namespace: String, name: String, part: DataStructureSection, revision: UUID) {
        guard browsing, selected != nil, revision == structureID,
              let table = resolveTable(namespace: namespace, name: name) else { return }
        switchTable(to: table, in: namespace)
        readStructure(table, destination: .structure, target: part)
    }

    func show(_ next: DataPage) {
        show(next, reveal: nil)
    }

    private func show(_ next: DataPage, reveal: DataColumnReveal?) {
        guard page != next || readingStructure != nil else { return }
        if next == .structure || next == .sql {
            // An already selected object can still explain why its definition is unavailable on an unknown server.
            guard browsing, selected != nil, let object,
                  resolveTable(namespace: namespace, name: object.name, in: schema?.namespaces) == object else { return }
            readStructure(object, destination: next, target: nil)
            return
        }
        stop()
        error = nil
        page = next
        if next == .rows {
            if rows == nil { readRows(reveal: reveal) }
            else if rowColumns != nil { columnReveal = reveal }
        }
    }

    private func readStructure(_ table: BNDataObject, destination: DataPage, target: DataStructureSection?, column: Int? = nil) {
        let jump = target.map { StructureTarget(part: $0, column: column) }
        // A switch during a read changes its destination, never the request.
        if let pending = readingStructure {
            readingStructure = (destination, jump ?? pending.target)
            return
        }
        if currentStructure?.object == table {
            if busy { stop() }
            error = nil
            page = destination
            if let jump { structureTarget = jump }
            return
        }
        if destination == .structure { page = .structure }
        let origin = page
        let source = structureID
        let read = BNReadDataStructure.with {
            $0.workspaceID = workspaceID
            $0.connectionID = selectedID
            $0.namespace = namespace
            $0.name = table.name
        }
        ask(.readDataStructure(read)) { model, answer in
            guard model.structureID == source, model.browsing, model.page == origin,
                  let pending = model.readingStructure else { return }
            guard case .dataStructure(let details) = answer, details.hasObject,
                  details.object.name.utf8.elementsEqual(table.name.utf8), details.object == table else {
                throw DataModel.unexpected
            }
            model.structure = details
            model.page = pending.page
            if let target = pending.target { model.structureTarget = target }
        }
        readingStructure = (destination, jump)
    }

    func sort(_ column: String) {
        let current = requestedSort ?? (column: sortColumn, descending: descending, offset: 0)
        let same = current.column.utf8.elementsEqual(column.utf8)
        readRows(sort: same && current.descending ? "" : column, descending: same && !current.descending)
    }

    func apply(_ filters: [BNDataFilter]) {
        guard !busy, currentNavigation(grid: gridID, revision: structureID),
              !relatedFilter || filters.isEmpty else { return }
        readRows(filters: filters)
    }

    var filterSource: DataRowFilterSource {
        DataRowFilterSource(grid: gridID, schema: structureID, panel: filterPanelID, request: pickerID,
                            row: rowIndex, column: columnIndex, selection: selectedRows)
    }

    func acceptsFilters(from source: DataRowFilterSource, related: Bool = false) -> Bool {
        guard filterOpen, !busy, page == .rows, relatedFilter == related, source == filterSource,
              currentNavigation(grid: source.grid, revision: source.schema), failures[selectedID] == nil,
              let object, catalogTable(namespace: namespace, name: object.name, in: browserNamespaces) == object
        else { return false }
        return true
    }

    func apply(_ filters: [BNDataFilter], from source: DataRowFilterSource, accepted: @escaping @MainActor () -> Void) {
        guard acceptsFilters(from: source), let columns = object?.columns, filters.count <= Limits.dataFiltersMax,
              filters.allSatisfy({ condition in
                  DataRowFilter.operators.contains(condition.op) && !condition.column.isEmpty &&
                  columns.count(where: { $0.name == condition.column }) == 1 &&
                  columns.contains(where: { $0.name.utf8.elementsEqual(condition.column.utf8) }) &&
                  condition.value.utf8.count <= Limits.dataFilterValueMaxBytes && !condition.value.utf8.contains(0)
              }) else { return }
        readRows(filters: filters, accepted: accepted)
    }

    func more() {
        guard !busy, rows?.more == true, let amount = rows?.rows.count, amount > 0 else { return }
        readRows(offset: UInt64(amount))
    }

    /// Only the returned page knows if more rows follow. Even a short page can hit the byte limit.
    var rowProgress: String? {
        guard page == .rows, tableInCurrentSchema, currentNavigation(grid: gridID, revision: structureID),
              connectionState(selectedID) == .open, let rows, !rows.hasError, !rows.rows.isEmpty
        else { return nil }
        let count = rows.rows.count
        let noun = filters.isEmpty ? "row" : "matching row"
        let loaded = "\(count.formatted()) \(noun)\(count == 1 ? "" : "s") loaded"
        if rows.more, requestedSort?.offset == UInt64(count) { return loaded + " · Reading the next page…" }
        guard requestedSort == nil, error == nil, !cut, schema?.cut == false,
              rowColumns?.isEmpty == false, rows.notice.isEmpty else { return loaded }
        return loaded + (rows.more ? " · More available" : " · End of results")
    }

    var keySelection: DataKeySelection? {
        object?.kind == .table ? inspectedSelection : nil
    }

    private var inspectedSelection: DataKeySelection? {
        guard !busy, page == .rows, tableInCurrentSchema, !cut, schema?.cut == false,
              currentNavigation(grid: gridID, revision: structureID), connectionState(selectedID) == .open,
              object != nil, let rows, !rows.hasError, let rowColumns,
              let i = rowIndex, let j = columnIndex, rows.rows.indices.contains(i), rowColumns.indices.contains(j),
              selectedRows == IndexSet(integer: i),
              rows.rows[i].cells.count == rowColumns.count else { return nil }
        return .init(grid: gridID, revision: structureID, row: i, column: j)
    }

    func loadForeignKeys(_ selection: DataKeySelection) {
        guard selection == keySelection, currentStructure == nil, let object else { return }
        readStructure(object, destination: .rows, target: nil)
    }

    func followForeignKey(_ key: BNDataForeignKey, from selection: DataKeySelection) {
        guard selection == keySelection, outgoingKeys(from: selection).contains(key),
              let (target, conditions) = relatedTarget(key, from: selection) else { return }
        // A self-reference also needs its own filters and a way back.
        switchTable(to: target, in: key.toNamespace, replacingFilters: true)
        filters = conditions
        relatedFilter = true
        readRows()
    }

    private func readRows(sort: String? = nil, descending: Bool? = nil, filters: [BNDataFilter]? = nil, offset: UInt64 = 0,
                          accepted: (@MainActor () -> Void)? = nil, reveal: DataColumnReveal? = nil) {
        guard page == .rows, let object else { return }
        if relatedFilter {
            guard tableInCurrentSchema, currentNavigation(grid: gridID, revision: structureID),
                  connectionState(selectedID) == .open else { return }
        }
        let read = BNReadDataRows.with {
            $0.workspaceID = workspaceID
            $0.connectionID = selectedID
            $0.runID = UUID().uuidString.lowercased()
            $0.namespace = namespace
            $0.name = object.name
            $0.sortColumn = sort ?? sortColumn
            $0.descending = descending ?? self.descending
            $0.filters = filters ?? self.filters
            $0.offset = offset
        }
        let destination = gridID, revision = structureID
        ask(.readDataRows(read), run: read.runID) { model, answer in
            guard case .dataResult(var page) = answer else { throw DataModel.unexpected }
            let current = reveal != nil && model.page == .rows && model.connectionState(model.selectedID) == .open
                && model.currentNavigation(grid: destination, revision: revision)
            if offset > 0, let previous = model.rows {
                guard previous.columns == page.columns else {
                    model.error = "The columns changed. Open the table again."
                    return
                }
                page.rows = previous.rows + page.rows
            } else {
                model.sortColumn = read.sortColumn
                model.descending = read.descending
                model.filters = read.filters
            }
            model.rows = page
            // rowColumns exists only when every result column matches the catalog in order.
            if current, model.rowColumns != nil { model.columnReveal = reveal }
            accepted?()
        }
    }

    var canCountStructure: Bool {
        guard page == .structure, browsing, !hostID.isEmpty, !workspaceID.isEmpty, !selectedID.isEmpty,
              !cut, schema?.cut == false, let source = selected, let table = currentStructure,
              source.kind == .postgres || source.kind == .sqlite,
              currentDiscovery || connectionState(selectedID) == .open else { return false }
        return table.object.kind == .table || (table.object.kind == .materializedView && source.kind == .postgres)
    }

    func requestCount() {
        guard !busy, browsing, let object, page == .rows || canCountStructure else { return }
        if page == .structure {
            guard !namespace.isEmpty, !object.name.isEmpty, !namespace.utf8.contains(0), !object.name.utf8.contains(0),
                  connections.filter({ $0.connectionID == selectedID }).count == 1,
                  resolveTable(namespace: namespace, name: object.name) == object else { return }
        }
        query(Connection.dataCountSQL(namespace: namespace, name: object.name), isCount: true)
    }

    // SQLite IDs hash a relative filename. The same filename can name different databases.
    private var historyKey: String {
        selected?.kind == .sqlite ? "\(selectedID)/\(workspaceID)" : selectedID
    }

    var historyEntries: [DataHistory.Entry] {
        history.recent(host: hostID, connection: historyKey)
    }

    var statements: [String] {
        history.statements(host: hostID, connection: historyKey)
    }

    func run(_ statement: String, source: DataStatement? = nil) {
        guard browsing, page == .console, !busy else { return }
        consoleStatement = nil
        guard statement.utf8.count < Limits.maxMessageFrame else {
            error = "The selection is too large to send."
            return
        }
        let trimmed = statement.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard trimmed.utf8.count <= Limits.dataSqlMaxBytes else {
            error = "SQL must be at most \(Limits.dataSqlMaxBytes) bytes after trimming."
            return
        }
        guard !statement.utf8.contains(0) else {
            error = "SQL cannot contain a NUL character."
            return
        }
        let submitted = source.flatMap { $0.sql.utf8.elementsEqual(statement.utf8) ? $0 : nil }
        query(statement, isCount: false, source: submitted)
    }

    func explain(_ request: DataExplainRequest) {
        guard !busy, request.matches(self), request.revision == exportID else { return }
        // A stopped analysis needs a fresh confirmation. It is never a
        // repeatable statement or an attachable result.
        query(request.sql, isCount: false, explain: request)
    }

    private func query(_ statement: String, isCount: Bool, source: DataStatement? = nil, explain: DataExplainRequest? = nil) {
        let query = BNRunDataQuery.with {
            $0.workspaceID = workspaceID
            $0.connectionID = selectedID
            $0.runID = UUID().uuidString.lowercased()
            $0.sql = statement
        }
        let submission = isCount ? nil : DataHistory.Run(id: query.runID, explain: explain != nil)
        if let submission {
            // A padded selection can fit the trimmed SQL limit but exceed a message frame.
            if statement.utf8.count > Limits.dataSqlMaxBytes {
                var message = BNClientMessage()
                message.command.commandID = BastionID.make()
                message.command.runDataQuery = query
                do {
                    _ = try FrameCodec.encode(message)
                } catch {
                    self.error = "Could not send this selection: \(error.localizedDescription)"
                    return
                }
            }
            history.record(explain?.statement.sql ?? statement, host: hostID, connection: historyKey, run: submission)
        }
        let queriedSchema = structureID
        ask(.runDataQuery(query), run: query.runID, explain: explain) { model, answer in
            guard case .dataResult(var result) = answer else { throw DataModel.unexpected }
            if isCount {
                guard !result.more, result.columns.count == 1, result.rows.count == 1, let row = result.rows.first,
                      row.cells.count == 1, let value = row.cells.first, !value.isNull, !value.cut,
                      let total = UInt64(value.text), String(total) == value.text else {
                    model.error = "The count did not return a complete number."
                    return
                }
                model.exactCount = (value.text, result.elapsedMs)
            } else if let explain, result.hasError {
                let offset = UInt32(DataExplainRequest.prefix.unicodeScalars.count)
                result.error.position = result.error.position > offset ? result.error.position - offset : 0
                model.consoleStatement = explain.statement
                model.console = result
            } else {
                let plan = explain != nil || result.tag.split(separator: " ").first == "EXPLAIN"
                    || (result.columns.count == 1 && result.columns.first?.name == "QUERY PLAN")
                model.consoleStatement = plan ? nil : source
                model.console = result
                if plan && !result.hasError { model.consolePlan = DataExplainPlan(result) }
            }
            if let submission {
                // SQL errors, notices and command tags can all contain user text.
                let facts = result.consoleFacts.joined(separator: "  ·  ")
                submission.outcome = result.hasError ? .queryError(facts) : .completed(facts)
                if result.hasError { model.errorSchemaID = queriedSchema }
            }
        }
        if let submission { consoleRun = DataConsoleRun(history: submission, statement: source) }
    }

    var cell: BNDataCell? {
        guard let rowIndex, let columnIndex, let rows, rows.rows.indices.contains(rowIndex),
              rows.rows[rowIndex].cells.indices.contains(columnIndex) else { return nil }
        return expandedCell ?? rows.rows[rowIndex].cells[columnIndex]
    }

    private func clearSelection() {
        tableInCurrentSchema = false
        previousTable = nil
        rowColumns = nil
        if exactCount != nil { exactCount = nil }
        resetStructureTarget()
        clearCells()
    }

    private func clearCells() {
        retireFullCell()
        gridID = UUID()
        exportID = UUID()
        if rowIndex != nil { rowIndex = nil }
        if columnIndex != nil { columnIndex = nil }
        if !selectedRows.isEmpty { selectedRows.removeAll() }
    }

    func selectCell(row: Int, column: Int) {
        selectCell(row: row, column: column, mode: .single)
    }

    let inspectorMoves = PassthroughSubject<DataKeySelection, Never>()
    private var inspectorVisit = UUID()
    weak var imageControl: DataGridImage?

    var inspectedImage: DataGridImage.Selection? {
        guard let selection = inspectedSelection, error == nil, let cell, let rows,
              let kind = selected?.kind, kind == .postgres || kind == .sqlite else { return nil }
        let column = rows.columns[selection.column]
        guard !["json", "jsonb"].contains(column.type.lowercased()) else { return nil }
        let source = DataImage.Source.cell(cell, column, expanded: expandedCell != nil)
        guard source.candidate, source.completeCell else { return nil }
        return .init(cell: selection, visit: inspectorVisit, source: source)
    }

    var documentSource: DataJSONShape.Source? {
        guard let discoveryID, !busy, page == .rows, tableInCurrentSchema, !cut, schema?.cut == false,
              currentNavigation(grid: gridID, revision: structureID), connectionState(selectedID) == .open,
              let kind = selected?.kind, kind == .postgres || kind == .sqlite,
              let rows, !rows.hasError, error == nil, let rowColumns, let i = rowIndex, let j = columnIndex,
              rows.rows.indices.contains(i), rowColumns.indices.contains(j), rows.rows[i].cells.count == rowColumns.count,
              selectedRows == IndexSet(integer: i), ["json", "jsonb"].contains(rowColumns[j].type.lowercased()),
              !DataExport.isPrivate(rows.columns[j]), !ToolCallText.sensitive(rowColumns[j].name)
        else { return nil }
        return .init(owner: ObjectIdentifier(self), discovery: discoveryID, visit: inspectorVisit, grid: filterSource,
                     column: j, filtered: !filters.isEmpty, more: rows.more)
    }

    func canStepInspector(to row: Int, from source: DataRowFilterSource) -> Bool {
        guard !busy, page == .rows, object != nil, source == filterSource,
              currentNavigation(grid: source.grid, revision: source.schema),
              let rows, !rows.hasError, let i = source.row, let j = source.column,
              rows.rows.indices.contains(i), rows.columns.indices.contains(j),
              rows.rows[i].cells.indices.contains(j), rows.rows.indices.contains(row),
              rows.rows[row].cells.indices.contains(j) else { return false }
        return row == i - 1 || row == i + 1
    }

    func stepInspector(to row: Int, from source: DataRowFilterSource) {
        guard canStepInspector(to: row, from: source), let column = source.column else { return }
        moveInspector(to: row, column: column, from: source)
    }

    // A return to the same cell can restore every coordinate of the old source.
    var inspectorFieldVisit: UUID? {
        guard error == nil, inspectedSelection != nil else { return nil }
        return inspectorVisit
    }

    func inspectField(_ column: Int, from source: DataRowFilterSource, visit: UUID) {
        guard visit == inspectorFieldVisit, source == filterSource, let row = source.row,
              let rows, rows.columns.indices.contains(column) else { return }
        moveInspector(to: row, column: column, from: source)
    }

    func inspectDocument(_ row: Int, in report: DataJSONShape.Report) async throws {
        guard report.shape.documents.contains(row), try await report.current(self), report.source == documentSource,
              !Task.isCancelled else { throw DataJSONShape.Failure.changed }
        moveInspector(to: row, column: report.source.column, from: report.source.grid)
    }

    private func moveInspector(to row: Int, column: Int, from source: DataRowFilterSource) {
        selectCell(row: row, column: column)
        inspectorMoves.send(.init(grid: source.grid, revision: source.schema, row: row, column: column))
    }

    func selectCell(row: Int, column: Int, mode: DataGridChoice) {
        guard let rows, rows.rows.indices.contains(row), rows.columns.indices.contains(column),
              rows.rows[row].cells.indices.contains(column) else { return }
        retireFullCell()
        switch mode {
        case .range:
            let anchor = rowIndex.flatMap { rows.rows.indices.contains($0) ? $0 : nil } ?? row
            selectedRows = IndexSet((min(anchor, row)...max(anchor, row)).filter { !rows.rows[$0].cells.isEmpty })
        case .toggle:
            if selectedRows.contains(row) { selectedRows.remove(row) } else { selectedRows.insert(row) }
        case .single:
            selectedRows = IndexSet(integer: row)
        }
        rowIndex = row
        columnIndex = column
    }

    private var cellPresentation: UUID?

    func dismissFullCell(_ presentation: UUID) {
        if cellPresentation == presentation { retireFullCell() }
    }

    private func retireFullCell() {
        if readingCell { stop() }
        cellPresentation = nil
        inspectorVisit = UUID()
        if expandedCell != nil { expandedCell = nil }
    }

    struct FullCell: Equatable {
        fileprivate let owner: ObjectIdentifier
        fileprivate let source: DataRowFilterSource
        fileprivate let visit: UUID
        fileprivate let link: ObjectIdentifier?
    }

    // rowColumns verifies unique names and byte-exact names and types in catalog order.
    // Key order can differ from display order, and a gap or duplicate is ambiguous.
    private var key: [String]? {
        guard cell?.cut == true, cell?.isNull == false, expandedCell == nil,
              let selection = inspectedSelection, let columns = rowColumns, let rows,
              let object, catalogTable(namespace: namespace, name: object.name, in: browserNamespaces) == object,
              !columns[selection.column].name.utf8.contains(0) else { return nil }
        let cells = rows.rows[selection.row].cells
        let keys = columns.indices.filter { columns[$0].keyPosition > 0 }.sorted {
            columns[$0].keyPosition < columns[$1].keyPosition
        }
        guard !keys.isEmpty else { return nil }
        var values: [String] = []
        for (offset, index) in keys.enumerated() {
            guard columns[index].keyPosition == offset + 1, !columns[index].name.utf8.contains(0),
                  !cells[index].cut, !cells[index].isNull, !cells[index].text.utf8.contains(0) else { return nil }
            values.append(cells[index].text)
        }
        return values
    }

    var fullCell: FullCell? {
        guard key != nil else { return nil }
        let link = cellConnection?()
        guard cellConnection == nil || link != nil else { return nil }
        return FullCell(owner: ObjectIdentifier(self), source: filterSource, visit: inspectorVisit,
                        link: link.map(ObjectIdentifier.init))
    }

    var canShowAll: Bool { fullCell != nil }

    func showAll() {
        if let fullCell { showAll(fullCell, presentation: nil) }
    }

    func showAll(_ target: FullCell, presentation: UUID?) {
        guard fullCell == target, let key, let object, let columnIndex, let rows else { return }
        let link = cellConnection?()
        guard link.map(ObjectIdentifier.init) == target.link else { return }
        let column = rows.columns[columnIndex]
        let read = BNReadDataCell.with {
            $0.workspaceID = workspaceID
            $0.connectionID = selectedID
            $0.runID = UUID().uuidString.lowercased()
            $0.namespace = namespace
            $0.name = object.name
            $0.column = column.name
            $0.key = key
        }
        ask(.readDataCell(read), run: read.runID, cellLink: link) { model, answer in
            guard case .dataResult(let result) = answer, !result.more, result.rows.count <= 1,
                  result.columns.isEmpty || (result.columns.count == 1 &&
                      result.columns[0].name.utf8.elementsEqual(column.name.utf8) &&
                      result.columns[0].type.utf8.elementsEqual(column.type.utf8)) else { throw DataModel.unexpected }
            guard let row = result.rows.first else {
                model.error = "This row is no longer available."
                return
            }
            guard row.cells.count == 1, let value = row.cells.first,
                  !value.isNull || (value.text.isEmpty && !value.cut) else { throw DataModel.unexpected }
            model.expandedCell = value
        }
        cellPresentation = presentation
    }

    func stopConsole(_ id: String) {
        guard browsing, page == .console, let run = consoleRun, run.id == id, runID == id else { return }
        let elapsed = run.started.duration(to: .now)
        stop()
        error = nil
        stoppedQuery = .init(run: run, elapsed: elapsed)
    }

    /// The host cancels by run ID. A reply can still arrive after Stop, including after another run has started.
    func stop() {
        ticket += 1
        openingID = nil
        readingStructure = nil
        consoleRun?.history.outcome = .stopped
        consoleRun = nil
        stoppedQuery = nil
        // Cancelling the waiter also drops a queued command before a reconnect can replay it.
        pending?.cancel()
        pending = nil
        requestedSort = nil
        counting = false
        busy = false
        discovering = false
        readingCell = false
        guard let id = runID else { return }
        runID = nil
        if page == .console {
            error = console == nil ? "Stopped waiting for the query." : "Stopped waiting. Showing the previous result."
        } else if page == .rows && rows == nil && object != nil {
            error = "Loading stopped. Select the table again to reload."
        }
        let current = ticket
        Task { [weak self, request] in
            let status: DataConsoleRun.Stop.Status
            do {
                guard case .done = try await request(.stopDataRun(.with { $0.runID = id })) else {
                    throw DataModel.unexpected
                }
                status = .requested
            } catch {
                NSLog("Bastion: could not stop the database run (%@)", String(describing: type(of: error)))
                status = .failed(AppModel.text(of: error))
            }
            guard let self, ticket == current, stoppedQuery?.run.id == id else { return }
            stoppedQuery?.status = status
        }
    }

    private func ask(_ body: BNCommand.OneOf_Body, run: String? = nil, explain: DataExplainRequest? = nil, cellLink: Connection? = nil,
                     receive: @escaping @MainActor (DataModel, BNCommandResult.OneOf_Result) throws -> Void) {
        stop()
        if case .listDataConnections = body { discovering = true }
        if case .readDataSchema(let read) = body {
            openingID = read.connectionID
            repeatedFailureID = nil
        }
        if case .runDataQuery = body, page == .rows || page == .structure { counting = true }
        if case .readDataCell = body { readingCell = true }
        if case .readDataRows(let page) = body { requestedSort = (page.sortColumn, page.descending, page.offset) }
        let protectedRead = relatedFilter && requestedSort != nil
        runID = run
        busy = true
        error = nil
        let current = ticket
        pending = Task { [weak self, request] in
            guard self?.ticket == current else { return }
            do {
                let answer: BNCommandResult.OneOf_Result
                if let cellLink, case .readDataCell(let read) = body {
                    let generation = await cellLink.chatActionGeneration
                    guard self?.ticket == current else { return }
                    guard let generation, self?.cellConnection?() === cellLink else { self?.stop(); return }
                    answer = .dataResult(try await cellLink.readDataCell(read, generation: generation))
                    guard self?.ticket == current else { return }
                    guard self?.cellConnection?() === cellLink else { self?.stop(); return }
                } else if let explain {
                    guard self.map(explain.matches) == true, case .runDataQuery(let query) = body else {
                        throw DataExplainRequest.changed
                    }
                    let result = try await explain.link.runDataQuery(query, generation: explain.generation)
                    guard self.map(explain.matches) == true else { throw DataExplainRequest.changed }
                    answer = .dataResult(result)
                } else {
                    answer = try await request(body)
                }
                guard let self, ticket == current else { return }
                if case .dataResult(let result) = answer, result.hasError, page != .console {
                    // A database error can include the literal used to filter the referenced row.
                    self.error = protectedRead ? "The database rejected the foreign key filter." : result.error.message
                } else {
                    try receive(self, answer)
                }
            } catch {
                guard let self, ticket == current else { return }
                if let cellLink, cellConnection?() !== cellLink { stop(); return }
                consoleRun?.history.outcome = .requestFailed
                let message = page == .console && error is ConnectionError ? AppModel.text(of: error)
                    : (error as? CommandError)?.message ?? error.localizedDescription
                if protectedRead {
                    let cause = (error as? CommandError).map { String(describing: $0.code) } ?? String(describing: type(of: error))
                    self.error = "Unable to load the referenced row (\(cause))."
                } else {
                    self.error = message
                }
                if case .readDataSchema(let read) = body {
                    let code = (error as? CommandError)?.code
                    if code == .toolFailed || code == .notFound { unavailable.insert(read.connectionID) }
                    else { unavailable.remove(read.connectionID) }
                    if failures[read.connectionID]?.utf8.elementsEqual(message.utf8) == true {
                        repeatedFailureID = read.connectionID
                    }
                    failures[read.connectionID] = message
                }
            }
            guard let self, ticket == current else { return }
            pending = nil
            openingID = nil
            readingStructure = nil
            requestedSort = nil
            counting = false
            consoleRun = nil
            runID = nil
            readingCell = false
            discovering = false
            busy = false
        }
    }
}
