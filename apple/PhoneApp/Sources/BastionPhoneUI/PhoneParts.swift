import BastionKit
import SwiftUI

#if os(iOS)
import UIKit
#endif

// Small parts that the three screens share, and the helpers that differ
// between the phone and the Mac (the package builds for both).

private typealias Metric = PhoneTheme.Metric

// MARK: Environment

private struct PhoneStillPictureKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// True while a picture is drawn: a working dot is then at full strength.
    var phoneStillPicture: Bool {
        get { self[PhoneStillPictureKey.self] }
        set { self[PhoneStillPictureKey.self] = newValue }
    }
}

// MARK: Dot

/// A dot of a state or of a machine. A working dot pulses between 100 and 35
/// percent, 1.6 seconds for one round (SHEET.md "Motion").
struct PhoneDot: View {
    var color: Color
    var size: CGFloat
    var pulses = false

    @Environment(\.phoneStillPicture) private var still
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var faded = false

    private var animates: Bool { pulses && !still && !reduceMotion }

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .opacity(animates && faded ? Metric.pulseLow : 1)
            .animation(
                animates ? .easeInOut(duration: Metric.pulseRound / 2).repeatForever(autoreverses: true) : nil,
                value: faded
            )
            // The pulse starts and stops when the state changes after the dot
            // appeared.
            .onAppear { faded = animates }
            .onChange(of: animates) { faded = animates }
            .accessibilityHidden(true)
    }
}

// MARK: Lines

/// A thin line across the width.
struct PhoneHairline: View {
    var color: Color = PhoneTheme.Color.line

    var body: some View {
        Rectangle().fill(color).frame(height: Metric.hairline)
    }
}

// MARK: Cards of rows

/// Graphite's soft inset panel, cut into its rows so that a lazy list stays
/// lazy: `surface`, the top corners round on the first row and the bottom
/// ones on the last, a hairline between two rows from `inset` points into the
/// content, and `hover` under the finger. The card keeps `side` from the
/// edges of the screen.
struct PhoneCardRowStyle: ButtonStyle {
    var first: Bool
    var last: Bool
    /// Where the line above the row starts, from the left of its content:
    /// under the text, past a dot.
    var inset: CGFloat = 0

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.phoneCardRow(first: first, last: last, inset: inset, pressed: configuration.isPressed)
    }
}

extension View {
    /// A row of a card (`PhoneCardRowStyle`), for a row that is not a button.
    func phoneCardRow(first: Bool, last: Bool, inset: CGFloat = 0, pressed: Bool = false) -> some View {
        let radius = Metric.cardRadius
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: first ? radius : 0, bottomLeadingRadius: last ? radius : 0,
            bottomTrailingRadius: last ? radius : 0, topTrailingRadius: first ? radius : 0, style: .continuous)
        return padding(.horizontal, Metric.cardInside)
            .background(shape.fill(pressed ? PhoneTheme.Color.hover : PhoneTheme.Color.surface))
            .overlay(alignment: .top) {
                if !first { PhoneHairline().padding(.leading, Metric.cardInside + inset) }
            }
            .contentShape(Rectangle())
            .padding(.horizontal, Metric.side)
    }
}

// MARK: Row of tabs

/// A row of tabs that scrolls sideways. When the tabs are wider than the
/// screen, the last 24 points at the right fade into `bg`; when they fit,
/// nothing fades. The row is `minHeight` high at least and grows with its
/// tabs, which keep `vertical` points over and under them.
struct PhoneTabsRow<Content: View>: View {
    var minHeight: CGFloat
    var vertical: CGFloat
    @ViewBuilder var content: Content

    @State private var contentWidth: CGFloat = 0
    @State private var rowWidth: CGFloat = 0

    private var overflows: Bool { contentWidth > rowWidth + 0.5 }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            content
                .padding(.vertical, vertical)
                .frame(minHeight: minHeight)
                .background(
                    GeometryReader { proxy in
                        Color.clear
                            .onAppear { contentWidth = proxy.size.width }
                            .onChange(of: proxy.size.width) { contentWidth = proxy.size.width }
                    }
                )
                // Room for the last tab to scroll clear of the fade.
                .padding(.trailing, Metric.tabsFade)
        }
        .background(
            GeometryReader { proxy in
                Color.clear
                    .onAppear { rowWidth = proxy.size.width }
                    .onChange(of: proxy.size.width) { rowWidth = proxy.size.width }
            }
        )
        .overlay(alignment: .trailing) {
            if overflows {
                LinearGradient(
                    colors: [PhoneTheme.Color.bg.opacity(0), PhoneTheme.Color.bg], startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: Metric.tabsFade)
                .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottom) { PhoneHairline() }
    }
}

// MARK: Touch

private struct TapTarget: ViewModifier {
    var width: CGFloat?
    var height: CGFloat?

    func body(content: Content) -> some View {
        // The hit area grows to 44 points, the layout stays as drawn.
        let across = max(0, (Metric.tap - (width ?? Metric.tap)) / 2)
        let down = max(0, (Metric.tap - (height ?? Metric.tap)) / 2)
        content
            .padding(.horizontal, across)
            .padding(.vertical, down)
            .contentShape(Rectangle())
            .padding(.horizontal, -across)
            .padding(.vertical, -down)
    }
}

extension View {
    /// Gives a control that is drawn `width` by `height` points (a side that
    /// is `nil` is already wide enough) a touch area of at least 44 by 44.
    func tapTarget(width: CGFloat? = nil, height: CGFloat? = nil) -> some View {
        modifier(TapTarget(width: width, height: height))
    }
}

/// A button with no style of the system: the look is the view's own.
struct PhonePlainStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? Metric.pressed : 1)
    }
}

// MARK: Parts of a head

/// The back button of a head: `chevron.left`, with a touch area of 44 by 44.
struct PhoneBackButton: View {
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "chevron.left")
                .phoneFont(PhoneTheme.Head.backIcon, .semibold)
                .foregroundStyle(PhoneTheme.Color.soft)
                .frame(minWidth: Metric.tap, minHeight: Metric.tap)
                .contentShape(Rectangle())
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityLabel("Back")
        .accessibilityIdentifier("back")
    }
}

/// A dot in the color of a machine and the name of it. The name wraps when
/// there is no room, and does not give the room away by itself: the caller
/// says where it gives way.
struct PhoneMachineName: View {
    var machine: PhoneMachine
    var size: CGFloat
    var dot: CGFloat
    var gap: CGFloat
    var weight: Font.Weight = .regular
    var color: Color

    var body: some View {
        HStack(spacing: gap) {
            PhoneDot(color: machine.color, size: dot)
            Text(machine.name)
                .phoneFont(size, weight)
                .foregroundStyle(color)
        }
    }
}

// MARK: Differences of the phone and the Mac

extension View {
    /// The screens draw their own head: no bar of the system. On the Mac
    /// there is no navigation bar.
    func phoneHidesNavigationBar() -> some View {
        #if os(iOS)
        toolbar(.hidden, for: .navigationBar)
            .navigationBarBackButtonHidden(true)
        #else
        self
        #endif
    }

    /// A field that nobody sees and that takes the keyboard: the keyboard
    /// corrects nothing and capitalizes nothing in it.
    func phoneRawTextInput() -> some View {
        #if os(iOS)
        autocorrectionDisabled()
            .textInputAutocapitalization(.never)
        #else
        autocorrectionDisabled()
        #endif
    }

    /// The swipe from the left edge goes back, although the bar is hidden.
    func phoneKeepsSwipeBack() -> some View {
        #if os(iOS)
        background(PhoneSwipeBack().frame(width: 0, height: 0))
        #else
        self
        #endif
    }
}

#if os(iOS)
/// A hidden bar takes the swipe back from the stack. This gives it back.
/// Every screen of the stack has the helper, and the delegate is one object
/// that lives for the whole program: the recognizer holds its delegate weakly,
/// and a screen that is popped must not leave it without one.
private struct PhoneSwipeBack: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Holder { Holder() }
    func updateUIViewController(_ controller: Holder, context: Context) {}

    final class Holder: UIViewController {
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            navigationController?.interactivePopGestureRecognizer?.delegate = PhoneSwipeBackDelegate.shared
        }
    }
}

@MainActor
private final class PhoneSwipeBackDelegate: NSObject, UIGestureRecognizerDelegate {
    static let shared = PhoneSwipeBackDelegate()

    /// The swipe starts only above the first screen, and not while a screen
    /// is moving in or out.
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        // The view of the recognizer is the view of the stack; its next
        // responder is the stack.
        var responder: UIResponder? = gestureRecognizer.view
        while let current = responder, !(current is UINavigationController) { responder = current.next }
        guard let stack = responder as? UINavigationController else { return false }
        return stack.viewControllers.count > 1 && stack.transitionCoordinator == nil
    }
}
#endif

// MARK: The values of the screens (CONTRACTS-7.md 9.3)

// Each screen takes one plain value and one set of actions. `PhoneRoot`
// (card A708) builds the values from `PhoneModel` (card A707) and wires the
// actions to it; nobody changes a call in a file of another card. The sample
// of card A701 is one value of each type (`sample`), so the pictures of the
// approved look and the app draw from the same fields. Every control of the
// approved screens has an action here, or its doc says that it only shows.

/// What the workspaces screen shows (card A708, `WorkspacesScreen`).
struct WorkspacesValues: Equatable, Sendable {
    /// The name of the first organization of the first host
    /// (`WorkState.organizations`).
    var organization: String
    /// The line under the organization: the name of the account that the
    /// organization uses first for its agent (`AgentAccount.name` of the
    /// first of `BNOrganization.accounts` on the `host` stream, for example
    /// "Claude b"). Nil: no line. No "% used": a host does not send it. The
    /// sample keeps its text for the pictures of card A701.
    var account: String?
    /// The machine of the pill: the first record. It only shows. A workspace
    /// on another machine says so.
    var host: PhoneMachine
    /// The host of the pill shows a row of 5.3 now: its pill has no color of
    /// the machine (`mute`), because the host is not connected.
    var hostMuted: Bool = false
    var workspaces: [PhoneWorkspace]
    /// The record that each of `workspaces` belongs to, in the same order
    /// (two records may hold a workspace with the same ID). In the order of
    /// the screen: `PhoneWorkspaceOrder.ordered`. Empty for the sample, which
    /// has one machine and no record.
    var recordIDs: [String] = []
    /// True while the `host` stream of a host catches up (section 10): the
    /// bar "Catching up…" (`CatchingUpBar`) shows under the head.
    var catchingUp: Bool
    /// The rows of 5.3 that come on a paired host (2, 3, 5, 13, 15, 19 to
    /// 24), one for each host that has one, under the head, in the order of
    /// the records. Their texts are `PairingTexts.hostText` (card A709).
    var hostRows: [PairedHostRow]
    /// Row 25 of 5.3: the bar "Notifications are off for Bastion…" under the
    /// head. Its source is the permission of notifications (the cards A710
    /// and A719, another skeleton); until then `PhoneRoot` passes false.
    var notificationsOff: Bool
    /// What "New workspace" offers: the git projects of every host that is
    /// connected now, in the order of the records, then by name. Empty for
    /// the sample and while no host is connected.
    var projects: [PhoneProject] = []
    /// Card A725. The banner of each host that is newer than this app, in
    /// the order of the records, under the rows of 5.3.
    var newerHosts: [NewerHostBanner] = []
    /// Card A3101. Every paired host, in the order of the records, for the
    /// pill and the machines sheet that it opens.
    var machines: [PhoneMachineRow] = []

    /// The sample of card A701, as the pictures show it.
    static let sample = WorkspacesValues(
        organization: PhoneSample.organization, account: PhoneSample.account, host: PhoneSample.host,
        workspaces: PhoneSample.workspaces, catchingUp: false,
        hostRows: [], notificationsOff: false)
}

/// What the workspaces screen does (card A708). Each closure is wired by
/// `PhoneRoot` to `PhoneModel` or to the stack. The host pill opens the
/// machines sheet (card A3101), whose rows use `tryAgain` and `pairAgain`.
struct WorkspacesActions: Sendable {
    /// A tap on a row: the chat of that workspace opens.
    var open: @MainActor @Sendable (PhoneWorkspace) -> Void
    /// "Try again" of the row of a paired host: `PhoneModel.start(recordID:)`.
    var tryAgain: @MainActor @Sendable (_ recordID: String) -> Void
    /// "Pair again" of rows 20 to 23: the first screen of 5.2 for that
    /// record (`PairingFlow.pairAgain`, card A709).
    var pairAgain: @MainActor @Sendable (_ recordID: String) -> Void
    /// "Open Settings" of row 25: the settings of the app.
    var openSettings: @MainActor @Sendable () -> Void
    /// A tap on a row of a record (called after `open`): the chat of that
    /// workspace on that record. The root wires this one, so that a workspace
    /// that two records hold opens on the record that was tapped.
    var openOnRecord: @MainActor @Sendable (_ recordID: String, _ workspace: PhoneWorkspace) -> Void = { _, _ in }
    /// A tap on a project of "New workspace": `create_workspace` on its
    /// record, then the screen of the new workspace opens. Throws a
    /// `PhoneCreateError`: the sheet stays open and says why.
    var makeWorkspace: @MainActor @Sendable (_ project: PhoneProject) async throws -> Void = { _ in }
    /// Card A725. The close button of the banner of a newer host:
    /// `PhoneModel.closeNewerBanner(recordID)`.
    var closeNewer: @MainActor @Sendable (_ recordID: String) -> Void = { _ in }
    /// Card A1903. The health of each paired Mac, under its row of the
    /// Machines sheet, and its restart. Nil: the sheet shows none.
    var machineHealth: PhoneMachineHealth?
    /// Part 20. The tailnet of each paired Mac, and its tests: "Network speed" of the Machines sheet. Nil: no
    /// such row.
    var network: PhoneNetwork?
    /// Part 26. Phone Bridge manager: lets Mac agents query enabled iPhone apps. Nil in picture fixtures.
    var phoneBridge: PhoneBridgeManager?

    /// Actions that do nothing: the pictures.
    static let none = WorkspacesActions(open: { _ in }, tryAgain: { _ in }, pairAgain: { _ in }, openSettings: {})
}

/// A project that "New workspace" offers: a git project of a connected host.
struct PhoneProject: Equatable, Sendable, Identifiable {
    var recordID: String
    var projectID: String
    var name: String
    var machine: PhoneMachine
    var face: ProjectFace?
    /// A project is known by its record and its ID, which two records may share.
    var id: String { recordID + "/" + projectID }
}

/// One row of 5.3 on a paired host (card A708 draws it with
/// `PairedHostRowView`). `name` is the name of the record: the proven
/// `host_name` of the pairing, cleaned by the name rule when the record was
/// written (4.7), shown as text and never passed to anything else.
struct PairedHostRow: Equatable, Sendable, Identifiable {
    var recordID: String
    var name: String
    var row: HostRow
    var id: String { recordID }
}

/// Card A725. The banner of a host that sent what this build does not know
/// (CONTRACTS-7.md 2.6). `name` is the name of the record by the name rule
/// (`NewerHosts.shownName`): the one part of the text that is not fixed.
struct NewerHostBanner: Equatable, Sendable, Identifiable {
    var recordID: String
    var name: String
    var id: String { recordID }

    var text: String { "Bastion on \(name) is newer than this app. Update this phone to see everything." }
}

/// What the chat screen shows (card A722, `ChatScreen.init(values:actions:)`):
/// the fields that `ChatScreen` reads from `SamplePhoneData` in card A701,
/// under the same names, plus `catchingUp`, the chat and its state.
struct ChatValues: Equatable, Sendable {
    var workspace: PhoneWorkspace
    var projectID = ""
    var recordID: String?
    /// A prompt can already be accepted or delivered before its message is visible.
    var emptyForQuickStart = true
    var draftSource: PhoneChoices.Source?
    var draftStarters: [ChatDraftStarter] = []
    /// The chats of the workspace, as tabs; the selected one is on screen.
    var tabs: [PhoneChatTab]
    /// An approval is a block `.approval` with its `request`, `answering`
    /// and `answerFailed` (card A716).
    var blocks: [PhoneChatEntry]
    /// Sent files by owner message. The text stays exactly as typed.
    var attachmentNames: [String: [String]] = [:]
    /// The model and the effort of the chat (`BNChat.model`, `effort`),
    /// which the composer shows.
    var model: String
    var effort: String
    /// `PhoneModel.chatCatchingUp` (section 10): `CatchingUpBar` shows above
    /// the composer, Send and the buttons of an approval are off.
    var catchingUp: Bool
    /// The `chat_id` that the actions name.
    var chatID: String
    /// True while the state of the chat is `STARTING`, `RUNNING` or
    /// `COMPACTING` (9.1): the stop button shows in place of Send.
    var running: Bool
    /// Only for a current, fully caught-up running turn.
    var workingModel: PhoneWorkingModel?
    /// The chat has events older than the first block (`ChatState.hasOlder`):
    /// the top of the list asks `actions.loadOlder`.
    var hasOlder: Bool
    /// A page of older events is on its way (`ChatModel.isLoadingOlder`).
    var loadingOlder: Bool
    /// The row of 5.3 that the host of this chat shows now (`PhoneHost.row`),
    /// or nil: row 19 shows over the last state (section 10). The chat screen
    /// (card A722) draws it with `PairedHostRowView`; `PhoneRoot` fills it.
    var hostRow: PairedHostRow? = nil
    /// What the chat runs with now, as `update_chat` takes it (`BNChat.model`,
    /// `effort`; empty: the default): the check mark of each menu.
    var modelID = ""
    var effortID = ""
    /// Card A725. The banner of the host of this chat when it is newer than
    /// this app, at the top of the chat.
    var newerHost: NewerHostBanner? = nil
    /// Card A1901. The retry line above the composer while the agent retries
    /// a request and its newest try shows (`RetryLine.shows`), or nil.
    var retry: RetryRow? = nil
    /// Card A318. The chat has `steer` (CONTRACTS-3.md 18.8 rule 4): while
    /// it runs, Send shows in place of Stop once the box holds text, and the
    /// prompt goes into the turn that runs.
    var steers = false
    /// The connection to the host of this chat is ready. False: Stop sends
    /// nothing and says so. A stop that waited for the connection would end
    /// whatever turn runs when it comes back, maybe one started on the Mac.
    var connected = true
    /// Part 30 (CONTRACTS-30.md 11.1 rule 1). The chat is a thread of Chief:
    /// the head says "Chief" with its mark, with no branch, no terminal
    /// button and no level chip, and a prompt of Bastion is a wake.
    var thread = false
    /// Part 30 (11.1 rule 5). The level of the workspace, for the chip of the
    /// head; nil: no chip (Chief's own workspace, a plain folder).
    var level: BNWorkspaceLevel? = nil
    /// Part 30 (11.1 rule 3). The strip above the message box.
    var strip: [ChiefStripRow] = []

    /// The sample of card A701, as the pictures show it.
    static let sample = ChatValues(
        workspace: PhoneSample.chatWorkspace, tabs: PhoneChatSample.tabs, blocks: PhoneChatSample.blocks,
        model: PhoneChatSample.model, effort: PhoneChatSample.effort, catchingUp: false, chatID: PhoneChatSample.tabs[0].id,
        running: false, hasOlder: false, loadingOlder: false)
}

/// What the chat screen does (card A722 calls them, card A708 wires them).
struct ChatActions: Sendable {
    var back: @MainActor @Sendable () -> Void
    var openTerminal: @MainActor @Sendable () -> Void
    /// A tap on a tab: that chat (`PhoneModel.watchChat`).
    var selectChat: @MainActor @Sendable (_ chatID: String) -> Void
    /// `send_prompt` with one text block (`PhoneModel.send`). A throw leaves
    /// the text in the composer; the error shows under it.
    var send: @MainActor @Sendable (String) async throws -> Void
    var canStartPrompt: @MainActor @Sendable (PhoneChatStarter) -> Bool = { _ in false }
    var canDraftPrompt: @MainActor @Sendable (ChatValues, ChatDraftStarter) -> Bool = { _, _ in false }
    /// The current record, workspace and chat for the paperclip. Nil in a picture.
    var attachmentTarget: PhoneAttachmentTarget? = nil
    /// Resolve again at the time of a slash command, including after a reconnect.
    var slashTarget: @MainActor @Sendable (ChatValues) -> PhoneSlashTarget? = { _ in nil }
    /// `interrupt_chat { chat_id }`: the stop button (`PhoneModel.interruptChat`).
    var stop: @MainActor @Sendable () -> Void
    /// `answer_approval`: `(chatID, requestID, decision, choiceID)`, with an
    /// empty `choiceID` when the request has no choices (9.1, card A716).
    var answer: @MainActor @Sendable (
        _ chatID: String, _ requestID: String, _ decision: BNApprovalOption, _ choiceID: String
    ) -> Void
    /// Older events (`read_events`, `PhoneModel.loadOlder`).
    var loadOlder: @MainActor @Sendable () -> Void
    /// The buttons of the row of the host, when `ChatValues.hostRow` is set:
    /// "Try again" and "Pair again" do what they do on the list, and the chat
    /// stays open (`PhoneRoot` fills it).
    var hostRow: WorkspacesActions = .none
    /// "+" of the tabs: `create_chat` in the workspace of the screen, then
    /// the new chat is on screen (`PhoneModel.newChat`). Throws a
    /// `PhoneCreateError`: the line under the tabs says why.
    var newChat: @MainActor @Sendable () async throws -> Void = {}
    /// What the model and effort menus of a chat offer
    /// (`PhoneModel.choices`). Throws a `PhoneCreateError`.
    var choices: @MainActor @Sendable (_ chatID: String) async throws -> PhoneChoices = { _ in PhoneChoices() }
    var choicesCurrent: @MainActor @Sendable (PhoneChoices.Source) -> Bool = { _ in false }
    /// A pick of a menu: `update_chat` with the model or the effort
    /// (`PhoneModel.pick`). Throws a `PhoneCreateError`.
    var pick: @MainActor @Sendable (_ chatID: String, _ model: String?, _ effort: String?) async throws -> Void = { _, _, _ in }
    /// Choosing another agent always creates a fresh conversation.
    var startModelChat: @MainActor @Sendable (NewChatModel) async throws -> Void = { _ in }
    var defaultModel: @MainActor @Sendable () -> NewChatModel? = { nil }
    var saveDefaultModel: @MainActor @Sendable (NewChatModel) -> Void = { _ in }
    var defaultEffort: @MainActor @Sendable () -> String = { "" }
    var effortChoices: @MainActor @Sendable (NewChatModel, PhoneChoices.Source) -> [AgentChoice] = { _, _ in [] }
    var saveDefaultEffort: @MainActor @Sendable (String, NewChatModel, PhoneChoices.Source) -> Void = { _, _, _ in }
    /// Card A2803 (CONTRACTS-28.md 4.1): the one dictation of the app, which
    /// the mic of the composer starts. Nil: the mic only shows.
    var dictation: Dictation? = nil
    /// The connection of the host of the chat on screen, which hears the
    /// words; nil when it has none.
    var dictationHost: @MainActor @Sendable () -> Connection? = { nil }
    /// A talk runs: the mic of the composer is off (one mic, 4.3).
    var talking: @MainActor @Sendable () -> Bool = { false }
    /// Part 30. Undo, Send or Drop of a row of the strip
    /// (`decide_chief_action`); `text`, for Send: the owner's text in place
    /// of Chief's. Throws a `PhoneCreateError`: the row says why.
    var decide: @MainActor @Sendable (_ actionID: String, _ decision: BNChiefDecisionKind, _ text: String?) async throws -> Void = { _, _, _ in }
    /// Part 30. A pick of the level sheet (`set_workspace_level`). Throws a `PhoneCreateError`.
    var setLevel: @MainActor @Sendable (BNWorkspaceLevel) async throws -> Void = { _ in }
    /// Part 30. Open of a plan's row: the plan over the Chief tab (11.2).
    var openPlan: @MainActor @Sendable (_ planID: String) -> Void = { _ in }

    /// Actions that do nothing: the pictures.
    static let none = ChatActions(
        back: {}, openTerminal: {}, selectChat: { _ in }, send: { _ in }, stop: {}, answer: { _, _, _, _ in }, loadOlder: {})
}

/// What a terminal view draws from.
enum TerminalContent: Equatable, Sendable {
    /// All the bytes at once: the sample of card A701.
    case bytes(Data)
    /// Why the sample has no bytes (its file could not be read).
    case unreadable(String)
    /// A terminal of a host: its model feeds the view (card A717). Equal
    /// when it is the same model.
    case live(PhoneTerminalModel)

    static func == (left: TerminalContent, right: TerminalContent) -> Bool {
        switch (left, right) {
        case (.bytes(let a), .bytes(let b)): a == b
        case (.unreadable(let a), .unreadable(let b)): a == b
        case (.live(let a), .live(let b)): a === b
        default: false
        }
    }
}

/// What the terminal screen shows (card A717, `TerminalScreen.init(values:actions:)`):
/// the fields that `TerminalScreen` reads in card A701, plus `catchingUp`,
/// the terminal, its size, its notice and its end.
struct TerminalValues: Equatable, Sendable {
    /// A Machines visit opens the home folder and has no workspace.
    var workspace: PhoneWorkspace?
    /// The terminals of the workspace, as tabs; the selected one is on screen.
    var tabs: [PhoneTerminalTab]
    var content: TerminalContent
    /// `PhoneTerminalModel.catchingUp` (section 10): `CatchingUpBar` shows
    /// over the top of the terminal; typed keys wait in the input queue.
    var catchingUp: Bool
    /// The terminal that the actions name.
    var terminalID: String
    /// `PhoneTerminalModel.size`: the grid of the view (11.3). `nil` when no
    /// size is known yet: the view fits its frame, as the sample.
    var size: TerminalSizeRule.Size?
    /// `PhoneTerminalModel.notice` (dropped keys), shown under the head in
    /// `mute` text, or nil.
    var notice: String?
    /// `PhoneTerminalModel.closed`: the terminal ended; the view keeps its
    /// last screen and the keys are off.
    var closed: Bool
    /// The row of 5.3 that the host of this terminal shows now, or nil: row
    /// 19 shows over the last state (section 10). The terminal screen (card
    /// A717) draws it with `PairedHostRowView`; `PhoneRoot` fills it.
    var hostRow: PairedHostRow? = nil

    /// The sample of card A701, as the pictures show it.
    static let sample: TerminalValues = {
        let content: TerminalContent
        switch PhoneTerminalSample.bytes {
        case .success(let data): content = .bytes(data)
        case .failure(let error): content = .unreadable(error.localizedDescription)
        }
        return TerminalValues(
            workspace: PhoneSample.chatWorkspace, tabs: PhoneTerminalSample.tabs, content: content, catchingUp: false,
            terminalID: PhoneTerminalSample.tabs[0].id, size: nil, notice: nil, closed: false)
    }()
}

/// What the terminal screen does (card A717 calls them, card A708 wires them).
/// The keyboard button only moves the keyboard of the phone.
struct TerminalActions: Sendable {
    var back: @MainActor @Sendable () -> Void
    /// A tap on a tab: that terminal (`PhoneModel.watchTerminal`).
    var selectTerminal: @MainActor @Sendable (_ terminalID: String) -> Void
    /// Typed bytes and the keys of the key bar (`PhoneTerminalModel.input`).
    var input: @MainActor @Sendable (Data) -> Void
    /// "Fit to this phone" (11.3): one `resize_terminal` with this size
    /// (`PhoneTerminalModel.fit`). The only `resize_terminal` that the phone
    /// ever sends.
    var fit: @MainActor @Sendable (_ cols: Int, _ rows: Int) -> Void
    /// The buttons of the row of the host, when `TerminalValues.hostRow` is
    /// set: as on the list, and the terminal stays open (`PhoneRoot` fills it).
    var hostRow: WorkspacesActions = .none

    /// Actions that do nothing: the pictures.
    static let none = TerminalActions(back: {}, selectTerminal: { _ in }, input: { _ in }, fit: { _, _ in })
}

// MARK: Bars (S7e)

/// The bar "Catching up…" of section 10: a thin bar in `mute` text on the
/// `bg` of the screen, with no spinner that moves the layout. It shows under
/// the head of the workspaces (card A708 places it), above the composer of a
/// chat (card A722) and over the top of a terminal (card A717), while the
/// stream of that screen waits for its resume answer (CONTRACTS.md 4.4).
/// Built by S7e, so that no card waits for another to draw it.
struct CatchingUpBar: View {
    /// The text of the bar, word for word (section 10).
    static let text = "Catching up…"

    var body: some View {
        Text(Self.text)
            .phoneFont(PhoneTheme.Workspaces.groupSize)
            .foregroundStyle(PhoneTheme.Color.mute)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, PhoneTheme.Metric.side)
            .padding(.vertical, PhoneTheme.Metric.hostDotSmall)
            .background(PhoneTheme.Color.bg)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("catching-up")
    }
}

/// Row 25 of 5.3, under the head of the workspaces (card A708 places it):
/// the text of row 25 in `mute` and "Open Settings", which calls
/// `actions.openSettings`. Built by S7e, as `CatchingUpBar`.
struct NotificationsOffBar: View {
    var actions: WorkspacesActions

    private var row: PairingTexts.Row? { PairingTexts.rows[25] }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: PhoneTheme.Metric.side) {
            Text(row?.text ?? "")
                .phoneFont(PhoneTheme.Workspaces.groupSize)
                .foregroundStyle(PhoneTheme.Color.mute)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button { actions.openSettings() } label: {
                Text(row?.buttons.first ?? "")
                    .phoneFont(PhoneTheme.Workspaces.groupSize, .medium)
                    .foregroundStyle(PhoneTheme.Color.text)
                    .tapTarget()
            }
            .buttonStyle(PhonePlainStyle())
            .accessibilityIdentifier("notifications.settings")
        }
        .padding(.horizontal, PhoneTheme.Metric.side)
        .padding(.vertical, PhoneTheme.Metric.hostDotSmall)
        .background(PhoneTheme.Color.bg)
    }
}

/// Card A725. The banner of a host that is newer than this app: a raised
/// panel as a row of 5.3, with the sign of "update" and a close button. It
/// blocks nothing: the screen under it works as before.
struct NewerHostBar: View {
    var banner: NewerHostBanner
    var close: @MainActor @Sendable (_ recordID: String) -> Void

    @Environment(\.dynamicTypeSize) private var setting

    private typealias A = PhoneTheme.Approval
    private typealias W = PhoneTheme.Workspaces

    var body: some View {
        HStack(alignment: .top, spacing: W.rowDotGap) {
            Image(systemName: "arrow.down.circle")
                .phoneFont(A.icon)
                .foregroundStyle(PhoneTheme.Color.blue)
                .frame(width: A.icon * PhoneTheme.factor(setting), height: W.nameLine * PhoneTheme.factor(setting))
                .accessibilityHidden(true)
            // The name is the text of a host: shown as text, never read as Markdown (9.4).
            Text(verbatim: banner.text)
                .phoneFont(W.detailSize)
                .foregroundStyle(PhoneTheme.Color.body)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("newer-host.\(banner.recordID).text")
            Button { close(banner.recordID) } label: {
                Image(systemName: "xmark")
                    .phoneFont(W.detailSize, .semibold)
                    .foregroundStyle(PhoneTheme.Color.mute)
                    .frame(height: W.nameLine * PhoneTheme.factor(setting))
                    .tapTarget()
            }
            .buttonStyle(PhonePlainStyle())
            .accessibilityLabel("Close")
            .accessibilityIdentifier("newer-host.\(banner.recordID).close")
        }
        .padding(.leading, A.inside)
        .padding(.vertical, A.inside)
        .padding(.trailing, A.inside / 2)
        .background(
            RoundedRectangle(cornerRadius: A.radius, style: .continuous)
                .fill(PhoneTheme.Color.raised)
        )
        .overlay(
            RoundedRectangle(cornerRadius: A.radius, style: .continuous)
                .strokeBorder(PhoneTheme.Color.line, lineWidth: PhoneTheme.Metric.hairline)
        )
        .padding(.horizontal, PhoneTheme.Metric.side)
        .padding(.vertical, A.detailTop)
        .background(PhoneTheme.Color.bg)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("newer-host.\(banner.recordID)")
    }
}

/// One row of 5.3 on a paired host (card A708): a raised panel with a thin
/// line, the sign of its row (the same signs as the pairing screens give the
/// same rows), the text of `PairingTexts.hostText(row.row, name: row.name)`
/// and its buttons (`PairingTexts.hostButtons`), on the `bg` of the screen
/// like the bars. Row 19 shows over the last state: the screens stay
/// readable under it. A tap goes through `tap`. Simulator test of card A718:
/// `a718_simHostRowTryAgainDials`.
struct PairedHostRowView: View {
    var row: PairedHostRow
    var actions: WorkspacesActions
    /// What is around the panel: the screen's `bg`, or a sheet's `surface`.
    var backdrop = PhoneTheme.Color.bg

    @Environment(\.dynamicTypeSize) private var setting

    private typealias A = PhoneTheme.Approval
    private typealias W = PhoneTheme.Workspaces

    private var titles: [String] { PairingTexts.hostButtons(row.row) }

    /// The sign of the row: the symbol and the color that the pairing
    /// screens give the same row (`PairingScreen`), and for rows 19 to 23 the
    /// sign of the pairing row that says the same.
    private var mark: (symbol: String, color: Color) {
        switch row.row {
        case .noTailnet: ("network.slash", PhoneTheme.Color.amber)
        case .forbidden: ("person.crop.circle.badge.exclamationmark", PhoneTheme.Color.amber)
        case .updateThisApp, .refusedUnknownCode, .updateHost: ("arrow.down.circle", PhoneTheme.Color.blue)
        case .secureStorage, .keyMissing: ("lock", PhoneTheme.Color.amber)
        case .unreachable: ("wifi.exclamationmark", PhoneTheme.Color.amber)
        case .unverified: ("exclamationmark.shield", PhoneTheme.Color.del)
        case .unknownDevice, .revoked: ("xmark.circle", PhoneTheme.Color.del)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: A.buttonsTop) {
            HStack(alignment: .top, spacing: W.rowDotGap) {
                Image(systemName: mark.symbol)
                    .phoneFont(A.icon)
                    .foregroundStyle(mark.color)
                    .frame(width: A.icon * PhoneTheme.factor(setting), height: W.nameLine * PhoneTheme.factor(setting))
                    .accessibilityHidden(true)
                // The name is the text of a host: shown as text, never read as
                // Markdown (9.4). `verbatim` keeps it so.
                Text(verbatim: PairingTexts.hostText(row.row, name: row.name))
                    .phoneFont(W.detailSize)
                    .foregroundStyle(PhoneTheme.Color.body)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("host-row.\(row.recordID).text")
            }
            buttons
        }
        .padding(A.inside)
        .background(
            RoundedRectangle(cornerRadius: A.radius, style: .continuous)
                .fill(PhoneTheme.Color.raised)
        )
        .overlay(
            RoundedRectangle(cornerRadius: A.radius, style: .continuous)
                .strokeBorder(PhoneTheme.Color.line, lineWidth: PhoneTheme.Metric.hairline)
        )
        .padding(.horizontal, PhoneTheme.Metric.side)
        .padding(.vertical, A.detailTop)
        .background(backdrop)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("host-row.\(row.recordID)")
    }

    /// The buttons side by side; one under the other when they do not fit.
    private var buttons: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: A.buttonGap) { ForEach(Array(titles.enumerated()), id: \.offset) { button($0.offset, $0.element) } }
            VStack(alignment: .leading, spacing: A.buttonGap) {
                ForEach(Array(titles.enumerated()), id: \.offset) { button($0.offset, $0.element) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func button(_ index: Int, _ title: String) -> some View {
        let filled = index == 0
        return Button { tap(title) } label: {
            Text(title)
                .phoneFont(W.pillSize, filled ? .semibold : .medium)
                .foregroundStyle(filled ? PhoneTheme.Color.bg : PhoneTheme.Color.body)
                .lineLimit(1)
                .padding(.horizontal, A.inside)
                .phoneMinHeight(W.pillHeight * max(1, PhoneTheme.factor(setting)), text: W.pillSize)
                .background {
                    Capsule().fill(filled ? PhoneTheme.Color.text : PhoneTheme.Color.raised)
                    Capsule().strokeBorder(filled ? PhoneTheme.Color.text : PhoneTheme.Color.faint, lineWidth: PhoneTheme.Metric.hairline)
                }
                .clipShape(Capsule())
                .tapTarget(height: W.pillHeight)
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityLabel(title)
        .accessibilityIdentifier("host-row.\(row.recordID).\(Self.identifier(title))")
    }

    /// The identifier of a button by its title: "Try again" is `tryAgain`.
    static func identifier(_ title: String) -> String {
        title.split(separator: " ").enumerated().map { index, word in
            index == 0 ? word.lowercased() : word.prefix(1).uppercased() + word.dropFirst().lowercased()
        }.joined()
    }

    /// The button with the title `title` of this row was tapped: "Try again"
    /// calls `actions.tryAgain(recordID)`, "Pair again"
    /// `actions.pairAgain(recordID)`. A title that the row does not have
    /// calls nothing.
    func tap(_ title: String) {
        guard titles.contains(title) else { return }
        switch title {
        case PairingTexts.tryAgain: actions.tryAgain(row.recordID)
        case PairingTexts.pairAgain: actions.pairAgain(row.recordID)
        default: break
        }
    }
}
