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
        static let project: CGFloat = 42
        static let chipHeight: CGFloat = 34
        static let chipSize: CGFloat = 13.5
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
                if menu != nil { PhoneCommandButton(id: "chat.commands") }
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
        .modifier(ChatPullGesture())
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

extension EnvironmentValues {
    /// Resolve labels only while the sheet has a verified watch, never per transcript update in a closed picker.
    @Entry var phoneChatCaptions: (@MainActor @Sendable (PhoneAgentCalls) -> [String: String])?
    @Entry var phoneWorkspaceFacts: (@MainActor @Sendable (PhoneAgentCalls) -> PhoneWorkspaceFacts?)?
}

extension PhoneRoot {
    static func chatCaptions(for key: PhoneGitKey, model: PhoneModel, calls: PhoneAgentCalls) -> [String: String] {
        guard let source = pickerSource(for: key, model: model, calls: calls) else { return [:] }
        return chatCaptions(in: source.workspace, host: source.host, lists: model.modelLists)
    }

    static func pickerSource(for key: PhoneGitKey, model: PhoneModel, calls: PhoneAgentCalls)
        -> (host: PhoneHost, workspace: BNWorkspace, project: BNProject)? {
        let current = calls.id
        guard model.presence.active, !model.chatCatchingUp, current.ref.recordID == key.recordID, current.epoch != nil,
              current.workspace.utf8.elementsEqual(key.workspaceID.utf8), current.created > 0, current.projectCreated > 0,
              model.chatRecordID == key.recordID, let watch = model.chat, ObjectIdentifier(watch) == current.watch,
              // The allocator can reuse a closed watch's address for another chat.
              watch.chatID.utf8.elementsEqual(current.ref.chatID.utf8),
              watch.state.chat.workspaceID.utf8.elementsEqual(current.workspace.utf8),
              watch.state.chat.createdMs == current.chatCreated,
              watch.holdsCurrentTranscript(on: calls.connection), model.connection(ofRecord: key.recordID) === calls.connection,
              model.modelListsConnection[key.recordID] == current.generation,
              let link = PhoneMachineLink(key.recordID, hosts: model.hosts, connection: calls.connection, generation: current.generation),
              link.id.epoch == current.epoch, link.id.source.hostID.utf8.elementsEqual(current.host.utf8),
              let space = pickerWorkspace(for: key, host: link.host), space.branch.utf8.elementsEqual(current.branch.utf8),
              space.createdMs == current.created, space.projectID.utf8.elementsEqual(current.project.utf8),
              link.host.work.projects.count(where: { $0.projectID == current.project }) == 1,
              let project = link.host.work.projects.first(where: { $0.projectID.utf8.elementsEqual(current.project.utf8) }),
              project.createdMs == current.projectCreated, !project.chief
        else { return nil }
        return (link.host, space, project)
    }

    private static func pickerWorkspace(for key: PhoneGitKey, host: PhoneHost) -> BNWorkspace? {
        let work = host.work
        let spaces = work.workspaces.filter { $0.workspaceID == key.workspaceID }
        guard host.id.utf8.elementsEqual(key.recordID.utf8), host.state == .ready, !host.catchingUp, host.row == nil,
              spaces.count == 1, let space = spaces.first, space.state == .ready, space.archivedMs == 0,
              space.movedMs == 0, space.moveID.isEmpty, space.movedToHostID.isEmpty,
              space.workspaceID.utf8.elementsEqual(key.workspaceID.utf8), !work.isChiefWorkspace(key.workspaceID) else { return nil }
        return space
    }

    static func chatCaptions(for key: PhoneGitKey, host: PhoneHost, lists: ModelLists) -> [String: String] {
        guard let space = pickerWorkspace(for: key, host: host) else { return [:] }
        return chatCaptions(in: space, host: host, lists: lists)
    }

    static func chatCaptions(in space: BNWorkspace, host: PhoneHost, lists: ModelLists) -> [String: String] {
        let work = host.work
        var result: [String: String] = [:]
        // A duplicate elsewhere on this Mac also makes the chat ID ambiguous.
        let rows = Dictionary(grouping: work.chats, by: \.chatID)
        for row in work.chats(ofWorkspace: space.workspaceID) {
            guard row.workspaceID.utf8.elementsEqual(space.workspaceID.utf8), rows[row.chatID]?.count == 1,
                  row.parentChatID.isEmpty || (row.parentChatID != row.chatID && rows[row.parentChatID]?.count == 1
                      && rows[row.parentChatID]?.first?.workspaceID == space.workspaceID) else { continue }
            result[row.chatID] = chatCaption(row, on: host, lists: lists)
        }
        return result
    }

    // Both the picker and Agents require a current, unambiguous entry for the selected model.
    static func agentWithListedModel(_ chat: BNChat, on host: PhoneHost, lists: ModelLists) -> BNAgent? {
        if case .UNRECOGNIZED = chat.state { return nil }
        guard chat.state != .unspecified, !chat.chatID.isEmpty, chat.createdMs > 0, !chat.agent.isEmpty, !chat.model.isEmpty,
              host.work.agents.count(where: { $0.agentID == chat.agent }) == 1,
              let agent = host.work.agents.first(where: { $0.agentID.utf8.elementsEqual(chat.agent.utf8) }),
              AgentKinds.of(agent) != nil, lists.isFresh(host: host.id, agent: chat.agent),
              let list = lists.list(host: host.id, agent: chat.agent),
              list.models.count(where: { $0.id == chat.model }) == 1,
              let choice = list.models.first(where: { $0.id.utf8.elementsEqual(chat.model.utf8) }),
              pickerLabel(choice.name) else { return nil }
        return agent
    }

    // The host's selected model need not be the one running an unfinished turn.
    private static func chatCaption(_ chat: BNChat, on host: PhoneHost, lists: ModelLists) -> String? {
        guard let agent = agentWithListedModel(chat, on: host, lists: lists) else { return nil }
        let name = AgentKinds.name(of: agent)
        let model = lists.name(of: chat.model, agent: chat.agent, host: host.id)
        guard pickerLabel(name) else { return nil }
        return "\(name) · \(model)"
    }

    static func pickerLabel(_ label: String) -> Bool {
        !label.allSatisfy(\.isWhitespace) && !ToolCallText.sensitive(label)
            && !label.unicodeScalars.contains { $0.properties.generalCategory == .control || $0.properties.isBidiControl }
    }
}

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
    var projectID: String? = nil
    var counts: PhoneShipTrack.Changes? = nil
    var agentCalls: (@MainActor () -> PhoneAgentCalls?)? = nil
    var artifacts: (@MainActor (PhoneAgentCalls) -> PhoneArtifacts?)? = nil

    @State private var showingShip = false
    @State private var showingChanges: PhoneChangesEntry?
    @State private var showingCalls: PhoneAgentCalls.ID?
    @State private var showingArtifacts: PhoneArtifacts.Visit?
    @Environment(\.scenePhase) private var phase
    @Environment(\.phoneChatCaptions) private var chatCaptions
    @Environment(\.phoneWorkspaceFacts) private var workspaceFacts
    @State private var visit: PhoneChatReplies.Visit?
    @State private var replies: Result<[String: String], PhoneCreateError>?

    private var canPreview: Bool {
        phase == .active && !showingShip && showingChanges == nil && showingCalls == nil && showingArtifacts == nil && !adding
    }

    private func latestArtifacts() -> PhoneArtifacts? {
        guard let calls = agentCalls?() else { return nil }
        return artifacts?(calls)
    }

    private func clearReplies() {
        visit = nil
        replies = nil
    }

    var body: some View {
        let history = agentCalls?()
        let target = history.flatMap { artifacts?($0)?.target }
        let pages = $showingArtifacts
        // The presented view also reads the selection while rendering. Capture the current
        // binding here so its snapshot follows presentation as well as action callbacks.
        let selection = $showingCalls
        let presented = showingCalls
        let source = canPreview ? history?.replySource() : nil
        let facts = canPreview ? history.flatMap { workspaceFacts?($0) } : nil
        let captions = canPreview ? facts?.captions ?? history.flatMap { chatCaptions?($0) } ?? [:] : [:]
        ScrollView { content(history?.id, source: source, target: target, captions: captions, facts: facts) }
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
            .sheet(item: selection) { id in
                if presented == id, let current = agentCalls?(), current.id == id {
                    PhoneAgentCallsSheet(calls: current.calls, access: .init(id: id, connection: current.connection,
                                                                          history: { agentCalls?() }) {
                        selection.wrappedValue == id && agentCalls?()?.id == id
                    }, clock: current.clock)
                    .id(id)
                }
            }
            .onChange(of: history?.id) { showingCalls = nil }
            .sheet(item: pages) { visit in
                PhoneArtifactsSheet(visit: visit, selection: pages, latest: latestArtifacts)
                    .id(visit.id)
            }
            .onChange(of: target) {
                if showingArtifacts?.source.target != target { showingArtifacts = nil }
            }
            .onChange(of: phase) { if phase == .background { showingArtifacts = nil } }
            .onAppear { ship?.watch(true) }
            .onDisappear {
                showingArtifacts = nil
                clearReplies()
                ship?.watch(false)
            }
            .onChange(of: source?.target) { clearReplies() }
            .task(id: visit?.id) {
                guard let request = visit, replies == nil, let source, source.target == request.target else { return }
                let result = await source.fetch {
                    canPreview && self.visit?.id == request.id && agentCalls?()?.replySource()?.target == request.target
                }
                guard !Task.isCancelled, self.visit?.id == request.id else { return }
                guard let result else { return clearReplies() }
                replies = result
            }
    }

    private func content(_ history: PhoneAgentCalls.ID?, source: PhoneChatReplies?, target: PhoneArtifacts.Target?,
                         captions: [String: String], facts: PhoneWorkspaceFacts?) -> some View {
        let active = visit != nil && source?.target == visit?.target
        return VStack(alignment: .leading, spacing: S.gap) {
            HStack(spacing: S.gap) {
                if let projectID, !projectID.isEmpty {
                    PhoneProjectBadge(face: workspace.projectFace, size: S.project)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: workspace.name)
                        .phoneFont(S.sheetTitleSize, .semibold)
                        .foregroundStyle(C.text)
                    if !workspace.branch.isEmpty {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.triangle.branch").accessibilityHidden(true)
                            Text(verbatim: workspace.branch).lineLimit(1).truncationMode(.middle)
                        }
                        .phoneFont(S.branchSize, mono: true)
                        .foregroundStyle(C.soft)
                    }
                }
            }
            .padding(.top, S.gap * 2)
            PhoneFlowLayout(lineHeight: PhoneTheme.Metric.tap) {
                if let ship { shipChip(ship.summary) }
                Button(action: openTerminal) {
                    chip {
                        Image(systemName: "apple.terminal").accessibilityHidden(true)
                        Text("Terminal")
                    }
                }
                .buttonStyle(PhonePlainStyle())
                .accessibilityIdentifier("open-terminal")
                chip {
                    Circle().fill(workspace.machine.color).frame(width: 7, height: 7).accessibilityHidden(true)
                    Text(verbatim: workspace.machine.name).lineLimit(1).truncationMode(.middle)
                }
                if let counts {
                    chip {
                        Text(verbatim: "+\(PhoneFormat.count(counts.added))").foregroundStyle(C.add)
                        Text(verbatim: "−\(PhoneFormat.count(counts.removed))").foregroundStyle(C.del)
                    }
                    .monospacedDigit()
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: counts.spoken))
                    .accessibilityIdentifier("chats.counts")
                }
                if let changes {
                    Button { showingChanges = changes } label: {
                        chip {
                            Image(systemName: "doc.text.magnifyingglass").foregroundStyle(C.accent).accessibilityHidden(true)
                            Text("Changes")
                        }
                    }
                    .buttonStyle(PhonePlainStyle())
                    .accessibilityHint("Shows this workspace’s file changes")
                    .accessibilityIdentifier("chats.changes")
                }
                if let history {
                    Button {
                        if agentCalls?()?.id == history { showingCalls = history }
                    } label: {
                        chip {
                            Image(systemName: "wrench.and.screwdriver").foregroundStyle(C.accent).accessibilityHidden(true)
                            Text("Tool calls")
                        }
                    }
                    .buttonStyle(PhonePlainStyle())
                    .accessibilityHint("Shows the loaded call history and a button to check this chat’s tool access")
                    .accessibilityIdentifier("chats.calls")
                }
                if let target {
                    Button {
                        guard canPreview, let current = latestArtifacts(), current.target == target else { return }
                        showingArtifacts = PhoneArtifacts.Visit(source: current)
                    } label: {
                        chip {
                            Image(systemName: "square.stack.3d.up").foregroundStyle(C.accent).accessibilityHidden(true)
                            Text("Workspace artifacts")
                        }
                    }
                    .buttonStyle(PhonePlainStyle())
                    .accessibilityHint("Lists pages for a static preview")
                    .accessibilityIdentifier("chats.artifacts")
                }
            }
            if let facts, let history {
                PhoneWorkspaceDetails(facts: facts).id(history)
            }
            if let source {
                HStack(spacing: S.gap) {
                    if active && replies == nil {
                        ProgressView("Checking recorded replies…")
                    } else {
                        Button {
                            guard canPreview, agentCalls?()?.replySource()?.target == source.target else { return }
                            if active, case .success = replies { clearReplies(); return }
                            replies = nil
                            visit = PhoneChatReplies.Visit(target: source.target)
                        } label: {
                            Text(replyAction(active))
                                .phoneFont(S.subSize, .medium)
                                .foregroundStyle(C.accent)
                                .frame(minHeight: PhoneTheme.Metric.tap)
                        }
                        .buttonStyle(PhonePlainStyle())
                        .accessibilityIdentifier("chats.previews")
                    }
                }
                if active {
                    if case .failure(let issue) = replies {
                        Text(verbatim: issue.message).phoneFont(S.subSize).foregroundStyle(C.del)
                    } else if case .success(let lines) = replies, lines.isEmpty {
                        Text("No recorded replies to preview.").phoneFont(S.subSize).foregroundStyle(C.soft)
                    }
                }
            }
            TimelineView(.everyMinute) { clock in
                VStack(spacing: 0) {
                    ForEach(tabs) { tab in
                        row(withReply(tab, active: active), caption: captions[tab.id], now: clock.date)
                    }
                }
                .background(RoundedRectangle(cornerRadius: S.actionRadius, style: .continuous).fill(C.surface))
            }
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
    private func shipChip(_ summary: PhoneShip.Summary) -> some View {
        let tint: Color =
            switch summary.tone {
            case .plain: C.soft
            case .ready: C.accent
            case .working: C.amber
            case .merged: C.accent
            case .failed: C.del
            }
        let title = summary.title.replacingOccurrences(of: "Pull request", with: "PR")
        return Button { showingShip = true } label: {
            chip {
                Image(systemName: summary.tone == .merged ? "arrow.triangle.merge" : "arrow.triangle.pull")
                    .foregroundStyle(tint)
                Text(verbatim: title + " · " + summary.detail)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
            }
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
            .padding(.horizontal, S.gap)
            .padding(.vertical, 4)
            .frame(minHeight: S.chipHeight)
            .background(RoundedRectangle(cornerRadius: S.chipHeight / 2).fill(C.surface))
            .overlay(RoundedRectangle(cornerRadius: S.chipHeight / 2).stroke(C.line))
            .padding(.trailing, 8)
            .frame(minHeight: PhoneTheme.Metric.tap)
            .contentShape(Rectangle())
    }

    private func replyAction(_ active: Bool) -> String {
        if active, case .success = replies { return "Hide recorded replies" }
        if active, case .failure = replies { return "Retry recorded replies" }
        return "Preview other chats’ replies"
    }

    private func withReply(_ tab: PhoneChatTab, active: Bool) -> PhoneChatTab {
        guard active, !tab.selected, case .success(let lines) = replies, let line = lines[tab.id] else { return tab }
        var copy = tab
        copy.preview = line
        return copy
    }

    private func row(_ tab: PhoneChatTab, caption: String?, now: Date) -> some View {
        let age = tab.age(at: now)
        let label = [tab.state.spoken, tab.title, age, tab.preview, caption].compactMap { $0 }.joined(separator: ", ")
        let content = HStack(spacing: S.gap) {
            Circle()
                .fill(tab.state == .idle ? C.faint.opacity(0.6) : tab.state.color)
                .frame(width: S.rowDot, height: S.rowDot)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: tab.title)
                        .phoneFont(S.rowSize, tab.selected ? .semibold : .medium)
                        .foregroundStyle(C.text)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if let age {
                        Text(verbatim: age).phoneFont(S.branchSize).foregroundStyle(C.faint).fixedSize()
                    }
                }
                Text(verbatim: tab.preview ?? tab.state.spoken)
                    .phoneFont(S.subSize)
                    .foregroundStyle(tab.preview == nil || tab.state == .needsYou ? PhoneDrawer.detailColor(tab.state) : C.soft)
                    .lineLimit(1)
                if let caption {
                    Text(verbatim: caption)
                        .phoneFont(S.branchSize)
                        .foregroundStyle(C.soft)
                        .multilineTextAlignment(.leading)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Image(systemName: "checkmark")
                .phoneFont(S.subSize + 2, .semibold)
                .foregroundStyle(C.accent)
                .opacity(tab.selected ? 1 : 0)
        }
        .padding(.horizontal, S.gap + 2)
        .padding(.vertical, S.gap)
        .frame(minHeight: S.rowHeight)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) {
            if tab.id != tabs.last?.id { Rectangle().fill(C.line).frame(height: 1).padding(.leading, S.gap * 2 + S.rowDot) }
        }
        return Group {
            if let select {
                Button { select(tab) } label: { content }
                    .buttonStyle(PhonePlainStyle())
            } else {
                content.accessibilityElement(children: .ignore)
            }
        }
        .accessibilityIdentifier("chat.tab.\(tab.id)")
        .accessibilityLabel(Text(verbatim: label))
        .privacySensitive(tab.preview != nil || caption != nil)
        .accessibilityAddTraits(tab.selected ? .isSelected : [])
    }

    private var newChat: some View {
        Button { add?() } label: {
            HStack(spacing: 8) {
                if adding {
                    ProgressView().controlSize(.small).tint(C.onText)
                } else {
                    Image(systemName: "square.and.pencil")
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
