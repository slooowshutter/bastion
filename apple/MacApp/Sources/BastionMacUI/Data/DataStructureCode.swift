import BastionKit
import SwiftUI

/// A separate search so opening a Structure page never starts a workspace
/// search and cancelling a lookup cannot stop an unrelated database command.
@MainActor
final class DataStructureCode: ObservableObject {
    struct Source {
        let key: ReviewController.Key
        let listing: ChatFileListing?
        let open: @MainActor (ChatFileReference) -> Void
    }

    struct Match: Identifiable {
        let path: String
        let line: Int?
        let linked: Bool
        let ticket: UUID
        var id: Data { Data(path.utf8) }
    }

    @Published private(set) var matches: [Match] = []
    @Published private(set) var status = ""
    @Published private var pending: Task<Void, Never>?
    private var ticket = UUID()
    private weak var listing: ChatFileListing?
    var running: Bool { pending != nil }

    static func searchable(_ name: String) -> Bool {
        // The host trims the query. A quoted SQL name with edge spaces
        // would search for a different object.
        SearchController.isSearchable(name) && name.utf8.count <= Limits.searchQueryMaxBytes &&
            name.trimmingCharacters(in: .whitespacesAndNewlines) == name &&
            name.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil
    }

    private func source(_ model: DataModel, name: String, revision: UUID) -> Source? {
        guard model.structureCode === self, model.gridID == revision, model.browsing, model.page == .structure,
              !model.busy, model.selected != nil, let object = model.object, object.name.utf8.elementsEqual(name.utf8),
              model.structure?.object == object, !model.hostID.isEmpty, !model.workspaceID.isEmpty,
              let source = model.codeSource(),
              source.key.hostID == model.hostID, source.key.workspaceID == model.workspaceID,
              source.listing == nil || source.listing?.workspace == source.key else { return nil }
        return source
    }

    func cancel() {
        guard running || !matches.isEmpty || !status.isEmpty else { return }
        ticket = UUID()
        pending?.cancel()
        pending = nil
        listing = nil
        matches = []
        status = ""
    }

    func find(_ name: String, model: DataModel, revision: UUID) {
        guard model.gridID == revision, Self.searchable(name), !running else { return }
        cancel()
        guard let origin = source(model, name: name, revision: revision) else {
            status = "Workspace search is unavailable."
            return
        }
        let query = BNSearchFiles.with {
            $0.workspaceID = model.workspaceID
            $0.query = name
        }
        let mine = ticket
        let files = origin.listing
        pending = Task { [weak self, weak model] in
            guard let self, let model, !Task.isCancelled, mine == ticket else { return }
            defer { if mine == ticket { pending = nil } }
            guard let active = source(model, name: name, revision: revision), active.listing === files else { return }
            let result: BNSearchResults
            do {
                guard case .searchResults(let answer) = try await model.request(.searchFiles(query)) else {
                    throw DataModel.unexpected
                }
                result = answer
            } catch {
                guard mine == ticket, !Task.isCancelled, let latest = source(model, name: name, revision: revision),
                      latest.listing === files else { return }
                let code = (error as? CommandError)?.code ?? .unspecified
                status = "Workspace search failed (\(code)). Try again."
                return
            }
            guard mine == ticket, !Task.isCancelled, let latest = source(model, name: name, revision: revision),
                  latest.listing === files else { return }
            display(result, files: files)
        }
    }

    private func display(_ result: BNSearchResults, files: ChatFileListing?) {
        // Search replies include file contents. Keep only paths and positions.
        listing = files
        var seen = Set<Data>()
        let byPath = Dictionary(grouping: result.files) { Data($0.path.utf8) }
        matches = result.files.compactMap { file in
            let id = Data(file.path.utf8)
            guard seen.insert(id).inserted, let parsed = ChatRows.relativeFile(file.path),
                  parsed.line == nil, parsed.path.utf8.elementsEqual(file.path.utf8) else { return nil }
            let line = byPath[id]?.lazy.flatMap(\.lines).first { $0.line > 0 }.map { Int($0.line) }
            let linked = line != nil && files?.reference(file.path) != nil
            return Match(path: file.path, line: line, linked: linked, ticket: ticket)
        }
        let empty = result.fileCount == 0 && result.files.isEmpty
        var text = empty ? (result.complete ? "No files mention this name." : "No matches found so far.") : SearchController.counts(result)
        if !result.complete { text += " Search incomplete." }
        let lines = result.files.reduce(0) { $0 + $1.lines.count }
        if matches.count < result.fileCount || lines < result.lineCount ||
            result.files.contains(where: { $0.lines.contains(where: \.cut) }) {
            text += " Some matches were shortened or omitted."
        }
        status = text
    }

    func open(_ match: Match, model: DataModel, name: String, revision: UUID) {
        guard match.ticket == ticket, match.linked, let line = match.line, let listing,
              matches.contains(where: { $0.id == match.id && $0.line == line && $0.linked }),
              let current = source(model, name: name, revision: revision), current.listing === listing,
              let file = listing.reference("\(match.path):\(line)"), file.line == line,
              file.path.utf8.elementsEqual(match.path.utf8) else { return }
        current.open(file)
    }
}

struct DataStructureCodeView: View {
    let model: DataModel
    @ObservedObject var search: DataStructureCode
    let name: String
    let revision: UUID

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("In the code").font(DataLook.ui(14, .semibold))
                Spacer(minLength: 0)
                if search.running {
                    Button("Cancel search") { search.cancel() }
                } else {
                    Button { search.find(name, model: model, revision: revision) } label: {
                        Label("Search in files", systemImage: "magnifyingglass")
                    }
                    .disabled(model.busy || !DataStructureCode.searchable(name))
                }
            }
            if !DataStructureCode.searchable(name) {
                Text("This name can’t be searched exactly.").foregroundStyle(DataLook.mute)
            } else {
                Text("Finds text matches, including comments and parts of longer names.")
                    .foregroundStyle(DataLook.mute)
            }
            if !search.status.isEmpty { Text(search.status).foregroundStyle(DataLook.soft) }
            ForEach(search.matches) { match in
                Button { search.open(match, model: model, name: name, revision: revision) } label: {
                    HStack {
                        Image(systemName: "doc.text").foregroundStyle(DataLook.mute)
                        let path = match.path as NSString
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: path.lastPathComponent).underline(match.linked)
                            if !path.deletingLastPathComponent.isEmpty {
                                Text(verbatim: path.deletingLastPathComponent).foregroundStyle(DataLook.mute)
                            }
                        }
                        .lineLimit(1).truncationMode(.middle)
                    }
                }
                .disabled(!match.linked)
                .accessibilityLabel(Text(verbatim: match.path))
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .onDisappear { search.cancel() }
    }
}
