import BastionKit
import SwiftUI

/// A filename in a reply is a candidate. Only the workspace viewer can confirm the file.
struct PhoneReplyArtifact {
    let footer: String
    let reply: String
    let path: String

    init?(_ entry: PhoneChatEntry, index: Int) {
        guard case .turnEnd = entry.block, !entry.id.isEmpty, let reply = entry.reply,
              entry.artifactPaths.indices.contains(index),
              WorkspaceArtifact.accepts(path: entry.artifactPaths[index]) else { return nil }
        footer = entry.id
        self.reply = reply
        path = entry.artifactPaths[index]
    }

    func matches(_ blocks: [PhoneChatEntry]) -> Bool {
        let rows = blocks.filter { $0.id == footer }
        guard rows.count == 1, let row = rows.first, row.id.utf8.elementsEqual(footer.utf8),
              case .turnEnd = row.block, let text = row.reply, reply.utf8.elementsEqual(text.utf8) else { return false }
        return row.artifactPaths.contains { $0.utf8.elementsEqual(path.utf8) }
    }

    /// String equality in the display cache can treat two filesystem spellings as equal.
    /// At the tap, check the exact reply bytes again from the watched turn.
    func matchesTurn(in state: ChatState) -> Bool {
        let rows = state.entries.filter { $0.id == footer }
        guard rows.count == 1, let end = rows.first, end.id.utf8.elementsEqual(footer.utf8),
              end.id.utf8.elementsEqual(("turn-" + end.turnID).utf8) else { return false }
        var turn = ChatState()
        turn.chat = state.chat
        turn.entries = state.entries.filter { $0.turnID.utf8.elementsEqual(end.turnID.utf8) }
        let visible = ChatRows.make(turn, timeZone: .current, locale: .current)
        let text = PhoneReplyText.byFooter(visible, state: turn, chatID: turn.chat.chatID)
        return text[footer]?.utf8.elementsEqual(reply.utf8) == true
    }

    var filename: String {
        let bytes = path.utf8
        return String(decoding: bytes.split(separator: UInt8(ascii: "/")).last ?? bytes[...], as: UTF8.self)
    }
}

struct PhoneReplyArtifacts: View {
    let entry: PhoneChatEntry
    let open: @MainActor (PhoneReplyArtifact) -> Void

    var body: some View {
        ForEach(entry.artifactPaths.indices, id: \.self) { index in
            if let page = PhoneReplyArtifact(entry, index: index) {
                Button { open(page) } label: {
                    Label {
                        Text(verbatim: "Preview " + page.filename)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "doc.richtext")
                    }
                    .frame(maxWidth: .infinity, minHeight: PhoneTheme.Metric.tap, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PhonePlainStyle())
                .foregroundStyle(PhoneTheme.Color.accent)
                .accessibilityLabel(Text(verbatim: "Preview " + page.filename))
                .accessibilityHint("Checks the workspace and opens a static preview")
                .accessibilityIdentifier("reply.artifact.\(entry.id).\(index)")
            }
        }
    }
}
