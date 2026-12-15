import SwiftUI

struct SavedArtifactControls: View {
    @ObservedObject var library: SavedArtifactLibrary
    let reader: WorkspaceArtifactReader
    let page: WorkspaceArtifact

    var notice: String? {
        if let message = library.message { return message }
        guard let saved = library.saved(page), saved.item.revision != page.revision else { return nil }
        return SavedArtifactLibrary.differentVersion
    }

    var body: some View {
        VStack(alignment: .leading) {
            if let message = notice {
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
                    if library.message == nil && !library.browsing && !library.showingArchives {
                        Text("This copy stays in Saved when the workspace is archived.").font(.footnote)
                    }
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
        GeometryReader { available in
            ScrollView {
                VStack(alignment: .leading) {
                    if let message = library.message {
                        Text(verbatim: message).font(.callout).accessibilityIdentifier("artifacts.saved.notice")
                    }
                    HStack {
                        if library.busy {
                            ProgressView("Checking saved pages…")
                        } else {
                            Button("Refresh") { library.open() }.accessibilityIdentifier("artifacts.saved.refresh")
                            if library.access?.supportsArchives == true {
                                Button { library.showArchives() } label: { Label("Archived", systemImage: "archivebox") }
                                    .accessibilityIdentifier("artifacts.archived")
                            }
                        }
                    }
                    if let list = library.list {
                        SavedArtifactGrid(library: library, list: list, reader: reader, width: available.size.width)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

func artifactDate(_ value: UInt64) -> String {
    Date(timeIntervalSince1970: TimeInterval(value) / 1000).formatted(date: .abbreviated, time: .shortened)
}
