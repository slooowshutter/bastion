import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias S = PhoneTheme.ChatsSheet
private typealias M = PhoneTheme.Metric

struct PhoneChangesSheet: View {
    let entry: PhoneChangesEntry?
    var title = "Changes"
    @Environment(\.dismiss) private var dismiss
    @State private var refresh = UUID()
    @State private var checking: PhoneBranchCheck?
    @State private var opened: PhoneChangesEntry.Scope?

    init(entry: PhoneChangesEntry?, title: String = "Changes") {
        self.entry = entry
        self.title = title
        // A parent can redraw a presented sheet with a freshly resolved entry
        // for the same key. Only reopening should accept a replacement scope.
        _opened = State(initialValue: entry?.source()?.scope)
    }

    var body: some View {
        let candidate = entry?.source()
        let source = candidate?.scope == opened ? candidate : nil
        VStack(spacing: S.gap) {
            HStack(spacing: S.gap) {
                Text(verbatim: title).phoneFont(S.sheetTitleSize, .semibold).foregroundStyle(C.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("changes.title")
                Spacer(minLength: 0)
                if entry?.step == nil, let history = source?.history?(), source?.key == entry?.id {
                    Button {
                        guard checking == nil, history.current(in: entry) else { return }
                        checking = history
                    } label: {
                        ViewThatFits(in: .horizontal) {
                            Text("Commits").fixedSize()
                            Image(systemName: "clock")
                        }
                        .phoneFont(S.actionSize, .medium)
                        .frame(minWidth: M.tap, minHeight: M.tap)
                        .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Check commits")
                    .accessibilityHint("Read local branch history on this Mac")
                    .accessibilityIdentifier("changes.commits")
                }
                if let source {
                    Button {
                        guard let current = entry?.source(), current.scope == source.scope,
                              current.connectionID == source.connectionID, current.key == source.key else { return }
                        refresh = UUID()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .phoneFont(S.actionSize, .medium)
                            .frame(width: M.tap, height: M.tap)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Refresh changes")
                    .accessibilityIdentifier("changes.refresh")
                }
                Button("Done") { dismiss() }
                    .phoneFont(S.actionSize, .semibold)
                    .frame(minHeight: M.tap)
                    .accessibilityIdentifier("changes.done")
            }
            .foregroundStyle(C.accent)
            .padding(.top, M.side)
            if let source, source.key == entry?.id, let step = entry?.step {
                PhoneChangesRead(machine: source.machine, read: step.read) { result in
                    Text(verbatim: step.file.path)
                        .phoneFont(S.chipSize, .semibold, mono: true)
                        .foregroundStyle(C.text)
                        .accessibilityIdentifier("changes.step.path")
                    PhoneChangeCounts(added: UInt64(step.file.added), removed: UInt64(step.file.removed))
                    GeometryReader { proxy in
                        PhoneDiffLines(changes: result, path: step.file.path, width: proxy.size.width)
                    }
                }
                .id(step.id)
                .id(refresh)
            } else if let source, source.key == entry?.id {
                PhoneChangesRead(machine: source.machine, read: { try await PhoneChangesList(source.list()) }) { list in
                    PhoneChangedFiles(source: source, list: list)
                }
                .id(source.key)
                .id(source.connectionID)
                .id(refresh)
            } else {
                Text("This workspace is no longer available.")
                    .phoneFont(S.rowSize)
                    .foregroundStyle(C.soft)
            }
        }
        .padding(.horizontal, M.side)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(C.bg.ignoresSafeArea())
        .buttonStyle(PhonePlainStyle())
        .presentationDetents([.large])
        .presentationBackground(C.bg)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sheet.changes")
        .sheet(item: $checking) { check in
            PhoneBranchCommits(check: check, entry: entry)
        }
    }
}

private struct PhoneChangesRead<Value: Sendable, Content: View>: View {
    let machine: String
    let read: @Sendable () async throws -> Value
    @ViewBuilder let content: (Value) -> Content
    @State private var load = PhoneChangesLoad<Value>()
    @State private var retry = UUID()

    var body: some View {
        VStack(alignment: .leading, spacing: S.gap) {
            switch load.result {
            case .success(let value):
                content(value)
            case .failure(let error):
                Text(verbatim: error.message)
                    .phoneFont(S.actionSize)
                    .foregroundStyle(C.del)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Try again") { retry = UUID() }
                    .phoneFont(S.actionSize, .semibold)
                    .foregroundStyle(C.accent)
                    .frame(minHeight: M.tap)
                    .accessibilityIdentifier("changes.retry")
            case nil:
                Text("Reading the changes on \(machine)…")
                    .phoneFont(S.actionSize)
                    .foregroundStyle(C.body)
                TimelineView(.periodic(from: load.started.addingTimeInterval(Limits.slowHintAfter), by: 1)) { clock in
                    let elapsed = clock.date.timeIntervalSince(load.started)
                    if let hint = PhoneChangesLoad<Value>.slowHint(machine: machine, waited: elapsed) {
                        Text(verbatim: hint).phoneFont(S.subSize).foregroundStyle(C.soft)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: retry) { await load.read(machine: machine, read) }
    }
}

private struct PhoneChangedFiles: View {
    let source: PhoneChangesSource
    let list: PhoneChangesList
    private var diff: BNWorkspaceDiff { list.diff }
    @State private var open: Int?

    var body: some View {
        GeometryReader { proxy in
            VStack(alignment: .leading, spacing: S.gap) {
                files.frame(height: open == nil ? nil : proxy.size.height * 0.4)
                if let open, diff.files.indices.contains(open) {
                    let file = diff.files[open]
                    PhoneChangesRead(machine: source.machine, read: { try await source.diff(file) }) { result in
                        if result.cut { note("Only part of this diff is shown.") }
                        if !result.hunks.isEmpty {
                            PhoneDiffLines(changes: result, path: file.path, width: proxy.size.width)
                        } else if !result.cut {
                            note("No text changes remain. Refresh Changes to update the file list.")
                        }
                    }
                    .id(open)
                    .frame(maxHeight: .infinity, alignment: .topLeading)
                }
            }
        }
    }

    private var files: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: S.gap) {
                    HStack(spacing: S.gap) {
                        Text(verbatim: diff.base.isEmpty ? "Workspace" : "Against " + diff.base)
                            .phoneFont(S.subSize).foregroundStyle(C.soft)
                        Spacer(minLength: 0)
                        if let totals = list.totals {
                            PhoneChangeCounts(added: totals.added, removed: totals.removed)
                                .accessibilityIdentifier("changes.totals")
                        }
                    }
                    if !list.notes.isEmpty {
                        note(list.notes.joined(separator: " · ")).accessibilityIdentifier("changes.scope")
                    } else if diff.files.isEmpty && diff.skipped.isEmpty {
                        note("No changes in this workspace.")
                    }
                    ForEach(diff.files.indices, id: \.self) { index in
                        row(diff.files[index], index: index)
                    }
                    if !diff.skipped.isEmpty {
                        VStack(alignment: .leading, spacing: S.gap) {
                            note("Skipped files are too large to include.")
                            ForEach(diff.skipped.indices, id: \.self) { index in
                                let file = diff.skipped[index]
                                Text(verbatim: "\(file.path) · \(file.bytes.formatted()) bytes")
                                    .phoneFont(S.branchSize, mono: true)
                                    .foregroundStyle(C.soft)
                                    .padding(.horizontal, S.gap)
                                    .accessibilityIdentifier("changes.skipped.\(index)")
                            }
                        }
                    }
                }
                .padding(.bottom, M.side)
            }
            .accessibilityIdentifier("changes.files")
            .onChange(of: open) {
                if let open { reader.scrollTo(open, anchor: .center) }
            }
        }
    }

    private func row(_ file: BNDiffEntry, index: Int) -> some View {
        let path = PhoneChangesSummary.Row(file)
        let selected = open == index
        let validOld = PhoneChangesSource.valid(file.oldPath)
        let folder = file.status == .renamed ? "from " + (validOld ? file.oldPath : "Invalid path") : path.folder
        return Button {
            open = selected ? nil : index
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: S.gap) {
                Image(systemName: file.binary ? "doc" : "doc.text")
                    .foregroundStyle(selected ? C.accent : C.soft)
                    .accessibilityHidden(true)
                VStack(alignment: .leading) {
                    Text(verbatim: path.name)
                        .phoneFont(S.chipSize, .semibold, mono: true)
                        .foregroundStyle(C.text)
                        .strikethrough(file.status == .deleted)
                    if !folder.isEmpty {
                        Text(verbatim: folder).phoneFont(S.branchSize, mono: true).foregroundStyle(C.soft)
                    }
                    HStack(spacing: S.gap) {
                        Text(verbatim: file.phoneChangeTag).phoneFont(S.subSize).foregroundStyle(C.soft)
                        Spacer(minLength: 0)
                        if file.binary {
                            Text("Binary").phoneFont(S.subSize).foregroundStyle(C.soft)
                        } else if file.hasAdded && file.hasRemoved && !file.phoneMoveOnly {
                            PhoneChangeCounts(added: UInt64(file.added), removed: UInt64(file.removed))
                        }
                    }
                }
                if !file.binary {
                    Image(systemName: selected ? "chevron.up" : "chevron.right")
                        .phoneFont(S.subSize).foregroundStyle(C.soft)
                        .accessibilityHidden(true)
                }
            }
            .multilineTextAlignment(.leading)
            .padding(M.cardInside)
            .background(selected ? C.accentSoft : C.surface, in: RoundedRectangle(cornerRadius: S.actionRadius))
            .contentShape(Rectangle())
        }
        .disabled(file.binary)
        .accessibilityLabel(Text(verbatim: path.spoken))
        .accessibilityValue(file.binary ? "No text diff" : selected ? "Expanded" : "Collapsed")
        .accessibilityIdentifier("changes.file.\(index)")
    }

    private func note(_ text: String) -> some View {
        Text(verbatim: text)
            .phoneFont(S.subSize)
            .foregroundStyle(C.soft)
            .padding(.horizontal, S.gap)
    }
}

extension BNDiffEntry {
    var phoneMoveOnly: Bool {
        status == .renamed && PhoneChangesSource.valid(oldPath) && !binary
            && hasAdded && hasRemoved && added == 0 && removed == 0
    }

    var phoneChangeTag: String {
        status == .renamed ? (phoneMoveOnly ? "Moved" : "Renamed") : phoneChangeStatus
    }

    var phoneChangeStatus: String {
        switch status {
        case .added: "Added"
        case .modified: "Modified"
        case .deleted: "Deleted"
        case .renamed: "Renamed from " + oldPath
        case .typeChanged: "Type changed"
        default: "Changed"
        }
    }
}

struct PhoneChangeCounts: View {
    let added: UInt64
    let removed: UInt64

    var body: some View {
        HStack(spacing: S.gap) {
            Text(DiffCount.addedText(added)).foregroundStyle(C.add)
            Text(DiffCount.removedText(removed)).foregroundStyle(C.del)
        }
        .phoneFont(S.subSize, .medium, mono: true)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(added) added, \(removed) removed")
    }
}
