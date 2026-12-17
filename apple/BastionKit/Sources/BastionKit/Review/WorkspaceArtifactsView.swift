import SwiftUI

/// One visit owns the list and at most one page. Returning to the list
/// drops both the original HTML and its picture.
@MainActor final class WorkspaceArtifactReader: ObservableObject {
    enum Phase {
        case idle, listing, pages, reading, failed, stale
        case rendering(WorkspaceArtifact)
        case ready(WorkspaceArtifact, CGImage?)
    }

    private let list: (@MainActor () async throws -> WorkspaceArtifact.Listing)?
    private let read: (@MainActor (String) async throws -> WorkspaceArtifact)?
    private var archive: ArchivedArtifactBrowser?
    private var liveListing: WorkspaceArtifact.Listing?
    private var savedRead: (@MainActor () async throws -> WorkspaceArtifact)?
    weak var library: SavedArtifactLibrary?
    private(set) var savedEntry: SavedArtifactList.Entry?
    private let current: @MainActor () -> Bool
    private var window: RGB
    private(set) var task: Task<Void, Never>?
    private(set) var listing: WorkspaceArtifact.Listing?
    private(set) var path: String?
    private(set) var referenceUnavailable = false
    @Published private(set) var phase: Phase = .idle

    init(window: RGB, list: @escaping @MainActor () async throws -> WorkspaceArtifact.Listing,
         read: @escaping @MainActor (String) async throws -> WorkspaceArtifact, current: @escaping @MainActor () -> Bool) {
        self.window = window
        self.list = list
        self.read = read
        self.current = current
    }

    init(window: RGB, current: @escaping @MainActor () -> Bool) {
        self.window = window
        self.current = current
        list = nil
        read = nil
    }

    var libraryOnly: Bool { list == nil }

    private var listPhase: Phase {
        if libraryOnly && archive == nil { return .idle }
        return listing == nil ? .failed : .pages
    }

    var active: Bool {
        if case .stale = phase { return false }
        return current() && archive?.current != false
    }

    func dismiss() {
        task?.cancel()
        task = nil
        path = nil
        listing = nil
        savedRead = nil
        savedEntry = nil
        archive = nil
        liveListing = nil
        phase = .stale
    }

    func back() {
        guard active else { return dismiss() }
        guard path != nil else { return }
        task?.cancel()
        task = nil
        path = nil
        savedRead = nil
        savedEntry = nil
        phase = listPhase
    }

    func enter(_ visit: ArchivedArtifactBrowser, selected: Int? = nil) {
        guard archive == nil, atList, active else { return }
        liveListing = listing
        archive = visit
        if let selected, let names = visit.list, names.paths.indices.contains(selected) {
            listing = .init(paths: names.paths, incomplete: names.incomplete)
            phase = .pages
            select(selected, path: names.paths[selected])
        } else {
            load()
        }
    }

    func leave(_ visit: ArchivedArtifactBrowser) {
        guard archive === visit, path == nil else { return }
        guard active else { return dismiss() }
        task?.cancel()
        task = nil
        archive = nil
        listing = liveListing
        liveListing = nil
        phase = listPhase
    }

    func load(opening requested: String? = nil) {
        guard path == nil, task == nil, archive != nil || list != nil else { return }
        referenceUnavailable = false
        listing = nil
        perform(.listing, { [archive, list] in
            if let archive { return try await archive.load() }
            guard let list else { throw ConnectionError.stopped }
            return try await list()
        }) { reader, result in
            guard let result, result.paths.allSatisfy(WorkspaceArtifact.accepts(path:)) else {
                reader.phase = .failed
                return
            }
            reader.listing = result
            reader.phase = .pages
            guard let requested, reader.archive == nil else { return }
            // Swift considers some different file names equal. An ambiguous
            // match still lets the owner choose explicitly from the list.
            let matches = result.paths.indices.filter { result.paths[$0] == requested }
            guard !result.incomplete, matches.count == 1, let index = matches.first,
                  result.paths[index].utf8.elementsEqual(requested.utf8) else {
                reader.referenceUnavailable = true
                return
            }
            reader.select(index, path: requested)
        }
    }

    func select(_ index: Int, path: String) {
        guard case .pages = phase, let paths = listing?.paths, paths.indices.contains(index),
              paths[index].utf8.elementsEqual(path.utf8) else { return }
        self.path = path
        fetch(path)
    }

    var atList: Bool {
        guard path == nil else { return false }
        switch phase {
        case .idle: return libraryOnly
        case .pages, .failed: return true
        default: return false
        }
    }

    func openSaved(_ path: String, read: @escaping @MainActor () async throws -> WorkspaceArtifact) {
        guard archive == nil, atList, active else { return }
        self.path = path
        savedRead = read
        // Two workspaces can have identical pages at the same path.
        savedEntry = library?.selection?.item
        fetch(path)
    }

    func retry() {
        switch phase {
        case .failed:
            if let path { fetch(path) } else { load() }
        case .ready(let page, nil): render(page)
        default: break
        }
    }

    func update(window: RGB) {
        guard active else { return dismiss() }
        let changed = WorkspaceArtifactPreview.scheme(for: self.window) != WorkspaceArtifactPreview.scheme(for: window)
        self.window = window
        guard changed else { return }
        switch phase {
        case .rendering(let page), .ready(let page, _): render(page)
        default: break
        }
    }

    private func fetch(_ path: String) {
        // Retry must always use the selected copy, even if a live file has the same path.
        perform(.reading, { [read, savedRead, archive] in
            if let archive { return try await archive.read(path) }
            if let savedRead { return try await savedRead() }
            guard let read else { throw ConnectionError.stopped }
            return try await read(path)
        }) { reader, result in
            guard let result, result.path.utf8.elementsEqual(path.utf8) else {
                reader.phase = .failed
                return
            }
            reader.render(result)
        }
    }

    private func render(_ page: WorkspaceArtifact) {
        perform(.rendering(page), { [window] in
            try await WorkspaceArtifactPreview.image(of: page, window: window)
        }) { reader, image in reader.phase = .ready(page, image) }
    }

    private func perform<Value>(_ phase: Phase, _ work: @escaping @MainActor () async throws -> Value,
                                finish: @escaping @MainActor (WorkspaceArtifactReader, Value?) -> Void) {
        guard active else { return dismiss() }
        task?.cancel()
        self.phase = phase
        task = Task { [weak self] in
            guard !Task.isCancelled else { return }
            guard self?.active == true else { self?.dismiss(); return }
            let value: Value?
            do { value = try await work() }
            catch { value = nil } // Never display a host's error or a path from it.
            guard !Task.isCancelled, let self else { return }
            guard active else { return dismiss() }
            task = nil
            finish(self, value)
        }
    }
}

/// Saving a file does not change which copy the reader opened.
struct ArtifactSourceDetails: View {
    let origin: String
    let size: String
    private(set) var saved: String?
    private(set) var archived: String?
    @Binding private var expanded: Bool

    init?(_ reader: WorkspaceArtifactReader, expanded: Binding<Bool>) {
        guard reader.active, let library = reader.library, library.active else { return nil }
        let page: WorkspaceArtifact
        switch reader.phase {
        case .rendering(let artifact), .ready(let artifact, _): page = artifact
        default: return nil
        }
        _expanded = expanded
        let bytes = page.html.utf8.count
        size = bytes == 1 ? "1 byte" : "\(bytes.formatted()) bytes"
        switch page.origin {
        case .workspace:
            guard !library.browsing, !library.showingArchives else { return nil }
            origin = "Workspace file"
        case .saved:
            guard let entry = reader.savedEntry, let choice = library.selection, choice.id == entry.id,
                  entry.path.utf8.elementsEqual(page.path.utf8), entry.revision == page.revision,
                  entry.wire.bytes == UInt64(bytes) else { return nil }
            do { try choice.list.check(entry, in: choice.space) }
            catch { return nil }
            origin = "Saved copy"
            saved = artifactDate(entry.savedMs)
            if choice.space.state == .archived { archived = artifactDate(choice.space.archivedMs) }
        case .archived(let visit):
            guard let archive = library.archive, let list = archive.list, list.visit == visit,
                  list.paths.contains(where: { $0.utf8.elementsEqual(page.path.utf8) }) else { return nil }
            origin = "Archived file"
            archived = artifactDate(archive.source.workspace.archivedMs)
        }
    }

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading) {
                Text(verbatim: size)
                if let saved { Text("Saved \(saved)") }
                if let archived { Text("Archived \(archived)") }
                Text("The preview shows only the first screen. Scripts and linked resources are disabled.")
                Text("This page can’t read Bastion data, use Vault keys or contact agents.")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        } label: {
            Text("\(origin) · Static preview")
        }
        .font(.footnote).foregroundStyle(.secondary)
        .accessibilityIdentifier("artifacts.details")
    }
}

/// A local viewer for one verified workspace visit. The presenting app
/// invalidates current when the visit is replaced, covered or dismissed.
@MainActor public struct WorkspaceArtifactsView: View {
    private let workspaceName: String
    private var requestedPath: String?

    /// Use only for a visit opened by an explicit click on a chat reference.
    public func openFromChat(_ path: String?) -> Self {
        var copy = self
        copy.requestedPath = path
        return copy
    }
    private let window: RGB
    private let current: @MainActor () -> Bool
    private let close: @MainActor () -> Void
    @StateObject private var reader: WorkspaceArtifactReader
    @StateObject private var library: SavedArtifactLibrary
    @FocusState private var focused: Bool
    @AccessibilityFocusState private var spoken: Bool
    @State private var source = false
    @State private var expanded = false
    @State private var showingDetails = false

    public init(workspaceName: String, window: RGB, saved: SavedArtifactAccess? = nil,
                list: @escaping @MainActor () async throws -> WorkspaceArtifact.Listing,
                read: @escaping @MainActor (String) async throws -> WorkspaceArtifact,
                current: @escaping @MainActor () -> Bool, close: @escaping @MainActor () -> Void) {
        self.workspaceName = workspaceName
        self.window = window
        self.current = current
        self.close = close
        _library = StateObject(wrappedValue: SavedArtifactLibrary(access: saved, current: current))
        _reader = StateObject(wrappedValue: WorkspaceArtifactReader(window: window, list: list, read: read, current: current))
    }

    /// Open only after the person explicitly selects this machine's library.
    public init(machineName: String, window: RGB, library: SavedArtifactAccess,
                current: @escaping @MainActor () -> Bool, close: @escaping @MainActor () -> Void) {
        workspaceName = machineName
        self.window = window
        self.current = current
        self.close = close
        _library = StateObject(wrappedValue: SavedArtifactLibrary(access: library, current: current))
        _reader = StateObject(wrappedValue: WorkspaceArtifactReader(window: window, current: current))
    }

    public var body: some View {
        let active = reader.active && current() && library.active
        let title = library.showingArchives ? "Archived artifacts" : (library.browsing ? "Saved artifacts" : "Artifacts")
        let subtitle = library.archive?.source.workspace.name ?? library.selection?.space.name
            ?? (!reader.libraryOnly && (library.browsing || library.showingArchives) ? "On this Mac" : workspaceName)
        let scale = Double(UInt8.max)
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "square.stack.3d.up").font(.title2).foregroundStyle(.tint).accessibilityHidden(true)
                VStack(alignment: .leading) {
                    Text(verbatim: title).font(.headline).accessibilityAddTraits(.isHeader)
                    Text(verbatim: subtitle).font(.subheadline).foregroundStyle(.secondary)
                        .lineLimit(2).truncationMode(.middle)
                }
                Spacer()
                Button {
                    library.dismiss()
                    reader.dismiss()
                    close()
                } label: { Label("Close", systemImage: "xmark").labelStyle(.iconOnly) }
                .keyboardShortcut(.cancelAction).focused($focused).accessibilityFocused($spoken)
                .accessibilityIdentifier("artifacts.close")
            }
            .padding()
            Divider()
            VStack(alignment: .leading) {
                if active {
                    if let path = reader.path {
                        HStack {
                            Button {
                                library.cancel()
                                reader.back()
                                if library.catalog != nil { library.leaveArchive(reader: reader) }
                            } label: { Label(library.browsing ? "Saved" : "Pages", systemImage: "chevron.backward") }
                                .accessibilityIdentifier("artifacts.back")
                            Text(verbatim: Self.filename(path)).font(.callout.monospaced())
                                .lineLimit(2).truncationMode(.middle)
                        }
                    }
                    if library.archive != nil, reader.path == nil {
                        Button { library.leaveArchive(reader: reader) } label: {
                            Label("Archived workspaces", systemImage: "chevron.backward")
                        }.accessibilityIdentifier("artifacts.archives")
                    } else if reader.atList, library.access != nil {
                        if reader.libraryOnly {
                            if library.showingArchives {
                                Button {
                                    library.dismiss()
                                    library.open()
                                } label: { Label("Saved", systemImage: "chevron.backward") }
                                .accessibilityIdentifier("artifacts.library")
                            }
                        } else if library.browsing || library.showingArchives {
                            Button { library.dismiss() } label: {
                                Label("Workspace pages", systemImage: "chevron.backward")
                            }.accessibilityIdentifier("artifacts.workspace")
                        } else {
                            HStack {
                                Button { library.open() } label: { Label("Saved", systemImage: "bookmark") }
                                    .accessibilityIdentifier("artifacts.library")
                                if library.access?.supportsArchives == true {
                                    Button { library.showArchives() } label: { Label("Archived", systemImage: "archivebox") }
                                        .accessibilityIdentifier("artifacts.archived")
                                }
                            }
                        }
                    }
                    if library.showingArchives && library.archive == nil {
                        ArchivedArtifactChooser(library: library, reader: reader, machineName: workspaceName)
                    } else if library.browsing && reader.path == nil {
                        SavedArtifactPages(library: library, reader: reader)
                    } else {
                        content
                    }
                } else {
                    ContentUnavailableView("Workspace changed", systemImage: "folder.badge.questionmark",
                                           description: Text("Close and reopen Artifacts to check the current workspace."))
                        .accessibilityIdentifier("artifacts.stale")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding()
        }
        .background(Color(red: Double(window.red) / scale, green: Double(window.green) / scale, blue: Double(window.blue) / scale))
        .environment(\.colorScheme, WorkspaceArtifactPreview.scheme(for: window) == "dark" ? .dark : .light)
        .onAppear {
            focused = true
            spoken = true
            reader.library = library
            if active, case .idle = reader.phase {
                if reader.libraryOnly { library.open() } else { reader.load(opening: requestedPath) }
            }
        }
        .onChange(of: active) { _, value in
            if !value { reader.dismiss(); library.dismiss() }
        }
        .onChange(of: reader.path) { _, _ in
            source = false
            expanded = false
            showingDetails = false
        }
        .onChange(of: window) { _, value in reader.update(window: value) }
        .onDisappear { reader.dismiss(); library.dismiss() }
    }

    static func filename(_ path: String) -> String {
        String(decoding: path.utf8.dropFirst(WorkspaceArtifact.directory.utf8.count), as: UTF8.self)
    }

    @ViewBuilder private var content: some View {
        switch reader.phase {
        case .idle, .listing:
            if let archive = library.archive {
                ProgressView("Looking for pages in \(archive.source.workspace.name)…")
                    .accessibilityIdentifier("artifacts.archive.loading")
            } else {
                ProgressView("Looking for pages…")
            }
        case .pages:
            if let listing = reader.listing { pages(listing) }
        case .reading: ProgressView("Reading page…")
        case .failed:
            Text(reader.path == nil ? "Couldn’t verify the list of pages." : "Couldn’t verify this page.")
            retry
        case .rendering(let page): detail(page, image: nil, loading: true)
        case .ready(let page, let image): detail(page, image: image, loading: false)
        case .stale: EmptyView()
        }
    }

    private var retry: some View {
        Button("Try again") { reader.retry() }.accessibilityIdentifier("artifacts.retry")
    }

    private func pages(_ listing: WorkspaceArtifact.Listing) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading) {
                if reader.referenceUnavailable && library.archive == nil {
                    Text("The page named in the chat couldn’t be verified. Choose a page from this workspace.")
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("artifacts.reference.unavailable")
                }
                if let source = library.archive?.source {
                    Text(verbatim: source.project.name).font(.headline)
                    Text("Archived \(artifactDate(source.workspace.archivedMs))").font(.footnote).foregroundStyle(.secondary)
                    let count = listing.paths.count
                    Text(count == 1 ? "1 page" : "\(count) pages").font(.subheadline)
                }
                if listing.incomplete {
                    Label("Some pages may be missing from this list.", systemImage: "exclamationmark.triangle")
                        .accessibilityIdentifier("artifacts.incomplete")
                } else if listing.paths.isEmpty {
                    Text("No HTML pages found in this workspace.").accessibilityIdentifier("artifacts.empty")
                }
                if listing.incomplete || listing.paths.isEmpty {
                    Button("Check again") { reader.load() }.accessibilityIdentifier("artifacts.retry")
                }
                ForEach(listing.paths.indices, id: \.self) { index in
                    let path = listing.paths[index]
                    Button {
                        source = false
                        expanded = false
                        reader.select(index, path: path)
                    } label: {
                        HStack {
                            Image(systemName: "doc.text").foregroundStyle(.tint)
                            Text(verbatim: Self.filename(path)).multilineTextAlignment(.leading)
                            Spacer()
                            Image(systemName: "chevron.forward").font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(.vertical).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(verbatim: Self.filename(path)))
                    .accessibilityHint("Show a static preview")
                    .accessibilityIdentifier("artifacts.page.\(index)")
                    Divider()
                }
            }
        }
    }

    @ViewBuilder private func detail(_ page: WorkspaceArtifact, image: CGImage?, loading: Bool) -> some View {
        if library.access != nil {
            SavedArtifactControls(library: library, reader: reader, page: page)
        }
        HStack {
            Button(source ? "Preview" : "Source") {
                showingDetails = false
                source.toggle()
            }
            .accessibilityIdentifier("artifacts.source")
            if !source, image != nil {
                Button(expanded ? "Fit width" : "Full size") { expanded.toggle() }
                    .accessibilityIdentifier("artifacts.expand")
            }
        }
        ScrollView {
            VStack(alignment: .leading) {
                ArtifactSourceDetails(reader, expanded: $showingDetails)
                Divider()
                if source {
                    Text(verbatim: page.html).font(.system(.callout, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("artifacts.html")
                } else if let image {
                    let picture = Image(image, scale: 1, label: Text("Static preview"))
                        .resizable().scaledToFit()
                        .allowsHitTesting(false)
                        .accessibilityIdentifier("artifacts.image")
                    if expanded {
                        ScrollView(.horizontal) { picture.frame(width: CGFloat(Limits.artifactPreviewWidth)) }
                    } else {
                        picture
                    }
                } else if loading {
                    ProgressView("Drawing preview…")
                } else {
                    Text("No preview available. You can still read the source.")
                    retry
                }
            }
        }
    }
}
