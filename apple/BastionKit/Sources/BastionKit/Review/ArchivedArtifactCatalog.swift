import SwiftUI

/// The list never contains a page body. Each archive keeps its own read authorization.
@MainActor struct ArchivedArtifactCatalog {
    let id = UUID()
    let sources: [ArchivedArtifactWorkspace]
    private(set) var visits = [ArchivedArtifactBrowser]()
    private(set) var pages = 0
    private(set) var empty = 0
    private(set) var incomplete = 0
    private var bytes = 0

    init(_ sources: [ArchivedArtifactWorkspace]) throws {
        guard !sources.isEmpty, sources.count <= Limits.fileListPage,
              sources.allSatisfy(\.eligible), Set(sources.map(\.id)).count == sources.count else {
            throw ArchivedArtifactList.changed
        }
        self.sources = sources
    }

    func matches(_ rows: [ArchivedArtifactWorkspace]) -> Bool {
        sources.elementsEqual(rows) { source, latest in
            latest.eligible && latest.project.createdMs == source.project.createdMs
                && SavedArtifactAccess.same(latest.workspace, source.workspace)
        }
    }

    mutating func append(_ visit: ArchivedArtifactBrowser) throws {
        guard let list = visit.list else { throw ArchivedArtifactList.changed }
        let size = list.paths.reduce(0) { $0 + $1.utf8.count }
        guard size <= Limits.fileListPageBytes - bytes, list.paths.count <= Limits.fileListPage - pages else {
            throw CommandError(code: .limitExceeded, message: "Too many pages to list together.")
        }
        bytes += size
        pages += list.paths.count
        if list.incomplete { incomplete += 1 }
        if !list.paths.isEmpty { visits.append(visit) }
        else if !list.incomplete { empty += 1 }
    }

    func results(matching search: ArtifactLibrarySearch) -> [(visit: ArchivedArtifactBrowser, paths: [String], indices: [Int])] {
        visits.compactMap { visit in
            guard let paths = visit.list?.paths else { return nil }
            let source = visit.source
            let indices = paths.indices.filter { index in
                search.matches(paths[index], workspace: source.workspace.name, project: source.project.name)
            }
            return indices.isEmpty ? nil : (visit, paths, indices)
        }
    }

    struct Path: Hashable {
        let workspace: String
        let created: UInt64
        let path: Data
    }

    func copies(in list: SavedArtifactList) -> Set<Path> {
        Set(list.entries.map { Path(workspace: $0.workspaceID, created: $0.createdMs, path: Data($0.path.utf8)) })
    }

    func missing(from copies: Set<Path>) -> Int {
        var count = 0
        for visit in visits {
            let item = visit.source
            for path in visit.list?.paths ?? [] where !copies.contains(Self.key(item, path)) {
                count += 1
            }
        }
        return count
    }

    static func key(_ item: ArchivedArtifactWorkspace, _ path: String) -> Path {
        Path(workspace: item.id, created: item.workspace.createdMs, path: Data(path.utf8))
    }
}

struct ArchivedArtifactResults: View {
    @ObservedObject var library: SavedArtifactLibrary
    let reader: WorkspaceArtifactReader
    let catalog: ArchivedArtifactCatalog
    let saved: SavedArtifactList

    var body: some View {
        let copies = catalog.copies(in: saved)
        let missing = catalog.missing(from: copies)
        let groups = catalog.results(matching: library.search)
        ScrollView {
            if catalog.pages > 0 {
                ArtifactLibrarySearchField(library: library, matches: groups.reduce(0) { $0 + $1.indices.count })
            }
            LazyVStack(alignment: .leading, spacing: 12) {
                Text(verbatim: "\(catalog.pages) \(catalog.pages == 1 ? "page" : "pages") in \(catalog.visits.count) of \(catalog.sources.count) archived \(catalog.sources.count == 1 ? "workspace" : "workspaces")")
                    .font(.headline)
                if catalog.pages > 0 {
                    Text(verbatim: missing == 0 ? "All listed pages have saved copies." : "\(missing) without a saved copy.")
                }
                if catalog.incomplete > 0 {
                    Text("Some files could not be verified and are excluded from these counts.")
                        .foregroundStyle(.secondary)
                }
                ForEach(groups, id: \.visit.source.id) { group in
                    let visit = group.visit
                    let item = visit.source
                    let paths = group.paths
                    VStack(alignment: .leading) {
                        Text(verbatim: item.workspace.name).font(.headline)
                        Text(verbatim: "\(item.project.name) · Archived \(artifactDate(item.workspace.archivedMs))")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    ForEach(group.indices, id: \.self) { i in
                        let path = paths[i]
                        let hasCopy = copies.contains(ArchivedArtifactCatalog.key(item, path))
                        Button {
                            library.choosePage(catalog.id, visit: visit, index: i, path: path, reader: reader)
                        } label: {
                            HStack {
                                Image(systemName: "doc.richtext").accessibilityHidden(true)
                                Text(verbatim: WorkspaceArtifactsView.filename(path))
                                    .multilineTextAlignment(.leading)
                                Spacer()
                                if hasCopy {
                                    Image(systemName: "bookmark.fill").accessibilityLabel("Has a saved copy")
                                }
                                Image(systemName: "chevron.forward").accessibilityHidden(true)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Open the archived page")
                        .accessibilityIdentifier("artifacts.catalog.page.\(item.id).\(i)")
                    }
                    Divider()
                }
                if catalog.empty > 0 {
                    Text(verbatim: catalog.empty == 1 ? "1 archived workspace has no pages." : "\(catalog.empty) archived workspaces have no pages.")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct ArchivedArtifactChooser: View {
    @ObservedObject var library: SavedArtifactLibrary
    let reader: WorkspaceArtifactReader
    let machineName: String

    var body: some View {
        let rows = library.access?.archives() ?? []
        if reader.libraryOnly && library.busy {
            ProgressView(value: Double(library.scanned), total: Double(max(1, rows.count))) {
                Text(verbatim: "Looking through archived workspaces on \(machineName)…")
            } currentValueLabel: {
                Text(verbatim: "\(library.scanned) of \(rows.count)")
            }
            .accessibilityIdentifier("artifacts.catalog.loading")
            Button("Cancel") { library.cancel() }
        } else {
            if reader.libraryOnly && !rows.isEmpty {
                Button {
                    library.scan(rows)
                } label: {
                    if library.catalog == nil {
                        Label("Find pages in all archives", systemImage: "doc.text.magnifyingglass")
                    } else {
                        Label("Refresh archived pages", systemImage: "arrow.clockwise")
                    }
                }
                .accessibilityIdentifier("artifacts.catalog.find")
                if let message = library.message {
                    Text(verbatim: message).font(.footnote)
                }
            }
            if let catalog = library.catalog, let saved = library.list, catalog.matches(rows) {
                ArchivedArtifactResults(library: library, reader: reader, catalog: catalog, saved: saved)
            } else {
                ArchivedArtifactRows(rows: rows) {
                    library.chooseArchive($0, reader: reader)
                }
            }
        }
    }
}
