import PitwallKit
import SwiftUI

// Screen 2 (card A701): a chat with an approval, `v15-chat.png` on a phone.

private typealias C = PhoneTheme.Color
private typealias K = PhoneTheme.Chat
private typealias H = PhoneTheme.Head
private typealias A = PhoneTheme.Approval

struct ChatScreen: View {
    var workspace: PhoneWorkspace = PhoneSample.chatWorkspace
    var tabs = PhoneChatSample.tabs
    var blocks = PhoneChatSample.blocks
    /// The model and the effort that the composer shows.
    var model = PhoneChatSample.model
    var effort = PhoneChatSample.effort
    var onBack: () -> Void = {}
    var onTerminal: () -> Void = {}

    var body: some View {
        VStack(spacing: 0) {
            ChatHead(workspace: workspace, onBack: onBack, onTerminal: onTerminal)
            ChatTabs(tabs: tabs)
            ChatList(blocks: blocks)
                .overlay(alignment: .top) { fade(from: .bottom, to: .top, height: K.fadeTop) }
                .overlay(alignment: .bottom) { fade(from: .top, to: .bottom, height: K.fade) }
            Composer(model: model, effort: effort)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(C.bg.ignoresSafeArea())
        .phoneKeepsSwipeBack()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.chat")
    }
}

// MARK: The chat of a host (card A722)

extension ChatScreen {
    /// The chat of a host (9.1, 9.3): the same views as the sample, from
    /// `values`, with `actions`. `CatchingUpBar` (card A708) shows above the
    /// composer while `values.catchingUp`; Send and the buttons of an
    /// approval (`ApprovalButtons(chatID:request:catchingUp:answering:answerFailed:answer:)`,
    /// card A716, for an approval whose `request` is set, with its
    /// `answering` and `answerFailed`) are off then. The stop
    /// button shows in place of Send while `values.running`. The back button
    /// calls `actions.back`, the terminal button `actions.openTerminal`.
    /// A tap on a tab calls `actions.selectChat`; the top of the list calls
    /// `actions.loadOlder` while `values.hasOlder`. Each control calls the
    /// static function below that holds its rule; the view holds no rule of
    /// its own. Text of the host is drawn from `PhoneRun` values only
    /// (`ChatText.runs`). `PhoneRoot` (card A708) calls
    /// `PhoneModel.watchChat` when this screen opens and `unwatchChat` when
    /// it closes. The init of card A701 above stays for the pictures.
    /// What only a tap shows is in the Simulator tests of card A718:
    /// `a718_simSendButtonSends`, `a718_simStopButtonStops`,
    /// `a718_simChatTabSwitches`, `a718_simOlderEventsLoad`.
    init(values: ChatValues, actions: ChatActions) {
        notBuilt("A722")
    }

    /// True when Send is on for `text` (9.1, section 10): the text holds
    /// more than white space, the chat does not catch up, and the stop button
    /// does not show.
    static func canSend(_ text: String, values: ChatValues) -> Bool {
        notBuilt("A722")
    }

    /// Send of the composer with `text`: when `canSend`, calls
    /// `actions.send(text)` once and answers true (the composer then empties
    /// itself; a throw leaves the text and shows the error); else calls
    /// nothing and answers false.
    static func send(_ text: String, values: ChatValues, actions: ChatActions) async throws -> Bool {
        notBuilt("A722")
    }

    /// The stop button: calls `actions.stop()` once when `values.running`,
    /// else nothing.
    static func stop(values: ChatValues, actions: ChatActions) {
        notBuilt("A722")
    }
}

extension ChatScreen {
    /// A strip that goes from clear to `bg`, `from` its clear side `to` its
    /// solid side.
    fileprivate func fade(from clear: UnitPoint, to solid: UnitPoint, height: CGFloat) -> some View {
        LinearGradient(colors: [C.bg.opacity(0), C.bg], startPoint: clear, endPoint: solid)
            .frame(height: height)
            .allowsHitTesting(false)
    }
}

// MARK: Head and tabs

private struct ChatHead: View {
    var workspace: PhoneWorkspace
    var onBack: () -> Void
    var onTerminal: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            PhoneBackButton(action: onBack)
            VStack(alignment: .leading, spacing: 0) {
                Text(workspace.name)
                    .phoneFont(H.titleSize, .semibold)
                    .foregroundStyle(C.text)
                    // One line at the standard size; it wraps when the text
                    // is large.
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: H.gap) {
                    Image(systemName: "arrow.triangle.branch")
                        .phoneFont(H.branchMark)
                        .foregroundStyle(C.mute)
                        .accessibilityHidden(true)
                    Text(workspace.branch)
                        .phoneFont(H.metaSize, mono: true)
                        .foregroundStyle(C.mute)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: H.gap)
            PhoneMachineName(
                machine: workspace.machine, size: H.hostSize, dot: PhoneTheme.Metric.hostDot, gap: H.hostGap,
                color: C.soft)
                .fixedSize()
            Button(action: onTerminal) {
                Image(systemName: "apple.terminal")
                    .phoneFont(H.terminalIcon)
                    .foregroundStyle(C.soft)
                    .frame(minWidth: PhoneTheme.Metric.tap, minHeight: PhoneTheme.Metric.tap)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PhonePlainStyle())
            .accessibilityLabel("Terminal")
            .accessibilityIdentifier("open-terminal")
            .padding(.leading, H.hostToButton)
        }
        .frame(minHeight: H.height)
    }
}

private struct ChatTabs: View {
    var tabs: [PhoneChatTab]

    var body: some View {
        PhoneTabsRow(minHeight: K.tabsHeight, vertical: K.tabsVertical) {
            HStack(spacing: K.tabsGap) {
                ForEach(tabs) { tab in
                    HStack(spacing: K.tabDotGap) {
                        Text(tab.title)
                            .phoneFont(K.tabSize)
                            .foregroundStyle(tab.selected ? C.text : C.mute)
                            .lineLimit(1)
                        if tab.state != .idle {
                            PhoneDot(color: tab.state.color, size: PhoneTheme.Metric.hostDotSmall, pulses: tab.state == .working)
                        }
                    }
                    .padding(.horizontal, K.tabSide)
                    .phoneMinHeight(K.tabHeight, text: K.tabSize)
                    .background(Capsule().fill(tab.selected ? C.raised : .clear))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(tab.state.spoken), \(tab.title)")
                    .accessibilityAddTraits(tab.selected ? .isSelected : [])
                }
            }
            .padding(.leading, K.tabsLeft)
        }
    }
}

// MARK: The list

private struct ChatList: View {
    var blocks: [PhoneChatEntry]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(blocks.enumerated()), id: \.element.id) { index, entry in
                    BlockView(block: entry.block)
                        .padding(.top, gap(before: index))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, PhoneTheme.Metric.side)
            .padding(.top, K.listTop)
            .padding(.bottom, K.listBottom)
        }
        // The chat opens at its end.
        .defaultScrollAnchor(.bottom)
        .scrollDismissesKeyboard(.interactively)
    }

    /// 28 above a message of the owner and above the answer after it, 14
    /// between the blocks of one answer.
    private func gap(before index: Int) -> CGFloat {
        guard index > 0 else { return 0 }
        if case .owner = blocks[index].block { return K.turnGap }
        if case .owner = blocks[index - 1].block { return K.turnGap }
        return K.blockGap
    }
}

private struct BlockView: View {
    var block: PhoneBlock

    var body: some View {
        switch block {
        case .agentText(let runs):
            PhoneFlowText(runs: runs)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .agentList(let items):
            VStack(alignment: .leading, spacing: K.itemGap) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        Text("•")
                            .phoneFont(K.textSize)
                            .foregroundStyle(C.faint)
                            .frame(width: K.bulletIndent, alignment: .leading)
                            .accessibilityHidden(true)
                        PhoneFlowText(runs: item)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        case .tool(let title, let status):
            ToolLine(title: title, status: status)
        case .turnEnd(let parts):
            TurnEnd(parts: parts)
        case .owner(let time, let text):
            OwnerMessage(time: time, text: text)
        case .approval(let approval):
            ApprovalCard(approval: approval)
        }
    }
}

private struct ToolLine: View {
    var title: String
    var status: String

    var body: some View {
        HStack(spacing: K.toolGap) {
            Image(systemName: "chevron.right")
                .phoneFont(K.toolChevron, .semibold)
                .foregroundStyle(C.mute)
            Text(title)
                .phoneFont(K.toolSize)
                .foregroundStyle(C.mute)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: K.toolGap)
            HStack(spacing: K.toolStatusGap) {
                Image(systemName: "checkmark")
                    .phoneFont(K.toolStatus, .semibold)
                Text(status)
                    .phoneFont(K.toolStatus)
            }
            .foregroundStyle(C.add)
            .fixedSize()
        }
        .frame(maxWidth: .infinity, minHeight: K.toolHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(status)")
    }
}

private struct TurnEnd: View {
    var parts: [String]

    var body: some View {
        HStack(spacing: K.endGap) {
            ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                if index > 0 { Text("·") }
                Text(part).lineLimit(1)
            }
        }
        .phoneFont(K.endSize)
        .foregroundStyle(C.faint)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(parts.joined(separator: ", "))
    }
}

private struct OwnerMessage: View {
    var time: String
    var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: K.ownerHeadToText) {
            HStack(spacing: K.ownerHeadGap) {
                Text("You").foregroundStyle(C.mute)
                Text(time).foregroundStyle(C.faint)
            }
            .phoneFont(K.ownerHeadSize)
            Text(text)
                .phoneFont(K.ownerSize, .medium, lineHeight: K.ownerLine)
                .foregroundStyle(C.text)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: The approval

private struct ApprovalCard: View {
    var approval: PhoneApproval

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            title
            Text(approval.detail)
                .phoneFont(A.detailSize)
                .foregroundStyle(C.soft)
                .padding(.top, A.detailTop)
                .frame(maxWidth: .infinity, alignment: .leading)
            CommandBox(command: approval.command)
                .padding(.top, A.boxTop)
            ApprovalButtons()
                .padding(.top, A.buttonsTop)
        }
        .padding(A.inside)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: A.radius, style: .continuous).fill(C.surface))
        .overlay(
            RoundedRectangle(cornerRadius: A.radius, style: .continuous)
                .strokeBorder(C.approvalBorder, lineWidth: A.border)
        )
        .accessibilityElement(children: .contain)
    }

    /// "Run a command on" and the machine, in one line. When the line does
    /// not fit, the machine goes to a line of its own: "Run a command on" is
    /// never cut.
    private var title: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: A.titleGap) {
                run
                machine
            }
            VStack(alignment: .leading, spacing: A.detailTop) {
                run
                machine
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var run: some View {
        HStack(spacing: A.titleGap) {
            Image(systemName: "apple.terminal")
                .phoneFont(A.icon)
                .foregroundStyle(C.orange)
                .accessibilityHidden(true)
            Text("Run a command on")
                .phoneFont(A.titleSize)
                .foregroundStyle(C.soft)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var machine: some View {
        PhoneMachineName(
            machine: approval.machine, size: A.titleSize, dot: A.dot, gap: A.dotGap, weight: .medium, color: C.text)
    }
}

private struct CommandBox: View {
    var command: String

    @Environment(\.dynamicTypeSize) private var setting

    private var text: some View {
        (Text("$ ").foregroundStyle(C.mute) + Text(command).foregroundStyle(C.text))
            .phoneFont(A.commandSize, mono: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    var body: some View {
        // A long command wraps. Above six lines the box scrolls.
        ViewThatFits(in: .vertical) {
            text
            ScrollView { text }
        }
        .frame(maxHeight: A.boxMaxLines * lineHeight)
        .padding(A.boxInside)
        .background(RoundedRectangle(cornerRadius: A.boxRadius, style: .continuous).fill(C.bg))
        .overlay(
            RoundedRectangle(cornerRadius: A.boxRadius, style: .continuous)
                .strokeBorder(C.line, lineWidth: PhoneTheme.Metric.hairline)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Command: \(command)")
    }

    /// One line of the command at the setting of the person.
    private var lineHeight: CGFloat {
        PhoneTheme.naturalLine(A.commandSize, mono: true, factor: PhoneTheme.factor(setting))
    }
}

/// Two buttons in a row: the first has `share` of the width, and is never
/// narrower than its own content; the second has the rest. Both are as high
/// as the higher of the two.
struct PhoneSplitLayout: Layout {
    var share: CGFloat
    var gap: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count == 2 else { return .zero }
        let ideal = subviews.map { $0.sizeThatFits(.unspecified).width }.reduce(gap, +)
        let width = proposal.width ?? ideal
        let columns = columns(width: width, subviews: subviews)
        let height = zip(subviews, columns).map { $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height }.max()
        return CGSize(width: width, height: height ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }
        var x = bounds.minX
        for (subview, width) in zip(subviews, columns(width: bounds.width, subviews: subviews)) {
            subview.place(
                at: CGPoint(x: x, y: bounds.minY), anchor: .topLeading,
                proposal: ProposedViewSize(width: width, height: bounds.height))
            x += width + gap
        }
    }

    private func columns(width: CGFloat, subviews: Subviews) -> [CGFloat] {
        let first = max(width * share, subviews[0].sizeThatFits(.unspecified).width)
        return [first, max(0, width - first - gap)]
    }
}

// `ApprovalButtons` (the buttons above, card A716) is in `Chat/ApprovalButtons.swift`.

// MARK: The composer

private struct Composer: View {
    var model: String
    var effort: String

    @State private var text = ""
    @FocusState private var focused: Bool
    @Environment(\.dynamicTypeSize) private var setting
    private typealias Z = PhoneTheme.Composer

    private var empty: Bool { text.isEmpty }
    private var factor: CGFloat { PhoneTheme.factor(setting) }

    var body: some View {
        VStack(spacing: 0) {
            field
                .padding(.horizontal, Z.textSide)
                .padding(.top, Z.textTop)
            controls
        }
        .background(RoundedRectangle(cornerRadius: Z.radius, style: .continuous).fill(C.surface))
        .overlay(RoundedRectangle(cornerRadius: Z.radius, style: .continuous).strokeBorder(C.lineStrong, lineWidth: PhoneTheme.Metric.hairline))
        .padding(.horizontal, Z.side)
        .padding(.bottom, Z.bottom)
    }

    private var field: some View {
        let spacing = PhoneTheme.lineSpacing(Z.textLine, size: Z.textSize, factor: factor)
        return ZStack(alignment: .topLeading) {
            if empty {
                Text("Ask for a change")
                    .phoneFont(Z.textSize)
                    .foregroundStyle(C.placeholder)
                    .accessibilityHidden(true)
            }
            TextField("", text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                .phoneFont(Z.textSize)
                .foregroundStyle(C.text)
                .tint(C.text)
                .lineLimit(1...Z.maxLines)
                .focused($focused)
                .accessibilityLabel("Ask for a change")
                .accessibilityIdentifier("composer.text")
        }
        .lineSpacing(spacing)
        // Half of the extra space above and under, so a line is as high as
        // `textLine` and the first one sits as in the design.
        .padding(.vertical, spacing / 2)
    }

    private var controls: some View {
        let send = Z.send * factor
        return HStack(spacing: 0) {
            menuButton(model, name: "Model", weight: .medium, color: C.text)
            // The effort gives way first when the row is too narrow.
            menuButton(effort, name: "Effort", weight: .regular, color: C.soft, shrinks: true)
                .layoutPriority(-1)
            Button {} label: {
                Image(systemName: "paperclip")
                    .phoneFont(Z.attachIcon)
                    .foregroundStyle(C.mute)
                    .frame(minWidth: PhoneTheme.Metric.tap, minHeight: Z.rowHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PhonePlainStyle())
            .accessibilityLabel("Attach")
            Spacer(minLength: 0)
            Button {} label: {
                Image(systemName: "arrow.up")
                    .phoneFont(Z.sendIcon, .semibold)
                    .foregroundStyle(empty ? C.mute : C.bg)
                    .frame(width: send, height: send)
                    .background(Circle().fill(empty ? C.raised : C.text))
                    .tapTarget(width: send, height: send)
            }
            .buttonStyle(PhonePlainStyle())
            .accessibilityLabel("Send")
            .accessibilityIdentifier("composer.send")
        }
        .padding(.horizontal, Z.rowSide)
        .frame(minHeight: Z.rowHeight)
    }

    private func menuButton(_ title: String, name: String, weight: Font.Weight, color: Color, shrinks: Bool = false) -> some View {
        Button {} label: {
            HStack(spacing: Z.arrowGap) {
                Text(title)
                    .phoneFont(Z.pillSize, weight)
                    .foregroundStyle(color)
                    .lineLimit(1)
                    .minimumScaleFactor(shrinks ? Z.effortMinScale : 1)
                Image(systemName: "chevron.down")
                    .phoneFont(Z.arrow, .semibold)
                    .foregroundStyle(C.mute)
            }
            .padding(.horizontal, Z.pillSide)
            .frame(minHeight: Z.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityLabel("\(name), \(title)")
    }
}
