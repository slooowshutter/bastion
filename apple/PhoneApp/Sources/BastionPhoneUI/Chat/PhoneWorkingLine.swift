import SwiftUI

/// Transient activity belongs to the live turn, never to the message history.
struct PhoneWorkingLine: View {
    let label: String
    @Environment(\.phoneStillPicture) private var still
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var turning = false

    static func label(for values: ChatValues) -> String? {
        guard values.running, values.connected, !ChatScreen.isWaiting(values), values.retry == nil,
            !values.tabs.contains(where: { $0.id == values.chatID && $0.state == .needsYou })
        else { return nil }

        switch values.blocks.last?.block {
        case .approval, .turnEnd, .agentText, .agentList:
            return nil
        case .tool(_, _, let steps):
            switch steps.last(where: { $0.status == .running })?.kind {
            case .read: return "Reading the code…"
            case .edit: return "Editing files…"
            case .run: return "Running a command…"
            case .search: return "Searching…"
            case .thought: return "Thinking…"
            case .tool, nil: return "Working…"
            }
        case .owner, .authored, nil:
            return "Working…"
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
            Text(label)
                .foregroundStyle(turning ? PhoneTheme.Color.text : PhoneTheme.Color.soft)
                .animation(moving ? .easeInOut(duration: cycle).repeatForever() : nil, value: turning)
        }
        .phoneFont(PhoneTheme.Chat.toolSize)
        .onChange(of: moving, initial: true) { _, on in turning = on }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("chat.working")
    }
}
