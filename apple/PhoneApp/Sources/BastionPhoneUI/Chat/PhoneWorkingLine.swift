import BastionKit
import SwiftUI

/// A model change updates the chat immediately but takes effect on the next
/// turn. Only a live assistant item can identify the model working now.
enum PhoneWorkingModel: Equatable, Sendable {
    case selected(String)
    case running(String)

    static func resolve(_ values: ChatValues, state: ChatState, host: PhoneHost, lists: ModelLists) -> Self? {
        guard values.running, values.connected, !values.thread, !values.catchingUp, values.newerHost == nil,
              values.hostRow == nil, values.retry == nil, host.state == .ready, host.row == nil, !host.catchingUp,
              values.recordID == host.id, let pin = host.record.firstHostID, BastionID.isValid(pin), host.host.epoch != nil,
              !values.chatID.isEmpty, values.tabs.count(where: \.selected) == 1,
              values.tabs.count(where: { $0.id == values.chatID }) == 1,
              let tab = values.tabs.first(where: \.selected), tab.id.utf8.elementsEqual(values.chatID.utf8), tab.state == .working,
              host.work.chats.count(where: { $0.chatID == values.chatID }) == 1,
              let chat = host.work.chats.first(where: { $0.chatID.utf8.elementsEqual(values.chatID.utf8) }),
              chat.workspaceID.utf8.elementsEqual(values.workspace.id.utf8), !chat.workspaceID.isEmpty,
              host.work.workspaces.count(where: { $0.workspaceID == chat.workspaceID }) == 1,
              host.work.workspaces.first(where: { $0.workspaceID == chat.workspaceID })?.state == .ready,
              chat.state == .running, chat.lastSeq > 0, state.lastSeq >= chat.lastSeq, state.retry == nil, !chat.hasRetry,
              chat.pendingApprovals == 0, state.approvals.isEmpty, state.startSteps == nil,
              !chat.model.isEmpty, chat.model.utf8.elementsEqual(values.modelID.utf8), !chat.agent.isEmpty,
              host.work.agents.count(where: { $0.agentID == chat.agent }) == 1,
              host.work.agents.contains(where: { $0.agentID.utf8.elementsEqual(chat.agent.utf8) }),
              lists.isFresh(host: host.id, agent: chat.agent),
              let list = lists.list(host: host.id, agent: chat.agent),
              list.models.count(where: { $0.id == chat.model }) == 1,
              list.models.contains(where: { $0.id.utf8.elementsEqual(chat.model.utf8) }) else { return nil }
        var seen = state.chat
        seen.activeMs = chat.activeMs
        seen.lastSeq = chat.lastSeq
        guard seen == chat, seen.chatID.utf8.elementsEqual(chat.chatID.utf8), seen.agent.utf8.elementsEqual(chat.agent.utf8),
              seen.model.utf8.elementsEqual(chat.model.utf8), seen.workspaceID.utf8.elementsEqual(chat.workspaceID.utf8)
        else { return nil }
        let name = lists.name(of: chat.model, agent: chat.agent, host: host.id)
        guard !ToolCallText.sensitive(name), !name.allSatisfy(\.isWhitespace), !name.unicodeScalars.contains(where: {
            $0.properties.generalCategory == .control || $0.properties.isBidiControl
        }) else { return nil }

        // A missing user prompt (for example a partially loaded turn) cannot
        // establish which turn the streamed item belongs to.
        var turn: String?
        var seenItems = Set<String>()
        var live = false
        for entry in state.entries.reversed() {
            if case .turn = entry.body { break }
            if case .start = entry.body { break }
            if !entry.turnID.isEmpty {
                if let turn, !turn.utf8.elementsEqual(entry.turnID.utf8) { break }
                turn = entry.turnID
            }
            guard case .item(let item) = entry.body else { continue }
            guard !entry.turnID.isEmpty, !entry.id.isEmpty, entry.id.utf8.elementsEqual(item.itemID.utf8),
                  seenItems.insert(entry.id).inserted else { break }
            if item.kind == .userMessage { return live && !entry.isStreaming ? .running(name) : .selected(name) }
            guard item.kind == .assistantText else { continue }
            if !item.model.isEmpty, !item.model.utf8.elementsEqual(chat.model.utf8) { return nil }
            if entry.isStreaming {
                guard !live, !item.model.isEmpty, !item.redacted else { break }
                live = true
            }
        }
        return .selected(name)
    }
}

/// Transient activity belongs to the live turn, never to the message history.
struct PhoneWorkingLine: View {
    let label: String
    @Environment(\.phoneStillPicture) private var still
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var turning = false

    static func label(for values: ChatValues, showsThoughts: Bool = true) -> String? {
        guard values.running, values.connected, !ChatScreen.isWaiting(values), values.retry == nil,
            !values.tabs.contains(where: { $0.id == values.chatID && $0.state == .needsYou })
        else { return nil }

        switch values.blocks.last?.block {
        case .approval, .turnEnd, .agentText, .agentList:
            return nil
        case .tool(_, _, let steps):
            switch steps.last(where: { $0.status == .running && (showsThoughts || $0.kind != .thought) })?.kind {
            case .read: return "Reading the code…"
            case .edit: return "Editing files…"
            case .run: return "Running a command…"
            case .search: return "Searching…"
            case .thought: return "Thinking…"
            case .tool, nil: break
            }
        case .owner, .authored, nil:
            break
        }
        switch values.workingModel {
        case .running(let name): return "\(name) is working"
        case .selected(let name): return "Working… · Selected model: \(name)"
        case nil: return "Working…"
        }
    }

    var body: some View {
        let moving = !still && !reduceMotion
        let cycle = PhoneTheme.Share.spinnerTurn
        HStack(spacing: PhoneTheme.Chat.toolGap) {
            Image(systemName: "asterisk")
                .foregroundStyle(PhoneTheme.Color.accent)
                .rotationEffect(.degrees(turning ? 360 : 0))
                .animation(moving ? .linear(duration: cycle).repeatForever(autoreverses: false) : nil, value: turning)
                .accessibilityHidden(true)
            Text(verbatim: label)
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(turning ? PhoneTheme.Color.text : PhoneTheme.Color.soft)
                .animation(moving ? .easeInOut(duration: cycle).repeatForever() : nil, value: turning)
        }
        .phoneFont(PhoneTheme.Chat.toolSize)
        .onChange(of: moving, initial: true) { _, on in turning = on }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(verbatim: label))
        .accessibilityIdentifier("chat.working")
    }
}
