import Foundation

// Card A35 (lead). The commands of part 6 as the app sends them: files, the
// diff, pushes and pull requests, usage. CONTRACTS-6.md sections 3, 4, 5
// and 10. An error of the host is thrown as `CommandError`.

/// Every page of `list_files` of a workspace, together.
public struct FileListing: Equatable, Sendable {
    public var items: [FileItem] = []
    /// `FileList.cut` of a page was true.
    public var cut = false
    /// The sum of `FileList.skipped_names` of the pages.
    public var skippedNames = 0

    public init() {}

    /// The files that git names as changed: every state but `clean` and
    /// `ignored`. The pull request sheet says how many are not committed.
    public var uncommitted: Int {
        items.filter { $0.state != .clean && $0.state != .ignored }.count
    }
}

extension FileItem {
    /// An entry of `list_files`.
    public init(_ entry: PWFileEntry) {
        let kind: FileItemKind =
            switch entry.kind {
            case .link: .link
            case .submodule: .submodule
            default: .file
            }
        let state: FileState =
            switch entry.git {
            case .modified: .modified
            case .added: .added
            case .deleted: .deleted
            case .renamed: .renamed
            case .untracked: .untracked
            case .conflict: .conflict
            case .ignored: .ignored
            default: .clean
            }
        self.init(path: entry.path, kind: kind, state: state, bytes: entry.bytes)
    }
}

extension UsageRowValue {
    /// A row of `usage_report`. A bucket that no row reported is `nil`.
    public init(_ row: PWUsageRow) {
        self.init(keys: row.keys)
        func value(_ sum: PWUsageSum) -> UInt64? { sum.reported > 0 ? sum.value : nil }
        turns = row.turns
        inputNew = value(row.inputNew)
        cacheRead = value(row.cacheRead)
        cacheWrite = value(row.cacheWrite)
        output = value(row.output)
        reasoning = value(row.reasoning)
        costUsd = row.costReportedUsd
        durationMs = row.durationMs
        calls = row.calls
        failures = row.failures
        outputBytes = row.outputBytes
        sharedTurns = row.sharedTurns
        tsMs = row.tsMs
        chatID = row.chatID
        turnID = row.turnID
    }
}

extension LimitPoint {
    /// A sample of `limit_history`, under its standard window.
    public init(_ sample: PWLimitSample) {
        self.init(
            tsMs: sample.tsMs, account: sample.account, window: sample.standardWindow.isEmpty ? sample.window : sample.standardWindow,
            usedPercent: sample.hasUsedPercent ? sample.usedPercent : nil, resetsAtMs: sample.resetsAtMs,
            trigger: sample.trigger, chatID: sample.chatID, turnID: sample.turnID, kind: sample.agent)
    }
}

extension UsageKeyName {
    /// The key of the schema.
    public var key: PWUsageKey {
        switch self {
        case .day: .day
        case .dayHour: .dayHour
        case .hour: .hour
        case .weekday: .weekday
        case .agent: .agent
        case .account: .account
        case .model: .model
        case .organization: .organization
        case .workspace: .workspace
        case .chat: .chat
        case .turn: .turn
        case .tool: .tool
        case .source: .source
        }
    }
}

extension Connection {
    /// Every page of `list_files` (CONTRACTS-6.md 3.2): it asks again with
    /// `after` = the last path while `more` is true.
    public func listFiles(workspaceID: String) async throws -> FileListing {
        var listing = FileListing()
        var after = ""
        while true {
            var list = PWListFiles()
            list.workspaceID = workspaceID
            list.after = after
            guard case .files(let page) = try await result(of: .listFiles(list)) else { throw Self.otherKind }
            listing.items.append(contentsOf: page.entries.map(FileItem.init))
            listing.cut = listing.cut || page.cut
            listing.skippedNames += Int(page.skippedNames)
            // A page with `more` and no entry would never end.
            guard page.more, let last = page.entries.last?.path, last != after else { return listing }
            after = last
        }
    }

    /// Card A923. `search_files` (CONTRACTS-9.md 1.1): every line of the
    /// workspace that holds `query`, as typed, grouped by file. It is new in
    /// protocol 2: on a connection of version 1 nothing is sent, and it
    /// throws what such a host would answer (section 3).
    public func searchFiles(workspaceID: String, query: String) async throws -> PWSearchResults {
        guard connectionVersion != 1 else { throw CommandError(code: .invalidArgument, message: "This command needs protocol 2.") }
        var search = PWSearchFiles()
        search.workspaceID = workspaceID
        search.query = query
        guard case .searchResults(let results) = try await result(of: .searchFiles(search)) else { throw Self.otherKind }
        return results
    }

    /// `read_file` from offset 0. `maxBytes` 0: only the revision.
    public func readFile(workspaceID: String, path: String, maxBytes: Int = Limits.fileReadMaxBytes) async throws -> PWFileContent {
        var read = PWReadFile()
        read.workspaceID = workspaceID
        read.path = path
        read.maxBytes = UInt32(clamping: maxBytes)
        guard case .file(let file) = try await result(of: .readFile(read)) else { throw Self.otherKind }
        return file
    }

    /// `write_file` over a file that was read at `baseRevision`. `written`
    /// false in the answer: the file has another revision now, and nothing
    /// was written.
    /// With `create` (and an empty `baseRevision`): a new file, where
    /// nothing may exist (3.4 rule 2).
    public func writeFile(workspaceID: String, path: String, baseRevision: String, data: Data, create: Bool = false) async throws -> PWFileContent {
        var write = PWWriteFile()
        write.workspaceID = workspaceID
        write.path = path
        write.baseRevision = baseRevision
        write.data = data
        write.create = create
        guard case .file(let file) = try await result(of: .writeFile(write)) else { throw Self.otherKind }
        return file
    }

    public func diffWorkspace(workspaceID: String) async throws -> PWWorkspaceDiff {
        var diff = PWDiffWorkspace()
        diff.workspaceID = workspaceID
        guard case .diff(let answer) = try await result(of: .diffWorkspace(diff)) else { throw Self.otherKind }
        return answer
    }

    public func diffFile(workspaceID: String, path: String, oldPath: String = "") async throws -> PWFileDiff {
        var diff = PWDiffFile()
        diff.workspaceID = workspaceID
        diff.path = path
        diff.oldPath = oldPath
        guard case .fileDiff(let answer) = try await result(of: .diffFile(diff)) else { throw Self.otherKind }
        return answer
    }

    /// `push_branch`. The answer is the open pull request of the branch,
    /// or `nil` when it has none (`done`).
    @discardableResult
    public func pushBranch(workspaceID: String, force: Bool) async throws -> PWPullRequest? {
        var push = PWPushBranch()
        push.workspaceID = workspaceID
        push.force = force
        switch try await result(of: .pushBranch(push)) {
        case .pullRequest(let pullRequest): return pullRequest
        case .done: return nil
        default: throw Self.otherKind
        }
    }

    /// `create_pull_request`. `nil`: the pull request was made and could
    /// not be read back; the `git:` stream shows it (decision 19).
    @discardableResult
    public func createPullRequest(workspaceID: String, title: String, body: String, draft: Bool) async throws -> PWPullRequest? {
        var create = PWCreatePullRequest()
        create.workspaceID = workspaceID
        create.title = title
        create.body = body
        create.draft = draft
        switch try await result(of: .createPullRequest(create)) {
        case .pullRequest(let pullRequest): return pullRequest
        case .done: return nil
        default: throw Self.otherKind
        }
    }

    public func usageQuery(fromMs: UInt64, toMs: UInt64, groupBy: [UsageKeyName], utcOffsetMinutes: Int) async throws -> PWUsageReport {
        var query = PWUsageQuery()
        query.fromMs = fromMs
        query.toMs = toMs
        query.groupBy = groupBy.map(\.key)
        query.utcOffsetMinutes = Int32(clamping: utcOffsetMinutes)
        guard case .usageReport(let report) = try await result(of: .usageQuery(query)) else { throw Self.otherKind }
        return report
    }

    /// Every page of `limit_history` (CONTRACTS-6.md 10.2): it asks again
    /// with `from_ms` = the last `ts_ms` + 1 while `cut` is true, at most
    /// `pages` times. `cut` of the answer: more would follow.
    public func limitHistory(fromMs: UInt64, toMs: UInt64, bucketMs: UInt64 = 0, pages: Int = 8) async throws -> PWLimitSamples {
        var all = PWLimitSamples()
        var from = fromMs
        for _ in 0..<max(1, pages) {
            var history = PWLimitHistory()
            history.fromMs = from
            history.toMs = toMs
            history.bucketMs = bucketMs
            guard case .limitSamples(let page) = try await result(of: .limitHistory(history)) else { throw Self.otherKind }
            all.samples.append(contentsOf: page.samples)
            all.cut = page.cut
            guard page.cut, let last = page.samples.last?.tsMs, last + 1 > from else { return all }
            from = last + 1
        }
        return all
    }
}

// Round 3 of card A35: archive, restore and delete (CONTRACTS-6.md section 7).
// Each call makes a new `command_id`: a resend after a failed step must
// not get the stored error of the try before (decision 33).

extension LostEntry {
    /// An entry of `ArchivePreview.lost`. A reason that this app does not
    /// know reads as "ignored": the entry is still shown and chosen for.
    public init(_ lost: PWLostFile) {
        let reason: LostReason =
            switch lost.why {
            case .tooLarge: .tooLarge
            case .changedCopy: .changedCopy
            case .nestedRepo: .nestedRepo
            case .changedBytes: .changedBytes
            default: .ignored
            }
        self.init(path: lost.path, bytes: lost.bytes, reason: reason, count: Int(lost.count))
    }
}

extension LostChoice {
    /// The choice of the schema.
    public var choice: PWLostChoice {
        switch self {
        case .moveToShared: .moveToShared
        case .keep: .keep
        case .delete: .delete
        }
    }
}

extension Connection {
    public func previewArchive(workspaceID: String) async throws -> PWArchivePreview {
        var preview = PWPreviewArchive()
        preview.workspaceID = workspaceID
        guard case .archivePreview(let answer) = try await result(of: .previewArchive(preview)) else { throw Self.otherKind }
        return answer
    }

    /// `archive_workspace` with one choice for each entry of the preview.
    /// It answers at the end of the archive.
    @discardableResult
    public func archiveWorkspace(workspaceID: String, choices: [ChosenEntry]) async throws -> PWWorkspace {
        var archive = PWArchiveWorkspace()
        archive.workspaceID = workspaceID
        archive.choices = choices.map { chosen in
            var choice = PWArchiveChoice()
            choice.path = chosen.path
            choice.choice = chosen.choice.choice
            return choice
        }
        guard case .workspace(let workspace) = try await result(of: .archiveWorkspace(archive)) else { throw Self.otherKind }
        return workspace
    }

    @discardableResult
    public func restoreWorkspace(workspaceID: String) async throws -> PWWorkspace {
        var restore = PWRestoreWorkspace()
        restore.workspaceID = workspaceID
        guard case .workspace(let workspace) = try await result(of: .restoreWorkspace(restore)) else { throw Self.otherKind }
        return workspace
    }

    /// `delete_workspace` of an archived workspace, with its name as the
    /// owner typed it.
    public func deleteWorkspace(workspaceID: String, name: String) async throws {
        var delete = PWDeleteWorkspace()
        delete.workspaceID = workspaceID
        delete.name = name
        guard case .done = try await result(of: .deleteWorkspace(delete)) else { throw Self.otherKind }
    }
}
