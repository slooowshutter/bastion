import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias H = PhoneTheme.Home

extension PhoneHomeValues {
    var currentRecordIDs: Set<String> {
        Set(machines.compactMap { machine in
            machine.link == .connected && (syncedRecordIDs?.contains(machine.recordID) ?? (waiting?.stale != true))
                ? machine.recordID : nil
        })
    }

    struct Continuation: Identifiable {
        let row: PhoneDrawerRow
        let chat: PhoneDrawerChat
        let touched: UInt64
        var id: String { row.id }
    }

    func continuations(at now: Date, clocks: [String: PhoneModel.HostClock] = [:]) -> [Continuation] {
        let current = currentRecordIDs
        let end = UInt64(exactly: (now.timeIntervalSince1970 * 1000).rounded(.down)) ?? 0
        var latest: [PhoneGitKey: Continuation] = [:]
        for row in rows where current.contains(row.recordID) && !row.recordID.isEmpty && !row.workspace.id.isEmpty {
            let state = row.workspace.state
            // A working sibling can mask an unopened failure on the workspace dot.
            guard state != .needsYou, state != .failed, row.stage != .merged,
                  !row.chats.contains(where: { $0.displayState == .failed }) else { continue }
            var newest: PhoneDrawerChat?
            var matching: PhoneDrawerChat?
            var touched: UInt64 = 0
            for chat in row.chats where !chat.id.isEmpty {
                guard let activity = row.activityMs(chat, clocks: clocks, through: end) else { continue }
                if chat.activeMs > (newest?.activeMs ?? 0) {
                    newest = chat
                    touched = activity
                }
                if chat.state == state, chat.activeMs > (matching?.activeMs ?? 0) { matching = chat }
            }
            guard let newest else { continue }
            let key = PhoneGitKey(recordID: row.recordID, workspaceID: row.workspace.id)
            guard touched > (latest[key]?.touched ?? 0) else { continue }
            latest[key] = Continuation(row: row, chat: matching ?? newest, touched: touched)
        }
        let sorted = latest.values.sorted {
            $0.touched != $1.touched ? $0.touched > $1.touched : $0.id < $1.id
        }
        return Array(sorted.prefix(H.continueCount))
    }
}

struct PhoneHomeContinue: View {
    let cards: [PhoneHomeValues.Continuation]
    let now: Date
    let shown: Bool
    var replies: PhoneHomeReply?
    let open: @MainActor (PhoneDrawerRow, String?) -> Bool
    @Environment(\.scenePhase) private var phase
    @State private var reply: PhoneDrawerReply.Visit?
    @State private var revision = UUID()
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.phoneDrawerHold) private var holdDrawer
    @GestureState private var touching = false
    @Environment(\.phoneStillPicture) private var still
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var unavailable = false

    var body: some View {
        let targets = previews.mapValues(\.target)
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: H.gap) {
                ForEach(cards) { card in
                    VStack(alignment: .leading, spacing: 0) {
                        Button {
                            clearReply()
                            if !open(card.row, card.chat.id) { unavailable = true }
                        } label: {
                            label(card)
                        }
                        .buttonStyle(PhonePlainStyle())
                        .accessibilityHint("Opens this chat")
                        .accessibilityIdentifier("home.continue.\(card.id).\(card.chat.id)")
                        if let target = targets[card.id] {
                            previewButton(target, card: card)
                            if let reply, reply.target == target {
                                PhoneDrawerReplyLine(visit: reply).padding(.horizontal, H.gap)
                            }
                        }
                    }
                    .frame(width: H.continueWidth, alignment: .leading)
                }
            }
        }
        .scrollIndicators(.hidden)
        // A right swipe here scrolls back to earlier cards. Hold the outer drawer
        // through its own lift, including when a system gesture cancels the scroll.
        .simultaneousGesture(DragGesture(minimumDistance: 0).updating($touching) { _, down, _ in down = true })
        .onChange(of: touching) { _, down in
            if down { holdDrawer?(true) }
            else { Task { @MainActor in holdDrawer?(false) } }
        }
        .onChange(of: targets) {
            revision = UUID()
            if let reply, targets[reply.target.row] != reply.target { self.reply = nil }
        }
        .task(id: reply?.id) { [id = reply?.id] in
            guard let id, reply?.id == id else { return }
            await checkReply()
        }
        .onDisappear {
            clearReply()
            if touching { holdDrawer?(false) }
        }
        .alert("This workspace or chat is no longer available.", isPresented: $unavailable) {
            Button("OK", role: .cancel) {}
        }
    }

    private var previews: [String: PhoneHomeReply.Choice] {
        guard shown, phase == .active, !unavailable, let replies else { return [:] }
        return replies.choices(cards)
    }

    private func clearReply() {
        reply = nil
        revision = UUID()
    }

    private func previewButton(_ target: PhoneDrawerReply.Target, card: PhoneHomeValues.Continuation) -> some View {
        let active = reply?.target == target
        let text = active ? "Hide preview" : "Preview recorded reply"
        return Button { [version = revision] in
            guard version == revision, previews[card.id]?.target == target else { return }
            replies?.interacted()
            clearReply()
            if !active { reply = PhoneDrawerReply.Visit(target: target) }
        } label: {
            Text(verbatim: text).phoneFont(H.detailSize, .medium).foregroundStyle(C.accent)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, H.gap)
                .frame(maxWidth: .infinity, minHeight: PhoneTheme.Metric.tap, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityLabel(Text(verbatim: "\(text), \(card.chat.title), \(card.row.workspace.name)"))
        .accessibilityIdentifier("home.continue.preview.\(card.id).\(card.chat.id)")
    }

    private func checkReply() async {
        guard !Task.isCancelled, let visit = reply, visit.response == nil,
              let choice = previews[visit.target.row], choice.target == visit.target else { return }
        let response = await choice.source.read(visit.target) {
            reply?.id == visit.id && previews[visit.target.row]?.target == visit.target
        }
        guard !Task.isCancelled, reply?.id == visit.id else { return }
        guard let response, previews[visit.target.row]?.target == visit.target else { return clearReply() }
        reply?.response = response
    }

    private func label(_ card: PhoneHomeValues.Continuation) -> some View {
        let space = card.row.displayWorkspace
        let age = PhoneFormat.age(seconds: Int(max(0, now.timeIntervalSince1970 - Double(card.touched) / 1000)))
        let large = size >= .xxLarge
        let header = large ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        let pulse = shown && space.state == .working && !reduceMotion && !still
        return VStack(alignment: .leading, spacing: H.gap) {
            header {
                PhoneProjectBadge(face: card.row.face, size: H.project, state: space.state)
                Text(verbatim: card.chat.title)
                    .phoneFont(H.detailSize).foregroundStyle(C.soft)
                    .lineLimit(large ? nil : 1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(verbatim: age).monospacedDigit().phoneFont(H.detailSize).foregroundStyle(C.soft).fixedSize()
            }
            VStack(alignment: .leading, spacing: PhoneTheme.Workspaces.rowLineGap) {
                Text(verbatim: space.name).phoneFont(H.rowSize, .semibold).foregroundStyle(C.text)
                    .lineLimit(large ? nil : 1)
                let detail = Text(verbatim: space.detail).phoneFont(H.detailSize)
                Group {
                    if large { detail } else { detail.lineLimit(2, reservesSpace: true) }
                }
                .modifier(ContinueDetail(pulse: pulse))
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(H.gap)
        .frame(width: H.continueWidth, alignment: .leading)
        .background(C.surface, in: RoundedRectangle(cornerRadius: H.cardRadius, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(space.name), \(card.chat.title), \(space.machine.name), \(space.state.spoken), \(age), \(space.detail)")
    }
}

private struct ContinueDetail: ViewModifier {
    let pulse: Bool

    func body(content: Content) -> some View {
        if pulse {
            content.phaseAnimator([false, true]) { text, lit in
                text.foregroundStyle(lit ? C.text : C.soft)
            } animation: { _ in .easeInOut(duration: PhoneTheme.Share.spinnerTurn) }
        } else {
            content.foregroundStyle(C.soft)
        }
    }
}
