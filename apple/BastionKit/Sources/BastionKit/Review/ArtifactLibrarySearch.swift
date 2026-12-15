import SwiftUI

/// A filter over the displayed metadata. The original entries and path indices
/// still identify the page to open, even when two names look identical.
struct ArtifactLibrarySearch {
    let visit = UUID()
    private(set) var text = ""
    private var term = ""

    mutating func update(_ text: String) {
        self.text = text
        term = text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func matches(_ path: String, workspace: String, project: String = "") -> Bool {
        term.isEmpty || path.localizedStandardContains(term) || workspace.localizedStandardContains(term)
            || project.localizedStandardContains(term)
    }

    @MainActor func saved(_ list: SavedArtifactList, access: SavedArtifactAccess?) -> [SavedArtifactList.Entry] {
        guard !term.isEmpty else { return list.entries }
        return list.entries.filter { item in
            guard let space = access?.lookup(item) else { return false }
            return matches(item.path, workspace: space.name)
        }
    }

    func summary(_ count: Int) -> String? {
        guard !term.isEmpty else { return nil }
        switch count {
        case 0: return "No matching pages"
        case 1: return "1 matching page"
        default: return "\(count) matching pages"
        }
    }
}

struct ArtifactLibrarySearchField: View {
    @ObservedObject var library: SavedArtifactLibrary
    let matches: Int

    var body: some View {
        let visit = library.search.visit
        let label = library.showingArchives ? "Search archived pages" : "Search saved pages"
        VStack(alignment: .leading) {
            HStack {
                TextField(label, text: Binding(get: { library.search.text }, set: { library.filter($0, visit: visit) }))
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    .privacySensitive()
                    .accessibilityLabel(Text(verbatim: label))
                    .accessibilityIdentifier("artifacts.search")
                if !library.search.text.isEmpty {
                    Button("Clear") { library.filter("", visit: visit) }
                        .fixedSize()
                        .accessibilityLabel("Clear page search")
                        .accessibilityIdentifier("artifacts.search.clear")
                }
            }
            if let summary = library.search.summary(matches) {
                Text(verbatim: summary).font(.subheadline)
                    .accessibilityIdentifier("artifacts.search.count")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
