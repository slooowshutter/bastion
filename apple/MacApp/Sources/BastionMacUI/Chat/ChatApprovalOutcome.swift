import BastionKit
import Foundation

/// Keep only decisions, keyed by group then tool. The command stays on its tool line.
enum ChatApprovalOutcome {
    typealias Groups = [String: [String: ChatCommandApproval]]

    static func groups(_ rows: [ChatRow], state: ChatState, chat: ShownChat) -> Groups {
        guard !chat.chatID.isEmpty, !chat.workspaceID.isEmpty, !chat.hostID.isEmpty,
              state.chat.chatID.utf8.elementsEqual(chat.chatID.utf8),
              state.chat.workspaceID.utf8.elementsEqual(chat.workspaceID.utf8),
              state.entries.contains(where: { $0.commandApproval != nil }) else { return [:] }

        var seen = Set(state.approvals.map(\.itemID))
        var approved = [String: ChatEntry]()
        for entry in state.entries {
            guard seen.insert(entry.id).inserted else {
                approved[entry.id] = nil
                continue
            }
            if entry.commandApproval != nil { approved[entry.id] = entry }
        }
        var result = Groups()
        for case .tools(let tools) in rows {
            for line in tools.lines {
                guard let entry = approved[line.id], let decision = entry.commandApproval,
                      !entry.isStreaming, !entry.turnID.isEmpty, !line.id.isEmpty,
                      entry.id.utf8.elementsEqual(line.id.utf8), case .item(let item) = entry.body,
                      item.itemID.utf8.elementsEqual(line.id.utf8), item.kind == .toolCall, item.toolKind == .execute,
                      item.name == "Bash" || item.name == "shell", !item.redacted, !item.synthetic,
                      !item.inputCut, !item.textCut, item.inputJson.utf8.elementsEqual(line.inputJSON.utf8),
                      !line.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      line.name.utf8.elementsEqual(line.command.prefix(while: { !$0.isNewline }).utf8),
                      !ToolCallText.sensitive(line.inputJSON), !ToolCallText.sensitive(line.command),
                      !line.command.contains("[redacted]"),
                      ChatRows.mark(line.command) == line.command else { continue }
                result[tools.id, default: [:]][line.id] = decision
            }
        }
        return result
    }

    static func hostName(_ host: HostChip?) -> String? {
        guard let name = host?.name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !name.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }),
              !ToolCallText.sensitive(name), ChatRows.mark(name) == name else { return nil }
        return name
    }
}
