import AppKit
import BastionKit
import SwiftUI

struct DataBrowserView: View {
    @ObservedObject var model: DataModel
    var windowButton: DataWindowButton?
    var settingsLink: DataConnectionLink?
    var settingsPage: DataConnectionSettings?
    var writeDefinition: @MainActor (String) -> Bool = { DataDefinition.copy($0, to: .general) }
    var openRedis: (@MainActor () -> Void)?
    var redis: RedisBrowserView?
    @State private var choosingTable = false
    @State private var focusTableSearch = false
    @State private var inspecting = false

    var body: some View {
        GeometryReader { box in
            if let redis {
                redis.id(ObjectIdentifier(redis.model))
            } else if model.browsing {
                browser(width: box.size.width)
            } else if let settingsPage {
                settingsPage
            } else {
                DataHomeView(model: model, windowButton: windowButton, settingsLink: settingsLink, openRedis: openRedis)
                    .id(ObjectIdentifier(model))
            }
        }
        .font(DataLook.ui()).foregroundStyle(DataLook.text)
        .buttonStyle(.plain)
        .background(DataLook.work)
        .environment(\.colorScheme, AgentsMetrics.isLight(Theme.style) ? .light : .dark)
        .dataProductionFrame(model.browsing ? model.selected?.tag : nil, cornerRadius: CGFloat(Theme.style.panelRadius))
        .onChange(of: model.gridID) { inspecting = false }
    }

    private func browser(width: CGFloat) -> some View {
        let minimumWidth: CGFloat = 580
        let sidebar = width >= 1200 || (model.object == nil && model.page == .rows && width >= minimumWidth)
        let inspector = width >= 740
        let inspectorVisible = inspector && model.page == .rows && model.object != nil
        let available = width - (sidebar ? DataLook.sidebar : 0) - (inspectorVisible ? DataLook.inspector(width) : 0)
        return HStack(spacing: 0) {
            if sidebar {
                DataSidebar(model: model, focusSearch: $focusTableSearch) {}
                    .id(model.selectedID).frame(width: DataLook.sidebar)
                DataLook.line.frame(width: 1)
            }
            VStack(spacing: 0) {
                header(sidebar: sidebar, inspector: inspector, compact: !inspector || available < minimumWidth)
                if let error = model.error {
                    Text(verbatim: error).foregroundStyle(DataLook.mute).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.bottom, 10)
                }
                switch model.page {
                case .console:
                    DataConsoleView(model: model)
                case .structure:
                    DataStructureView(model: model, writeDefinition: writeDefinition)
                case .sql:
                    DataSQLPage(model: model, writeDefinition: writeDefinition)
                case .rows:
                    if let object = model.object {
                        if !sidebar, let source = model.tableTabSource {
                            DataTableTabs(model: model, source: source) {
                                focusTableSearch = true
                                choosingTable = true
                            }
                        }
                        DataRowsView(model: model, inspecting: inspector ? nil : $inspecting)
                            .id([model.selectedID, model.namespace, object.name])
                    } else {
                        Text("Select a table").foregroundStyle(DataLook.mute)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            if inspectorVisible {
                DataLook.line.frame(width: 1)
                DataCellInspector(model: model, wide: true).frame(width: DataLook.inspector(width))
                    .onAppear { inspecting = false }
            }
        }
        .accessibilityIdentifier("data.browser")
    }

    private func header(sidebar: Bool, inspector: Bool, compact: Bool) -> some View {
        let layout = compact ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 10))
        let summary = model.page == .rows ? model.object : nil
        return layout {
            VStack(alignment: .leading, spacing: 0) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        windowButton
                        tablePath(sidebar: sidebar)
                        if model.page != .rows {
                            Text(verbatim: pageTitle)
                                .font(DataLook.ui(14.5, .semibold)).lineLimit(1)
                        }
                        if model.busy { ProgressView().controlSize(.small) }
                    }
                }
                .frame(height: summary == nil ? DataLook.header : DataLook.row)
                if let summary {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) { DataTableSummary(model: model, object: summary) }
                    }
                    .frame(height: DataLook.row)
                }
            }
            .padding(.vertical, summary == nil ? 0 : 4)
            headerActions(inspector: inspector)
        }
        .padding(.leading, 16).padding(.trailing, 12)
    }

    @ViewBuilder
    private func tablePath(sidebar: Bool) -> some View {
        let grid = model.gridID
        let revision = model.structureID
        if let previous = model.previousTable, model.page != .console {
            let destination = "\(previous.namespace).\(previous.name)"
            Button {
                model.backToTable(grid: grid, revision: revision)
            } label: {
                Image(systemName: "chevron.left").frame(width: DataLook.row, height: DataLook.row)
                    .contentShape(Rectangle())
            }
            .disabled(model.busy)
            .help("Back to \(destination)").accessibilityLabel("Back").accessibilityValue(Text(verbatim: destination))
            .accessibilityIdentifier("data.table.back")
        }
        let path = [model.selected?.name, model.namespace, model.object?.name]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " / ")
        Button {
            guard model.currentTablePicker(grid: grid, revision: revision) else { return }
            focusTableSearch = true
            if !sidebar { choosingTable = true }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: sidebar ? "magnifyingglass" : "sidebar.left").foregroundStyle(DataLook.mute)
                Text(verbatim: path).font(DataLook.ui(14.5, .semibold)).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 9)).foregroundStyle(DataLook.mute)
            }
            .frame(height: DataLook.row).contentShape(Rectangle())
        }
        .help("Find a table or view").accessibilityLabel("Connections and tables")
        .accessibilityValue(Text(verbatim: path)).accessibilityIdentifier("data.table.search")
        .popover(isPresented: $choosingTable) {
            DataBrowserPopover(model: model, presented: $choosingTable, panel: .tables($focusTableSearch))
        }
    }

    private func headerActions(inspector: Bool) -> some View {
        HStack(spacing: 10) {
            if model.page == .rows && model.object != nil {
                Button { model.filterOpen.toggle() } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "line.3.horizontal.decrease")
                        if !model.filters.isEmpty { Text("\(model.filters.count)") }
                    }
                    .padding(.horizontal, 8).frame(height: 28)
                    .foregroundStyle(model.filterOpen ? DataLook.text : DataLook.mute)
                    .background(model.filterOpen ? DataLook.selected : .clear, in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(Rectangle())
                }
                .keyboardShortcut("f", modifiers: .command).help("Filter rows")
                .accessibilityLabel("Filter rows").accessibilityIdentifier("data.filter")
                if !inspector {
                    Button { inspecting.toggle() } label: { Image(systemName: "sidebar.right") }
                        .accessibilityLabel("Inspect cell")
                        .popover(isPresented: $inspecting) {
                            DataBrowserPopover(model: model, presented: $inspecting, panel: .cell)
                        }
                }
            }
            if !inspector { Spacer(minLength: 0) }
            HStack(spacing: 0) {
                DataSegment(title: "Rows", selected: model.page == .rows) { model.show(.rows) }
                DataSegment(title: "Structure", selected: model.page == .structure) { model.show(.structure) }
                    .disabled(model.object == nil)
                DataSegment(title: "SQL", selected: model.page == .sql) { [source = model.structureID] in
                    if model.structureID == source { model.show(.sql) }
                }
                .disabled(model.object == nil || model.selected == nil)
                .help("Read the SQL definition")
                .accessibilityIdentifier("data.sql")
                DataSegment(title: "Console", selected: model.page == .console) { model.show(.console) }
            }
            .padding(2).background(DataLook.wash, in: RoundedRectangle(cornerRadius: 8))
        }
        .frame(height: DataLook.header)
    }

    private var pageTitle: String {
        switch model.page {
        case .rows: model.object?.name ?? model.selected?.name ?? ""
        case .structure: "Table structure"
        case .sql: "SQL definition"
        case .console: "SQL console"
        }
    }
}

/// Popovers can cover the tab's warning. Observe the same connection while a panel is open.
struct DataBrowserPopover: View {
    enum Panel {
        case tables(Binding<Bool>)
        case cell
    }

    @ObservedObject var model: DataModel
    @Binding var presented: Bool
    let panel: Panel

    var body: some View {
        Group {
            switch panel {
            case .tables(let search):
                DataSidebar(model: model, focusSearch: search, presented: $presented) { presented = false }
                    .frame(width: DataLook.sidebar, height: 440)
            case .cell:
                DataCellInspector(model: model).frame(width: 300, height: 440)
                    .onExitCommand { presented = false }
            }
        }
        .dataProductionFrame(model.browsing ? model.selected?.tag : nil, cornerRadius: CGFloat(Theme.style.panelRadius))
    }
}

private struct DataSidebar: View {
    @ObservedObject var model: DataModel
    @Binding var focusSearch: Bool
    var presented: Binding<Bool> = .constant(true)
    let close: () -> Void
    @State private var visit = UUID()
    @State private var search = ""
    @State private var expanded: Set<[String]> = []
    @State private var collapsed: Set<[String]> = []
    @State private var hover: [String]?

    var body: some View {
        VStack(spacing: 8) {
            if let current = model.selected {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) {
                        Text(verbatim: current.name).font(DataLook.ui(13.5, .medium))
                        DataTagMark(tag: current.tag).fixedSize()
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.down").font(.system(size: 9)).foregroundStyle(DataLook.mute)
                    }
                    DataSourceLabel(connection: current)
                }
                .lineLimit(1).padding(.horizontal, 10).frame(height: 56)
                .accessibilityHidden(true)
                .overlay {
                    DataConnectionPicker(model: model, close: close).id(model.pickerID)
                }
            }
            DataSearchField(prompt: "Filter by name…", text: $search, focusRequest: $focusSearch)
                .accessibilityIdentifier("data.table.filter")
                .onSubmit { [pick] in
                    guard !model.busy, let target = firstDisplayed else { return }
                    pick(target.namespace, target.name)
                }
                .onExitCommand { if search.isEmpty { close() } else { search = "" } }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if let schema = model.schema {
                        let namespaces = model.browserNamespaces
                        ForEach(namespaces, id: \.name) { namespace in
                            group(namespace, first: namespace.name == namespaces.first?.name)
                        }
                        if schema.cut {
                            Text("Some tables aren’t shown.").foregroundStyle(DataLook.mute).padding(8)
                        }
                    }
                }
            }
        }
        .padding([.top, .horizontal], 8)
        .onDisappear { visit = UUID() }
    }

    // A retained click or Return belongs to the list that displayed its target.
    private var pick: (String, String) -> Void {
        let grid = model.gridID, revision = model.structureID
        return { [visit, search, expanded, collapsed] namespace, name in
            guard presented.wrappedValue, visit == self.visit, search.utf8.elementsEqual(self.search.utf8),
                  expanded == self.expanded, collapsed == self.collapsed else { return }
            if model.page == .structure {
                guard !model.busy, model.currentNavigation(grid: grid, revision: revision),
                      model.catalogTable(namespace: namespace, name: name, in: model.browserNamespaces) != nil else { return }
                model.showStructure(namespace: namespace, name: name, part: .columns, revision: revision)
                close()
            } else if model.showTable(namespace: namespace, name: name, grid: grid, revision: revision) {
                close()
            }
        }
    }

    private struct Listed {
        let open: Bool
        let tables: [BNDataObject]
        let views: [BNDataObject]
        let materialized: [BNDataObject]
        var count: Int { tables.count + views.count + materialized.count }
    }

    private func listed(_ namespace: BNDataNamespace, first: Bool) -> Listed {
        let name = namespace.name
        let objects = namespace.objects.filter { matches($0.name) || matches(name) }
        return Listed(
            open: isOpen([name], initial: name == model.namespace || name == "public" || (model.namespace.isEmpty && first)),
            tables: objects.filter { $0.kind == .table || $0.kind == .foreignTable },
            views: objects.filter { $0.kind == .view },
            materialized: objects.filter { $0.kind == .materializedView }
        )
    }

    private var firstDisplayed: (namespace: String, name: String)? {
        for (index, namespace) in model.browserNamespaces.enumerated() {
            let name = namespace.name
            let list = listed(namespace, first: index == 0)
            guard list.open else { continue }
            if let item = list.tables.first { return (name, item.name) }
            if isOpen([name, "Views"], initial: true), let item = list.views.first { return (name, item.name) }
            if isOpen([name, "Materialized views"], initial: true), let item = list.materialized.first {
                return (name, item.name)
            }
        }
        return nil
    }

    @ViewBuilder
    private func group(_ namespace: BNDataNamespace, first: Bool) -> some View {
        let name = namespace.name
        let list = listed(namespace, first: first)
        let enums = namespace.enums.filter { matches($0.name) || matches(name) }
        if search.isEmpty || list.count > 0 || !enums.isEmpty {
            branch(name, count: list.count, id: [name], open: list.open)
            if list.open {
                ForEach(list.tables, id: \.name) { object in
                    table(object, namespace: name, icon: "tablecells", level: 1)
                }
                views(list.views, in: name, title: "Views", icon: "eye")
                views(list.materialized, in: name, title: "Materialized views", icon: "square.3.layers.3d")
                if !enums.isEmpty {
                    let id = [name, "Enums"]
                    let show = isOpen(id)
                    branch("Enums", count: enums.count, id: id, open: show)
                    if show {
                        ForEach(enums, id: \.name) { item in
                            let path = id + [item.name]
                            let labels = isOpen(path)
                            branch(item.name, count: item.labels.count, id: path, open: labels)
                            if labels {
                                ForEach(item.labels, id: \.self) { label in
                                    Text(verbatim: label).font(DataLook.mono()).foregroundStyle(DataLook.soft)
                                        .padding(.leading, 56).frame(height: 24)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func views(_ objects: [BNDataObject], in namespace: String, title: String, icon: String) -> some View {
        if !objects.isEmpty {
            let id = [namespace, title]
            let show = isOpen(id, initial: true)
            branch(title, count: objects.count, id: id, open: show)
            if show {
                ForEach(objects, id: \.name) { object in
                    table(object, namespace: namespace, icon: icon, level: 2)
                }
            }
        }
    }

    private func matches(_ name: String) -> Bool { search.isEmpty || name.localizedCaseInsensitiveContains(search) }

    private func isOpen(_ id: [String], initial: Bool = false) -> Bool {
        !search.isEmpty || expanded.contains(id) || (initial && !collapsed.contains(id))
    }

    private func branch(_ name: String, count: Int, id: [String], open: Bool) -> some View {
        Button {
            if open { expanded.remove(id); collapsed.insert(id) }
            else { collapsed.remove(id); expanded.insert(id) }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: open ? "chevron.down" : "chevron.right").font(.system(size: 9)).frame(width: 12)
                Text(verbatim: name).lineLimit(1)
                Text("\(count)").monospacedDigit().foregroundStyle(DataLook.faint)
            }
            .foregroundStyle(DataLook.mute)
            .padding(.leading, 8 + CGFloat(id.count - 1) * 14)
            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading).contentShape(Rectangle())
        }
        .accessibilityValue(open ? "Expanded" : "Collapsed")
    }

    private func table(_ object: BNDataObject, namespace: String, icon: String, level: CGFloat) -> some View {
        let selected = model.namespace == namespace && object.name == model.object?.name
        let id = [namespace, object.name]
        let revision = model.structureID
        let grid = model.gridID
        return HStack(spacing: 0) {
            Button { [pick] in
                pick(namespace, object.name)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: icon).foregroundStyle(DataLook.mute).frame(width: 14)
                    Text(verbatim: object.name).font(DataLook.ui(13)).lineLimit(1)
                        .foregroundStyle(selected ? DataLook.text : DataLook.soft)
                    if model.hasNoPrimaryKey(object, in: namespace) {
                        Image(systemName: "lock").foregroundStyle(DataLook.mute)
                            .accessibilityLabel("No primary key").help("No primary key")
                    }
                    Spacer(minLength: 0)
                    Text(object.hasEstimate_p ? object.rowEstimate.formatted() : "—")
                        .font(DataLook.ui(12)).monospacedDigit().foregroundStyle(DataLook.mute).fixedSize()
                }
                .padding(.leading, 8 + level * 14).frame(height: 30)
                .contentShape(Rectangle())
            }
            .help(object.name)
            .accessibilityIdentifier("data.table.open")
            .accessibilityAddTraits(selected ? .isSelected : [])
            DataTableMenu(name: "\(namespace).\(object.name)") { part in
                guard model.currentNavigation(grid: grid, revision: revision) else { return }
                close()
                model.showStructure(namespace: namespace, name: object.name, part: part, revision: revision)
            }
            .id([revision, grid])
            .frame(width: DataLook.row, height: DataLook.row)
        }
        .background(selected ? DataLook.selected : hover == id ? DataLook.wash : .clear, in: RoundedRectangle(cornerRadius: 8))
        .onHover { hover = $0 ? id : nil }
    }
}

private struct DataTableMenu: NSViewRepresentable {
    let name: String
    let choose: (DataStructureSection) -> Void

    final class Button: NSPopUpButton {
        var choose: ((DataStructureSection) -> Void)?

        @objc func jump(_ item: NSMenuItem) {
            guard item.menu === menu, let window, !isHiddenOrHasHiddenAncestor, window.attachedSheet == nil,
                  (window.contentView as? DockRootView)?.hasSheet != true,
                  (window.windowController as? DockWindowController)?.palette.isOpen != true,
                  let part = item.representedObject as? DataStructureSection else { return }
            choose?(part)
        }
    }

    func makeNSView(context: Context) -> Button {
        let button = Button(frame: .zero, pullsDown: true)
        button.identifier = NSUserInterfaceItemIdentifier("data.structure.menu")
        button.isBordered = false
        button.controlSize = .small
        (button.cell as? NSPopUpButtonCell)?.arrowPosition = .noArrow
        button.setAccessibilityLabel("Structure sections for \(name)")
        button.toolTip = "Open \(name) at a section"
        button.choose = choose
        let menu = NSMenu()
        let head = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        head.image = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: nil)
        menu.addItem(head)
        menu.addItem(withTitle: "Open Structure at", action: nil, keyEquivalent: "")
        for part in DataStructureSection.allCases {
            let item = menu.addItem(withTitle: part.rawValue, action: #selector(Button.jump(_:)), keyEquivalent: "")
            item.target = button
            item.representedObject = part
        }
        button.menu = menu
        return button
    }

    func updateNSView(_ button: Button, context: Context) {
        button.contentTintColor = Theme.Color.mute
    }
}
