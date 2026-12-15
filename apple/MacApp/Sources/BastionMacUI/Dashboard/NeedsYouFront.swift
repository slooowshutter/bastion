import BastionKit
import SwiftUI

// Card A959. The item in front of "Needs you", in the web's block for its kind
// (needs-you.tsx `Front`): for an approval, affectUI's Permission Request (who
// asks, to do what, where, in the agent's own words, exactly what will run,
// then the buttons); for an agent that failed or whose question the app does
// not hold, a card with what the app knows and the way to its chat. The
// buttons are those of the chat's own card, with its words and in its order
// (a "deny" first, as the web places them), each bound to its item. Left out,
// as the chat's card has none: the web's "1 hour" scope and its keys and
// "say it in your own words". A checked failure acknowledgement is separate.

struct NeedsYouFront: View {
    @ObservedObject var model: DashboardModel
    let item: NeedsYouItem

    var body: some View {
        let look = model.look
        VStack(alignment: .leading, spacing: 0) {
            if let approval = item.approval {
                // An agent that asks is named by its card: the top line is the wait alone.
                HStack(spacing: 8) {
                    WaitLine(model: model, item: item)
                    Spacer(minLength: 8)
                    GhostButton(title: "Open the chat", look: look) { model.openChat(item.agent) }
                    GhostButton(title: "Later", look: look) { model.setAside(item) }
                }
                .padding(.bottom, 12)
                let key = NeedsYouKey.request(item.agent.hostID, item.agent.id, approval.requestID)
                // Inside the identity of the request: a new request in the same place is a card drawn anew.
                // Card A959c, A959d: the delay is of these very words, of this card drawn (its token), at this place.
                NeedsYouDrawn(model: model, key: key, card: .approval(approval)) { token in
                    PermissionCard(model: model, item: item, approval: approval, key: key, token: token)
                }
                .id(item.drawingID(key))
            } else {
                HStack(alignment: .top, spacing: 12) {
                    DashboardAgentMark(id: item.agent.id, look: look, size: DashboardAgentMark.large).padding(.top, 2)
                    VStack(alignment: .leading, spacing: 1) {
                        WorkspaceLink(model: model, item: item)
                        Text(item.project.isEmpty ? "On \(item.hostName)" : "\(item.project), on \(item.hostName)")
                            .font(look.ui(12.5)).foregroundStyle(look.soft).lineLimit(1).truncationMode(.tail)
                    }
                    Spacer(minLength: 8)
                    GhostButton(title: "Later", look: look) { model.setAside(item) }
                }
                WaitLine(model: model, item: item).padding(.top, 14).padding(.bottom, 16)
                NeedsYouDrawn(model: model, key: item.frontKey, card: item.frontCard) { token in
                    StoppedCard(model: model, item: item, token: token)
                }
                .id(item.frontKey ?? item.id)
            }
            // Outside the watched request and buttons. A long history
            // must never push a decision below its confirmation.
            if let before = item.before {
                NeedsYouStepsView(model: model, item: item, history: before)
                    .padding(.top, NeedsYouMetrics.frontInset)
            }
        }
        .padding(.horizontal, NeedsYouMetrics.frontInset)
        .padding(.top, 20)
        .padding(.bottom, 32)
    }
}

/// Card A959d. A card drawn in front, with a token of its own: a card drawn anew (the tab crossed 820 wide, a group
/// was maximized: a new view, a new token) starts the delay, and one that goes clears only its own entry, whatever
/// the order of the new one's appearing and the old one's going.
private struct NeedsYouDrawn<Content: View>: View {
    let model: DashboardModel
    let key: String?
    let card: NeedsYouCard?
    @ViewBuilder let content: (UUID) -> Content
    @State private var token = UUID()

    var body: some View {
        content(token)
            .onAppear { if let key, let card { model.noteNeedsYouShown(key, card: card, token: token) } }
            .onChange(of: card) { _, card in if let key, let card { model.noteNeedsYouShown(key, card: card, token: token) } }
            .onDisappear { if let key { model.forgetNeedsYouShown(key, token: token) } }
    }
}

/// Card A959c, A959d. Tells the model where a card's buttons are (their top left): their place in the scrolled
/// content, plus where the scroll view is in the window. A card that moves, down or sideways (an item joins the
/// list above it, the centred column moves as the tab widens), waits its delay again; the owner's own scroll moves
/// nothing.
private struct NeedsYouPlace: View {
    /// The space of the page's scrolled content.
    static let space = "needs-you-content"

    let model: DashboardModel
    let key: String
    let token: UUID
    @Environment(\.needsYouScroll) private var scroll

    var body: some View {
        GeometryReader { proxy in
            let local = proxy.frame(in: .named(Self.space)).origin
            let place = CGPoint(x: scroll.x + local.x, y: scroll.y + local.y)
            Color.clear
                .onAppear { model.noteNeedsYouPlace(key, place: place, token: token) }
                .onChange(of: place) { _, place in model.noteNeedsYouPlace(key, place: place, token: token) }
        }
    }
}

extension EnvironmentValues {
    /// Card A959d. Where the page's scroll view is in the window: a card's place counts it, not the scroll.
    @Entry var needsYouScroll: CGPoint = .zero
}

/// Card A959d. A scroll view of the page whose content is the space a card's place is read in, and which tells its
/// content where it is in the window.
struct NeedsYouScroll<Content: View>: View {
    /// The space of the scroll view's visible part, its top left at zero (card A959g): a card is in view when its
    /// request box and its buttons are wholly in it.
    static var viewport: String { "needs-you-viewport" }

    /// Card A959e. Its frame in the window changed (not at its first drawing): the page moved as a whole.
    var onMove: () -> Void = {}
    /// Card A959g. The size of its visible part.
    var onViewport: (CGSize) -> Void = { _ in }
    @ViewBuilder let content: Content
    @State private var origin: CGPoint = .zero

    var body: some View {
        ScrollView(.vertical) {
            content
                .coordinateSpace(.named(NeedsYouPlace.space))
                .environment(\.needsYouScroll, origin)
        }
        .coordinateSpace(.named(Self.viewport))
        .background(
            GeometryReader { proxy in
                let frame = proxy.frame(in: .global)
                Color.clear
                    .onAppear {
                        origin = frame.origin
                        onViewport(frame.size)
                    }
                    .onChange(of: frame) { _, frame in
                        origin = frame.origin
                        onViewport(frame.size)
                        onMove()
                    }
            })
    }
}

/// Card A959g. Tells the model where a part of a card (its request box, its buttons) is in the visible part of its
/// scroll view: the card takes a click only while both are wholly in it.
private struct NeedsYouSeen: View {
    let model: DashboardModel
    let key: String
    let token: UUID
    let part: NeedsYouPart

    var body: some View {
        GeometryReader { proxy in
            let frame = proxy.frame(in: .named(NeedsYouScroll<EmptyView>.viewport))
            Color.clear
                .onAppear { model.noteNeedsYouSeen(key, part: part, frame: frame, token: token) }
                .onChange(of: frame) { _, frame in model.noteNeedsYouSeen(key, part: part, frame: frame, token: token) }
        }
    }
}

/// Card A959h. The view that fills the page for `PageCover` (card A964g): watched from its window, what comes over
/// the page or goes (the command bar, a sheet), a click on it, or the window becoming key gives each card its delay
/// anew, so the second click of a double click that ran a row of the bar and closed it never lands on a button.
struct NeedsYouCoverWatch: NSViewRepresentable {
    let model: DashboardModel
    var onRestart: (@MainActor () -> Void)? = nil

    func makeNSView(context: Context) -> NeedsYouCoverView {
        let view = NeedsYouCoverView()
        view.model = model
        view.onRestart = onRestart
        return view
    }

    func updateNSView(_ view: NeedsYouCoverView, context: Context) {
        view.model = model
        view.onRestart = onRestart
    }
}

final class NeedsYouCoverView: NSView {
    weak var model: DashboardModel?
    var onRestart: (@MainActor () -> Void)? = nil

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let model else { return }
        let cover = model.needsYou.cover
        if window == nil {
            cover.stop()
            return
        }
        cover.restart = { [weak model, weak self] in
            model?.restartNeedsYouDelays()
            self?.onRestart?()
        }
        cover.watch(self)
    }

    /// It lies under the page: a click goes to the page.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Card A959g. Why a card's buttons take no click yet ("Ready in a moment.", "Scroll so all of the request
/// shows."), quiet under them.
private struct NeedsYouWait: View {
    @ObservedObject var model: DashboardModel
    let key: String

    var body: some View {
        let note = model.needsYouWaitNote(key)
        // Card A959h: its line stays in the layout, empty once armed, so arming never changes the page's height (a card
        // at the foot of a page scrolled to its end would move, and wait again).
        Text(note ?? " ")
            .font(model.look.ui(12)).foregroundStyle(model.look.muted)
            .opacity(note == nil ? 0 : 1)
            .accessibilityHidden(note == nil)
            .accessibilityIdentifier(NeedsYouID.note("wait"))
            .onAppear { model.noteNeedsYouNoteDrawn(key, note: note) }
            .onChange(of: note) { _, note in model.noteNeedsYouNoteDrawn(key, note: note) }
    }
}

/// Card A959g. In a tab too short to show the request box with its buttons: the way to the chat, in their place.
private struct NeedsYouTooShort: View {
    @ObservedObject var model: DashboardModel
    let item: NeedsYouItem

    var body: some View {
        let look = model.look
        HStack(spacing: 10) {
            NeedsYouButtonView(
                title: "Answer it in the chat", look: look, style: .solid, isOn: true, help: nil, id: NeedsYouID.button("answerInChat")
            ) { model.openChat(item.agent) }
            Text("This tab is too short to show the request with its buttons.")
                .font(look.ui(12.5)).foregroundStyle(look.muted).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }
}

/// "● The agent is stopped on this, for 38 min".
private struct WaitLine: View {
    @ObservedObject var model: DashboardModel
    let item: NeedsYouItem

    var body: some View {
        let look = model.look
        HStack(alignment: .center, spacing: 8) {
            Circle().fill(look.amber).frame(width: 6, height: 6)
            (Text("The agent is stopped on this").foregroundColor(look.strong)
                + Text(model.waited(item).map { ", for \($0)" } ?? "").foregroundColor(look.soft))
                .font(look.ui(12.5))
                .lineLimit(1)
        }
    }
}

/// The workspace of the chat, as a link: a click opens the chat, as the workspaces list does.
private struct WorkspaceLink: View {
    @ObservedObject var model: DashboardModel
    let item: NeedsYouItem
    @State private var hovering = false

    var body: some View {
        let look = model.look
        Button {
            model.openChat(item.agent)
        } label: {
            HStack(spacing: 4) {
                Text(item.agent.name).font(look.ui(14, .medium)).foregroundStyle(look.strong).underline(hovering, color: Color(look.tokens.text, alpha: 0.4))
                    .lineLimit(1).truncationMode(.tail)
                Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(look.soft).opacity(hovering ? 1 : 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Open the chat")
        .accessibilityIdentifier(NeedsYouID.button("open"))
    }
}

/// A quiet button of the page: its word, a wash under the pointer (the web's `Button variant="ghost" size="sm"`).
private struct GhostButton: View {
    let title: String
    let look: DashboardLook
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(look.ui(12.5)).foregroundStyle(look.strong)
                .padding(.horizontal, 8)
                .frame(height: 26)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(hovering ? look.tint : Color.clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityIdentifier(NeedsYouID.button(title == "Later" ? "header.later" : "header.openChat"))
    }
}

// MARK: - A command to allow

/// The web's Permission Request, with the chat card's words and buttons.
private struct PermissionCard: View {
    @ObservedObject var model: DashboardModel
    let item: NeedsYouItem
    let approval: ApprovalRow
    /// Host, chat and request.
    let key: String
    /// The token of the card drawn.
    let token: UUID

    var body: some View {
        let look = model.look
        // The chat card's words: a Codex command shows as "$ script", with its folder on the detail line.
        let summary = ChatBlockViews.shownSummary(approval.summary)
        let preview = Self.preview(approval)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                DashboardAgentMark(id: item.agent.id, look: look, size: DashboardAgentMark.large)
                    .overlay {
                        if model.page == .needsYou, item.commandKeys != nil,
                           model.needsYou.answers[key] == nil, !model.needsYou.tooTall.contains(key) {
                            NeedsYouApprovalKeys(model: model, item: item, token: token)
                                .frame(width: DashboardAgentMark.large, height: DashboardAgentMark.large)
                        }
                    }
                VStack(alignment: .leading, spacing: 0) {
                    (Text(item.agent.name).fontWeight(.medium).foregroundColor(look.strong)
                        + Text(" wants to ").foregroundColor(look.muted)
                        + Text(Self.action(summary)).fontWeight(.medium).foregroundColor(look.strong)
                        + Text(approval.engineQuestion.map { $0.server.isEmpty ? "" : " · \(ChatRows.mark($0.server))" } ?? "").foregroundColor(look.muted))
                        .font(look.ui(14))
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 5) {
                        Image(systemName: summary.boxIsCommand ? "apple.terminal" : "wrench.adjustable").font(.system(size: 11)).foregroundStyle(look.strong)
                        Text(item.project.isEmpty ? "On \(item.hostName)" : "\(item.project), on \(item.hostName)").lineLimit(1).truncationMode(.tail)
                    }
                    .font(look.ui(13))
                    .foregroundStyle(look.muted)
                    .frame(height: 18)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            if !item.said.isEmpty || summary.detail != nil {
                // The agent's own words, and beside them the chat card's detail line.
                VStack(alignment: .leading, spacing: 4) {
                    if !item.said.isEmpty {
                        Text(item.said).font(look.ui(13)).foregroundStyle(look.body).lineSpacing(6)
                    }
                    if let detail = summary.detail {
                        Text(detail).font(look.ui(12.5)).foregroundStyle(look.muted).lineSpacing(4)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 12)
                .overlay(alignment: .leading) { Rectangle().fill(look.line).frame(width: 1) }
                .padding(.top, 12)
                .padding(.leading, 58)
                .padding(.trailing, 16)
            }
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Text("What will happen").font(look.ui(13)).foregroundStyle(look.muted)
                    Text("\(preview.count)")
                        .font(look.ui(11, .medium)).monospacedDigit().foregroundStyle(look.ink)
                        .padding(.horizontal, 4)
                        .frame(minWidth: 18, minHeight: 18)
                        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(look.hairline, lineWidth: 0.5))
                }
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(preview.enumerated()), id: \.offset) { _, row in
                        HStack(alignment: .top, spacing: 12) {
                            // The bullet in the middle of the first line.
                            Circle().fill(look.muted).frame(width: 3.5, height: 3.5).frame(width: 16, height: row.code ? 16 : 18)
                            Text(row.label)
                                .font(row.code ? look.mono(12.5) : look.ui(14))
                                .foregroundStyle(look.strong)
                                .lineSpacing(3)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                            Spacer(minLength: 8)
                            if !row.meta.isEmpty { Text(row.meta).font(look.ui(13)).foregroundStyle(look.muted).lineLimit(1).frame(height: row.code ? 16 : 18) }
                        }
                        .padding(.vertical, 6)
                        .frame(minHeight: 32)
                    }
                }
                .padding(.top, 4)
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 8)
            .overlay(alignment: .top) { Rectangle().fill(look.line).frame(height: 0.5) }
            .background(NeedsYouSeen(model: model, key: key, token: token, part: .request))
            .padding(.top, 16)
            VStack(alignment: .trailing, spacing: 8) {
                ForEach(NeedsYouItem.notes(of: approval), id: \.self) { note in
                    Text(note).font(look.ui(12)).foregroundStyle(look.amber).frame(maxWidth: .infinity, alignment: .leading)
                }
                if let off = item.offReason {
                    Text(off).font(look.ui(12)).foregroundStyle(look.muted).frame(maxWidth: .infinity, alignment: .leading)
                }
                if model.needsYou.tooTall.contains(key) {
                    NeedsYouTooShort(model: model, item: item)
                        .background(NeedsYouSeen(model: model, key: key, token: token, part: .buttons))
                } else {
                    NeedsYouButtons(model: model, item: item, key: key, buttons: NeedsYouItem.buttons(of: approval, offReason: item.offReason), trailing: true)
                        .background(NeedsYouPlace(model: model, key: key, token: token))
                        .background(NeedsYouSeen(model: model, key: key, token: token, part: .buttons))
                    NeedsYouWait(model: model, key: key).frame(maxWidth: .infinity, alignment: .trailing)
                }
                // A refused second click must not push the next answer below the visible area.
                NeedsYouStatus(model: model, key: key)
                if let note = approval.denyNote {
                    Text(note).font(look.ui(12)).foregroundStyle(look.muted).frame(maxWidth: .infinity, alignment: .trailing)
                }
                if case .asks(let rows) = item.kind, rows.count > 1 {
                    Text(rows.count == 2 ? "Then one more question of this chat." : "Then \(NeedsYouWords.word(rows.count - 1).lowercased()) more questions of this chat.")
                        .font(look.ui(12)).foregroundStyle(look.muted).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 16)
            .overlay(alignment: .top) { Rectangle().fill(look.line).frame(height: 0.5) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .needsYouOwnCard(look)
    }

    /// "run a command", "write a file", "use search": the chat card's title, as the web's verb.
    static func action(_ summary: ApprovalSummary) -> String {
        guard let first = summary.title.first else { return "" }
        return first.lowercased() + summary.title.dropFirst()
    }

    /// What will happen, whole: nothing of what the owner allows is cut. A command, with where it runs; a file and
    /// what goes into it; else the input as the host gave it. An input past what the page draws whole shows its
    /// start, and its "allow" is off: it is answered in the chat.
    static func preview(_ approval: ApprovalRow) -> [(label: String, code: Bool, meta: String)] {
        let summary = ChatBlockViews.shownSummary(approval.summary)
        guard let parts = NeedsYouItem.whole(approval) else {
            let lines = summary.box.split(separator: "\n", omittingEmptySubsequences: false)
            let start = lines.prefix(NeedsYouItem.wholeLines / 10).joined(separator: "\n")
            return [(String(start.prefix(NeedsYouItem.wholeCharacters / 10)), true, summary.boxIsCommand ? "Terminal" : ""), ("…", false, "")]
        }
        if summary.boxIsCommand { return [(parts[0], true, "Terminal")] }
        var rows: [(label: String, code: Bool, meta: String)] = [(parts[0], true, parts.count > 1 ? "File" : "")]
        if parts.count > 1, !parts[1].isEmpty { rows.append((parts[1], true, "")) }
        return rows
    }

}

// MARK: - An agent that failed, or whose question the app does not hold

private struct StoppedCard: View {
    @ObservedObject var model: DashboardModel
    let item: NeedsYouItem
    /// The token of the card drawn.
    let token: UUID

    var body: some View {
        let look = model.look
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                DashboardBadge(status: item.agent.status, look: look)
                Text(Self.kind(item)).font(look.ui(13)).foregroundStyle(look.muted).lineLimit(1)
            }
            Text(Self.words(item))
                .font(look.ui(14)).foregroundStyle(look.strong)
                .lineSpacing(5)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .padding(.top, 10)
            if case .failed(_, let notice?, _) = item.kind {
                Text(notice.text)
                    .font(look.ui(13)).foregroundStyle(look.body)
                    .lineSpacing(5)
                    .fixedSize(horizontal: false, vertical: true)
                    .background { if let key = item.frontKey { NeedsYouSeen(model: model, key: key, token: token, part: .request) } }
                    .padding(.top, 10)
                if let off = item.offReason {
                    Text(off).font(look.ui(12)).foregroundStyle(look.muted).padding(.top, 8)
                }
                if let key = item.frontKey {
                    NeedsYouStatus(model: model, key: key).padding(.top, 8)
                    if model.needsYou.tooTall.contains(key) {
                        NeedsYouTooShort(model: model, item: item)
                            .background(NeedsYouSeen(model: model, key: key, token: token, part: .buttons))
                            .padding(.top, 12)
                    } else {
                        NeedsYouButtons(model: model, item: item, key: key, buttons: item.buttons, trailing: false)
                            .background(NeedsYouPlace(model: model, key: key, token: token))
                            .background(NeedsYouSeen(model: model, key: key, token: token, part: .buttons))
                            .padding(.top, 12)
                        NeedsYouWait(model: model, key: key).padding(.top, 6)
                    }
                }
            }
            if item.buttons.isEmpty, item.agent.lastTurn?.eligibleFailure != nil {
                AgentsSetAside(model: model, agent: item.agent)
                    .padding(.top, 12)
            }
            HStack {
                NeedsYouButtonView(
                    title: "Open the chat", look: look, style: item.buttons.isEmpty ? .solid : .soft, isOn: true, help: nil,
                    id: NeedsYouID.button("card.openChat")
                ) { model.openChat(item.agent) }
                Spacer(minLength: 0)
            }
            .padding(.top, 14)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .needsYouOwnCard(look)
    }

    /// The words beside its badge.
    static func kind(_ item: NeedsYouItem) -> String {
        switch item.kind {
        case .failed: "The agent stopped"
        case .limit: "A usage limit"
        case .waits, .asks: "The agent asks"
        }
    }

    /// What the app knows of it, in plain words.
    static func words(_ item: NeedsYouItem) -> String {
        switch item.kind {
        case .failed(let message, _, _):
            guard let message else { return "Its last turn failed, and the app does not know why. Its chat holds the turn." }
            return "Its last turn failed: \(message)"
        case .limit:
            return "It waits for a usage limit to reset. Its chat offers to go on with another account, or to wait."
        case .waits, .asks:
            return "\(item.agent.ask). Its question shows in its chat: open the chat to read it and answer."
        }
    }
}

// MARK: - The buttons

/// The buttons of a card, bound to the item they were drawn for: a click sends only while that chat still offers
/// that very button.
private struct NeedsYouButtons: View {
    @ObservedObject var model: DashboardModel
    let item: NeedsYouItem
    /// The card's key: its buttons wait its delay, and are off while its answer is on its way.
    let key: String
    let buttons: [NeedsYouButton]
    /// At the right, a "deny" first (the web's Permission Request); else at the left, in the chat's order.
    let trailing: Bool

    var body: some View {
        let look = model.look
        let shown = trailing ? buttons.filter { $0.look == .plain } + buttons.filter { $0.look == .soft } + buttons.filter { $0.look == .solid } : buttons
        let ready = model.needsYouArmed(key)
        HStack(spacing: 8) {
            if trailing { Spacer(minLength: 0) }
            ForEach(shown) { button in
                NeedsYouButtonView(
                    title: button.title, look: look, style: button.look, isOn: button.isOn && ready, help: button.isOn ? nil : item.offReason,
                    id: NeedsYouID.button(button.id)
                ) { [item] in model.perform(button.action, for: item) }
            }
            if !trailing { Spacer(minLength: 0) }
        }
    }
}

/// One button: the light pill, a soft one, or a plain word on the card, 30 high (the web's `ui-prqc__btn`).
private struct NeedsYouButtonView: View {
    @Environment(\.needsYouTone) private var tone
    let title: String
    let look: DashboardLook
    let style: NeedsYouButton.Look
    let isOn: Bool
    let help: String?
    let id: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let (fill, ink) = style.colors(look, tone: tone, hover: hovering && isOn)
        Button(action: action) {
            Text(title)
                .font(look.ui(14, .medium))
                .foregroundStyle(ink)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(fill))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(style == .plain ? (hovering && isOn ? look.hairlineStrong : look.hairline) : Color.clear, lineWidth: 0.5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isOn)
        .opacity(isOn ? 1 : Theme.Chat.approvalOffOpacity)
        .onHover { hovering = $0 }
        .help(help ?? "")
        .accessibilityIdentifier(id)
    }
}

/// Under a card: "Sending…" while its answer is on its way, the error of one that failed, or why a click sent
/// nothing.
private struct NeedsYouStatus: View {
    @ObservedObject var model: DashboardModel
    let key: String

    var body: some View {
        let look = model.look
        let answer = model.needsYouAnswer(key)
        VStack(alignment: .leading, spacing: 4) {
            if answer.sending {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("Sending…").font(look.ui(12)).foregroundStyle(look.muted)
                }
                .accessibilityIdentifier(NeedsYouID.button("sending"))
            }
            if let error = answer.error {
                Text("The answer was not sent: \(error)").font(look.ui(12)).foregroundStyle(look.red).fixedSize(horizontal: false, vertical: true)
            }
            if let refusal = model.needsYou.refusal, refusal.key == key {
                Text(refusal.text).font(look.ui(12)).foregroundStyle(look.amber).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
