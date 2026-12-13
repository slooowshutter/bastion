import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias D = PhoneTheme.Drawer
private typealias I = PhoneTheme.Ideas

/// Kept by the root while a different panel covers Ideas. The pending file
/// belongs to the phone, so notes waiting before a pairing change must not
/// appear in the new Mac's preview.
@MainActor @Observable final class PhoneRailIdeaDraft {
    struct Owner: Hashable {
        let record: String
        let host: String
        let device: String
    }

    private(set) var owner: Owner?
    private(set) var text = ""
    private(set) var receipt: PhoneDrawerSearchIdea.Receipt?
    private(set) var error: String?
    private(set) var earlier = Set<String>()

    func ownerChanged(pending: [PhoneIdea]) {
        earlier = Set(pending.map(\.ideaID))
        owner = nil
        text = ""
        receipt = nil
        error = nil
    }

    func edit(_ text: String, on owner: Owner) {
        self.owner = owner
        self.text = text
        receipt = nil
        error = nil
    }

    fileprivate func submit(on owner: Owner, source: PhoneDrawerSearchIdea) {
        guard self.owner == owner, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        do {
            receipt = try source.saveTyped(text, excluding: earlier)
            text = ""
        } catch {
            self.error = String(describing: error)
        }
    }
}

struct PhoneRailIdeas: View {
    let source: PhoneDrawerSearchIdea
    let draft: PhoneRailIdeaDraft
    let host: @MainActor () -> PhoneHost?
    let active: @MainActor () -> Bool
    let canTalk: @MainActor () -> Bool
    let talk: @MainActor () -> Void
    let back: @MainActor () -> Void
    let page: @MainActor (IdeasPage) -> Void
    let open: @MainActor (PhoneDrawerResult) -> Void

    /// Captured with the rendered controls, then checked on each action.
    struct Target: Equatable {
        let owner: PhoneRailIdeaDraft.Owner
        let account: Int
        let online: Bool
    }

    var target: Target? {
        guard active(), let first = host(), let record = source.owner, source.version == source.store.x.hostVersion,
              !first.id.isEmpty, first.id == record.recordID, !first.record.deviceID.isEmpty,
              let id = record.hostID, !id.isEmpty, first.record.firstHostID == id, first.host.epoch == record.epoch
        else { return nil }
        switch first.state {
        case .ready:
            guard !first.catchingUp, first.row == nil, source.state(nil) == .ready else { return nil }
        case .connecting, .handshaking, .disconnected:
            guard !record.current, !source.store.hostReady,
                  first.row == nil || first.row == .unreachable || first.row == .noTailnet else { return nil }
        default: return nil
        }
        return Target(owner: .init(record: first.id, host: id, device: first.record.deviceID),
                      account: source.store.x.buildVersion, online: first.state == .ready)
    }

    func edit(_ value: String, at shown: Target) {
        guard target == shown else { return }
        draft.edit(value, on: shown.owner)
    }

    func submit(at shown: Target) {
        guard !Task.isCancelled, target == shown else { return }
        draft.submit(on: shown.owner, source: source)
    }

    func startTalk(at shown: Target) {
        guard !Task.isCancelled, shown.online, target == shown, canTalk() else { return }
        talk()
    }

    func show(_ destination: IdeasPage, at shown: Target) {
        guard !Task.isCancelled, target == shown, destination != .asks || !source.store.x.olderHost else { return }
        page(destination)
    }

    func show(_ row: IdeaRow, at shown: Target) {
        guard !Task.isCancelled, target == shown,
              !draft.earlier.contains(row.id) || !source.store.isPending(row.id) else { return }
        let result = PhoneDrawerResult(item: .idea(row), owner: source.version)
        guard result.route(in: source.store) != nil else { return }
        open(result)
    }

    struct Preview {
        let summary: String
        let total: Int?
        let talks: Int?
        let asks: Int?
        let rows: [IdeaRow]
        let current: Bool
    }

    func preview(at shown: Target) -> Preview {
        let store = source.store
        let x = store.x
        let pending = Set(store.pending.map(\.ideaID))
        let all = store.all.filter { !pending.contains($0.ideaID) || !draft.earlier.contains($0.ideaID) }
        let waiting = pending.subtracting(draft.earlier).count
        let ready = shown.online && store.list == .loaded
        let posts: Int?
        if !shown.online || x.olderHost || x.list != .loaded || x.syncing || x.listing {
            posts = nil
        } else if x.reportsAccount, let account = x.account {
            posts = Int(account.postCount)
        } else {
            posts = !x.filter.isOn && !x.more && x.account == nil ? x.posts.count : nil
        }
        var summary = ready ? (all.count == 1 ? "1 idea" : "\(all.count) ideas") : IdeasValues.notUpToDate
        if let posts { summary += posts == 1 ? " · 1 post" : " · \(posts) posts" }
        if waiting > 0 { summary += " · \(waiting) not sent yet" }
        // d4-rail's Recent section shows at most five entries.
        let rows = IdeasScreen.sections(Array(all.prefix(5)), pending: pending, now: Date()).flatMap(\.rows)
        return Preview(
            summary: summary, total: ready ? posts.map { $0 + all.count } : nil,
            talks: shown.online && store.talksList == .loaded ? store.talks.count : nil,
            asks: shown.online && !x.olderHost && x.asksList == .loaded ? x.asks.count : nil,
            rows: rows, current: ready)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: D.rowInset) {
                Button(action: back) {
                    Image(systemName: "chevron.left")
                        .frame(width: PhoneTheme.Metric.tap, height: PhoneTheme.Metric.tap)
                        .contentShape(Rectangle())
                }
                .foregroundStyle(C.soft)
                .accessibilityLabel("Back to project rail")
                .accessibilityIdentifier("rail.back")
                .keyboardShortcut(.cancelAction)
                Text("Ideas")
                    .phoneFont(D.nameSize, .semibold)
                    .foregroundStyle(C.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: D.rowInset) {
                    if let shown = target {
                        let list = preview(at: shown)
                        note(list.summary).accessibilityIdentifier("rail.ideas.summary")
                        capture(shown)
                        VStack(spacing: 0) {
                            link(.ideas, "All ideas and posts", "lightbulb", list.total, shown)
                            link(.talks, "Talks", "waveform", list.talks, shown)
                            link(.asks, "Asks", "hammer", list.asks, shown)
                        }
                        Text("Recent")
                            .phoneFont(D.sectionSize, .semibold)
                            .foregroundStyle(C.soft)
                            .accessibilityAddTraits(.isHeader)
                        if list.rows.isEmpty {
                            note(list.current ? "No ideas yet" : "Ideas unavailable")
                        } else {
                            ForEach(list.rows) { row in recent(row, shown) }
                        }
                    } else {
                        note("Reconnect to your Mac to use Ideas.")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, D.placeGap)
                .padding(.bottom, D.sectionTop)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityAction(.escape, back)
    }

    @ViewBuilder private func capture(_ shown: Target) -> some View {
        let ready = shown.online && canTalk()
        Button { startTalk(at: shown) } label: {
            Label("Talk", systemImage: "waveform")
                .phoneFont(I.talkSize, .semibold)
                .foregroundStyle(ready ? C.sandInk : C.soft)
                .frame(maxWidth: .infinity, minHeight: I.fieldHeight)
                .background(C.sand, in: RoundedRectangle(cornerRadius: I.talkRadius))
                .contentShape(Rectangle())
        }
        .disabled(!ready)
        .accessibilityIdentifier("rail.ideas.talk")
        let text = Binding(get: { draft.owner == shown.owner ? draft.text : "" }, set: { edit($0, at: shown) })
        let empty = text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        HStack(spacing: 0) {
            TextField("Type an idea", text: text)
                .textFieldStyle(.plain)
                .phoneFont(D.nameSize)
                .foregroundStyle(C.text)
                .padding(.leading, D.placeGap)
                .submitLabel(.send)
                .onSubmit { submit(at: shown) }
                .accessibilityIdentifier("rail.ideas.field")
                .id(shown.owner)
            Button { submit(at: shown) } label: {
                Image(systemName: "arrow.up")
                    .phoneFont(I.saveIcon, .semibold)
                    .foregroundStyle(.white)
                    .frame(width: I.saveButton, height: I.saveButton)
                    .background(empty ? C.faint : C.accent, in: Circle())
                    .frame(width: PhoneTheme.Metric.tap, height: PhoneTheme.Metric.tap)
                    .contentShape(Rectangle())
            }
            .disabled(empty)
            .accessibilityLabel("Send idea")
            .accessibilityIdentifier("rail.ideas.send")
        }
        .background(C.surface, in: RoundedRectangle(cornerRadius: I.fieldRadius))
        .overlay(RoundedRectangle(cornerRadius: I.fieldRadius).stroke(C.lineStrong, lineWidth: PhoneTheme.Metric.hairline))
        if draft.owner == shown.owner, let error = draft.error {
            note(error)
        } else if draft.owner == shown.owner, let receipt = draft.receipt {
            switch source.state(receipt) {
            case .queued: note("Queued on this iPhone. Waiting for your Mac.")
            case .saved: note("Saved to Ideas")
            case .failed(let reason): note(reason)
            case .ready: EmptyView()
            }
        } else if !shown.online {
            note("New ideas will wait on this iPhone for your Mac.")
        }
    }

    private func link(_ destination: IdeasPage, _ title: String, _ symbol: String, _ count: Int?, _ shown: Target) -> some View {
        let count = count.map(String.init) ?? "Unavailable"
        return Button { show(destination, at: shown) } label: {
            HStack(spacing: D.rowInset) {
                Image(systemName: symbol).foregroundStyle(C.soft)
                Text(verbatim: title).phoneFont(D.nameSize).foregroundStyle(C.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                note(count).monospacedDigit()
            }
            .multilineTextAlignment(.leading)
            .frame(minHeight: D.placeHeight)
            .contentShape(Rectangle())
        }
        .disabled(destination == .asks && source.store.x.olderHost)
        .accessibilityLabel(Text(verbatim: "\(title), \(count)"))
        .accessibilityIdentifier("rail.ideas.\(destination.rawValue)")
    }

    private func recent(_ row: IdeaRow, _ shown: Target) -> some View {
        let line = row.pending ? IdeaRowView.pendingText : (row.line.isEmpty ? row.source : row.line)
        return Button { show(row, at: shown) } label: {
            HStack(alignment: .top, spacing: D.rowInset) {
                Image(systemName: row.source == "Voice" ? "waveform" : "lightbulb")
                    .phoneFont(D.detailSize)
                    .foregroundStyle(C.accent)
                    .frame(width: D.project, height: D.project)
                    .background(C.sand, in: Circle())
                VStack(alignment: .leading, spacing: D.sectionBottom) {
                    Text(verbatim: row.title).phoneFont(D.nameSize, .medium).foregroundStyle(C.text)
                    Text(verbatim: line).phoneFont(D.noteSize).foregroundStyle(row.pending ? C.accent : C.soft)
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                note(row.age)
            }
            .frame(minHeight: D.placeHeight)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(verbatim: "\(row.title), \(line), \(row.age)"))
        .accessibilityHint("Open idea")
        .accessibilityIdentifier("rail.ideas.recent.\(row.id)")
    }

    private func note(_ text: String) -> some View {
        Text(verbatim: text)
            .phoneFont(D.detailSize)
            .foregroundStyle(C.soft)
            .fixedSize(horizontal: false, vertical: true)
    }
}
