import AppKit
import BastionKit
import SwiftUI

struct DataBrowserView: View {
    @ObservedObject var model: DataModel
    var writeDefinition: @MainActor (String) -> Bool = { DataDefinition.copy($0, to: .general) }
    @State private var choosingTable = false
    @State private var inspecting = false

    var body: some View {
        GeometryReader { box in
            if model.browsing {
                browser(width: box.size.width)
            } else {
                DataHomeView(model: model).id(ObjectIdentifier(model))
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
        let sidebar = width >= 1200 || (model.object == nil && model.page == .rows && width >= 580)
        let inspector = width >= 740
        return HStack(spacing: 0) {
            if sidebar {
                DataSidebar(model: model) {}.id(model.selectedID).frame(width: DataLook.sidebar)
                DataLook.line.frame(width: 1)
            }
            VStack(spacing: 0) {
                header(sidebar: sidebar, inspector: inspector)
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
                        DataRowsView(model: model, inspecting: inspector ? nil : $inspecting)
                            .id([model.selectedID, model.namespace, object.name])
                    } else {
                        Text("Select a table").foregroundStyle(DataLook.mute)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            if inspector && model.page == .rows && model.object != nil {
                DataLook.line.frame(width: 1)
                DataCellInspector(model: model).frame(width: DataLook.inspector(width))
                    .onAppear { inspecting = false }
            }
        }
        .accessibilityIdentifier("data.browser")
    }

    private func header(sidebar: Bool, inspector: Bool) -> some View {
        HStack(spacing: 10) {
            if !sidebar {
                Button { choosingTable.toggle() } label: {
                    Image(systemName: "sidebar.left").font(.system(size: 14))
                }
                .help("Connections and tables").accessibilityLabel("Connections and tables")
                .popover(isPresented: $choosingTable) {
                    DataSidebar(model: model) { choosingTable = false }
                        .frame(width: DataLook.sidebar, height: 440)
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    Text(verbatim: pageTitle)
                        .font(DataLook.ui(14.5, .semibold)).lineLimit(1)
                    if model.page == .rows, let object = model.object {
                        DataTableSummary(model: model, object: object)
                    }
                    if model.busy { ProgressView().controlSize(.small) }
                }
                .frame(height: DataLook.header)
            }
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
                            DataCellInspector(model: model).frame(width: 300, height: 440)
                                .onExitCommand { inspecting = false }
                        }
                }
            }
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
        .padding(.leading, 16).padding(.trailing, 12).frame(height: DataLook.header)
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

private struct DataSidebar: View {
    @ObservedObject var model: DataModel
    let close: () -> Void
    @State private var search = ""
    @State private var expanded: Set<[String]> = []
    @State private var collapsed: Set<[String]> = []
    @State private var hover: [String]?

    var body: some View {
        VStack(spacing: 8) {
            if let current = model.selected {
                Menu {
                    Button("All connections") { close(); model.home() }
                    Button("Refresh the schema") { close(); model.refresh() }
                        .disabled(model.busy)
                    Divider()
                    ForEach(model.connections, id: \.connectionID) { c in
                        Button("\(c.name) (\(DataTagMark.name(c.tag)))") {
                            close()
                            if c.connectionID != current.connectionID { model.open(c.connectionID) }
                        }
                    }
                } label: {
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
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).accessibilityLabel("Switch connection")
            }
            DataSearchField(prompt: "Filter by name…", text: $search)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if let schema = model.schema {
                        ForEach(schema.namespaces, id: \.name) { namespace in
                            group(namespace, first: namespace.name == schema.namespaces.first?.name)
                        }
                        if schema.cut {
                            Text("Some tables aren’t shown.").foregroundStyle(DataLook.mute).padding(8)
                        }
                    }
                }
            }
        }
        .padding([.top, .horizontal], 8)
    }

    @ViewBuilder
    private func group(_ namespace: BNDataNamespace, first: Bool) -> some View {
        let name = namespace.name
        let objects = namespace.objects.filter { matches($0.name) || matches(name) }
        let enums = namespace.enums.filter { matches($0.name) || matches(name) }
        if search.isEmpty || !objects.isEmpty || !enums.isEmpty {
            let open = isOpen([name], initial: name == model.namespace || name == "public" || (model.namespace.isEmpty && first))
            branch(name, count: objects.count, id: [name], open: open)
            if open {
                ForEach(objects.filter { $0.kind == .table || $0.kind == .foreignTable }, id: \.name) { object in
                    table(object, namespace: name, icon: "tablecells", level: 1)
                }
                views(objects.filter { $0.kind == .view }, in: name, title: "Views", icon: "eye")
                views(objects.filter { $0.kind == .materializedView }, in: name, title: "Materialized views", icon: "square.3.layers.3d")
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
        return HStack(spacing: 0) {
            Button {
                close()
                model.showTable(namespace: namespace, name: object.name)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: icon).foregroundStyle(DataLook.mute).frame(width: 14)
                    Text(verbatim: object.name).font(DataLook.ui(13)).lineLimit(1)
                        .foregroundStyle(selected ? DataLook.text : DataLook.soft)
                    Spacer(minLength: 0)
                    Text(object.hasEstimate_p ? object.rowEstimate.formatted() : "—")
                        .font(DataLook.ui(12)).monospacedDigit().foregroundStyle(DataLook.mute).fixedSize()
                }
                .padding(.leading, 8 + level * 14).frame(height: 30)
                .contentShape(Rectangle())
            }
            .help(object.name)
            .accessibilityAddTraits(selected ? .isSelected : [])
            DataTableMenu(name: "\(namespace).\(object.name)") { part in
                guard revision == model.structureID else { return }
                close()
                model.showStructure(namespace: namespace, name: object.name, part: part, revision: revision)
            }
            .id(revision)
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
