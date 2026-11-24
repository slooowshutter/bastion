import PitwallKit
import SwiftUI

// Card A1002. The Dashboard's page "Ideas" (CONTRACTS-10.md 7.1): what the
// owner said to the voice agent or typed on his iPhone, as each engine keeps
// it. On the left the ideas, newest first, in the sections of a day, a week,
// a month: each with its title, the first line of its summary or body, its
// date and how it came (by voice, typed). On the right the idea in front,
// whole: its title, its points, the agent's summary, then the talk, turn by
// turn (`read_idea`). The list is read each time the page comes forward and
// on Refresh (`DashboardIdeasData.swift`). Card A1102: an idea said in a talk
// says "From the talk of <date>" beside its transcript, which opens that talk
// on the Talks page (CONTRACTS-11.md 8.2); the Talks page draws its summaries
// and turns with the views of this page. Card A1503 (CONTRACTS-15.md 6): an
// idea sent from the phone's share sheet says "Shared"; a row with photos has
// a photo mark with their count; the idea in front shows its photos under its
// title, as a row of thumbnails that a click opens large in a sheet, then its
// link, which a click opens in the browser; an edited idea says when, in the
// line over its title.

extension DashboardPage {
    static let ideas = DashboardPage(id: .ideas, title: "Ideas") { model in AnyView(DashboardIdeasPage(model: model)) }
}

/// The ids that the tests and the pictures find the parts by.
enum DashboardIdeasID {
    static let page = "dashboard.page.ideas"
    static let list = "ideas-list"
    static let front = "ideas-item"
    static let empty = "ideas-empty"
    static let refresh = "ideas.refresh"
    static let transcript = "ideas.transcript"
    /// Card A1102. "From the talk of <date>".
    static let talk = "ideas.talk"
    /// Card A1503. The photos of the idea in front, each one, its link, "edited <date>", the sheet of a photo.
    static let photos = "ideas.photos"
    static func photo(_ index: Int) -> String { "ideas.photo.\(index)" }
    static let link = "ideas.link"
    static let edited = "ideas.edited"
    static let photoSheet = "ideas.photoSheet"
    static func row(_ key: DashboardRowKey) -> String { "ideas.row.\(key.hostID).\(key.id)" }
}

/// The page's words.
enum DashboardIdeasWords {
    static func count(_ n: Int) -> String { n == 1 ? "1 idea" : "\(n) ideas" }
    static let from = "Said to your voice agent, typed or shared on your iPhone"
    static let emptyTitle = "No ideas yet"
    static let emptyText =
        "Talk to your voice agent on your iPhone, type an idea in its Ideas tab, or share a link or a photo to Bastion from any app. Every idea it saves shows here."
    static let reading = "Reading your ideas…"

    static func source(_ row: DashboardIdeaRow) -> (glyph: String, word: String) {
        row.isVoice ? ("waveform", "Voice") : row.isShared ? ("square.and.arrow.up", "Shared") : ("keyboard", "Typed")
    }

    /// Card A1503. How the idea came, in the line over its title.
    static func came(_ row: DashboardIdeaRow) -> String {
        row.isVoice ? "Said by voice" : row.isShared ? "Shared from the phone" : "Typed on the phone"
    }

    /// Card A1503. "edited 12m ago", "edited yesterday"; nil for an idea never changed.
    @MainActor
    static func edited(_ ms: Int64, in model: DashboardModel) -> String? {
        guard ms > 0 else { return nil }
        let ago = DashboardDates.ago(ms, in: model)
        return "edited \(ago.prefix(1).lowercased())\(ago.dropFirst())"
    }

    /// Card A1503. The photo mark of a row, as VoiceOver says it.
    static func photos(_ n: Int) -> String { n == 1 ? "1 photo" : "\(n) photos" }

    /// Card A1503. A photo whose bytes did not come.
    static let couldNotLoad = "Could not load"

    /// Card A1503. "Photo 2 of 3", then its size when the host gave it.
    static func photoPlace(_ index: Int, of count: Int, _ photo: PWIdeaPhoto?) -> String {
        let place = "Photo \(index + 1) of \(count)"
        guard let photo, photo.width > 0, photo.height > 0 else { return place }
        return "\(place) · \(photo.width) × \(photo.height)"
    }

    /// What the transcript says of an idea that has none.
    static func noTranscript(_ row: DashboardIdeaRow) -> String {
        row.isVoice ? "No transcript was saved with this idea." : row.isShared ? "No transcript: this idea was shared." : "No transcript: this idea was typed."
    }

    /// Card A1102. "From the talk of Thursday 12 November" (its year when not this year): the day the idea was said,
    /// which is a day of its talk.
    @MainActor
    static func fromTalk(_ ms: Int64, in model: DashboardModel) -> String {
        let date = DashboardDates.date(ms)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = model.timeZone
        let style = Date.FormatStyle(locale: Locale(identifier: "en_GB"), timeZone: model.timeZone).weekday(.wide).day().month(.wide)
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: model.now)
        return "From the talk of \(date.formatted(sameYear ? style : style.year()))"
    }
}

struct DashboardIdeasPage: View {
    @ObservedObject var model: DashboardModel

    var body: some View {
        Group {
            if DashboardCommands.of(model) != nil {
                DashboardIdeasBody(model: model, ideas: DashboardIdeas.of(model))
            } else {
                // No app yet, and not the fixture: nothing made up (card A974).
                DashboardNotConnected(look: model.look)
            }
        }
        .accessibilityIdentifier(DashboardIdeasID.page)
    }
}

private struct DashboardIdeasBody: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var ideas: DashboardIdeas
    /// Card A1503. The page's size: a photo opens as large as the window lets it.
    @State private var room = CGSize(width: 1280, height: 800)

    var body: some View {
        let look = model.look
        let rows = ideas.rows
        let front = ideas.front
        DashboardTwoPanes(look: look, isEmpty: rows.isEmpty) {
            IdeasTop(model: model, ideas: ideas, count: rows.count)
        } list: {
            IdeasList(model: model, ideas: ideas, rows: rows, front: front?.id)
        } front: {
            if let front {
                IdeaFront(model: model, ideas: ideas, row: front, room: room)
                    .id(front.id)
                    .accessibilityIdentifier(DashboardIdeasID.front)
            }
        } empty: {
            IdeasEmpty(model: model, ideas: ideas)
        }
        .background(
            GeometryReader { proxy in
                Color.clear
                    .onAppear { room = proxy.size }
                    .onChange(of: proxy.size) { _, size in room = size }
            })
        // Read each time the page comes forward: shown, its tab in front again, the app there at last.
        .onAppear { ideas.refresh() }
        .onChange(of: model.forward) { _, _ in ideas.refresh() }
        .onChange(of: model.appGeneration) { _, _ in ideas.refresh() }
    }
}

// MARK: - The bar

private struct IdeasTop: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var ideas: DashboardIdeas
    let count: Int

    var body: some View {
        let look = model.look
        HStack(spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    headline(look)
                    Text(DashboardIdeasWords.from).font(look.ui(DashboardMetrics.smallFont)).foregroundStyle(look.soft).lineLimit(1)
                }
                headline(look)
            }
            Spacer(minLength: 12)
            DashboardRefreshButton(look: look, isLoading: ideas.lists.isLoading, id: DashboardIdeasID.refresh) { ideas.refresh(again: true) }
        }
        .frame(minHeight: 32)
    }

    private func headline(_ look: DashboardLook) -> some View {
        let words = !ideas.lists.asked || (count == 0 && ideas.lists.isLoading) ? DashboardIdeasWords.reading
            : count == 0 ? DashboardIdeasWords.emptyTitle : DashboardIdeasWords.count(count)
        return Text(words).font(look.ui(DashboardMetrics.titleFont - 1, .medium)).foregroundStyle(look.strong).fixedSize()
    }
}

// MARK: - The list

private struct IdeasList: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var ideas: DashboardIdeas
    let rows: [DashboardIdeaRow]
    let front: DashboardRowKey?

    var body: some View {
        let look = model.look
        let notes = ideas.lists.notes("ideas")
        let sections = DashboardIdeas.sections(rows, now: model.now, timeZone: model.timeZone)
        ScrollViewReader { proxy in
            VStack(alignment: .leading, spacing: 0) {
                if !notes.isEmpty {
                    DashboardHostNotes(notes: notes, look: look).padding(.horizontal, 10).padding(.top, 10).padding(.bottom, 2)
                }
                ForEach(Array(sections.enumerated()), id: \.element.id) { index, section in
                    DashboardListHead(title: section.title, count: nil, look: look).padding(.top, index == 0 ? 2 : 8)
                    ForEach(section.rows) { row in
                        IdeaRowView(model: model, ideas: ideas, row: row, isOn: row.id == front).id(row.id)
                    }
                }
            }
            .padding(.horizontal, 6)
            .padding(.top, 6)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            // Card A1102. An idea opened from its talk: its row in sight, once the list holds it.
            .onAppear { reveal(proxy) }
            .onChange(of: ideas.reveal) { _, _ in reveal(proxy) }
            .onChange(of: rows.map(\.id)) { _, _ in reveal(proxy) }
        }
        .accessibilityIdentifier(DashboardIdeasID.list)
    }

    private func reveal(_ proxy: ScrollViewProxy) {
        guard let key = ideas.reveal, rows.contains(where: { $0.id == key }) else { return }
        proxy.scrollTo(key, anchor: .center)
        ideas.reveal = nil
    }
}

/// One idea: its title and its date; under them the first line of its summary or body, and how it came.
private struct IdeaRowView: View {
    @ObservedObject var model: DashboardModel
    let ideas: DashboardIdeas
    let row: DashboardIdeaRow
    let isOn: Bool
    @State private var hovering = false

    var body: some View {
        let look = model.look
        let source = DashboardIdeasWords.source(row)
        Button {
            ideas.pick(row.id)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(row.title)
                        .font(look.ui(13, .medium)).foregroundStyle(look.strong)
                        .lineLimit(2).lineSpacing(1.5)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Text(DashboardDates.short(row.idea.createdMs, in: model))
                        .font(look.ui(12)).monospacedDigit().foregroundStyle(look.soft).fixedSize()
                }
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(row.firstLine.isEmpty ? " " : row.firstLine)
                        .font(look.ui(12.5)).foregroundStyle(look.soft).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 8)
                    HStack(spacing: 10) {
                        // Card A1503. The photos it holds, counted.
                        if !row.idea.photos.isEmpty {
                            HStack(spacing: 3) {
                                Image(systemName: "photo").font(.system(size: 10, weight: .medium))
                                Text("\(row.idea.photos.count)").font(look.ui(11.5)).monospacedDigit()
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(DashboardIdeasWords.photos(row.idea.photos.count))
                        }
                        HStack(spacing: 4) {
                            Image(systemName: source.glyph).font(.system(size: 9.5, weight: .semibold))
                            Text(source.word).font(look.ui(11.5))
                        }
                    }
                    .foregroundStyle(look.muted)
                    .fixedSize()
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .dashboardRow(look, isOn: isOn, hovering: hovering)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityIdentifier(DashboardIdeasID.row(row.id))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

// MARK: - The idea in front

private struct IdeaFront: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var ideas: DashboardIdeas
    let row: DashboardIdeaRow
    /// Card A1503. The page's size, for the sheet of a photo.
    let room: CGSize
    /// Card A1503. The photo open in its sheet.
    @State private var opened: DashboardIdeaPhotoPick?

    var body: some View {
        let look = model.look
        // The whole idea once read, unless the list holds a later edit; the list's until then (the same words,
        // without the talk).
        let whole = ideas.current(row)
        let idea = ideas.shown(row)
        let source = DashboardIdeasWords.source(row)
        let body = whole?.body ?? ChatRows.mark(row.idea.body.trimmingCharacters(in: .whitespacesAndNewlines))
        let summary = whole?.summary ?? ChatRows.mark(row.idea.summary.trimmingCharacters(in: .whitespacesAndNewlines))
        let photos = ideas.photoKeys(of: row)
        let link = DashboardIdeaLink(idea.url)
        DashboardFrontColumn {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Image(systemName: source.glyph).font(.system(size: 11, weight: .semibold))
                    Text("\(DashboardIdeasWords.came(row)), \(DashboardDates.long(row.idea.createdMs, in: model))")
                        .lineLimit(1).truncationMode(.tail)
                    // Card A1503. When the owner last changed it on the phone.
                    if let edited = DashboardIdeasWords.edited(idea.editedMs, in: model) {
                        Text("·").foregroundStyle(look.faint)
                        Text(edited)
                            .lineLimit(1).fixedSize().layoutPriority(1)
                            .help("Edited \(DashboardDates.long(idea.editedMs, in: model))")
                            .accessibilityIdentifier(DashboardIdeasID.edited)
                    }
                }
                .font(look.ui(12.5))
                .foregroundStyle(look.soft)
                Text(DashboardIdeaRow(id: row.id, idea: idea).title)
                    .font(look.ui(18, .medium)).foregroundStyle(look.strong)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .padding(.top, 8)
                // Card A1503. Its photos under its title, then its link.
                if !photos.isEmpty {
                    DashboardIdeaPhotoRow(look: look, keys: photos, states: ideas.photos) { opened = DashboardIdeaPhotoPick(index: $0) }
                        .padding(.top, 16)
                }
                if let link {
                    IdeaLinkRow(link: link, look: look).padding(.top, photos.isEmpty ? 16 : 12)
                }
                if !body.isEmpty {
                    IdeaText(text: body, look: look).padding(.top, photos.isEmpty && link == nil ? 14 : 20)
                }
                if !summary.isEmpty {
                    DashboardFrontSection(title: "Summary", look: look) {
                        DashboardSummaryText(text: summary, look: look)
                    }
                    .padding(.top, 24)
                }
                DashboardFrontSection(title: "Transcript", count: whole.map { $0.turns.isEmpty ? nil : "\($0.turns.count) turns" } ?? nil, look: look) {
                    IdeaTranscript(model: model, ideas: ideas, row: row, whole: whole)
                } accessory: {
                    // Card A1102. Its transcript is the whole talk (CONTRACTS-11.md 2.2): the talk itself is one click away.
                    if row.talk != nil {
                        DashboardGhostButton(
                            title: DashboardIdeasWords.fromTalk(row.idea.createdMs, in: model), glyph: "arrow.up.right", look: look, id: DashboardIdeasID.talk
                        ) { ideas.openTalk(of: row) }
                        .help("Open this talk on the Talks page")
                    }
                }
                .padding(.top, 24)
            }
        }
        .onAppear { ideas.frontShown(row.id) }
        .onChange(of: row.id) { _, key in ideas.frontShown(key) }
        // Card A1503. A refresh brought a later edit: the idea is read again, and its new photos.
        .onChange(of: row.idea.editedMs) { _, _ in ideas.frontShown(row.id) }
        .sheet(item: $opened) { pick in
            DashboardIdeaPhotoSheet(
                ideas: ideas, look: look, title: DashboardIdeaRow(id: row.id, idea: idea).title, photos: idea.photos, keys: photos, room: room,
                index: pick.index)
        }
    }
}

/// Card A1503. The link of the idea in front: its site, its path in grey, and an arrow. A click opens it in the
/// browser.
private struct IdeaLinkRow: View {
    let link: DashboardIdeaLink
    let look: DashboardLook
    @Environment(\.openURL) private var openURL
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: look.innerRadius, style: .continuous)
        Button {
            openURL(link.url)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "link")
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(look.body)
                    .frame(width: 26, height: 26)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(look.wash))
                HStack(spacing: 6) {
                    Text(link.site).font(look.ui(13, .medium)).foregroundStyle(look.strong).fixedSize()
                    if !link.path.isEmpty {
                        Text(link.path).font(look.ui(12.5)).foregroundStyle(look.soft).truncationMode(.middle)
                    }
                }
                .lineLimit(1)
                Spacer(minLength: 8)
                Image(systemName: "arrow.up.right").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(hovering ? look.body : look.muted)
            }
            .padding(.leading, 7)
            .padding(.trailing, 12)
            .frame(height: 40)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(hovering ? look.tint : Color.clear))
            .overlay(shape.strokeBorder(hovering ? look.hairlineStrong : look.hairline, lineWidth: 0.5))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Open \(link.url.absoluteString) in your browser")
        .accessibilityLabel("Open \(link.site) in your browser")
        .accessibilityIdentifier(DashboardIdeasID.link)
    }
}

/// A section of the item in front (an idea, a talk): its title, quiet, with its count and, at its right, an action;
/// then what it holds.
struct DashboardFrontSection<Content: View, Accessory: View>: View {
    let title: String
    var count: String?
    let look: DashboardLook
    @ViewBuilder var content: () -> Content
    @ViewBuilder var accessory: () -> Accessory

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // The action at the right of the title while the row holds both; else under it.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 6) {
                    head
                    Spacer(minLength: 12)
                    accessory().fixedSize()
                }
                VStack(alignment: .leading, spacing: 8) {
                    head
                    accessory()
                }
            }
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var head: some View {
        HStack(spacing: 6) {
            Text(title).font(look.ui(12.5, .medium)).foregroundStyle(look.soft)
            if let count { Text(count).font(look.ui(12)).foregroundStyle(look.muted) }
        }
    }
}

extension DashboardFrontSection where Accessory == EmptyView {
    init(title: String, count: String? = nil, look: DashboardLook, @ViewBuilder content: @escaping () -> Content) {
        self.init(title: title, count: count, look: look, content: content, accessory: { EmptyView() })
    }
}

/// The agent's summary: quiet words beside a rule.
struct DashboardSummaryText: View {
    let text: String
    let look: DashboardLook

    var body: some View {
        Text(text)
            .font(look.ui(13)).foregroundStyle(look.body)
            .lineSpacing(5)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
            .padding(.leading, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .leading) { Rectangle().fill(look.line).frame(width: 1) }
    }
}

/// One turn of a talk: "You" or "Agent" in a column of their own, then what was said.
struct DashboardTurnView: View {
    let speaker: DashboardTranscriptTurn.Speaker?
    let text: String
    let look: DashboardLook

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: DashboardTurnMetrics.gap) {
            Text(speaker == .owner ? "You" : speaker == .agent ? "Agent" : "")
                .font(look.ui(12.5, .medium))
                .foregroundStyle(speaker == .owner ? look.strong : look.soft)
                .frame(width: DashboardTurnMetrics.speaker, alignment: .leading)
            Text(text)
                .font(look.ui(13)).foregroundStyle(speaker == .owner ? look.ink : look.body)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

enum DashboardTurnMetrics {
    /// The column of "You" and "Agent", and the gap after it: what a turn's words, and a card among them, start after.
    static let speaker: CGFloat = 44
    static let gap: CGFloat = 12
    static var indent: CGFloat { speaker + gap }
}

/// The owner's points: a line that starts as an item of a list ("- ", "• ", "* ") is drawn as one.
private struct IdeaText: View {
    let text: String
    let look: DashboardLook

    var body: some View {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: true).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                let item = ["- ", "• ", "* "].first { line.hasPrefix($0) }
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    if item != nil {
                        Circle().fill(look.muted).frame(width: 4, height: 4).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 4 }
                    }
                    Text(item.map { String(line.dropFirst($0.count)) } ?? line)
                        .font(look.ui(13.5)).foregroundStyle(look.ink)
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }
        }
    }
}

/// The talk, turn by turn ("You", "Agent"), once `read_idea` gave it; else what keeps it from showing.
private struct IdeaTranscript: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var ideas: DashboardIdeas
    let row: DashboardIdeaRow
    let whole: DashboardIdeaWhole?

    var body: some View {
        let look = model.look
        Group {
            if let whole {
                if whole.turns.isEmpty {
                    Text(DashboardIdeasWords.noTranscript(row))
                        .font(look.ui(13)).foregroundStyle(look.soft)
                } else {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(whole.turns) { turn in
                            DashboardTurnView(speaker: turn.speaker, text: turn.text, look: look)
                        }
                    }
                }
            } else if let error = ideas.readError, error.key == row.id {
                VStack(alignment: .leading, spacing: 10) {
                    Text("The transcript could not be read: \(PairSheetModel.shown(error.text))")
                        .font(look.ui(12.5)).foregroundStyle(look.red).fixedSize(horizontal: false, vertical: true)
                    DashboardGhostButton(title: "Try again", look: look, id: "ideas.readAgain") { ideas.read(row.id, again: true) }
                }
            } else {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.mini)
                    Text("Reading the transcript…").font(look.ui(12.5)).foregroundStyle(look.soft)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier(DashboardIdeasID.transcript)
    }
}

// MARK: - Nothing to list

private struct IdeasEmpty: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var ideas: DashboardIdeas

    var body: some View {
        let look = model.look
        let loading = !ideas.lists.asked || ideas.lists.isLoading
        let notes = ideas.lists.notes("ideas")
        DashboardPaneEmpty(
            look: look, glyph: "lightbulb", title: loading ? DashboardIdeasWords.reading : DashboardIdeasWords.emptyTitle,
            text: loading ? "Each connected Mac is asked for the ideas it keeps." : DashboardIdeasWords.emptyText, isLoading: loading
        ) {
            if !notes.isEmpty && !loading {
                DashboardHostNotes(notes: notes, look: look).frame(maxWidth: DashboardMetrics.emptyText).padding(.top, 18)
            }
        }
        .accessibilityIdentifier(DashboardIdeasID.empty)
    }
}
