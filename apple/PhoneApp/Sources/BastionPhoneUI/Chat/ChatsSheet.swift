import BastionKit
import SwiftUI

// The head of a chat and the sheet of its workspace's chats, as the Drawer design has them (1 Dec 2026,
// d1-claude.tsx `ChatHeader`, `ChatsSheet`). The title opens the sheet: it replaces the row of chat tabs, which cut a
// third chat in half on a phone.

private typealias C = PhoneTheme.Color
private typealias S = PhoneTheme.ChatsSheet

extension PhoneTheme {
    enum ChatsSheet {
        static let headHeight: CGFloat = 56
        static let titleSize: CGFloat = 16.5
        static let subSize: CGFloat = 13
        static let subDot: CGFloat = 7
        static let icon: CGFloat = 19
        static let sheetTitleSize: CGFloat = 20
        static let branchSize: CGFloat = 12.5
        static let rowHeight: CGFloat = 52
        static let rowSize: CGFloat = 16
        static let rowRadius: CGFloat = 12
        static let rowDot: CGFloat = 8
        static let actionHeight: CGFloat = 50
        static let actionRadius: CGFloat = 14
        static let actionSize: CGFloat = 15.5
        static let chipHeight: CGFloat = 30
        static let chipSize: CGFloat = 13
        static let gap: CGFloat = 12
        static let radius: CGFloat = 24
    }
}

// MARK: The head

/// ☰ (or back on a pushed screen), the workspace and the chat on screen in the middle, a new chat on the right.
/// A tap on the middle opens the sheet of the chats.
struct ChatHead: View {
    var workspace: PhoneWorkspace
    var tabs: [PhoneChatTab] = []
    var onBack: () -> Void
    var onTerminal: () -> Void
    /// Nil: the middle only shows (the sample, or a workspace with no chat yet).
    var onTitle: (@MainActor () -> Void)? = nil
    /// Nil: no compose button.
    var onCompose: (@MainActor () -> Void)? = nil
    var composeOff = false
    /// Part 30 (CONTRACTS-30.md 11.1 rule 1): a thread of Chief. Chief's mark and "Chief" in the middle, the thread
    /// under it; no terminal and no new chat (a new thread comes from Chief's list).
    var thread = false
    /// Part 30 (11.1 rule 5): the level chip of the workspace, before the button on the right. Nil: none.
    var level: BNWorkspaceLevel? = nil
    var openLevel: @MainActor () -> Void = {}
    var stage: PhoneStageChip? = nil

    @Environment(\.phoneDrawerMenu) private var menu

    var body: some View {
        Group {
            if let stage, !thread {
                ViewThatFits(in: .horizontal) {
                    bar(inline: true)
                    VStack(spacing: 0) {
                        bar(inline: false)
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: S.gap) { status(stage) }
                            VStack(spacing: 0) { status(stage) }
                        }
                    }
                }
            } else {
                bar(inline: true)
            }
        }
        .padding(.horizontal, 4)
        .frame(minHeight: S.headHeight)
    }

    /// Keep a full-width title between the buttons when the chips need their own row.
    private func bar(inline: Bool) -> some View {
        HStack(spacing: 0) {
            leading
            Spacer(minLength: 0)
            title(inline: inline)
            Spacer(minLength: 0)
            trailing(inline: inline)
        }
    }

    @ViewBuilder private func status(_ stage: PhoneStageChip) -> some View {
        StageChipView(chip: stage)
        if let level { LevelChip(level: level, open: openLevel) }
    }

    @ViewBuilder private var leading: some View {
        if let menu {
            iconButton("line.3.horizontal", label: "Show the drawer", id: "chat.menu") { menu() }
        } else {
            PhoneBackButton(action: onBack)
        }
    }

    @ViewBuilder private func trailing(inline: Bool) -> some View {
        if thread {
            // As wide as the button on the left, so that "Chief" stays in the middle.
            Color.clear.frame(width: PhoneTheme.Metric.tap, height: 0)
        } else {
            HStack(spacing: 2) {
                if inline, let level { LevelChip(level: level, open: openLevel) }
                if let onCompose {
                    iconButton("square.and.pencil", label: "New chat", id: "chat.compose", off: composeOff) { onCompose() }
                } else {
                    iconButton("apple.terminal", label: "Terminal", id: "open-terminal") { onTerminal() }
                }
            }
        }
    }

    private var selected: PhoneChatTab? { tabs.first(where: \.selected) ?? tabs.first }

    var spokenTitle: String {
        var words = [thread ? "Chief" : workspace.name]
        if !thread, let stage { words.append(stage.spoken) }
        if let selected { words += [selected.title, selected.state.spoken] }
        return words.joined(separator: ", ")
    }

    private func title(inline: Bool) -> some View {
        Button { onTitle?() } label: {
            VStack(spacing: 2) {
                if thread {
                    HStack(spacing: PhoneTheme.ChiefTab.threadMarkGap) {
                        PhoneChiefMark(size: PhoneTheme.ChiefTab.threadMark)
                        Text("Chief")
                            .phoneFont(S.titleSize, .semibold)
                            .foregroundStyle(C.text)
                            .lineLimit(1)
                    }
                } else {
                    HStack(spacing: PhoneTheme.Stage.side) {
                        Text(verbatim: workspace.name)
                            .phoneFont(S.titleSize, .semibold)
                            .foregroundStyle(C.text)
                            .lineLimit(1)
                        if inline, let stage { StageChipView(chip: stage) }
                    }
                }
                HStack(spacing: 5) {
                    if let selected {
                        if selected.state != .idle {
                            PhoneDot(color: selected.state.color, size: S.subDot, pulses: selected.state == .working)
                        }
                        Text(selected.title).lineLimit(1)
                        if tabs.count > 1, inline {
                            Text("· \(tabs.count) chats").foregroundStyle(C.faint).fixedSize()
                        }
                    } else {
                        Text(workspace.branch).lineLimit(1).truncationMode(.middle)
                    }
                    if onTitle != nil {
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(C.faint)
                    }
                }
                .phoneFont(S.subSize)
                .foregroundStyle(C.soft)
            }
            .padding(.horizontal, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(PhonePlainStyle())
        .disabled(onTitle == nil)
        .accessibilityLabel(spokenTitle)
        .accessibilityHint(onTitle == nil ? "" : "Shows the chats of this workspace")
        .accessibilityIdentifier("chat.title")
    }

    private func iconButton(_ symbol: String, label: String, id: String, off: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .phoneFont(S.icon)
                .foregroundStyle(off ? C.faint : C.text)
                .frame(width: PhoneTheme.Metric.tap, height: PhoneTheme.Metric.tap)
                .contentShape(Rectangle())
        }
        .buttonStyle(PhonePlainStyle())
        .disabled(off)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }
}

// MARK: The sheet

/// The chats of a workspace, the one on screen checked; New chat, the terminal, the Mac and the lines.
struct ChatsSheet: View {
    var workspace: PhoneWorkspace
    var tabs: [PhoneChatTab]
    var select: (@MainActor (PhoneChatTab) -> Void)?
    var add: (@MainActor () -> Void)?
    var adding = false
    var addOff = false
    /// Why the last New chat made none.
    var failure: String?
    var openTerminal: @MainActor () -> Void
    /// The row of the workspace's pull request, and the Ship sheet it opens over this one. Nil: no row (a project
    /// with no GitHub, a plain folder).
    var ship: PhoneShipEntry? = nil
    var changes: PhoneChangesEntry? = nil

    @State private var showingShip = false
    @State private var showingChanges: PhoneChangesEntry?

    var body: some View {
        ScrollView { content }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(C.bg.ignoresSafeArea())
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(S.radius)
            .presentationBackground(C.bg)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("sheet.chats")
            .sheet(isPresented: $showingShip) { ship?.sheet() }
            .sheet(item: $showingChanges) { entry in
                PhoneChangesSheet(entry: entry.id == changes?.id ? entry : nil)
            }
            .onAppear { ship?.watch(true) }
            .onDisappear { ship?.watch(false) }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: S.gap) {
            VStack(alignment: .leading, spacing: 4) {
                Text(workspace.name)
                    .phoneFont(S.sheetTitleSize, .semibold)
                    .foregroundStyle(C.text)
                HStack(spacing: 6) {
                    Image(systemName: "arrow.triangle.branch").accessibilityHidden(true)
                    Text(workspace.branch).lineLimit(1).truncationMode(.middle)
                }
                .phoneFont(S.branchSize, mono: true)
                .foregroundStyle(C.soft)
            }
            .padding(.top, S.gap * 2)
            HStack(spacing: 8) {
                chip {
                    Circle().fill(workspace.machine.color).frame(width: 7, height: 7)
                    Text(workspace.machine.name)
                }
                if workspace.added > 0 || workspace.removed > 0 {
                    chip {
                        Text("+\(PhoneFormat.count(workspace.added))").foregroundStyle(C.add)
                        Text("−\(PhoneFormat.count(workspace.removed))").foregroundStyle(C.del)
                    }
                }
                Button(action: openTerminal) {
                    chip {
                        Image(systemName: "apple.terminal")
                        Text("Terminal")
                    }
                }
                .buttonStyle(PhonePlainStyle())
                .accessibilityIdentifier("open-terminal")
            }
            if let ship { shipRow(ship.summary) }
            if let changes {
                Button { showingChanges = changes } label: {
                    HStack(spacing: S.gap) {
                        Image(systemName: "doc.text.magnifyingglass").foregroundStyle(C.accent)
                        Text("Changes").foregroundStyle(C.text)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").phoneFont(S.subSize, .semibold).foregroundStyle(C.faint)
                    }
                    .phoneFont(S.rowSize, .medium)
                    .padding(.horizontal, PhoneTheme.Metric.cardInside)
                    .frame(minHeight: S.rowHeight)
                    .background(RoundedRectangle(cornerRadius: S.actionRadius).fill(C.surface))
                    .contentShape(Rectangle())
                }
                .buttonStyle(PhonePlainStyle())
                .accessibilityHint("Shows this workspace’s file changes")
                .accessibilityIdentifier("chats.changes")
            }
            VStack(spacing: 0) {
                ForEach(tabs) { tab in row(tab) }
            }
            .background(RoundedRectangle(cornerRadius: S.actionRadius, style: .continuous).fill(C.surface))
            newChat
            if let failure {
                Text(failure)
                    .phoneFont(PhoneTheme.Approval.detailSize)
                    .foregroundStyle(C.del)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("chat.new.error")
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, PhoneTheme.Metric.side + 4)
    }

    /// The pull request of the workspace: where it stands, and a tap opens the Ship sheet.
    private func shipRow(_ summary: PhoneShip.Summary) -> some View {
        let tint: Color =
            switch summary.tone {
            case .plain: C.soft
            case .ready: C.accent
            case .working: C.amber
            case .merged: C.accent
            case .failed: C.del
            }
        return Button { showingShip = true } label: {
            HStack(spacing: S.gap) {
                Image(systemName: summary.tone == .merged ? "arrow.triangle.merge" : "arrow.triangle.pull")
                    .phoneFont(15, .semibold)
                    .foregroundStyle(tint)
                    .frame(width: 32, height: 32)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(tint.opacity(0.14)))
                VStack(alignment: .leading, spacing: 1) {
                    Text(summary.title).phoneFont(S.rowSize, .medium).foregroundStyle(C.text).lineLimit(1)
                    Text(summary.detail).phoneFont(S.subSize).foregroundStyle(summary.tone == .plain ? C.soft : tint).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").phoneFont(13, .semibold).foregroundStyle(C.faint)
            }
            .padding(.horizontal, S.gap + 2)
            .frame(minHeight: S.rowHeight + 8)
            .background(RoundedRectangle(cornerRadius: S.actionRadius, style: .continuous).fill(C.surface))
            .overlay(RoundedRectangle(cornerRadius: S.actionRadius, style: .continuous).stroke(C.line))
            .contentShape(Rectangle())
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: summary.title + ", " + summary.detail))
        .accessibilityHint("Shows the checks, the review and the merge")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("chats.ship")
    }

    private func chip<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 5, content: content)
            .phoneFont(S.chipSize, .medium)
            .foregroundStyle(C.body)
            .padding(.horizontal, 10)
            .frame(minHeight: S.chipHeight)
            .background(Capsule().fill(C.line))
    }

    @ViewBuilder private func row(_ tab: PhoneChatTab) -> some View {
        let content = HStack(spacing: S.gap) {
            Circle()
                .fill(tab.state == .idle ? C.faint.opacity(0.6) : tab.state.color)
                .frame(width: S.rowDot, height: S.rowDot)
            VStack(alignment: .leading, spacing: 1) {
                Text(tab.title).phoneFont(S.rowSize, tab.selected ? .semibold : .regular).foregroundStyle(C.text).lineLimit(1)
                if tab.state != .idle {
                    Text(tab.state.spoken).phoneFont(S.subSize).foregroundStyle(PhoneDrawer.detailColor(tab.state))
                }
            }
            Spacer(minLength: 0)
            if tab.selected {
                Image(systemName: "checkmark").phoneFont(S.subSize + 2, .semibold).foregroundStyle(C.accent)
            }
        }
        .padding(.horizontal, S.gap + 2)
        .frame(minHeight: S.rowHeight)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) {
            if tab.id != tabs.last?.id { Rectangle().fill(C.line).frame(height: 1).padding(.leading, S.gap * 2 + S.rowDot) }
        }
        if let select {
            Button { select(tab) } label: { content }
                .buttonStyle(PhonePlainStyle())
                .accessibilityIdentifier("chat.tab.\(tab.id)")
                .accessibilityLabel(Text(verbatim: tab.state.spoken + ", " + tab.title))
                .accessibilityAddTraits(tab.selected ? .isSelected : [])
        } else {
            content
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: tab.state.spoken + ", " + tab.title))
        }
    }

    private var newChat: some View {
        Button { add?() } label: {
            HStack(spacing: 8) {
                if adding {
                    ProgressView().controlSize(.small).tint(C.onText)
                } else {
                    Image(systemName: "plus")
                }
                Text(adding ? "Starting a chat…" : "New chat in this workspace")
            }
            .phoneFont(S.actionSize, .semibold)
            .foregroundStyle(C.onText)
            .frame(maxWidth: .infinity, minHeight: S.actionHeight)
            .background(RoundedRectangle(cornerRadius: S.actionRadius, style: .continuous).fill(C.text.opacity(addOff ? 0.4 : 1)))
        }
        .buttonStyle(PhonePlainStyle())
        .disabled(add == nil || adding || addOff)
        .accessibilityLabel(adding ? "Starting a new chat" : "New chat")
        .accessibilityIdentifier("chat.new")
    }
}
