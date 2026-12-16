import BastionKit
import SwiftUI

/// A list read has its own identity. Two reads with equal totals may name different files.
struct ChatChangesPreview: Equatable {
    let id = UUID()
    let files: [BNDiffEntry]
    let summary: String
    let notes: [String]

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }

    init?(_ diff: BNWorkspaceDiff) {
        guard !diff.files.isEmpty || diff.cut || !diff.skipped.isEmpty else { return nil }
        files = diff.files
        let unknown = files.contains { !$0.binary && (!$0.hasAdded || !$0.hasRemoved) }
        let binary = files.contains(where: \.binary)
        let measured = files.contains { !$0.binary } || (diff.cut && (diff.added > 0 || diff.removed > 0))
        let totals = measured && !unknown
        let partial = diff.cut || !diff.skipped.isEmpty
        let count = "\(files.count) \(files.count == 1 ? "file" : "files")"
        let lines = "+\(diff.added) −\(diff.removed)"
        summary = partial ? count + " listed" + (totals ? " · " + lines : "") : (totals ? lines + " in " : "") + count
        var caveats = ChangesDrawerModel.listNotes(diff)
        if diff.cut && totals { caveats.append("Line totals include files beyond this list.") }
        if !diff.skipped.isEmpty && totals { caveats.append("Line totals exclude skipped files.") }
        if binary { caveats.append("Binary files have no line counts.") }
        if unknown { caveats.append("Line totals unavailable.") }
        notes = caveats
    }

    struct Row {
        // The five blocks of the Changes card in phone/variants/d1-claude.
        static let blocks = 5
        let file: ChangedFile
        let tag: String?
        let counts: String
        let green: Int?
        let spoken: String

        init(_ entry: BNDiffEntry) {
            var shown = ChangedFile(entry)
            if !BNWorkspaceDiff.validStepPath(shown.path) { shown.path = "Invalid path" }
            if !BNWorkspaceDiff.validStepPath(shown.oldPath) { shown.oldPath = "" }
            file = shown
            let note = WorkspaceDiffNote(shown, completeText: nil)
            tag = note?.title
            var facts = [shown.path]
            if let note { facts.append(note.title + " " + note.detail) }
            if !shown.binary, let added = shown.added, let removed = shown.removed {
                counts = DiffCount.addedText(UInt64(added)) + " " + DiffCount.removedText(UInt64(removed))
                let total = Double(added) + Double(removed)
                green = total > 0 ? Int((Double(added) * Double(Self.blocks) / total).rounded()) : nil
                facts.append("\(added) added, \(removed) removed")
            } else {
                counts = shown.binary ? "Binary" : "Unknown"
                green = nil
                facts.append(counts)
            }
            spoken = facts.joined(separator: ", ")
        }
    }
}

struct ChatChangesRows: View {
    private typealias M = NotionMetrics
    let preview: ChatChangesPreview
    let open: @MainActor () -> Void
    @Environment(\.notionTokens) private var tokens

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(preview.notes, id: \.self) { note in
                    Text(verbatim: note)
                        .font(.system(size: M.smallFont))
                        .foregroundStyle(Color(tokens.soft))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(minHeight: M.factsLeading)
                }
                ForEach(preview.files.indices, id: \.self) { index in
                    row(ChatChangesPreview.Row(preview.files[index]), index: index)
                }
            }
        }
        .accessibilityIdentifier("chat.page.files")
    }

    private func row(_ row: ChatChangesPreview.Row, index: Int) -> some View {
        Button(action: open) {
            HStack(spacing: M.buttonGap) {
                HStack(spacing: 0) {
                    if !row.file.folder.isEmpty {
                        Text(verbatim: row.file.folder + "/")
                            .foregroundStyle(Color(tokens.faint)).truncationMode(.head)
                    }
                    Text(verbatim: row.file.name)
                        .strikethrough(row.file.status == .deleted)
                        .foregroundStyle(Color(tokens.text)).truncationMode(.middle).layoutPriority(1)
                }
                if let tag = row.tag {
                    Text(verbatim: tag)
                        .font(.system(size: M.smallFont))
                        .foregroundStyle(row.file.status == .added ? Color(Theme.Color.add) : Color(tokens.soft))
                        .padding(.horizontal, M.tagInset)
                        .background(Color(tokens.raised), in: RoundedRectangle(cornerRadius: M.tagRadius))
                }
                Spacer(minLength: 0)
                Text(verbatim: row.counts).foregroundStyle(Color(tokens.soft))
                if let green = row.green {
                    HStack(spacing: M.segmentedInset) {
                        ForEach(0..<ChatChangesPreview.Row.blocks, id: \.self) { box in
                            RoundedRectangle(cornerRadius: M.segmentedInset)
                                .fill(Color(box < green ? Theme.Color.add : Theme.Color.del))
                                .frame(width: M.caretRowSize, height: M.caretRowSize)
                        }
                    }
                }
            }
            .lineLimit(1)
            .font(.system(size: M.codeFont, design: .monospaced))
            .frame(maxWidth: .infinity, minHeight: Theme.Review.changeRowHeight, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("chat.page.file.\(index)")
        .accessibilityLabel(Text(verbatim: row.spoken))
        .accessibilityHint("Open workspace changes")
        .help(row.spoken)
    }
}
