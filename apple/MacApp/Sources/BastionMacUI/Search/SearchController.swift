import AppKit
import BastionKit

// Card A923. The Search tab of the dock on the engine's `search_files`
// (CONTRACTS-9.md section 4): one field, every line of the selected
// workspace that holds the text, grouped by file, a click opens the line.
// It asks `SEARCH_DEBOUNCE` after the last key; an answer of an older query
// or of another workspace is dropped; each workspace keeps its query. The
// fixture mode searches the sample's files in place of a host
// (`ReviewSample.searchFiles`). A host of protocol 1 has no search: the tab
// says to update it (section 3).

/// The Search tab of one dock window: what it shows and what it asks.
@MainActor
public final class SearchController {
    /// The id of the tab in the dock.
    public static let panelID = "search"

    // MARK: What the owner gives

    var selection: @MainActor () -> WorkSelection? = { nil }
    /// The hosts and their chips: the name of a host that needs an update.
    var hosts: @MainActor () -> [WorkHost] = { [] }
    var connection: @MainActor (String) -> Connection? = { _ in nil }
    /// The fixture mode: the texts of the sample's files, searched here in
    /// place of a host. `nil`: the host is asked.
    var sample: @MainActor () -> [String: String]? = { nil }
    /// Opens a file at a line (`ReviewController.openFile(_:line:)`).
    var openLine: @MainActor (_ path: String, _ line: Int) -> Void = { _, _ in }

    // MARK: State

    /// The view of the tab.
    let view = SearchView()
    /// The workspace searched: the selected one, when it is ready.
    public private(set) var key: ReviewController.Key?
    /// What the owner typed in each workspace.
    private var queries: [ReviewController.Key: String] = [:]
    /// The answer on the screen, `nil` before a search.
    private(set) var results: BNSearchResults?
    /// The text of the last search that failed, "" when it did not.
    private(set) var error = ""
    /// The protocol of each host's connection, as last read.
    private var versions: [String: UInt32] = [:]
    private var reading: Set<String> = []
    /// Grows at each new query and each other workspace: an answer for an
    /// older number is dropped.
    private var ticket = 0
    /// The wait after the last key.
    private var waiting: Task<Void, Never>?
    private var searching: Task<Void, Never>?
    private var resultTicket = 0
    private weak var dock: DockView?

    init() {
        view.onQuery = { [weak self] text in self?.typed(text) }
        view.onOpen = { [weak self] path, line in self?.openLine(path, line) }
        // No workspace until the first `follow` finds one.
        render()
    }

    /// The tab of the dock: it takes the keyboard when the owner brings it
    /// forward (a click on its tab, a drop, the "+").
    var panel: DockPanel { DockPanel(id: Self.panelID, title: "Search", view: view) }

    func join(_ dock: DockView) {
        self.dock = dock
        dock.onUse.append { [weak self] panel in
            guard panel == Self.panelID else { return }
            self?.view.takeKeyboard()
        }
    }

    /// ⇧⌘F and the command bar's "Search: Find in files": the tab comes
    /// forward, opened beside the review's tabs when it was closed, and the
    /// field's text is selected.
    public func show() {
        guard let dock else { return }
        let tools = DockReviewHost.kinds.map(DockReviewHost.panelID)
        let beside = tools.lazy.compactMap { dock.model.group(holding: $0)?.id }.first
        dock.change { $0.add(Self.panelID, to: beside) }
        dock.window?.contentView?.layoutSubtreeIfNeeded()
        view.takeKeyboard()
    }

    /// Puts `query` in the field and searches it now, with no wait: the
    /// fixture's `--search`.
    public func find(_ query: String) {
        guard let key else { return }
        queries[key] = query
        view.setQuery(query)
        ask(query)
    }

    // MARK: Following the selection

    /// The selected workspace, when it is one that can be searched: ready.
    private var ready: ReviewController.Key? {
        guard let selection = selection(), selection.workspace.state == .ready else { return nil }
        return ReviewController.Key(hostID: selection.hostID, workspaceID: selection.workspace.workspaceID)
    }

    /// Follows the selection. Another workspace shows its own query, and
    /// asks again for it. The owner calls it at each change it draws.
    public func follow() {
        let next = ready
        if let next { readVersion(of: next.hostID) }
        guard next != key else { return }
        key = next
        cancelSearch()
        results = nil
        error = ""
        let query = next.flatMap { queries[$0] } ?? ""
        view.setQuery(query)
        // Never leave files from the last workspace clickable while this one loads.
        render()
        if next != nil, Self.isSearchable(query) {
            ask(query)
        }
    }

    /// Reads the protocol of the host's connection; a change shows (an old
    /// host has no search) and asks again.
    private func readVersion(of hostID: String) {
        guard sample() == nil, !reading.contains(hostID), let connection = connection(hostID) else { return }
        reading.insert(hostID)
        Task {
            let version = await connection.connectionVersion
            reading.remove(hostID)
            guard let version, versions[hostID] != version else { return }
            let wasOld = versions[hostID] == 1
            versions[hostID] = version
            guard wasOld != (version == 1), key?.hostID == hostID else { return }
            if !wasOld {
                render()
            } else if let key, let query = queries[key], Self.isSearchable(query) {
                ask(query)
            } else {
                render()
            }
        }
    }

    // MARK: Asking

    /// Cancel also drops the command from the queue on reconnect.
    private func cancelSearch() {
        ticket += 1
        waiting?.cancel()
        waiting = nil
        searching?.cancel()
        searching = nil
    }

    /// A query of fewer than `SEARCH_QUERY_MIN_CHARS` characters, once the
    /// spaces at both ends are left out, asks nothing (CONTRACTS-9.md 1.1.1).
    static func isSearchable(_ query: String) -> Bool {
        query.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.count >= Limits.searchQueryMinChars
    }

    /// The owner typed: the list goes at once when the query is too short,
    /// else the search waits `SEARCH_DEBOUNCE` for the next key.
    private func typed(_ text: String) {
        guard let key else { return }
        queries[key] = text
        cancelSearch()
        guard Self.isSearchable(text) else {
            results = nil
            error = ""
            render()
            return
        }
        let mine = ticket
        waiting = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(Limits.searchDebounce))
            } catch {
                return
            }
            guard let self, mine == self.ticket else { return }
            self.ask(text)
        }
    }

    /// Searches `query` in the workspace on the screen now. The answer is
    /// used only while no newer query and no other workspace came.
    private func ask(_ query: String) {
        cancelSearch()
        guard let key, Self.isSearchable(query) else {
            results = nil
            error = ""
            render()
            return
        }
        if let files = sample() {
            results = SearchSample.results(files, query: query)
            resultTicket = ticket
            error = ""
            render()
            return
        }
        guard versions[key.hostID] != 1 else {
            render()
            return
        }
        guard let connection = connection(key.hostID) else {
            error = "no connection to this host"
            render()
            return
        }
        let mine = ticket
        searching = Task { [weak self] in
            let outcome: Result<BNSearchResults, CommandError>
            do {
                outcome = .success(try await connection.searchFiles(workspaceID: key.workspaceID, query: query))
            } catch let failure as CommandError {
                outcome = .failure(failure)
            } catch {
                outcome = .failure(CommandError(code: .unspecified, message: "\(error)"))
            }
            // Found on a host of protocol 1 only now (its connection was not ready before): the update line.
            let old = if case .failure = outcome { await connection.connectionVersion == 1 } else { false }
            guard let self, mine == ticket, key == self.key else { return }
            searching = nil
            if old { versions[key.hostID] = 1 }
            switch outcome {
            case .success(let found):
                results = found
                resultTicket = mine
                error = ""
            case .failure(let failure):
                // The last list stays under the error.
                error = failure.message
            }
            render()
        }
    }

    // MARK: What the tab shows

    /// Gives the view what it shows now.
    func render() {
        view.apply(model)
    }

    /// The model of the view, from the state.
    var model: SearchViewModel {
        var model = SearchViewModel()
        guard let key else {
            model.quiet = "Search comes with workspaces."
            return model
        }
        if versions[key.hostID] == 1 {
            let name = hosts().first { $0.chip.id == key.hostID }?.chip.name ?? "this host"
            model.quiet = "Update Bastion on \(PairSheetModel.shown(name)) to search its files."
            return model
        }
        // The web's words: a query too short says so, as on the web.
        if !Self.isSearchable(queries[key] ?? "") { model.status = "Type two letters or more." }
        if let results {
            model.resultTicket = resultTicket
            model.files = results.files
            let shown = results.files.reduce(0) { $0 + $1.lines.count }
            model.more = max(0, Int(results.lineCount) - shown)
            model.status = Self.counts(results)
        }
        if !error.isEmpty { model.status = "The search failed: \(error)" }
        return model
    }

    /// "<n> results in <m> files", each count with "+" when the count
    /// stopped before the end; "Nothing found." with none (the web's words).
    static func counts(_ results: BNSearchResults) -> String {
        guard results.matchCount > 0 || !results.files.isEmpty else { return "Nothing found." }
        let more = results.complete ? "" : "+"
        let matches = Int(results.matchCount)
        let files = Int(results.fileCount)
        return "\(count(matches))\(more) result\(matches == 1 ? "" : "s") in \(count(files))\(more) file\(files == 1 ? "" : "s")"
    }

    /// A count as the web writes it (`toLocaleString("en-US")`): 1,204.
    static func count(_ value: Int) -> String {
        value.formatted(.number.locale(Locale(identifier: "en_US")))
    }
}
