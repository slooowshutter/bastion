import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias S = PhoneTheme.ChatsSheet
private typealias M = PhoneTheme.Metric

/// A host's progress carries line counts, never paths. Read one workspace list
/// for the settled chat, independent of title, typing and progress timestamps.
struct PhoneChangesPreview {
    struct ID: Equatable, Sendable {
        let key: PhoneGitKey
        let host: String?
        let connection: ObjectIdentifier?
        let scope: PhoneChangesEntry.Scope?
        let chat: String
        let project: String
        let created: UInt64
        let branch: String
        let added: UInt32?
        let removed: UInt32?
    }

    let id: ID
    let entry: PhoneChangesEntry
    var steps: PhoneStepFile.Source?

    @MainActor
    static func live(_ model: PhoneModel, entry: PhoneChangesEntry?, values: ChatValues) -> Self? {
        guard let entry, !values.thread, values.connected, !values.running, !ChatScreen.isWaiting(values),
            values.recordID?.utf8.elementsEqual(entry.id.recordID.utf8) == true,
            values.workspace.id.utf8.elementsEqual(entry.id.workspaceID.utf8),
            values.tabs.count(where: \.selected) == 1, values.tabs.count(where: { $0.id == values.chatID }) == 1,
            values.tabs.first(where: \.selected)?.id.utf8.elementsEqual(values.chatID.utf8) == true,
            let selected = model.chat, !values.blocks.isEmpty
        else { return nil }

        let key = entry.id
        let chat = values.chatID
        let current: @MainActor @Sendable () -> ID? = {
            guard model.chatRecordID == key.recordID, model.chat === selected, selected.chatID.utf8.elementsEqual(chat.utf8),
                !model.chatCatchingUp, selected.state.chat.workspaceID.utf8.elementsEqual(key.workspaceID.utf8),
                let source = entry.source(), source.key == key else { return nil }
            let git = model.gitWatchers[key] == nil ? nil : model.gits[key]
            return revision(source: source, chat: chat, hosts: model.hosts, git: git)
        }
        guard let id = current(), id.created == UInt64(exactly: values.workspace.created),
              id.branch.utf8.elementsEqual(values.workspace.branch.utf8),
              id.project.utf8.elementsEqual(values.projectID.utf8) else { return nil }
        return Self(id: id, entry: PhoneChangesEntry(id: key) {
            guard current() == id else { return nil }
            return entry.source()?.bound(to: { current() == id })
        }, steps: PhoneStepFile.Source(model, values: values))
    }

    static func revision(source: PhoneChangesSource, chat: String, hosts: [PhoneHost], git: PhoneGit?) -> ID? {
        let key = source.key
        guard PhoneChangesEntry.available(key, on: hosts),
            let host = hosts.first(where: { $0.id == key.recordID }),
            let space = host.work.workspaces.first(where: { $0.workspaceID == key.workspaceID }),
            !space.branch.isEmpty, git?.ended == nil,
            host.work.chats.count(where: { $0.chatID == chat }) == 1,
            let tab = host.work.chats.first(where: { $0.chatID == chat }), tab.chatID.utf8.elementsEqual(chat.utf8),
            tab.workspaceID.utf8.elementsEqual(key.workspaceID.utf8),
            tab.state != .starting, tab.state != .running, tab.state != .compacting
        else { return nil }
        let progress = host.work.progress[key.workspaceID].flatMap { $0.workspaceID == key.workspaceID ? $0 : nil }
        let state = git?.state
        guard state != nil || progress != nil else { return nil }
        if let state, !state.branch.utf8.elementsEqual(space.branch.utf8) || !state.fetchError.isEmpty { return nil }
        let counted = state.flatMap { $0.hasLinesAdded && $0.hasLinesRemoved ? $0 : nil }
        return ID(
            key: key, host: host.record.firstHostID, connection: source.connectionID, scope: source.scope, chat: chat, project: space.projectID,
            created: space.createdMs, branch: space.branch,
            added: counted?.linesAdded ?? progress.flatMap { $0.hasLinesAdded ? $0.linesAdded : nil },
            removed: counted?.linesRemoved ?? progress.flatMap { $0.hasLinesRemoved ? $0.linesRemoved : nil })
    }

    @MainActor
    func read() async -> PhoneChangesSummary? {
        guard let source = entry.source(), source.key == id.key, source.connectionID == id.connection, source.scope == id.scope else { return nil }
        let owner = steps?.owner
        let state = steps?.current()?.state
        let load = PhoneChangesLoad<PhoneChangesSummary?>()
        await load.read(machine: source.machine) {
            let diff = try await source.list()
            var summary = PhoneChangesSummary(diff)
            if let state, let owner {
                summary?.stepOwner = owner
                summary?.stepFiles = PhoneStepFile.links(in: state, diff: diff)
            }
            return summary
        }
        guard case .success(let summary) = load.result, let current = entry.source(),
            current.key == id.key, current.connectionID == id.connection, current.scope == id.scope else { return nil }
        return summary
    }
}

/// The Mac counts text changes before cutting the list. Neither the visible
/// rows nor the shorter chat preview can be used to reconstruct that total.
struct PhoneChangesList: Sendable {
    let diff: BNWorkspaceDiff
    let totals: (added: UInt64, removed: UInt64)?
    let notes: [String]

    init(_ diff: BNWorkspaceDiff) {
        self.diff = diff
        let unknown = diff.files.contains { !$0.binary && (!$0.hasAdded || !$0.hasRemoved) }
        let countedBeyondCut = diff.cut && (diff.added > 0 || diff.removed > 0)
        let measured = countedBeyondCut || diff.files.contains(where: { !$0.binary })
        totals = !unknown && measured ? (diff.added, diff.removed) : nil
        var details = [String]()
        if diff.cut {
            details.append(totals == nil ? "Partial list" : "Partial list. Totals cover listed and unlisted text files")
        }
        if !diff.skipped.isEmpty {
            details.append("\(diff.skipped.count) skipped" + (totals == nil ? "" : " and excluded from totals"))
        }
        if diff.files.contains(where: \.binary) { details.append("Binary files excluded from line totals") }
        if unknown { details.append("Line totals unavailable") }
        notes = details
    }
}

struct PhoneChangesSummary: Sendable {
    struct Row: Sendable {
        static let boxes = 5
        let folder: String
        let name: String
        let isNew: Bool
        let green: Int?
        let detail: String?
        let spoken: String

        init(_ file: BNDiffEntry) {
            let path = Self.safe(file.path)
            let start = path.lastIndex(of: "/").map { path.index(after: $0) } ?? path.startIndex
            folder = String(path[..<start])
            name = String(path[start...])
            isNew = file.status == .added
            let status = file.status == .renamed ? "Renamed from " + Self.safe(file.oldPath) : file.phoneChangeStatus
            let total = Double(file.added) + Double(file.removed)
            detail = file.binary ? "Binary" : file.hasAdded && file.hasRemoved ? nil : "Unknown"
            green = detail == nil && total > 0 ? Int((Double(file.added) / total * Double(Self.boxes)).rounded()) : nil
            let count = detail ?? "\(file.added) added, \(file.removed) removed"
            spoken = "\(path), \(status), \(count)"
        }

        private static func safe(_ path: String) -> String {
            guard PhoneChangesSource.valid(path), !path.unicodeScalars.contains(where: { $0.properties.isBidiControl }) else {
                return "Invalid path"
            }
            return path
        }
    }

    let title: String
    let rows: [Row]
    let totals: (added: UInt64, removed: UInt64)?
    let notes: String
    let spoken: String
    var stepOwner: PhoneStepFile.Owner?
    var stepFiles: [String: PhoneStepFile] = [:]

    init?(_ diff: BNWorkspaceDiff) {
        let count = diff.files.count
        guard count > 0 || !diff.skipped.isEmpty || diff.cut else { return nil }
        let partial = diff.cut || !diff.skipped.isEmpty
        let noun = count == 1 ? "file" : "files"
        title = count == 0 ? "Workspace changes" : "\(count) \(noun) " + (partial ? "listed" : "changed")
        rows = diff.files.prefix(PhoneTheme.Steps.blockLines).map(Row.init)
        let list = PhoneChangesList(diff)
        totals = list.totals
        var details = list.notes
        if count > rows.count { details.insert("\(count - rows.count) more listed", at: 0) }
        notes = details.joined(separator: " · ")
        var labels = ["Workspace changes"]
        if count > 0 { labels.append(title) }
        if let totals { labels.append("\(totals.added) added, \(totals.removed) removed") }
        if !notes.isEmpty { labels.append(notes) }
        spoken = (labels + rows.map(\.spoken)).joined(separator: ", ")
    }
}

struct PhoneChangesCard: View {
    let summary: PhoneChangesSummary
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: S.rowDot) {
                    Image(systemName: "doc.badge.plus").foregroundStyle(C.accent)
                    Text(verbatim: summary.title).frame(maxWidth: .infinity, alignment: .leading)
                    if let totals = summary.totals { PhoneChangeCounts(added: totals.added, removed: totals.removed) }
                    Image(systemName: "chevron.right").foregroundStyle(C.faint)
                }
                .phoneFont(S.actionSize, .medium)
                .frame(minHeight: M.tap)
                ForEach(summary.rows.indices, id: \.self) { index in
                    PhoneHairline()
                    row(summary.rows[index])
                }
                if !summary.notes.isEmpty {
                    PhoneHairline()
                    Text(verbatim: summary.notes).phoneFont(S.subSize).foregroundStyle(C.soft)
                        .padding(.vertical, S.rowDot)
                }
            }
            .foregroundStyle(C.text)
            .multilineTextAlignment(.leading)
            .padding(.horizontal, M.cardInside)
            .background(RoundedRectangle(cornerRadius: M.cardRadius).fill(C.surface))
            .overlay(RoundedRectangle(cornerRadius: M.cardRadius).strokeBorder(C.line))
            .contentShape(Rectangle())
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityLabel(Text(verbatim: summary.spoken))
        .accessibilityHint("Opens workspace changes")
        .accessibilityIdentifier("chat.changes")
    }

    private func row(_ row: PhoneChangesSummary.Row) -> some View {
        HStack(spacing: S.rowDot) {
            HStack(spacing: 0) {
                Text(verbatim: row.folder).foregroundStyle(C.faint).truncationMode(.head)
                Text(verbatim: row.name).layoutPriority(1).truncationMode(.middle)
            }
            .phoneFont(S.subSize, mono: true)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            if row.isNew {
                Text("New").textCase(.uppercase).phoneFont(PhoneTheme.Steps.kindIcon, .semibold)
                    .foregroundStyle(C.add).padding(.horizontal, PhoneTheme.Steps.kindGap)
                    .background(C.add.opacity(0.1), in: RoundedRectangle(cornerRadius: PhoneTheme.Steps.previewRadius))
            }
            if let detail = row.detail {
                Text(verbatim: detail).phoneFont(S.branchSize).foregroundStyle(C.soft)
            }
            HStack(spacing: 2) {
                ForEach(0..<PhoneChangesSummary.Row.boxes, id: \.self) { index in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(row.green.map { index < $0 ? C.add : C.del } ?? C.lineStrong)
                        .frame(width: S.rowDot, height: S.rowDot)
                }
            }
        }
        .padding(.vertical, S.rowDot)
    }
}
