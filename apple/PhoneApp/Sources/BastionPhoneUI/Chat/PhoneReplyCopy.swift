import BastionKit
import SwiftUI

/// The text items actually shown for a finished turn. Never reconstruct a reply from the
/// whole transcript, which also holds prompts, tools, approvals and hidden reasoning.
enum PhoneReplyText {
    static func byFooter(_ rows: [ChatRow], state: ChatState, chatID: String) -> [String: String] {
        guard !chatID.isEmpty, state.chat.chatID == chatID else { return [:] }
        var visible = Set<String>()
        var footers = Set<String>()
        for row in rows {
            switch row {
            case .text(let text) where text.id.hasSuffix("#0"):
                visible.insert(String(text.id.dropLast(2)))
            case .turnEnd(let end):
                footers.insert(end.id)
            default: break
            }
        }
        var messages: [String: [String]] = [:]
        var result: [String: String] = [:]
        for entry in state.entries where !entry.turnID.isEmpty && !entry.isStreaming {
            switch entry.body {
            case .item(let item) where item.kind == .assistantText && !item.synthetic && !item.text.isEmpty:
                guard item.itemID == entry.id, visible.remove(item.itemID) != nil else { continue }
                messages[entry.turnID, default: []].append(item.text)
            case .turn(let turn):
                guard let text = messages.removeValue(forKey: entry.turnID),
                      turn.completed?.status == .completed, footers.remove(entry.id) != nil else { continue }
                result[entry.id] = text.joined(separator: "\n\n")
            default: break
            }
        }
        return result
    }
}

struct PhoneReplyCopy: View {
    let reply: String
    let write: @MainActor (String) -> Void
    @State private var copied = false

    var body: some View {
        Button {
            write(reply)
            copied = true
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .phoneFont(PhoneTheme.Steps.copySize, .medium)
                .foregroundStyle(copied ? PhoneTheme.Color.add : PhoneTheme.Color.soft)
                .frame(width: PhoneTheme.Steps.copyHeight, height: PhoneTheme.Steps.copyHeight)
                .contentShape(Rectangle())
                .tapTarget(height: PhoneTheme.Steps.copyHeight)
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityLabel(copied ? "Copied" : "Copy reply")
        .task(id: copied) {
            guard copied else { return }
            do { try await Task.sleep(for: .seconds(PhoneTheme.Steps.copied)) }
            catch { return }
            copied = false
        }
        .onChange(of: reply) { copied = false }
    }
}
