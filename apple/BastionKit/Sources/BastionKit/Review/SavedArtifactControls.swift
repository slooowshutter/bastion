import SwiftUI

struct SavedArtifactControls: View {
    @ObservedObject var library: SavedArtifactLibrary
    let reader: WorkspaceArtifactReader
    let page: WorkspaceArtifact

    var body: some View {
        VStack(alignment: .leading) {
            if let message = library.message {
                Text(verbatim: message).font(.footnote).accessibilityIdentifier("artifacts.saved.notice")
            }
            if library.busy {
                ProgressView("Checking saved copy…")
            } else if let choice = library.confirmation {
                Text("Remove the saved copy? This leaves the original workspace file unchanged.")
                    .font(.callout)
                HStack {
                    Button("Cancel") { library.confirmation = nil }
                        .accessibilityIdentifier("artifacts.remove.cancel")
                    Button("Remove copy", role: .destructive) { library.remove(choice, reader: reader) }
                        .accessibilityIdentifier("artifacts.remove.confirm")
                }
            } else if let saved = library.saved(page) {
                if saved.item.revision == page.revision {
                    Button { library.requestRemoval(saved) } label: {
                        Label("Saved", systemImage: "checkmark")
                    }
                    .accessibilityHint("Review removal of the saved copy")
                    .accessibilityIdentifier("artifacts.saved")
                    if !library.browsing && !library.showingArchives {
                        Text("This copy stays in Saved when the workspace is archived.").font(.footnote)
                    }
                } else {
                    Text("A different version is saved. Open Saved to review it.").font(.footnote)
                }
            } else if !library.browsing {
                Button { library.save(page) } label: {
                    Label("Save", systemImage: "bookmark")
                }
                .accessibilityIdentifier("artifacts.save")
                Text("Keep a copy on this Mac after archive. Deleting the workspace also deletes its copies.")
                    .font(.footnote)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct SavedArtifactPages: View {
    @ObservedObject var library: SavedArtifactLibrary
    let reader: WorkspaceArtifactReader

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading) {
                if let message = library.message {
                    Text(verbatim: message).font(.callout).accessibilityIdentifier("artifacts.saved.notice")
                }
                if library.busy {
                    ProgressView("Checking saved pages…")
                } else {
                    Button("Refresh") { library.open() }.accessibilityIdentifier("artifacts.saved.refresh")
                }
                if let list = library.list {
                    if list.entries.isEmpty {
                        ContentUnavailableView("No saved pages", systemImage: "bookmark",
                                               description: Text("Open a workspace page and choose Save to keep a copy on this Mac."))
                            .accessibilityIdentifier("artifacts.saved.empty")
                    }
                    ForEach(list.entries) { item in
                        if let space = library.access?.lookup(item) {
                            Button { library.choose(item, reader: reader) } label: {
                                HStack {
                                    Image(systemName: "bookmark.fill").foregroundStyle(.tint)
                                    VStack(alignment: .leading) {
                                        Text(verbatim: WorkspaceArtifactsView.filename(item.path)).font(.headline)
                                        Text(verbatim: space.name).font(.callout)
                                        Text("Saved \(artifactDate(item.savedMs))").font(.footnote).foregroundStyle(.secondary)
                                        if space.state == .archived {
                                            Text("Archived \(artifactDate(space.archivedMs))").font(.footnote)
                                        }
                                    }
                                    .multilineTextAlignment(.leading)
                                    Spacer()
                                    Image(systemName: "chevron.forward").font(.caption).foregroundStyle(.secondary)
                                }
                                .padding(.vertical).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("artifacts.saved.page." + item.id)
                        } else {
                            Text("Source workspace unavailable").foregroundStyle(.secondary)
                        }
                        Divider()
                    }
                }
            }
        }
    }

}

func artifactDate(_ value: UInt64) -> String {
    Date(timeIntervalSince1970: TimeInterval(value) / 1000).formatted(date: .abbreviated, time: .shortened)
}
