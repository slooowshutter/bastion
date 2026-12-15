import SwiftUI

struct SavedArtifactGrid: View {
    @ObservedObject var library: SavedArtifactLibrary
    let list: SavedArtifactList
    let reader: WorkspaceArtifactReader
    let width: CGFloat
    @Environment(\.dynamicTypeSize) private var size

    static func columns(_ width: CGFloat, size: DynamicTypeSize) -> Int {
        guard !size.isAccessibilitySize else { return 1 }
        if width >= CGFloat(Limits.artifactGridThree) { return 3 }
        if width >= CGFloat(Limits.artifactGridTwo) { return 2 }
        return 1
    }

    static func headline(_ list: SavedArtifactList) -> String {
        let pages = list.entries.count
        let workspaces = Set(list.entries.map(\.workspaceID)).count
        let saved = pages == 1 ? "1 saved artifact" : "\(pages) saved artifacts"
        let sources = workspaces == 1 ? "1 workspace" : "\(workspaces) workspaces"
        return "\(saved) from \(sources)"
    }

    var body: some View {
        if list.entries.isEmpty {
            let canBrowse = library.access?.supportsArchives == true
            ContentUnavailableView("Nothing is saved yet", systemImage: "bookmark",
                description: Text(canBrowse ? "Save an artifact from a chat or find one in Archived."
                                  : "Open a workspace page and choose Save to keep a copy on this Mac."))
                .accessibilityIdentifier("artifacts.saved.empty")
        } else {
            let entries = library.search.saved(list, access: library.access)
            Text(verbatim: Self.headline(list)).font(.headline)
                .accessibilityIdentifier("artifacts.saved.count")
            Text("Saved copies stay on this Mac when a workspace is archived.")
                .font(.footnote).foregroundStyle(.secondary)
            ArtifactLibrarySearchField(library: library, matches: entries.count)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: Self.columns(width, size: size))) {
                ForEach(entries) { item in
                    if let space = library.access?.lookup(item) {
                        Button { library.choose(item, reader: reader) } label: {
                            SavedArtifactTile(item: item, space: space)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Show the saved copy")
                        .accessibilityIdentifier("artifacts.saved.page." + item.id)
                    } else {
                        Label("Source workspace unavailable", systemImage: "folder.badge.questionmark")
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

struct SavedArtifactTile: View {
    let item: SavedArtifactList.Entry
    let space: BNWorkspace

    var body: some View {
        HStack {
            Image(systemName: "doc.richtext").foregroundStyle(.tint)
            VStack(alignment: .leading) {
                Text(verbatim: WorkspaceArtifactsView.filename(item.path)).font(.headline)
                Text(verbatim: space.name).font(.callout)
                Text("Saved \(artifactDate(item.savedMs))").font(.footnote).foregroundStyle(.secondary)
                if space.state == .archived {
                    Label("Archived \(artifactDate(space.archivedMs))", systemImage: "archivebox")
                        .font(.footnote)
                }
            }.multilineTextAlignment(.leading)
            Spacer()
            Image(systemName: "chevron.forward").font(.caption).foregroundStyle(.secondary)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary, in: ContainerRelativeShape())
        .contentShape(Rectangle())
    }
}
