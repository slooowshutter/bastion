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

    var body: some View {
        let source = entry?.source()
        VStack(spacing: S.gap) {
            HStack(spacing: S.gap) {
                Text(verbatim: title).phoneFont(S.sheetTitleSize, .semibold).foregroundStyle(C.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("changes.title")
                Spacer(minLength: 0)
                if source != nil {
                    Button { refresh = UUID() } label: {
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
            if let source, source.key == entry?.id {
                PhoneChangesRead(machine: source.machine, read: source.list) { diff in
                    PhoneChangedFiles(source: source, diff: diff)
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
    let diff: BNWorkspaceDiff
    @State private var open: Int?

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: S.gap) {
                    HStack(spacing: S.gap) {
                        Text(verbatim: diff.base.isEmpty ? "Workspace" : "Against " + diff.base)
                            .phoneFont(S.subSize).foregroundStyle(C.soft)
                        Spacer(minLength: 0)
                        PhoneChangeCounts(added: diff.added, removed: diff.removed)
                    }
                    if diff.cut {
                        note("Only part of the list is shown. Totals include all changed files.")
                    } else if diff.files.isEmpty && diff.skipped.isEmpty {
                        note("No changes in this workspace.")
                    }
                    ForEach(diff.files.indices, id: \.self) { index in
                        let file = diff.files[index]
                        VStack(alignment: .leading, spacing: 0) {
                            row(file, index: index)
                            if open == index {
                                PhoneHairline()
                                PhoneChangesRead(machine: source.machine, read: { try await source.diff(file) }) { result in
                                    if result.cut { note("Only part of this diff is shown.") }
                                    if result.hunks.isEmpty && !result.cut {
                                        note("No text changes remain. Refresh Changes to update the file list.")
                                    } else if !result.hunks.isEmpty {
                                        PhoneDiffLines(changes: result, width: proxy.size.width)
                                    }
                                }
                                .padding(.vertical, S.gap)
                            }
                        }
                        .background(RoundedRectangle(cornerRadius: S.actionRadius).fill(C.surface))
                        .clipShape(RoundedRectangle(cornerRadius: S.actionRadius))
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
        }
    }

    private func row(_ file: BNDiffEntry, index: Int) -> some View {
        return Button {
            open = open == index ? nil : index
        } label: {
            VStack(alignment: .leading, spacing: S.gap) {
                Text(verbatim: file.path)
                    .phoneFont(S.branchSize, .medium, mono: true)
                    .foregroundStyle(C.text)
                    .multilineTextAlignment(.leading)
                HStack(spacing: S.gap) {
                    Text(verbatim: file.phoneChangeStatus).phoneFont(S.subSize).foregroundStyle(C.soft).multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    if file.binary {
                        Text("Binary").phoneFont(S.subSize).foregroundStyle(C.soft)
                    } else {
                        if file.hasAdded && file.hasRemoved {
                            PhoneChangeCounts(added: UInt64(file.added), removed: UInt64(file.removed))
                        }
                        Image(systemName: open == index ? "chevron.down" : "chevron.right")
                            .phoneFont(S.subSize).foregroundStyle(C.soft)
                    }
                }
            }
            .padding(M.cardInside)
            .contentShape(Rectangle())
        }
        .disabled(file.binary)
        .accessibilityValue(file.binary ? "No text diff" : open == index ? "Expanded" : "Collapsed")
        .accessibilityIdentifier("changes.file.\(index)")
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .phoneFont(S.subSize)
            .foregroundStyle(C.soft)
            .padding(.horizontal, S.gap)
    }
}

private struct PhoneDiffLines: View {
    let changes: PhoneFileChanges
    let width: CGFloat

    var body: some View {
        ScrollView(.horizontal) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(changes.hunks.indices, id: \.self) { index in
                    let hunk = changes.hunks[index]
                    Text(verbatim: hunk.header)
                        .foregroundStyle(C.soft)
                        .padding(.horizontal, S.gap)
                        .fixedSize()
                        .frame(minWidth: width, maxWidth: .infinity, alignment: .leading)
                        .background(C.sunk)
                    ForEach(hunk.lines.indices, id: \.self) { position in
                        line(hunk.lines[position])
                            .id("\(index).\(position)")
                    }
                }
            }
            .phoneFont(S.branchSize, mono: true, lineHeight: S.icon)
        }
        .accessibilityIdentifier("changes.diff")
    }

    private func line(_ value: DiffLine) -> some View {
        let (prefix, color): (String, Color) = switch value.kind {
        case .added: ("+", C.add)
        case .removed: ("-", C.del)
        case .note: ("\\ ", .clear)
        case .context: (" ", .clear)
        }
        return HStack(spacing: S.gap) {
            number(value.oldLine)
            number(value.newLine)
            Text(verbatim: prefix + value.text).foregroundStyle(C.body)
        }
        .padding(.horizontal, S.gap)
        .fixedSize()
        .frame(minWidth: width, maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.12))
        .accessibilityElement(children: .combine)
    }

    private func number(_ number: Int?) -> some View {
        let text = number.map(String.init) ?? ""
        return Text(verbatim: String(repeating: " ", count: changes.columns - text.count) + text)
            .foregroundStyle(C.soft)
    }
}

extension BNDiffEntry {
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
