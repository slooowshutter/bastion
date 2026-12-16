import BastionKit
import SwiftUI

/// A connection may come from several files. Only its first public path owns the row.
@MainActor
struct DataNotionGroups {
    enum Mode: Hashable { case kind, file }

    enum Group: Hashable {
        case kind(String)
        case file(String?)

        var title: String {
            switch self {
            case .kind(let name): name
            case .file(let path): path ?? "Source unavailable"
            }
        }
    }

    struct Row: Identifiable {
        let index: Int
        let connection: BNDataConnection
        let group: Group
        var id: String { connection.connectionID }
    }

    struct Section: Identifiable {
        let id: Group
        var rows: [Row]
    }

    let revision: UUID
    let sections: [Section]
    let visible: [Row]
    let failures: [Row]
    let count: Int
    let files: Int
    let omitted: Bool

    init(_ model: DataModel, mode: Mode, folded: Set<Group> = []) {
        revision = model.pickerID
        let matches = model.visibleConnections
        var groups = [Section]()
        var paths = Set<String>()
        for (index, item) in matches.enumerated() {
            guard model.uniqueConnection(item.connectionID), item.kind == .postgres || item.kind == .sqlite else { continue }
            let origins = item.sources.compactMap { source -> String? in
                var file = source
                file.key = ""
                let path = DataConnectionSettings.origin(file)
                return path == "—" || path.allSatisfy(\.isWhitespace) ? nil : path
            }
            paths.formUnion(origins)
            let group: Group = mode == .kind ? .kind(item.kind == .sqlite ? "SQLite" : "Postgres") : .file(origins.first)
            let row = Row(index: index, connection: item, group: group)
            if let i = groups.firstIndex(where: { $0.id == group }) {
                groups[i].rows.append(row)
            } else {
                groups.append(Section(id: group, rows: [row]))
            }
        }
        let rows = groups.flatMap(\.rows)
        sections = groups
        visible = rows.filter { !folded.contains($0.group) }
        failures = rows.filter { model.failures[$0.id] != nil && model.openingID != $0.id }
        count = rows.count
        files = paths.count
        omitted = count != matches.count
    }

    func current(_ id: String) -> Row? {
        visible.first { $0.id == id } ?? visible.first
    }

    func target(_ key: KeyEquivalent, from id: String) -> Row? {
        guard let index = visible.firstIndex(where: { $0.id == id }) else { return nil }
        let next: Int
        switch key {
        case .upArrow: next = index - 1
        case .downArrow: next = index + 1
        case .return: next = index
        default: return nil
        }
        return visible.indices.contains(next) ? visible[next] : nil
    }
}

struct DataNotionHome: View {
    private typealias Details = DataConnectionSettings
    private typealias Row = DataNotionGroups.Row
    let page: DataHomeView
    @ObservedObject var model: DataModel
    @State private var mode = DataNotionGroups.Mode.kind
    @State private var folded = Set<DataNotionGroups.Group>()
    @State private var expanded: String?
    @FocusState private var focus: String?

    private var groups: DataNotionGroups { DataNotionGroups(model, mode: mode, folded: folded) }

    var body: some View {
        GeometryReader { box in content(tabWidth: box.size.width) }
    }

    private func content(tabWidth: CGFloat) -> some View {
        let list = groups
        let current = list.current(model.selectedID)
        return VStack(spacing: 0) {
            page.toolbar(compact: false, stacked: true, current: nil) {
                guard let current, accepts(current, revision: list.revision),
                      groups.current(model.selectedID)?.id == current.id
                else { return }
                model.openFromHome(current.connection, revision: list.revision)
            }
            ScrollViewReader { reader in
                NotionPage(tokens: Theme.style, top: NotionMetrics.pageTopTight, tabWidth: tabWidth) {
                    VStack(alignment: .leading, spacing: NotionMetrics.headingGap) {
                        heading(list)
                        if !list.failures.isEmpty { failures(list, reader: reader) }
                        if let error = model.error, !model.failures.values.contains(error) {
                            Text(verbatim: Details.safe(error)).foregroundStyle(DataLook.amber)
                        }
                        if list.count == 0 { Text(model.emptyConnectionsMessage).foregroundStyle(DataLook.mute) }
                        ForEach(list.sections.indices, id: \.self) { i in
                            let section = list.sections[i]
                            let open = !folded.contains(section.id)
                            Button {
                                guard list.revision == model.pickerID else { return }
                                if !folded.insert(section.id).inserted { folded.remove(section.id) }
                            } label: {
                                HStack(spacing: 6) {
                                    NotionCaret(open: open)
                                    Text(verbatim: section.id.title).font(DataLook.ui(14, .medium))
                                    Text(section.rows.count.formatted()).foregroundStyle(DataLook.mute)
                                }
                                .frame(minHeight: DataLook.row)
                            }
                            .accessibilityValue(open ? "Expanded" : "Collapsed")
                            .accessibilityIdentifier("data.group.\(i)")
                            if open {
                                ForEach(section.rows) { item in
                                    row(item, list: list).id(item.id)
                                }
                            }
                        }
                    }
                }
                .onChange(of: list.visible.first { $0.id == expanded }?.id) { _, id in
                    if let id { reader.scrollTo(id) }
                }
            }
        }
        .onChange(of: model.discoveryID) {
            expanded = nil
            folded.removeAll()
        }
        .onDisappear { expanded = nil }
    }

    private func heading(_ list: DataNotionGroups) -> some View {
        let summary = VStack(alignment: .leading, spacing: 4) {
            Text("\(list.count) \(list.count == 1 ? "connection" : "connections") · \(list.files) \(list.files == 1 ? "file" : "files")")
                .font(DataLook.ui(15, .medium)).accessibilityIdentifier("data.groups.count")
            Text(verbatim: "This workspace on \(Details.safe(model.hostName))").foregroundStyle(DataLook.soft)
            if model.cut || list.omitted {
                Text("Some connections aren’t shown.").foregroundStyle(DataLook.amber)
            }
        }
        let picker = NotionSegmented<DataNotionGroups.Mode>(
            "Group by", options: [.init(.kind, "By kind"), .init(.file, "By file")], value: mode
        ) { mode = $0 }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                summary.fixedSize()
                Spacer(minLength: 0)
                picker
            }
            VStack(alignment: .leading, spacing: 12) {
                summary
                picker
            }
        }
    }

    private func failures(_ list: DataNotionGroups, reader: ScrollViewProxy) -> some View {
        NotionCallout(tone: .orange) {
            Image(systemName: "exclamationmark.circle")
        } content: {
            Text(list.failures.count == 1 ? "1 connection needs you" : "\(list.failures.count) connections need you")
                .accessibilityIdentifier("data.groups.failures")
        } actions: {
            ForEach(list.failures) { item in
                Button {
                    guard accepts(item, revision: list.revision, reveal: true), model.failures[item.id] != nil else { return }
                    folded.remove(item.group)
                    model.select(item.id)
                    if expanded == item.id { reader.scrollTo(item.id) }
                    expanded = item.id
                } label: {
                    Text(verbatim: "\(Details.safe(item.connection.name)) · \(DataTagMark.name(item.connection.tag))").underline()
                }
                .disabled(model.busy)
                .accessibilityIdentifier("data.failure.\(item.index)")
            }
        }
    }

    private func accepts(_ item: Row, revision: UUID, reveal: Bool = false) -> Bool {
        guard page.appearance.layout == .notion, !model.browsing, !model.busy, revision == model.pickerID,
              !model.hostID.isEmpty, !model.workspaceID.isEmpty, model.uniqueConnection(item.id),
              model.visibleConnections.contains(item.connection), reveal || !folded.contains(item.group) else { return false }
        switch item.group {
        case .kind: return mode == .kind
        case .file: return mode == .file
        }
    }

    private func row(_ item: Row, list: DataNotionGroups) -> some View {
        let c = item.connection
        let open = expanded == item.id && model.selectedID == item.id
        return VStack(alignment: .leading, spacing: 8) {
            DataLook.line.frame(height: 1)
            Button {
                guard accepts(item, revision: list.revision) else { return }
                model.select(item.id)
                expanded = open ? nil : item.id
            } label: {
                HStack(spacing: 8) {
                    NotionCaret(open: open)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: Details.safe(c.name)).font(DataLook.ui(14, .medium))
                        Text(verbatim: [model.kindName(c), page.holds(c)].filter { !$0.isEmpty }.joined(separator: " · "))
                            .foregroundStyle(DataLook.soft)
                    }
                    Spacer(minLength: 0)
                    DataTagMark(tag: c.tag).fixedSize()
                    Text(verbatim: model.homeState(item.id)).foregroundStyle(DataLook.soft)
                }
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                .multilineTextAlignment(.leading)
            }
            .disabled(model.busy)
            .focusable()
            .focused($focus, equals: item.id)
            .accessibilityValue(open ? "Expanded" : "Collapsed")
            .accessibilityAddTraits(model.selectedID == item.id ? .isSelected : [])
            .accessibilityIdentifier("data.connection.row.\(item.index)")
            .onKeyPress(keys: [.upArrow, .downArrow, .return]) { press in
                guard press.modifiers.isEmpty, focus == item.id, accepts(item, revision: list.revision),
                      let next = list.target(press.key, from: item.id), accepts(next, revision: list.revision)
                else { return .ignored }
                if press.key == .return {
                    model.openFromHome(item.connection, revision: list.revision)
                } else {
                    model.select(next.id)
                    focus = next.id
                    expanded = next.id
                }
                return .handled
            }
            if open {
                details(item, revision: list.revision)
                    .transition(.identity)
            }
        }
    }

    private func details(_ item: Row, revision: UUID) -> some View {
        let c = item.connection
        let origins = c.sources.map(Details.origin)
        let holds = page.holds(c)
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(verbatim: model.homeState(item.id)).accessibilityIdentifier("data.connection.state")
                if c.tag == .production {
                    Spacer(minLength: 0)
                    DataTagMark(tag: c.tag).fixedSize()
                }
            }
            if let failure = model.failures[item.id], model.openingID != item.id {
                Text(verbatim: Details.safe(failure)).foregroundStyle(DataLook.amber)
                if model.repeatedFailureID == item.id {
                    Text("The last retry returned the same error.").accessibilityIdentifier("data.connection.repeated")
                }
            }
            NotionFacts([
                NotionFact("Holds", holds.isEmpty ? "—" : holds),
                NotionFact("Server", Details.safe(model.schemas[item.id]?.server ?? "")),
                NotionFact("Found in", origins.isEmpty ? "Source unavailable" : origins.joined(separator: "\n")),
                NotionFact("Address", Details.address(c)),
                NotionFact("Runs on", Details.safe(model.hostName)),
                NotionFact("Edits", "Off, read only")
            ])
            .textSelection(.enabled)
            page.connectionActions(c) {
                expanded == item.id && model.selectedID == item.id && accepts(item, revision: revision)
            }
        }
        .padding(16)
        // The production outline belongs to the whole disclosure, even with no schema or short values.
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .dataProductionFrame(c.tag, cornerRadius: 8)
    }
}
