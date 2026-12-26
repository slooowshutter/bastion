import BastionKit
import SwiftUI

// Card A3011 (CONTRACTS-30.md 11.1). The Chief tab: the fourth tab, with
// Chief's mark. It opens Chief's home once on each Mac (`open_chief`), and
// lists Chief's threads from the store, newest first, each with its state,
// and "New thread" at its foot. A failure says the host's words, with Try
// again; a host older than part 30 is said in one sentence. With one thread
// it still shows the list: the owner picks. A thread opens over the tab as
// a chat does (`ChatScreen`), with "Chief" and the mark as its head, no
// terminal button, and the strip of what Chief does above its message box.

private typealias C = PhoneTheme.Color
private typealias T = PhoneTheme.ChiefTab
private typealias W = PhoneTheme.Workspaces
private typealias N = PhoneTheme.NewWorkspace

// MARK: Values

/// What the Chief tab shows.
struct ChiefTabValues: Equatable, Sendable {
    /// One part for each paired Mac, in the order of the records.
    var hosts: [ChiefTabHost] = []
    /// The Mac of the pill: the first record.
    var host = PhoneMachine(name: "", shortName: "", color: PhoneTheme.Color.mute)
    /// That Mac shows a row of 5.3: its pill has no color.
    var hostMuted = false

    init() {}

    init(hosts: [ChiefTabHost], host: PhoneMachine, hostMuted: Bool = false) {
        self.hosts = hosts
        self.host = host
        self.hostMuted = hostMuted
    }

    /// The name of each Mac shows over its threads when there is more than one.
    var manyMachines: Bool { hosts.count > 1 }

    /// Every thread of every Mac.
    var threads: [ChiefThreadRow] { hosts.flatMap(\.threads) }

    /// The Macs where "New thread" makes one: Chief is open, and the Mac is connected.
    var startable: [ChiefTabHost] { hosts.filter { $0.phase == .ready && $0.hostRow == nil && !$0.catchingUp } }

    /// The parts of a line joined by " · ", each kept whole: a line breaks only between two parts.
    static func kept(_ line: String) -> String {
        line.components(separatedBy: " · ").map { $0.replacingOccurrences(of: " ", with: "\u{00A0}") }.joined(separator: " · ")
    }

    /// The line under "Chief": "3 threads · 1 working", then "1 waits for you" in its own color.
    var summary: (main: String, waits: String) {
        guard hosts.contains(where: { $0.phase == .ready }) else {
            return (hosts.contains { $0.phase == .opening } ? "Opening…" : "", "")
        }
        let all = threads
        guard !all.isEmpty else { return ("No thread yet", "") }
        var main = all.count == 1 ? "1 thread" : "\(all.count) threads"
        let working = all.filter { $0.state == .working }.count
        if working > 0 { main += " · \(working) working" }
        let drafts = all.filter { $0.tone == .needsYou }.count
        let waits = drafts == 0 ? "" : drafts == 1 ? "1 waits for you" : "\(drafts) wait for you"
        return (main, waits)
    }
}

/// One Mac of the Chief tab.
struct ChiefTabHost: Identifiable, Equatable, Sendable {
    var recordID: String
    var machine: PhoneMachine
    var phase: ChiefTabPhase
    /// Newest first. Empty until Chief is open there.
    var threads: [ChiefThreadRow] = []
    /// The row of 5.3 that the Mac shows now, or nil.
    var hostRow: PairedHostRow? = nil
    /// Its `host` stream catches up.
    var catchingUp = false

    var id: String { recordID }
}

/// Where Chief is on one Mac.
enum ChiefTabPhase: Equatable, Sendable {
    /// `open_chief` is on its way, or about to go.
    case opening
    /// Chief is open: its threads show.
    case ready
    /// `open_chief` failed: the host's words, and Try again.
    case failed(String)
    /// The Mac runs a Bastion older than Chief: one sentence, nothing to click.
    case older
    /// The Mac is not connected, and Chief was never seen there: its row says why.
    case away
}

/// One thread in the list.
struct ChiefThreadRow: Identifiable, Equatable, Sendable {
    /// What the line under the title asks of the owner.
    enum Tone: Equatable, Sendable {
        case quiet, active, needsYou, failed
    }

    var chatID: String
    var title: String
    var state: PhoneAgentState
    /// "1 draft waits for you", "Sending → beijing / Fix the login", "Running: Ten things from the walk", "Idle".
    var detail: String
    var tone: Tone
    var ageSeconds: Int

    var id: String { chatID }
    var age: String { PhoneFormat.age(seconds: ageSeconds) }

    /// The title of a thread before its first prompt names it.
    static let untitled = "New thread"

    /// "1 draft waits for you", "2 plans wait for your yes", "1 draft and 2 plans wait for you".
    static func waiting(drafts: Int, plans: Int) -> String {
        func count(_ n: Int, _ word: String) -> String { n == 1 ? "1 \(word)" : "\(n) \(word)s" }
        switch (drafts, plans) {
        case (0, let plans): return "\(count(plans, "plan")) \(plans == 1 ? "waits" : "wait") for your yes"
        case (let drafts, 0): return "\(count(drafts, "draft")) \(drafts == 1 ? "waits" : "wait") for you"
        default: return "\(count(drafts, "draft")) and \(count(plans, "plan")) wait for you"
        }
    }
}

/// What the Chief tab does.
struct ChiefTabActions: Sendable {
    /// A tap on a thread: it opens over the tab.
    var openThread: @MainActor @Sendable (_ recordID: String, _ chatID: String) -> Void = { _, _ in }
    /// "New thread" on a Mac: a chat in Chief's workspace, which then opens. Throws a `PhoneCreateError`.
    var newThread: @MainActor @Sendable (_ recordID: String) async throws -> Void = { _ in }
    /// "Try again" after `open_chief` failed.
    var tryAgain: @MainActor @Sendable (_ recordID: String) -> Void = { _ in }
    /// The buttons of the row of a Mac that is not connected, as on the list.
    var hostRow: WorkspacesActions = .none

    init() {}

    init(
        openThread: @escaping @MainActor @Sendable (_ recordID: String, _ chatID: String) -> Void,
        newThread: @escaping @MainActor @Sendable (_ recordID: String) async throws -> Void,
        tryAgain: @escaping @MainActor @Sendable (_ recordID: String) -> Void, hostRow: WorkspacesActions = .none
    ) {
        self.openThread = openThread
        self.newThread = newThread
        self.tryAgain = tryAgain
        self.hostRow = hostRow
    }
}

// MARK: The tab

/// The Chief tab: its first screen, under the tab bar.
struct ChiefTabScreen: View {
    var values = PhoneChiefSample.tab
    var actions = ChiefTabActions()

    @State private var moved = false
    /// The Mac where a new thread is on its way.
    @State private var making: String?
    /// Why the last "New thread" made none.
    @State private var failure: String?

    private static let space = "chief.list"

    var body: some View {
        VStack(spacing: 0) {
            ChiefTabHead(values: values)
                .overlay(alignment: .bottom) { PhoneHairline().opacity(moved ? 1 : 0) }
            if values.hosts.contains(where: \.catchingUp) { CatchingUpBar() }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(values.hosts) { host($0) }
                }
                .background(
                    GeometryReader { proxy in
                        Color.clear.preference(key: ListOffsetKey.self, value: proxy.frame(in: .named(Self.space)).minY)
                    }
                )
            }
            .contentMargins(.bottom, W.listBottom, for: .scrollContent)
            .coordinateSpace(name: Self.space)
            .onPreferenceChange(ListOffsetKey.self) { moved = $0 < -PhoneTheme.Metric.moved }
            if let failure {
                Text("No thread was started: \(PhoneModel.clause(failure)).")
                    .phoneFont(W.detailSize, lineHeight: T.noteLine)
                    .foregroundStyle(C.del)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, PhoneTheme.Metric.side)
                    .padding(.vertical, PhoneTheme.Chat.failureVertical)
                    .accessibilityIdentifier("chief.newThread.error")
            }
            NewThreadFoot(hosts: values.startable, manyMachines: values.manyMachines, making: making != nil, start: start)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(C.bg.ignoresSafeArea())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(ChiefPhoneID.tab)
    }

    /// One Mac: its name when there are several, its row, and its threads or where Chief is there.
    @ViewBuilder private func host(_ host: ChiefTabHost) -> some View {
        if values.manyMachines {
            PhoneMachineName(machine: host.machine, size: T.machineHeadSize, dot: PhoneTheme.Metric.hostDotSmall, gap: W.machineGap, color: C.mute)
                .padding(.horizontal, PhoneTheme.Metric.side + PhoneTheme.Metric.cardInside)
                .padding(.top, host.id == values.hosts.first?.id ? W.groupTopFirst : W.groupTop)
                .padding(.bottom, W.groupBottom)
                .accessibilityAddTraits(.isHeader)
        }
        if let row = host.hostRow { PairedHostRowView(row: row, actions: actions.hostRow) }
        switch host.phase {
        case .ready where host.threads.isEmpty:
            if values.manyMachines {
                note("No thread on \(host.machine.name) yet.")
            } else {
                ChiefEmpty(host: host.machine.name)
            }
        case .ready:
            if !values.manyMachines { Color.clear.frame(height: W.groupTopFirst) }
            ForEach(Array(host.threads.enumerated()), id: \.element.id) { place, thread in
                Button { actions.openThread(host.recordID, thread.chatID) } label: { ChiefThreadRowView(thread: thread) }
                    .buttonStyle(PhoneCardRowStyle(first: place == 0, last: place == host.threads.count - 1, inset: W.rowDot + W.rowDotGap))
                    .accessibilityLabel(ChiefThreadRowView.spoken(thread))
                    .accessibilityHint("Opens the thread")
                    .accessibilityIdentifier(ChiefPhoneID.threadRow(host.recordID, thread.chatID))
            }
        case .opening:
            HStack(spacing: T.noteGap) {
                ProgressView().controlSize(.small).tint(C.mute)
                Text("Opening Chief on \(PhoneCreateError.hostName(host.machine.name))…")
                    .phoneFont(W.detailSize, lineHeight: T.noteLine)
                    .foregroundStyle(C.mute)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, PhoneTheme.Metric.side)
            .padding(.top, T.noteTop)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("chief.opening")
        case .failed(let words):
            VStack(alignment: .leading, spacing: T.noteGap) {
                Text("Chief did not open on \(PhoneCreateError.hostName(host.machine.name)): \(PhoneModel.clause(words)).")
                    .phoneFont(W.detailSize, lineHeight: T.noteLine)
                    .foregroundStyle(C.del)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("chief.failure")
                Button { actions.tryAgain(host.recordID) } label: {
                    Text(PairingTexts.tryAgain)
                        .phoneFont(T.retrySize, .semibold)
                        .foregroundStyle(C.text)
                        .padding(.horizontal, T.retrySide)
                        .phoneMinHeight(T.retryHeight, text: T.retrySize)
                        .background(Capsule().fill(C.raised))
                        .contentShape(Capsule())
                }
                .buttonStyle(PhonePlainStyle())
                .tapTarget(height: T.retryHeight)
                .accessibilityIdentifier(ChiefPhoneID.tryAgain)
            }
            .padding(.horizontal, PhoneTheme.Metric.side)
            .padding(.top, T.noteTop)
        case .older:
            note(PhoneModel.olderThanChief(host.machine.name) + ".")
                .accessibilityIdentifier("chief.older")
        case .away:
            // A Mac that shows its row is said by it; one that only dials says that it waits.
            if host.hostRow == nil { note("Waiting for \(PhoneCreateError.hostName(host.machine.name))…") }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .phoneFont(W.detailSize, lineHeight: T.noteLine)
            .foregroundStyle(C.mute)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, PhoneTheme.Metric.side)
            .padding(.top, T.noteTop)
    }

    /// "New thread" on `recordID`: one at a time; the thread opens once made.
    private func start(_ recordID: String) {
        guard making == nil else { return }
        making = recordID
        failure = nil
        Task {
            do {
                try await actions.newThread(recordID)
            } catch {
                failure = PhoneCreateError.of(error).message
            }
            making = nil
        }
    }
}

// MARK: Head

/// "Chief" on the accent square with the mark, the line of the threads, and the Mac.
private struct ChiefTabHead: View {
    var values: ChiefTabValues

    @Environment(\.dynamicTypeSize) private var setting

    var body: some View {
        let factor = PhoneTheme.factor(setting)
        let summary = values.summary
        HStack(spacing: 0) {
            // Chief is a place of the drawer: ☰ opens it, as on Needs you.
            PhoneDrawerMenuButton(id: "chief.menu")
            RoundedRectangle(cornerRadius: W.orgRadius * factor, style: .continuous)
                .fill(C.accent)
                .frame(width: W.orgSquare * factor, height: W.orgSquare * factor)
                .overlay { PhoneChiefMark(size: T.headMark, color: C.bg) }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text("Chief")
                    .phoneFont(W.orgNameSize, .semibold)
                    .foregroundStyle(C.text)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                if !summary.main.isEmpty {
                    // A line breaks only between two parts, never inside "1 working".
                    (Text(ChiefTabValues.kept(summary.main)).foregroundColor(C.mute)
                        + Text(summary.waits.isEmpty ? "" : " · ").foregroundColor(C.faint)
                        + Text(ChiefTabValues.kept(summary.waits)).foregroundColor(C.orange))
                        .phoneFont(W.orgMetaSize)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("chief.summary")
                }
            }
            .padding(.leading, W.orgGap)
            Spacer(minLength: W.orgGap)
            if !values.host.name.isEmpty { HostPill(machine: values.host, muted: values.hostMuted) }
        }
        .padding(.horizontal, PhoneTheme.Metric.side)
        .frame(minHeight: W.headHeight)
    }

}

// MARK: A thread's row

struct ChiefThreadRowView: View {
    var thread: ChiefThreadRow

    @Environment(\.dynamicTypeSize) private var setting

    private var strong: Bool { thread.state == .needsYou || thread.state == .failed || thread.state == .unread || thread.tone == .needsYou }

    private var detailColor: Color {
        switch thread.tone {
        case .needsYou: C.orange
        case .failed: C.del
        case .active: C.soft
        case .quiet: C.mute
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: W.rowDotGap) {
            PhoneDot(color: thread.state.color, size: W.rowDot, pulses: thread.state == .working)
                .frame(height: W.nameLine * PhoneTheme.factor(setting))
            VStack(alignment: .leading, spacing: W.rowLineGap) {
                HStack(alignment: .firstTextBaseline, spacing: W.detailGap) {
                    Text(thread.title)
                        .phoneFont(W.nameSize, strong ? .semibold : .regular)
                        .foregroundStyle(strong ? C.text : thread.state == .working ? C.body : C.soft)
                        .lineLimit(2)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                    Text(thread.age)
                        .phoneFont(W.ageSize)
                        .foregroundStyle(C.mute)
                        .lineLimit(1)
                        .fixedSize()
                }
                Text(thread.detail)
                    .phoneFont(W.detailSize)
                    .foregroundStyle(detailColor)
                    .lineLimit(2)
                    .truncationMode(.tail)
            }
        }
        .padding(.vertical, W.rowVertical)
        .frame(maxWidth: .infinity, minHeight: W.rowMinHeight, alignment: .topLeading)
    }

    /// "Working, Get the login fix moving, 1 draft waits for you, now".
    static func spoken(_ thread: ChiefThreadRow) -> String {
        [thread.state.spoken, thread.title, thread.detail, thread.age].joined(separator: ", ")
    }
}

// MARK: No thread yet

/// What a Mac with Chief and no thread shows: what Chief does, in three lines.
private struct ChiefEmpty: View {
    var host: String

    @Environment(\.dynamicTypeSize) private var setting

    static func lines(host: String) -> [(symbol: String?, text: String)] {
        [
            (nil, "Ask for anything, one fix or ten things at once. Chief sends the work to the workspaces on \(PhoneCreateError.hostName(host)), and makes a plan when there is more than one step."),
            ("arrow.uturn.backward", "Each message that it sends waits \(Int(Limits.chiefUndoWait)) seconds first, so you can undo it."),
            ("square.and.pencil", "Where you steer, it writes drafts. You send them, change them or drop them."),
        ]
    }

    var body: some View {
        let box = T.emptyBox * PhoneTheme.factor(setting)
        VStack(alignment: .leading, spacing: 0) {
            Text("Talk to Chief")
                .phoneFont(T.emptyTitleSize, .semibold)
                .foregroundStyle(C.text)
            Text("Chief is your main agent. It reads every workspace and chat, and asks you before anything that cannot be undone.")
                .phoneFont(W.detailSize, lineHeight: T.noteLine)
                .foregroundStyle(C.mute)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, T.emptyTextTop)
            VStack(alignment: .leading, spacing: T.emptyGap) {
                ForEach(Array(Self.lines(host: host).enumerated()), id: \.offset) { _, line in
                    HStack(alignment: .center, spacing: T.emptyIconGap) {
                        Group {
                            if let symbol = line.symbol {
                                Image(systemName: symbol)
                                    .phoneFont(T.emptyIcon, .medium)
                                    .foregroundStyle(C.soft)
                            } else {
                                PhoneChiefMark(size: T.emptyMark)
                            }
                        }
                        .frame(width: box, height: box)
                        .background(RoundedRectangle(cornerRadius: T.emptyRadius, style: .continuous).fill(C.raised))
                        .accessibilityHidden(true)
                        Text(line.text)
                            .phoneFont(T.emptySize, lineHeight: T.emptyLine)
                            .foregroundStyle(C.body)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding(.top, T.emptyStepsTop)
        }
        .padding(.horizontal, PhoneTheme.Metric.side)
        .padding(.top, T.emptyTop)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("chief.empty")
    }
}

// MARK: New thread

/// "New thread" at the foot of the list, as "New workspace" at the foot of
/// the workspaces. With several Macs where Chief is open, it asks which.
private struct NewThreadFoot: View {
    var hosts: [ChiefTabHost]
    var manyMachines: Bool
    var making: Bool
    var start: @MainActor (String) -> Void

    private var off: Bool { hosts.isEmpty || making }

    var body: some View {
        Group {
            if hosts.count > 1 && !making {
                Menu {
                    ForEach(hosts) { host in
                        Button("On \(host.machine.name)") { start(host.recordID) }
                    }
                } label: { label }
                .menuIndicator(.hidden)
            } else {
                Button { if let first = hosts.first { start(first.recordID) } } label: { label }
                    .buttonStyle(PhonePlainStyle())
                    .disabled(off)
            }
        }
        .background(C.bg)
        .overlay(alignment: .top) { PhoneHairline() }
        .accessibilityLabel(making ? "Starting a new thread" : "New thread")
        .accessibilityIdentifier(ChiefPhoneID.newThread)
    }

    private var label: some View {
        HStack(spacing: N.footGap) {
            if making {
                ProgressView().controlSize(.small).tint(C.soft)
            } else {
                Image(systemName: "plus")
                    .phoneFont(N.footIcon, .medium)
                    .accessibilityHidden(true)
            }
            Text(making ? "Starting a thread…" : "New thread")
                .phoneFont(N.footSize, .medium)
            Spacer(minLength: 0)
        }
        .foregroundStyle(off && !making ? C.faint : C.soft)
        .padding(.horizontal, PhoneTheme.Metric.side)
        .phoneMinHeight(N.footHeight, text: N.footSize)
        .contentShape(Rectangle())
    }
}

// MARK: A thread

private struct ChiefStripClockKey: EnvironmentKey {
    static let defaultValue: PhoneModel.HostClock? = nil
}

extension EnvironmentValues {
    var chiefStripClock: PhoneModel.HostClock? {
        get { self[ChiefStripClockKey.self] }
        set { self[ChiefStripClockKey.self] = newValue }
    }
}

/// A thread of Chief, over the Chief tab: a chat of Chief's workspace, with
/// the head of a thread and the strip above its message box.
struct ChiefThreadScreen: View {
    var values = PhoneChiefSample.threadChat
    var actions = ChatActions.none
    /// A thread made on this phone: the composer takes the keyboard.
    var focusOnOpen = false
    /// The clock of the strip: a picture pins it.
    var stripNow: @Sendable () -> Date = { PhoneChiefSample.now }
    var workBar: PhoneChiefWorkBar?

    var body: some View {
        ChatScreen(values: values, actions: actions, focusOnOpen: focusOnOpen, stripNow: stripNow, chiefWorkBar: workBar)
    }
}

// MARK: Live

/// The Chief tab on the model of the app: the root shows it under the tab
/// bar. `open` pushes a thread or a plan over the tab. While the tab
/// `shown`, `open_chief` goes once to each connected Mac with no home.
struct PhoneChiefLive: View {
    let model: PhoneModel
    let open: @MainActor @Sendable (PhoneChiefRoute) -> Void
    var shown = true
    /// The buttons of the row of a Mac, as the list has them.
    var hostRow: WorkspacesActions = .none
    /// A thread made from the foot: its composer takes the keyboard when it opens.
    var made: @MainActor @Sendable (_ chatID: String) -> Void = { _ in }

    @State private var opener = PhoneChiefOpener()

    var body: some View {
        let readyIDs = model.hosts.filter { $0.state == .ready && !$0.catchingUp }.map(\.id)
        ChiefTabScreen(values: PhoneRoot.chiefTabValues(hosts: model.hosts, facts: model.chatFacts, phases: opener.phases, now: Date()), actions: actions)
            .onChange(of: readyIDs, initial: true) { _, ready in
                opener.sync(readyIDs: Set(ready))
            }
            .task(id: shown ? PhoneRoot.chiefToOpen(model.hosts) : []) {
                for recordID in shown ? PhoneRoot.chiefToOpen(model.hosts) : [] { opener.open(recordID, on: model) }
            }
    }

    private var actions: ChiefTabActions {
        ChiefTabActions(
            openThread: { [open] recordID, chatID in open(.thread(recordID: recordID, chatID: chatID)) },
            newThread: { [model, open, made] recordID in
                let chatID = try await model.newThread(on: recordID)
                made(chatID)
                open(.thread(recordID: recordID, chatID: chatID))
            },
            tryAgain: { [model, opener] in opener.retry($0, on: model) }, hostRow: hostRow)
    }
}

/// A thread on the model of the app: the root shows it for
/// `PhoneChiefRoute.thread`. The thread is watched when the screen first
/// opens; when a plan over it closes, the thread that it shows stays.
struct PhoneChiefThreadLive: View {
    let model: PhoneModel
    let recordID: String
    let chatID: String
    let back: @MainActor @Sendable () -> Void
    var focusOnOpen = false
    var hostRow: WorkspacesActions = .none

    @Environment(\.phoneChief) private var chief
    var openWork: (BNChiefWorkEntry) -> Void = { _ in }
    @State private var full = false
    @State private var opened = false

    var body: some View {
        Group {
            let clock = model.hostClock(of: recordID)
            if let values = PhoneRoot.chiefThreadValues(of: model, recordID: recordID, now: clock.now()) {
                content(values)
                    .environment(\.chiefStripClock, clock)
            } else if opened, PhoneRoot.chiefThreadIsGone(model: model, recordID: recordID, chatID: chatID) {
                PhoneNothingToShow(text: "This thread is not on \(ChatScreen.hostName(PhoneRoot.hostName(of: model, recordID: recordID))) any more.", back: back)
            } else {
                PhoneTheme.Color.bg.ignoresSafeArea()
            }
        }
        .onAppear {
            if opened {
                PhoneRoot.chiefThreadShown(model: model, recordID: recordID, chatID: chatID)
            } else if model.chatRecordID != recordID || model.chat?.chatID != chatID {
                model.watchChat(chatID, on: recordID)
            }
            opened = true
        }
    }

    private func content(_ input: ChatValues) -> ChiefThreadScreen {
        var values = input
        guard let chat = model.chat, chat.chatID == chatID, model.chatRecordID == recordID,
              !values.catchingUp, chat.state.chat.chatID == chatID else {
            return ChiefThreadScreen(values: values, actions: actions, focusOnOpen: focusOnOpen)
        }
        let session = PhoneChiefWork.session(recordID, thread: chatID, model: model) { [weak model, weak chat, recordID] in
            guard let model, let chat, let connection = model.connection(ofRecord: recordID) else { return false }
            return model.chat === chat && model.chatRecordID == recordID && !model.chatCatchingUp
                && chat.holdsCurrentTranscript(on: connection)
        }
        if !full { values.blocks = PhoneChiefWork.visible(values.blocks, in: chat.state) }
        let bar = PhoneChiefWorkBar(session: session, chat: chat.state, full: $full, open: openWork)
        return ChiefThreadScreen(values: values, actions: actions, focusOnOpen: focusOnOpen, workBar: bar)
    }

    private var actions: ChatActions {
        PhoneRoot.chiefThreadActions(
            of: model, recordID: recordID, back: back, openPlan: { [chief, recordID] in chief.showPlan(recordID, $0) }, hostRow: hostRow)
    }
}
