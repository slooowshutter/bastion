import BastionKit
import SwiftUI

// Card A1712. The item in front of "Needs you" for a test item and a to-do, in
// the web's blocks (needs-you.tsx `Trial` and `Task`, affectUI's Approval
// Card): the workspace above, as a link, with where it is; then the card. A
// test's card has its title, the button to its page (a full address as it
// is; a path on the workspace's dev server through the forward of its port,
// or "Start the dev server" when nothing listens), the steps, what to expect,
// and three answers: "Works", "Does not work" (a note, sent with ⌘↩) and
// "Later". A to-do's card has its cause and its one action: "Try again" of a
// setup that failed, "Update…" of a machine.
//
// Every card keeps the A959 blocker's rules, through the page's own model: a
// card takes a click only once it has been in front for the delay, wholly in
// view and uncovered, its place unchanged (`noteNeedsYouShown`, `Seen`,
// `Place`); an answer shows "Sending…" and is pinned in front until the host
// answers (NeedsYouTestsModel.swift).
//
// Card A3003. The parts of both cards are the page's: Chief's items are drawn
// with them too (NeedsYouChiefFront.swift).

/// The space of the page's scrolled content, where a card's buttons are placed: the name `NeedsYouScroll` gives its
/// content (NeedsYouFront.swift, `NeedsYouPlace.space`).
private let contentSpace = "needs-you-content"

/// The lengths and sizes of these cards, each the web's (the Approval Card, `Steps`, `TextArea`).
enum NeedsYouOwnMetrics {
    static let cardRadius: CGFloat = 12
    static let cardInset: CGFloat = 16
    static let sectionGap: CGFloat = 18
    static let labelGap: CGFloat = 8
    static let icon: CGFloat = 32
    static let iconRadius: CGFloat = 8
    static let iconGlyph: CGFloat = 14
    static let headGap: CGFloat = 12
    static let step: CGFloat = 18
    static let stepGap: CGFloat = 10
    static let noteMin: CGFloat = 64
    static let noteMax: CGFloat = 160
    static let noteInset: CGFloat = 6
    static let noteRadius: CGFloat = 8
    static let buttonHeight: CGFloat = 30
    static let buttonPad: CGFloat = 12
    static let buttonRadius: CGFloat = 6
    static let buttonGap: CGFloat = 8
    static let linkGap: CGFloat = 10
    static let dot: CGFloat = 6
    /// The dot in the middle of the first line of 12.5.
    static let dotTop: CGFloat = 5.5
    static let dotGap: CGFloat = 8
    /// "Sending…": its arc, and how long one turn takes.
    static let spin: CGFloat = 10
    static let spinLine: CGFloat = 1.5
    static let spinArc: CGFloat = 0.72
    static let spinTurn: TimeInterval = 0.9
    static let frontTop: CGFloat = 20
    static let frontBottom: CGFloat = 32
    static let lineTop: CGFloat = 14
    static let lineBottom: CGFloat = 16
    // Faces.
    static let titleFont: CGFloat = 15
    static let nameFont: CGFloat = 14
    static let bodyFont: CGFloat = 13
    static let smallFont: CGFloat = 12.5
    static let labelFont: CGFloat = 12
    static let stepFont: CGFloat = 11
    static let codeFont: CGFloat = 11.5
    static let buttonFont: CGFloat = 14
    static let arrowFont: CGFloat = 10
}

// MARK: - A test item

/// A test item in front: its workspace, where that workspace is, then its card.
struct NeedsYouTestFront: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var work: NeedsYouWork
    let test: NeedsYouTest

    var body: some View {
        let look = model.look
        VStack(alignment: .leading, spacing: 0) {
            NeedsYouOwnHead(
                model: model, markID: test.markID, machine: false, name: test.workspace,
                place: test.project.isEmpty ? "On \(test.hostName)" : "\(test.project), on \(test.hostName)"
            ) { work.openWorkspace(test.hostID, test.workspaceID) }
            if let progress = work.progress(test.hostID, test.workspaceID) {
                NeedsYouOwnLine(look: look, text: NeedsYouStageWords.line(progress), tone: look.amber)
                    .padding(.top, NeedsYouOwnMetrics.lineTop)
                    .padding(.bottom, NeedsYouOwnMetrics.lineBottom)
            } else {
                Color.clear.frame(height: NeedsYouOwnMetrics.lineBottom)
            }
            // Inside the identity of the item: another item in the same place is a card drawn anew.
            NeedsYouOwnDrawn(model: model, key: test.id, card: .test(test.card)) { token in
                NeedsYouTestCardView(model: model, work: work, test: test, token: token)
            }
            .id(test.id)
            // The test record supplies no account or check names. Keep the
            // machine fact below the watched request and its answers.
            if model.layout() == .notion, !test.hostName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                NotionFacts([NotionFact("Runs on", test.hostName)])
                    .environment(\.notionTokens, look.tokens)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Runs on, \(test.hostName)")
                    .padding(.top, NeedsYouMetrics.frontInset)
            }
        }
        .padding(.horizontal, NeedsYouMetrics.frontInset)
        .padding(.top, NeedsYouOwnMetrics.frontTop)
        .padding(.bottom, NeedsYouOwnMetrics.frontBottom)
    }
}

/// A link or editor can outlive a drawing, even when the item comes back with the same key.
@MainActor
struct NeedsYouTestActions {
    private let model: DashboardModel
    private let work: NeedsYouWork
    private let test: NeedsYouTest
    private let token: UUID
    private let page: DashboardPageKeys

    init(model: DashboardModel, work: NeedsYouWork, test: NeedsYouTest, token: UUID) {
        self.model = model
        self.work = work
        self.test = test
        self.token = token
        page = DashboardPageKeys(model)
    }

    private var current: Bool {
        page.canPress && !model.needsYou.cover.covered && model.currentWorkCard(test.id, token: token)
            && (model.page == .overview || model.needsYou.picked == test.id)
            && model.needsYou.shown[test.id]?.card == .test(test.card)
            && NeedsYouWork.of(model) === work && work.state.tests.filter { $0.id == test.id } == [test]
    }

    // A listener can appear before the old “Start” button leaves the screen.
    private func stillCurrent() -> Bool {
        guard current else { return false }
        work.refresh()
        return current
    }

    func open() {
        if stillCurrent() { work.open(test) }
    }

    func openNote() {
        if stillCurrent() { work.openNote(test) }
    }

    private var editing: Bool {
        current && work.notes[test.id] != nil && work.sending[test.id] == nil
    }

    var text: Binding<String> {
        Binding(get: { work.notes[test.id] ?? "" }, set: { value in
            guard editing else { return }
            work.notes[test.id] = value
        })
    }

    @discardableResult
    func cancelNote() -> Bool {
        guard editing else { return false }
        work.cancelNote(test.id)
        return true
    }
}

/// The card of a test item: what to test, its page, the steps, what to expect, and the three answers.
private struct NeedsYouTestCardView: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var work: NeedsYouWork
    let test: NeedsYouTest
    /// The token of the card drawn.
    let token: UUID
    @FocusState private var noteFocused: Bool

    var body: some View {
        let look = model.look
        let key = test.id
        let actions = NeedsYouTestActions(model: model, work: work, test: test, token: token)
        let sending = work.sending[key] != nil
        let armed = model.needsYouArmed(key) && !sending && work.canAnswer(test)
        let registered = model.needsYou.shown[key]?.token == token
        let note = work.notes[key]
        let noting = note != nil
        let hasNote = !(note ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        VStack(alignment: .leading, spacing: 0) {
            NeedsYouOwnCardHead(
                look: look, symbol: test.item.url.isEmpty ? "checklist" : "cursorarrow.click.2", title: test.title,
                kind: "To test, from the agent of \(test.workspace)"
            )
            .overlay(alignment: .topLeading) {
                if model.page == .needsYou, !noting, !sending, work.canAnswer(test) {
                    NeedsYouTestKeys(model: model, work: work, test: test, token: token)
                        .frame(width: NeedsYouOwnMetrics.icon, height: NeedsYouOwnMetrics.icon)
                        .padding(NeedsYouOwnMetrics.cardInset)
                }
            }
            .background(NeedsYouOwnSeen(model: model, key: key, token: token, part: .request, registered: registered))
            VStack(alignment: .leading, spacing: NeedsYouOwnMetrics.sectionGap) {
                if test.link != .none || work.linkError[key] != nil {
                    NeedsYouTestLink(model: model, work: work, test: test, open: actions.open)
                }
                if !test.item.steps.isEmpty {
                    VStack(alignment: .leading, spacing: NeedsYouOwnMetrics.labelGap) {
                        NeedsYouOwnLabel(look: look, text: "How to test it")
                        NeedsYouSteps(look: look, steps: test.item.steps)
                    }
                }
                if !test.item.expect.isEmpty {
                    VStack(alignment: .leading, spacing: NeedsYouOwnMetrics.labelGap) {
                        NeedsYouOwnLabel(look: look, text: "What to expect")
                        Text(test.item.expect)
                            .font(look.ui(NeedsYouOwnMetrics.bodyFont)).foregroundStyle(look.strong)
                            .lineSpacing(3).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }
                }
                if noting { noteField(look, actions: actions) }
            }
            .padding(NeedsYouOwnMetrics.cardInset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .top) { Rectangle().fill(look.line).frame(height: 0.5) }
            VStack(alignment: .trailing, spacing: NeedsYouOwnMetrics.buttonGap) {
                NeedsYouOwnStatus(model: model, work: work, key: key)
                if model.needsYou.tooTall.contains(key) {
                    NeedsYouOwnTooShort(look: look)
                        .background(NeedsYouOwnSeen(model: model, key: key, token: token, part: .buttons, registered: registered))
                } else {
                    HStack(spacing: NeedsYouOwnMetrics.buttonGap) {
                        Spacer(minLength: 0)
                        if noting {
                            NeedsYouOwnButton(title: "Cancel", look: look, style: .plain, isOn: !sending, id: NeedsYouID.button("test.cancel")) {
                                actions.cancelNote()
                            }
                            NeedsYouOwnButton(
                                title: "Send the note", look: look, style: .solid, isOn: armed && hasNote, id: NeedsYouID.button("test.send")
                            ) {
                                guard model.currentWorkCard(key, token: token) else { return }
                                _ = work.answer(test, .doesNotWork, note: work.notes[key] ?? "")
                            }
                            .keyboardShortcut(noteFocused ? KeyboardShortcut(.return, modifiers: .command) : nil)
                        } else {
                            NeedsYouOwnButton(title: "Later", look: look, style: .plain, isOn: armed, id: NeedsYouID.button("test.later")) {
                                guard model.currentWorkCard(key, token: token) else { return }
                                _ = work.answer(test, .later)
                            }
                            NeedsYouOwnButton(title: "Does not work", look: look, style: .soft, isOn: armed, id: NeedsYouID.button("test.notWorking")) {
                                actions.openNote()
                            }
                            NeedsYouOwnButton(title: "Works", look: look, style: .solid, isOn: armed, id: NeedsYouID.button("test.works")) {
                                guard model.currentWorkCard(key, token: token) else { return }
                                _ = work.answer(test, .works)
                            }
                        }
                    }
                    .background(NeedsYouOwnPlace(model: model, key: key, token: token, registered: registered))
                    .background(NeedsYouOwnSeen(model: model, key: key, token: token, part: .buttons, registered: registered))
                    NeedsYouOwnWait(model: model, work: work, key: key).frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .padding(NeedsYouOwnMetrics.cardInset)
            .overlay(alignment: .top) { Rectangle().fill(look.line).frame(height: 0.5) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .needsYouOwnCard(look)
    }

    /// "What is wrong?": the owner's note, which goes into the workspace's chat (CONTRACTS-17.md 7.4.4).
    private func noteField(_ look: DashboardLook, actions: NeedsYouTestActions) -> some View {
        let text = actions.text
        return VStack(alignment: .leading, spacing: NeedsYouOwnMetrics.labelGap) {
            NeedsYouOwnLabel(look: look, text: "What is wrong?")
            ZStack(alignment: .topLeading) {
                TextEditor(text: text)
                    .font(look.ui(NeedsYouOwnMetrics.bodyFont))
                    .foregroundStyle(look.strong)
                    .tint(look.accent)
                    .scrollContentBackground(.hidden)
                    .focused($noteFocused)
                    .onKeyPress(keys: [.escape], phases: .down) { _ in
                        actions.cancelNote() ? .handled : .ignored
                    }
                    .accessibilityIdentifier(NeedsYouID.field("test.note"))
                if text.wrappedValue.isEmpty {
                    // The placeholder sits where the editor's first line starts (its line fragment padding).
                    Text("The second chart stays empty when…")
                        .font(look.ui(NeedsYouOwnMetrics.bodyFont)).foregroundStyle(look.faint)
                        .padding(.leading, NeedsYouOwnMetrics.noteInset - 1)
                        .allowsHitTesting(false)
                }
            }
            .padding(NeedsYouOwnMetrics.noteInset)
            .frame(minHeight: NeedsYouOwnMetrics.noteMin, maxHeight: NeedsYouOwnMetrics.noteMax)
            .background(RoundedRectangle(cornerRadius: NeedsYouOwnMetrics.noteRadius, style: .continuous).fill(look.wash))
            .overlay(
                RoundedRectangle(cornerRadius: NeedsYouOwnMetrics.noteRadius, style: .continuous)
                    .strokeBorder(noteFocused ? look.hairlineStrong : look.hairline, lineWidth: 0.5))
            Text(work.canAnswer(test)
                 ? "⌘↩ sends your note to the last chat in \(test.workspace) and can ask the agent to fix the problem."
                 : "The review changed. Copy your note before closing it, then check the current test.")
                .font(look.ui(NeedsYouOwnMetrics.labelFont)).foregroundStyle(look.soft).fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { noteFocused = true }
    }
}

/// The way to a test's page: "Open /admin" with its address, "Start the dev server", or the path of a workspace that
/// moves; under it, why it did not open.
private struct NeedsYouTestLink: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var work: NeedsYouWork
    let test: NeedsYouTest
    let open: () -> Void

    var body: some View {
        let look = model.look
        let key = test.id
        VStack(alignment: .leading, spacing: NeedsYouOwnMetrics.labelGap) {
            switch test.link {
            case .none:
                EmptyView()
            case .address(let url, let shown):
                // The button names the path; its domain shows whole beside it (a domain alone is the button's word).
                let label = NeedsYouLink.label(url, shown: shown)
                let domain = url.host() ?? shown
                HStack(spacing: NeedsYouOwnMetrics.linkGap) {
                    NeedsYouOwnButton(
                        title: "Open \(label)", look: look, style: .soft, isOn: true, arrow: true,
                        id: NeedsYouID.button("test.open"), action: open)
                    if label != domain { address(domain, look) }
                }
            case .page(let path, let port):
                HStack(spacing: NeedsYouOwnMetrics.linkGap) {
                    NeedsYouOwnButton(
                        title: "Open \(path)", look: look, style: .soft, isOn: true, arrow: true,
                        id: NeedsYouID.button("test.open"), action: open)
                    address("localhost:\(port)\(path)", look)
                }
            case .start(let path):
                let starting = work.starting.contains(key)
                HStack(spacing: NeedsYouOwnMetrics.linkGap) {
                    NeedsYouOwnButton(
                        title: starting ? "Starting the dev server…" : "Start the dev server", look: look, style: .soft, isOn: !starting,
                        id: NeedsYouID.button("test.start"), action: open
                    )
                    address(path, look)
                }
                Text("Nothing listens in \(test.workspace) yet. A terminal opens in it for its dev server, and \(path) opens from here once it listens.")
                    .font(look.ui(NeedsYouOwnMetrics.labelFont)).foregroundStyle(look.soft).fixedSize(horizontal: false, vertical: true)
            case .held(let path):
                address(path, look)
                Text("\(test.workspace) is moving to another machine: its pages open from here once it is there.")
                    .font(look.ui(NeedsYouOwnMetrics.labelFont)).foregroundStyle(look.soft).fixedSize(horizontal: false, vertical: true)
            }
            if let error = work.linkError[key] {
                Text("It did not open: \(error)")
                    .font(look.ui(NeedsYouOwnMetrics.labelFont)).foregroundStyle(look.red).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// The address beside its button, in the code face, cut at its end: its start (the domain, or this Mac's port)
    /// always shows (`docs/TODO.md` 30.4, safety).
    private func address(_ text: String, _ look: DashboardLook) -> some View {
        Text(text)
            .font(look.mono(NeedsYouOwnMetrics.codeFont)).foregroundStyle(look.soft)
            .lineLimit(1).truncationMode(.tail)
            .textSelection(.enabled)
    }
}

/// "How to test it": the steps, numbered.
private struct NeedsYouSteps: View {
    let look: DashboardLook
    let steps: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: NeedsYouOwnMetrics.stepGap) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .top, spacing: NeedsYouOwnMetrics.stepGap) {
                    Text("\(index + 1)")
                        .font(look.ui(NeedsYouOwnMetrics.stepFont)).monospacedDigit().foregroundStyle(look.soft)
                        .frame(width: NeedsYouOwnMetrics.step, height: NeedsYouOwnMetrics.step)
                        .background(Circle().fill(look.wash))
                    Text(step)
                        .font(look.ui(NeedsYouOwnMetrics.bodyFont)).foregroundStyle(look.strong)
                        .lineSpacing(3).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        .padding(.top, 1)
                }
            }
        }
    }
}

// MARK: - A to-do

/// A to-do in front: its workspace (or machine), what waits on it, then its card.
struct NeedsYouToDoFront: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var work: NeedsYouWork
    let todo: NeedsYouToDo

    var body: some View {
        let look = model.look
        VStack(alignment: .leading, spacing: 0) {
            switch todo.kind {
            case .setup(let workspaceID, _):
                NeedsYouOwnHead(
                    model: model, markID: todo.markID, machine: false, name: todo.name,
                    place: todo.project.isEmpty ? "On \(todo.hostName)" : "\(todo.project), on \(todo.hostName)"
                ) { work.openWorkspace(todo.hostID, workspaceID) }
                NeedsYouOwnLine(look: look, text: "Nothing runs in it until its setup is done.", tone: look.red)
                    .padding(.top, NeedsYouOwnMetrics.lineTop).padding(.bottom, NeedsYouOwnMetrics.lineBottom)
            case .update:
                NeedsYouOwnHead(model: model, markID: todo.markID, machine: true, name: todo.name, place: "A machine of yours", open: nil)
                NeedsYouOwnLine(look: look, text: "Bastion shows nothing of it until it is updated.", tone: look.amber)
                    .padding(.top, NeedsYouOwnMetrics.lineTop).padding(.bottom, NeedsYouOwnMetrics.lineBottom)
            }
            NeedsYouOwnDrawn(model: model, key: todo.id, card: .todo(todo)) { token in
                NeedsYouToDoCardView(model: model, work: work, todo: todo, token: token)
            }
            .id(todo.id)
        }
        .padding(.horizontal, NeedsYouMetrics.frontInset)
        .padding(.top, NeedsYouOwnMetrics.frontTop)
        .padding(.bottom, NeedsYouOwnMetrics.frontBottom)
    }
}

/// The card of a to-do: its cause, and its one action.
private struct NeedsYouToDoCardView: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var work: NeedsYouWork
    let todo: NeedsYouToDo
    let token: UUID

    var body: some View {
        let look = model.look
        let key = todo.id
        let sending = work.sending[key] != nil
        let armed = model.needsYouArmed(key) && !sending
        let registered = model.needsYou.shown[key]?.token == token
        VStack(alignment: .leading, spacing: 0) {
            NeedsYouOwnCardHead(
                look: look, symbol: Self.symbol(todo), title: todo.title, kind: "To do, only you can do this"
            )
            .background(NeedsYouOwnSeen(model: model, key: key, token: token, part: .request, registered: registered))
            VStack(alignment: .leading, spacing: NeedsYouOwnMetrics.labelGap) {
                switch todo.kind {
                case .setup(_, let cause):
                    NeedsYouOwnLabel(look: look, text: "Where it stopped")
                    Text(cause)
                        .font(look.mono(NeedsYouOwnMetrics.codeFont + 1)).foregroundStyle(look.strong)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    Text("Fix its cause if it needs you, then try again: the setup runs once more.")
                        .font(look.ui(NeedsYouOwnMetrics.smallFont)).foregroundStyle(look.soft).fixedSize(horizontal: false, vertical: true)
                case .update(let reason):
                    Text(reason)
                        .font(look.ui(NeedsYouOwnMetrics.bodyFont)).foregroundStyle(look.strong).fixedSize(horizontal: false, vertical: true)
                    Text("Its engine is older than this app. \"Update…\" opens Add a machine, which installs the new Bastion there.")
                        .font(look.ui(NeedsYouOwnMetrics.smallFont)).foregroundStyle(look.soft).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(NeedsYouOwnMetrics.cardInset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .top) { Rectangle().fill(look.line).frame(height: 0.5) }
            VStack(alignment: .trailing, spacing: NeedsYouOwnMetrics.buttonGap) {
                NeedsYouOwnStatus(model: model, work: work, key: key)
                if model.needsYou.tooTall.contains(key) {
                    NeedsYouOwnTooShort(look: look)
                        .background(NeedsYouOwnSeen(model: model, key: key, token: token, part: .buttons, registered: registered))
                } else {
                    HStack(spacing: NeedsYouOwnMetrics.buttonGap) {
                        Spacer(minLength: 0)
                        switch todo.kind {
                        case .setup(let workspaceID, _):
                            NeedsYouOwnButton(title: "Open the workspace", look: look, style: .soft, isOn: true, id: NeedsYouID.button("todo.open")) {
                                work.openWorkspace(todo.hostID, workspaceID)
                            }
                            NeedsYouOwnButton(title: "Try again", look: look, style: .solid, isOn: armed, id: NeedsYouID.button("todo.retry")) {
                                guard model.currentWorkCard(key, token: token) else { return }
                                _ = work.retry(todo)
                            }
                        case .update:
                            NeedsYouOwnButton(title: "Update…", look: look, style: .solid, isOn: armed, id: NeedsYouID.button("todo.update")) {
                                guard model.currentWorkCard(key, token: token) else { return }
                                _ = work.update(todo)
                            }
                        }
                    }
                    .background(NeedsYouOwnPlace(model: model, key: key, token: token, registered: registered))
                    .background(NeedsYouOwnSeen(model: model, key: key, token: token, part: .buttons, registered: registered))
                    NeedsYouOwnWait(model: model, work: work, key: key).frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .padding(NeedsYouOwnMetrics.cardInset)
            .overlay(alignment: .top) { Rectangle().fill(look.line).frame(height: 0.5) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .needsYouOwnCard(look)
    }

    static func symbol(_ todo: NeedsYouToDo) -> String {
        switch todo.kind {
        case .setup: "exclamationmark.triangle"
        case .update: "arrow.down.circle"
        }
    }
}

// MARK: - The parts of both

extension View {
    /// Keep the same shape and controls for each approval and test.
    func needsYouOwnCard(_ look: DashboardLook) -> some View {
        modifier(NeedsYouCardSurface(look: look))
    }
}

/// The workspace (or machine) of the item in front, as the web's header: its mark, its name as a link, where it is.
struct NeedsYouOwnHead: View {
    @ObservedObject var model: DashboardModel
    let markID: String
    /// A machine: a mark of its own, no link.
    let machine: Bool
    let name: String
    let place: String
    /// Card A3003. An item of Chief: Chief's mark.
    var chief = false
    let open: (() -> Void)?
    @State private var hovering = false

    var body: some View {
        let look = model.look
        HStack(alignment: .top, spacing: NeedsYouOwnMetrics.headGap) {
            if machine {
                NeedsYouOwnIcon(look: look, symbol: "desktopcomputer").padding(.top, 2)
            } else if chief {
                NeedsYouChiefMark(look: look, size: NeedsYouOwnMetrics.icon).padding(.top, 2)
            } else {
                DashboardAgentMark(id: markID, look: look, size: NeedsYouOwnMetrics.icon).padding(.top, 2)
            }
            VStack(alignment: .leading, spacing: 1) {
                if let open {
                    Button(action: open) {
                        HStack(spacing: 4) {
                            Text(name)
                                .font(look.ui(NeedsYouOwnMetrics.nameFont, .medium)).foregroundStyle(look.strong)
                                .underline(hovering, color: Color(look.tokens.text, alpha: 0.4))
                                .lineLimit(1).truncationMode(.tail)
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: NeedsYouOwnMetrics.arrowFont, weight: .semibold)).foregroundStyle(look.soft).opacity(hovering ? 1 : 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering = $0 }
                    .help("Open the workspace")
                    .accessibilityIdentifier(NeedsYouID.button("workspace"))
                } else {
                    Text(name).font(look.ui(NeedsYouOwnMetrics.nameFont, .medium)).foregroundStyle(look.strong).lineLimit(1)
                }
                Text(place).font(look.ui(NeedsYouOwnMetrics.smallFont)).foregroundStyle(look.soft).lineLimit(1).truncationMode(.tail)
            }
            Spacer(minLength: 8)
        }
    }
}

/// "● In review · 2 left · next: you test …": where the workspace is, as its line above the chat.
struct NeedsYouOwnLine: View {
    let look: DashboardLook
    let text: String
    let tone: Color

    var body: some View {
        HStack(alignment: .top, spacing: NeedsYouOwnMetrics.dotGap) {
            Circle().fill(tone).frame(width: NeedsYouOwnMetrics.dot, height: NeedsYouOwnMetrics.dot).padding(.top, NeedsYouOwnMetrics.dotTop)
            Text(text).font(look.ui(NeedsYouOwnMetrics.smallFont)).foregroundStyle(look.soft).lineLimit(2).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The head of a card: its icon, its title, and what kind of item it is.
struct NeedsYouOwnCardHead: View {
    let look: DashboardLook
    let symbol: String
    let title: String
    let kind: String

    var body: some View {
        HStack(alignment: .top, spacing: NeedsYouOwnMetrics.headGap) {
            NeedsYouOwnIcon(look: look, symbol: symbol)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(look.ui(NeedsYouOwnMetrics.titleFont, .medium)).foregroundStyle(look.strong)
                    .lineSpacing(2).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                Text(kind).font(look.ui(NeedsYouOwnMetrics.smallFont)).foregroundStyle(look.soft).lineLimit(1).truncationMode(.tail)
            }
            Spacer(minLength: 0)
        }
        .padding(NeedsYouOwnMetrics.cardInset)
    }
}

/// A tile with a symbol, as the Approval Card's icon.
struct NeedsYouOwnIcon: View {
    @Environment(\.needsYouTone) private var tone
    let look: DashboardLook
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: NeedsYouOwnMetrics.iconGlyph, weight: .regular))
            .foregroundStyle(tone?.dot.color ?? look.strong)
            .frame(width: NeedsYouOwnMetrics.icon, height: NeedsYouOwnMetrics.icon)
            .background(RoundedRectangle(cornerRadius: NeedsYouOwnMetrics.iconRadius, style: .continuous).fill(look.wash))
            .overlay(RoundedRectangle(cornerRadius: NeedsYouOwnMetrics.iconRadius, style: .continuous).strokeBorder(look.hairline, lineWidth: 0.5))
            // Card A3003: it draws the kind that the words under it say; read aloud, it would say the symbol's name.
            .accessibilityHidden(true)
    }
}

struct NeedsYouOwnLabel: View {
    let look: DashboardLook
    let text: String

    var body: some View {
        Text(text).font(look.ui(NeedsYouOwnMetrics.labelFont, .medium)).foregroundStyle(look.soft)
    }
}

/// In a tab too short to show the card with its buttons: the way out, in their place.
struct NeedsYouOwnTooShort: View {
    let look: DashboardLook

    var body: some View {
        Text("This tab is too short to show the item with its buttons. Make it taller to answer.")
            .font(look.ui(NeedsYouOwnMetrics.smallFont)).foregroundStyle(look.muted)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One button: the light pill, a soft one, or a plain word on the card, 30 high (the web's `ui-apcc__btn`); `arrow`: a
/// link out.
struct NeedsYouOwnButton: View {
    @Environment(\.needsYouTone) private var tone
    let title: String
    let look: DashboardLook
    let style: NeedsYouButton.Look
    let isOn: Bool
    var arrow = false
    let id: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let (fill, ink) = style.colors(look, tone: tone, hover: hovering && isOn)
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title).font(look.ui(NeedsYouOwnMetrics.buttonFont, .medium)).lineLimit(1).truncationMode(.middle)
                if arrow { Image(systemName: "arrow.up.right").font(.system(size: NeedsYouOwnMetrics.arrowFont, weight: .semibold)) }
            }
            .foregroundStyle(ink)
            .padding(.horizontal, NeedsYouOwnMetrics.buttonPad)
            .frame(height: NeedsYouOwnMetrics.buttonHeight)
            .background(RoundedRectangle(cornerRadius: NeedsYouOwnMetrics.buttonRadius, style: .continuous).fill(fill))
            .overlay(
                RoundedRectangle(cornerRadius: NeedsYouOwnMetrics.buttonRadius, style: .continuous)
                    .strokeBorder(style == .plain ? (hovering && isOn ? look.hairlineStrong : look.hairline) : Color.clear, lineWidth: 0.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isOn)
        .opacity(isOn ? 1 : Theme.Chat.approvalOffOpacity)
        .onHover { hovering = $0 }
        .accessibilityIdentifier(id)
    }
}

/// Under a card: "Sending…" while its answer is on its way, the error of one the host did not take, or why a click
/// sent nothing.
struct NeedsYouOwnStatus: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var work: NeedsYouWork
    let key: String

    var body: some View {
        let look = model.look
        VStack(alignment: .leading, spacing: 4) {
            if let pending = work.sending[key], !pending.checkingChief {
                HStack(spacing: 6) {
                    NeedsYouOwnSpinner(color: look.muted)
                    Text("Sending…").font(look.ui(NeedsYouOwnMetrics.labelFont)).foregroundStyle(look.muted)
                }
                .accessibilityIdentifier(NeedsYouID.button("sending"))
            }
            if let error = work.failed[key] {
                Text("The answer was not sent: \(error)")
                    .font(look.ui(NeedsYouOwnMetrics.labelFont)).foregroundStyle(look.red).fixedSize(horizontal: false, vertical: true)
            }
            if let refusal = model.needsYou.refusal, refusal.key == key {
                Text(refusal.text).font(look.ui(NeedsYouOwnMetrics.labelFont)).foregroundStyle(look.amber).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A small turning arc in a color of the theme (the system's spinner does not take the theme's colors).
struct NeedsYouOwnSpinner: View {
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        TimelineView(.animation(paused: still)) { context in
            let turn = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: NeedsYouOwnMetrics.spinTurn) / NeedsYouOwnMetrics.spinTurn
            Circle()
                .trim(from: 0, to: NeedsYouOwnMetrics.spinArc)
                .stroke(color, style: StrokeStyle(lineWidth: NeedsYouOwnMetrics.spinLine, lineCap: .round))
                .rotationEffect(.degrees(still ? 0 : turn * 360))
        }
        .frame(width: NeedsYouOwnMetrics.spin, height: NeedsYouOwnMetrics.spin)
    }
}

/// Why a card's buttons take no click yet ("Ready in a moment.", "Scroll so all of the request shows."), quiet under
/// them; its line stays in the layout, so arming never moves the card.
struct NeedsYouOwnWait: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var work: NeedsYouWork
    let key: String

    var body: some View {
        let note = work.sending[key] == nil ? model.needsYouWaitNote(key) : nil
        Text(note ?? " ")
            .font(model.look.ui(NeedsYouOwnMetrics.labelFont)).foregroundStyle(model.look.muted)
            .opacity(note == nil ? 0 : 1)
            .accessibilityHidden(note == nil)
            .accessibilityIdentifier(NeedsYouID.note("wait"))
            .onAppear { model.noteNeedsYouNoteDrawn(key, note: note) }
            .onChange(of: note) { _, note in model.noteNeedsYouNoteDrawn(key, note: note) }
    }
}

/// A card drawn in front, with a token of its own (card A959d): drawn anew, it waits its delay; gone, it clears only
/// its own entry.
struct NeedsYouOwnDrawn<Content: View>: View {
    let model: DashboardModel
    let key: String
    let card: NeedsYouCard
    @ViewBuilder let content: (UUID) -> Content
    @State private var token = UUID()

    var body: some View {
        content(token)
            .onAppear { model.noteNeedsYouShown(key, card: card, token: token, on: .needsYou) }
            .onChange(of: card) { _, card in model.noteNeedsYouShown(key, card: card, token: token, on: .needsYou) }
            .onDisappear { model.forgetNeedsYouShown(key, token: token) }
    }
}

/// Where a card's buttons are in the page's scrolled content (card A959d): a card that moves waits its delay again.
/// `registered`: the card is in the model's list of cards shown; a place told before that was dropped, so it is told
/// again then (a child appears before its card registers, and a part that never moves would never be told).
struct NeedsYouOwnPlace: View {
    let model: DashboardModel
    let key: String
    let token: UUID
    let registered: Bool
    @Environment(\.needsYouScroll) private var scroll

    var body: some View {
        GeometryReader { proxy in
            let local = proxy.frame(in: .named(contentSpace)).origin
            let place = CGPoint(x: scroll.x + local.x, y: scroll.y + local.y)
            Color.clear
                .onAppear { model.noteNeedsYouPlace(key, place: place, token: token) }
                .onChange(of: place) { _, place in model.noteNeedsYouPlace(key, place: place, token: token) }
                .onChange(of: registered) { _, on in if on { model.noteNeedsYouPlace(key, place: place, token: token) } }
        }
    }
}

/// Where a part of a card is in the visible part of its scroll view (card A959g): it takes a click only while its head
/// and its buttons are wholly in view.
struct NeedsYouOwnSeen: View {
    let model: DashboardModel
    let key: String
    let token: UUID
    let part: NeedsYouPart
    /// As `NeedsYouOwnPlace.registered`.
    let registered: Bool

    var body: some View {
        GeometryReader { proxy in
            let frame = proxy.frame(in: .named(NeedsYouScroll<EmptyView>.viewport))
            Color.clear
                .onAppear { model.noteNeedsYouSeen(key, part: part, frame: frame, token: token) }
                .onChange(of: frame) { _, frame in model.noteNeedsYouSeen(key, part: part, frame: frame, token: token) }
                .onChange(of: registered) { _, on in if on { model.noteNeedsYouSeen(key, part: part, frame: frame, token: token) } }
        }
    }
}
