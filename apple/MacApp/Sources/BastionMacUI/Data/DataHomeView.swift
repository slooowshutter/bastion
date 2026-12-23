import BastionKit
import SwiftUI

struct DataHomeView: View {
    private typealias Details = DataConnectionSettings
    @ObservedObject var model: DataModel
    @ObservedObject var appearance = AppearanceSettings.current
    var windowButton: DataWindowButton?
    var settingsLink: DataConnectionLink?
    var openRedis: (@MainActor () -> Void)?
    @State private var hovered: String?
    @State private var sort: Int?
    @State private var descending = false
    @State private var inspecting = false
    @FocusState private var gridFocus: Bool

    private let columns = ["Name", "Kind", "Tag", "State", "Holds", "Found in"]
    private let tags: [BNDataTag] = [.unspecified, .local, .remote, .production]

    var body: some View {
        Group {
            if appearance.layout == .notion {
                DataNotionHome(page: self, model: model)
            } else {
                classic
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("data.home")
    }

    private var classic: some View {
        let rows = connections
        let current = rows.first(where: { $0.connectionID == model.selectedID }) ?? rows.first
        return GeometryReader { box in
            let compactWidth: CGFloat = 660
            let compact = box.size.width < compactWidth
            let inspectorWidth: CGFloat = box.size.width >= 1280 ? 348 : 312
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    toolbar(compact: compact, stacked: box.size.width - inspectorWidth < compactWidth, current: current)
                    if let error = Details.notice(in: model) {
                        Text(verbatim: error).foregroundStyle(DataLook.mute).textSelection(.enabled).padding()
                    }
                    GeometryReader { area in
                        grid(rows, current: current, size: area.size)
                    }
                }
                if !compact, let current {
                    inspector(current).frame(width: inspectorWidth)
                        .padding([.vertical, .trailing], 8)
                }
            }
        }
    }

    func toolbar(compact: Bool, stacked: Bool, current: BNDataConnection?, submit: (@MainActor () -> Void)? = nil) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                windowButton
                DataSearchField(prompt: "Filter", text: $model.search, connectionLayout: appearance.layout)
                    .onSubmit { [revision = model.pickerID] in
                        if let submit { submit() }
                        else if let current { open(current, revision: revision) }
                    }
                if stacked { Spacer(minLength: 0) } else { connectionFilters }
                if let openRedis {
                    Button(action: openRedis) {
                        Label("Redis", systemImage: "square.stack.3d.up")
                            .fixedSize().padding(.horizontal, 7).frame(height: 28)
                            .background(DataLook.wash, in: RoundedRectangle(cornerRadius: 6))
                    }
                    .disabled(model.busy)
                    .help("Find Redis connections in this workspace")
                    .accessibilityIdentifier("data.redis.open")
                }
                if compact, let current {
                    Button { inspecting.toggle() } label: { Image(systemName: "sidebar.right") }
                        .accessibilityLabel("Show connection")
                        .popover(isPresented: $inspecting) { inspector(current).frame(width: 312, height: 460) }
                }
                if model.busy {
                    ProgressView().controlSize(.small)
                } else {
                    Button { model.refresh() } label: {
                        Image(systemName: "arrow.clockwise").frame(width: 28, height: 28).contentShape(Rectangle())
                    }
                    .help("Refresh").accessibilityLabel("Refresh")
                }
            }.frame(height: 32)
            if stacked { connectionFilters.frame(height: 32) }
        }
        .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 8)
    }

    private var connectionFilters: some View {
        let counts = model.homeFilterCounts
        let all = "Every kind \(counts.kinds.values.reduce(0, +))"
        let selection = model.kind.isEmpty ? all : "\(model.kind) \(counts.kinds[model.kind, default: 0])"
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                HStack(spacing: 0) {
                    ForEach(tags, id: \.rawValue) { tag in
                        let count = counts.tags[tag, default: 0]
                        DataSegment(title: "\(DataTagMark.name(tag)) \(count)", selected: tag == model.tag, height: 28) {
                            model.tag = tag
                        }
                    }
                }
                .padding(2).background(DataLook.wash, in: RoundedRectangle(cornerRadius: 8))
                Menu {
                    Button(all) { model.kind = "" }
                    ForEach(counts.kinds.keys.sorted(), id: \.self) { kind in
                        Button("\(kind) \(counts.kinds[kind, default: 0])") { model.kind = kind }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(model.kind.isEmpty ? "Every kind" : model.kind)
                        Image(systemName: "chevron.down").font(.system(size: 9))
                    }
                    .foregroundStyle(DataLook.soft).padding(.horizontal, 10)
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().accessibilityLabel("Kind")
                .accessibilityValue(Text(verbatim: selection))
                .accessibilityIdentifier("data.connection.kind")
            }
        }
    }

    private func open(_ connection: BNDataConnection, revision: UUID) {
        let rows = connections
        let current = rows.first(where: { $0.connectionID == model.selectedID }) ?? rows.first
        guard current == connection else { return }
        model.openFromHome(connection, revision: revision)
    }

    private func grid(_ rows: [BNDataConnection], current: BNDataConnection?, size: CGSize) -> some View {
        ScrollViewReader { reader in
            ScrollView([.horizontal, .vertical]) {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    Section {
                        ForEach(rows.indices, id: \.self) { index in
                            let connection = rows[index]
                            let id = connection.connectionID
                            let unique = model.uniqueConnection(id)
                            let selected = unique && id == current?.connectionID
                            let revision = model.pickerID
                            row(connection)
                                .background(selected ? DataLook.selected : hovered == id ? DataLook.wash : .clear)
                                .contentShape(Rectangle())
                                .onHover { hovered = $0 ? id : nil }
                                .gesture(TapGesture(count: 2).onEnded { model.openFromHome(connection, revision: revision) }
                                    .simultaneously(with: TapGesture().onEnded {
                                        guard unique, revision == model.pickerID else { return }
                                        gridFocus = true
                                        model.select(id)
                                    }))
                                .accessibilityElement(children: .combine)
                                .accessibilityValue(Text(verbatim: state(connection)))
                                .accessibilityIdentifier("data.connection.row.\(index)")
                                .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
                                .accessibilityAction { model.openFromHome(connection, revision: revision) }
                                .disabled(!unique)
                        }
                        footer(empty: rows.isEmpty)
                    } header: {
                        HStack(spacing: 0) {
                            ForEach(columns.indices, id: \.self) { i in
                                Button {
                                    if sort == i && descending { sort = nil }
                                    else { descending = sort == i; sort = i }
                                } label: {
                                    HStack {
                                        Text(columns[i]).font(DataLook.ui(12.5, .medium))
                                        if sort == i { Image(systemName: descending ? "arrow.down" : "arrow.up") }
                                    }
                                    .homeColumn(i).frame(height: 40).contentShape(Rectangle())
                                }
                                .accessibilityIdentifier("data.connection.sort.\(i)")
                            }
                        }
                        .background(DataLook.work)
                    }
                }
                .padding(.leading, 8)
                .frame(minWidth: size.width, minHeight: size.height, alignment: .topLeading)
            }
            .defaultScrollAnchor(.topLeading)
            .focusable().focused($gridFocus)
            .onKeyPress(keys: [.upArrow, .downArrow]) { key in
                guard let index = rows.firstIndex(where: { $0.connectionID == current?.connectionID }) else { return .ignored }
                let next = index + (key.key == .upArrow ? -1 : 1)
                if rows.indices.contains(next) {
                    let id = rows[next].connectionID
                    model.select(id)
                    reader.scrollTo(next)
                }
                return .handled
            }
            .onKeyPress(.return) { [revision = model.pickerID] in
                guard let current else { return .ignored }
                open(current, revision: revision)
                return .handled
            }
        }
    }

    private func row(_ c: BNDataConnection) -> some View {
        HStack(spacing: 0) {
            HStack(spacing: 10) {
                glyph(size: 20)
                Text(verbatim: Details.safe(c.name)).font(DataLook.ui(12.5, .medium))
            }.homeColumn(0)
            Text(model.kindName(c)).foregroundStyle(DataLook.soft).homeColumn(1)
            DataTagMark(tag: c.tag).homeColumn(2)
            HStack(spacing: 8) {
                if model.openingID == c.connectionID {
                    ProgressView().controlSize(.small)
                    Text(state(c))
                } else if model.failures[c.connectionID] != nil {
                    Image(systemName: "exclamationmark.circle").foregroundStyle(DataLook.red)
                    Text(state(c)).foregroundStyle(DataLook.red)
                } else {
                    Text(state(c)).foregroundStyle(DataLook.mute)
                }
            }.homeColumn(3).accessibilityHidden(true)
            Text(holds(c)).foregroundStyle(DataLook.soft).homeColumn(4)
            HStack {
                DataSourceLabel(connection: .with { $0.sources = c.sources.map(Details.publicSource) })
            }.homeColumn(5)
        }
        .lineLimit(1).frame(height: DataLook.row)
        .overlay(alignment: .bottom) { DataLook.line.opacity(0.5).frame(height: 1) }
    }

    private func footer(empty: Bool) -> some View {
        let files = Set(model.connections.flatMap { $0.sources.map(\.path) }).count
        return HStack(spacing: 5) {
            if empty {
                Text(model.emptyConnectionsMessage)
            } else {
                Text("Found in \(files) \(files == 1 ? "file" : "files") of this workspace on")
                Label(Details.safe(model.hostName), systemImage: "desktopcomputer").font(DataLook.ui(12))
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background(DataLook.wash, in: RoundedRectangle(cornerRadius: 6))
                if model.cut { Text("Some connections aren’t shown.") }
            }
        }
        .foregroundStyle(DataLook.mute).padding(12)
    }

    func inspector(_ c: BNDataConnection) -> some View {
        let unique = model.uniqueConnection(c.connectionID)
        let failure = Details.failure(c, in: model)
        let radius: CGFloat = 12
        return ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 12) {
                    glyph(size: 40)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: Details.safe(c.name)).font(DataLook.ui(15, .semibold))
                        Text(model.kindName(c)).foregroundStyle(DataLook.mute)
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: state(c)).font(DataLook.ui(13, .medium))
                        .foregroundStyle(failure != nil ? DataLook.red : DataLook.soft)
                        .accessibilityIdentifier("data.connection.state")
                    if let failure {
                        if model.repeatedFailureID == c.connectionID {
                            Text("The last retry returned the same error.").accessibilityIdentifier("data.connection.repeated")
                        }
                        Text(verbatim: failure).foregroundStyle(DataLook.mute).textSelection(.enabled)
                            .accessibilityIdentifier("data.connection.failure")
                    }
                }
                connectionActions(c) {
                    let rows = connections
                    return (rows.first { $0.connectionID == model.selectedID } ?? rows.first) == c
                }
                VStack(alignment: .leading, spacing: 12) {
                    fact("Holds", holds(c))
                    fact("Server", unique ? Details.safe(model.schemas[c.connectionID]?.server ?? "") : "")
                    fact("Found in", c.sources.map(Details.origin).joined(separator: "\n"), code: true)
                    fact("Address", Details.address(c), code: true)
                    fact("Runs on", Details.safe(model.hostName))
                    fact("Edits", "Off: read only for now")
                }
                .padding(.top, 4)
                VStack(alignment: .leading, spacing: 10) {
                    Text("Tag, for this project").foregroundStyle(DataLook.mute)
                    DataTagMark(tag: c.tag).padding(.horizontal, 10).frame(height: 28)
                        .background(DataLook.wash, in: RoundedRectangle(cornerRadius: 8))
                }
                .padding(.top, 8)
            }
            .padding(20)
        }
        .background(DataLook.text.opacity(0.032), in: RoundedRectangle(cornerRadius: radius))
        .dataProductionFrame(c.tag, cornerRadius: radius)
    }

    @ViewBuilder func connectionActions(_ c: BNDataConnection, current: @escaping @MainActor () -> Bool) -> some View {
        let unique = model.uniqueConnection(c.connectionID)
        let retry = unique && model.failures[c.connectionID] != nil
        let revision = model.pickerID
        let action = Button {
            guard current() else { return }
            model.openFromHome(c, revision: revision)
        } label: {
            Text(retry ? "Try again" : "Open its tables")
                .font(DataLook.ui(13, .medium)).foregroundStyle(DataLook.work)
                .frame(maxWidth: .infinity, minHeight: 32)
                .background(DataLook.text, in: RoundedRectangle(cornerRadius: 8))
        }
        .disabled(model.busy || !unique)
        .accessibilityIdentifier("data.open")
        if appearance.layout == .classic {
            action.keyboardShortcut(.return, modifiers: [])
        } else {
            action
        }
        if let settingsLink {
            Button("Connection settings") {
                guard current(), revision == model.pickerID else { return }
                inspecting = false
                settingsLink.open(c, revision)
            }
            .disabled(model.busy || !unique || !model.currentDiscovery)
            .accessibilityHint("Inspect connection details without opening the database")
            .accessibilityIdentifier("data.connection.settings")
        }
    }

    private func fact(_ title: String, _ value: String, code: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 0) {
            Text(title).foregroundStyle(DataLook.mute).frame(width: 88, alignment: .leading)
            Text(verbatim: value).textSelection(.enabled)
                .font(code ? DataLook.mono() : DataLook.ui(13))
                .foregroundStyle(code ? DataLook.soft : DataLook.text)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func glyph(size: CGFloat) -> some View {
        Image(systemName: "cylinder").font(.system(size: size * 0.44)).foregroundStyle(DataLook.soft)
            .frame(width: size, height: size)
            .background(DataLook.wash, in: RoundedRectangle(cornerRadius: size * 0.25))
    }

    private var connections: [BNDataConnection] {
        let rows = model.visibleConnections
        guard let sort else { return rows }
        func value(_ c: BNDataConnection) -> String {
            switch sort {
            case 0: c.name
            case 1: model.kindName(c)
            case 2: String(c.tag.rawValue)
            case 3: state(c)
            case 4: holds(c)
            default: c.sources.first?.path ?? ""
            }
        }
        return rows.sorted { value($0).localizedStandardCompare(value($1)) == (descending ? .orderedDescending : .orderedAscending) }
    }

    private func state(_ c: BNDataConnection) -> String {
        model.uniqueConnection(c.connectionID) ? model.homeState(c.connectionID) : "Duplicate or missing ID"
    }

    func holds(_ c: BNDataConnection) -> String {
        guard model.uniqueConnection(c.connectionID), let schema = model.schemas[c.connectionID] else { return "" }
        let objects = schema.namespaces.flatMap(\.objects)
        let views = objects.count { $0.kind == .view || $0.kind == .materializedView }
        let tables = objects.count { $0.kind == .table || $0.kind == .foreignTable }
        let partial = schema.cut || tables + views != objects.count
        if partial && tables + views == 0 { return "Partial schema" }
        let totals = "\(tables) \(tables == 1 ? "table" : "tables"), \(views) \(views == 1 ? "view" : "views")"
        return partial ? "Partial · " + totals : totals
    }
}

private extension View {
    func homeColumn(_ index: Int) -> some View {
        padding(.horizontal, 10).frame(width: DataLook.homeColumns[index], alignment: .leading)
    }
}
