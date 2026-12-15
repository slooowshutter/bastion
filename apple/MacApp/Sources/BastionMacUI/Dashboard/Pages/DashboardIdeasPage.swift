import BastionKit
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
// Card A1802 (CONTRACTS-18.md 6.2 and 6.3): the posts bookmarked on X are in
// the same list, newest first, each with its badge (the author's photo with
// X's mark; a bulb for an idea), under a filter (All, Ideas, X, a folder of
// X) and a search. A post in front is drawn as X draws it (`X/`). The page
// syncs X when it comes forward, when the app does, and on Refresh, and
// says in one line what the sync brought. Build it, on a post or an idea,
// starts an agent on it in a new workspace.
// Card A1804 (CONTRACTS-18.md 11.4): beside the folder menu, Unread with its
// count and a Category menu; a post's row has the dot of a post not read
// and its category, and the post in front its marks (`X/DashboardXMarks.swift`).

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
    /// Newest first, or oldest first.
    static let order = "ideas.order"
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
    /// Card A1802. The list of one kind, empty; a search that finds nothing.
    static let emptyAllTitle = "No ideas or posts yet"
    static let emptyAllText =
        "Talk to your voice agent, type or share an idea on your iPhone, or bookmark a post on X. Every idea and bookmark shows here."
    static let emptyPostsTitle = "No posts from X yet"
    static let emptyPostsText = "Bookmark a post on X: it shows here at the next sync, with its photos and videos."
    static let emptyFolderText = "No post of this folder is on your Macs yet."
    static func noMatch(_ words: String) -> String { "Nothing matches “\(words)”" }
    static let noMatchText = "The search looks in the title and text of each idea, and in the text, name and @username of each post."
    static let searchPrompt = "Search ideas and posts"
    static let allFolders = "All folders"
    static func order(oldestFirst: Bool) -> String { oldestFirst ? "Oldest first" : "Newest first" }

    /// Card A1802. A post's text in a row: its lines, with no empty one between them.
    static func plain(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: "\n")
    }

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
    static func photoPlace(_ index: Int, of count: Int, _ photo: BNIdeaPhoto?) -> String {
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
                DashboardIdeasBody(
                    model: model, ideas: DashboardIdeas.of(model), x: DashboardX.of(model), media: DashboardXMedia.of(model), asks: DashboardAsks.of(model))
            } else {
                // No app yet, and not the fixture: nothing made up (card A974).
                DashboardNotConnected(look: model.look)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(DashboardIdeasID.page)
    }
}

private struct DashboardIdeasBody: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var ideas: DashboardIdeas
    @ObservedObject var x: DashboardX
    @ObservedObject var media: DashboardXMedia
    @ObservedObject var asks: DashboardAsks
    /// Card A1503. The page's size: a photo opens as large as the window lets it.
    @State private var room = CGSize(width: 1280, height: 800)

    var body: some View {
        let look = model.look
        let items = ideas.items
        let front = ideas.frontItem
        DashboardTwoPanes(look: look, isEmpty: items.isEmpty) {
            IdeasTop(model: model, ideas: ideas, x: x) { refresh(again: true) }
        } list: {
            IdeasList(model: model, ideas: ideas, x: x, media: media, items: items, front: front?.id)
        } front: {
            switch front {
            case .idea(let row)?:
                IdeaFront(model: model, ideas: ideas, asks: asks, row: row, room: room)
                    .id(front?.id)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier(DashboardIdeasID.front)
            case .post(let row)?:
                DashboardXFront(model: model, ideas: ideas, x: x, media: media, asks: asks, row: row, room: room)
                    .id(front?.id)
            case nil:
                EmptyView()
            }
        } empty: {
            IdeasEmpty(model: model, ideas: ideas, x: x)
        }
        .disabled(ideas.deletePrompt != nil)
        .allowsHitTesting(ideas.deletePrompt == nil)
        .accessibilityHidden(ideas.deletePrompt != nil)
        .overlay {
            if let prompt = ideas.deletePrompt {
                DashboardIdeaDeleteDialog(ideas: ideas, prompt: prompt, look: look).id(prompt.id)
            }
        }
        .background(
            GeometryReader { proxy in
                Color.clear
                    .onAppear { room = proxy.size }
                    .onChange(of: proxy.size) { _, size in room = size }
            })
        // Read each time the page comes forward: shown, its tab in front again, the app there at last, the app in
        // front again (card A1802: X is synced then).
        .background(DashboardAppForward { refresh() })
        .onAppear { refresh() }
        .onChange(of: model.forward) { _, _ in refresh() }
        .onChange(of: model.appGeneration) { _, _ in refresh() }
        .sheet(item: Binding(get: { ideas.newIdea }, set: { value in
            if value == nil, let draft = ideas.newIdea { ideas.cancelNewIdea(draft) }
        })) { draft in
            DashboardNewIdeaSheet(model: model, ideas: ideas, draft: draft)
        }
    }

    /// Refresh (`again`) also asks again for the pictures that could not be read.
    private func refresh(again: Bool = false) {
        ideas.refresh(again: again)
        x.refresh(again: again)
        if again { media.forgetFailed() }
    }
}

/// Card A1802. Calls `forward` each time the app comes to the front while this view is in a window that shows.
private struct DashboardAppForward: NSViewRepresentable {
    let forward: @MainActor () -> Void

    final class Watch: NSView {
        var forward: @MainActor () -> Void = {}
        private var token: NSObjectProtocol?

        /// Watched while the view is in a window: a view taken out of its window stops watching.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let token { NotificationCenter.default.removeObserver(token) }
            token = nil
            guard window != nil else { return }
            token = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.window?.isVisible == true else { return }
                    self.forward()
                }
            }
        }
    }

    func makeNSView(context: Context) -> Watch {
        let view = Watch()
        view.forward = forward
        return view
    }

    func updateNSView(_ view: Watch, context: Context) {
        view.forward = forward
    }
}

// MARK: - The bar

private struct IdeasTop: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var ideas: DashboardIdeas
    @ObservedObject var x: DashboardX
    let refresh: () -> Void

    var body: some View {
        let look = model.look
        let actions = HStack(spacing: 10) {
            Button { ideas.beginNewIdea() } label: {
                Label("New idea", systemImage: "plus")
                    .font(look.ui(DashboardMetrics.bodyFont, .medium))
            }
            .buttonStyle(.bordered)
            .disabled(!ideas.canBeginNewIdea)
            .accessibilityIdentifier("ideas.new")
            .help(ideas.canBeginNewIdea ? "Write a new idea" : "Connect a Mac to save an idea")
            DashboardRefreshButton(
                look: look, isLoading: ideas.lists.isLoading || x.isLoading, id: DashboardIdeasID.refresh, action: refresh)
        }
        .fixedSize()
        VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    kinds(look)
                    postFilters(look)
                    Spacer(minLength: 12)
                    DashboardIdeasSearch(ideas: ideas, look: look).frame(width: 230)
                    actions
                }
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        kinds(look)
                        postFilters(look)
                        Spacer(minLength: 12)
                        actions
                    }
                    DashboardIdeasSearch(ideas: ideas, look: look)
                }
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Spacer(minLength: 0)
                        actions
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            kinds(look)
                            postFilters(look)
                        }
                    }
                    DashboardIdeasSearch(ideas: ideas, look: look)
                }
            }
            if ideas.kind != .x {
                if let notice = ideas.deleteNotice {
                    Text(notice)
                        .font(look.ui(13)).foregroundStyle(look.strong)
                        .accessibilityIdentifier("ideas.delete.notice")
                }
                DashboardQuickIdea(ideas: ideas, draft: ideas.quickIdea, visit: model.forward, placement: ideas.placement, look: look)
            }
            if ideas.kind == .x {
                ForEach(x.order, id: \.self) { host in
                    if let account = x.hosts[host]?.account, let words = DashboardXWords.bookmarks(account, in: model) {
                        let name = x.manyMacs ? x.names[host] ?? "A Mac" : nil
                        Text(verbatim: [name, words].compactMap { $0 }.joined(separator: " · "))
                            .font(look.ui(12.5)).foregroundStyle(look.soft).padding(.leading, 4)
                            .accessibilityIdentifier("ideas.bookmarks.\(host)")
                    }
                }
            }
            // The setup in the pane says it all: no line pointing to the Vault over it.
            if let line = x.line, !DashboardXSetup.shows(ideas, x) {
                DashboardXSyncLineView(line: line, look: look) { x.openVault() }.padding(.leading, 4)
            }
        }
        .frame(minHeight: 32)
    }

    private func kinds(_ look: DashboardLook) -> some View {
        DashboardSegments(
            look: look, values: DashboardIdeasKind.allCases, selection: ideas.kind, label: \.label, count: { ideas.count($0) },
            id: DashboardXID.kind
        ) { ideas.show(kind: $0) }
        .accessibilityLabel("Show")
    }

    /// The filters of the posts, while the list shows posts: the folder menu, and since card A1804 Unread and the
    /// Category menu. Then the order of the list, always.
    @ViewBuilder
    private func postFilters(_ look: DashboardLook) -> some View {
        folders(look)
        if ideas.kind != .ideas && x.hasPosts { DashboardXUnreadFilter(ideas: ideas, x: x, look: look) }
        if ideas.kind != .ideas && (!x.categories.isEmpty || !x.filter.category.isEmpty) { DashboardXCategoryFilter(ideas: ideas, x: x, look: look) }
        order(look)
    }

    /// Newest first, or oldest first: a click turns the list around.
    private func order(_ look: DashboardLook) -> some View {
        let oldest = ideas.oldestFirst
        return Button {
            ideas.oldestFirst.toggle()
        } label: {
            DashboardXFilterChip(
                look: look, glyph: "arrow.up.arrow.down", title: DashboardIdeasWords.order(oldestFirst: oldest), count: nil, isOn: oldest, isMenu: false)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help(oldest ? "Show the newest first" : "Show the oldest first")
        .accessibilityIdentifier(DashboardIdeasID.order)
    }

    /// The folders of X, when a host has some, and the list shows posts.
    @ViewBuilder
    private func folders(_ look: DashboardLook) -> some View {
        let folders = x.folders
        if !folders.isEmpty && ideas.kind != .ideas {
            let chosen = folders.first { $0.id == x.folderID }
            Menu {
                Button {
                    ideas.show(folder: "")
                } label: {
                    if chosen == nil { Label(DashboardIdeasWords.allFolders, systemImage: "checkmark") } else { Text(DashboardIdeasWords.allFolders) }
                }
                Divider()
                ForEach(folders) { folder in
                    Button {
                        ideas.show(folder: folder.id)
                    } label: {
                        let words = "\(folder.name)  \(folder.count)"
                        if folder.id == chosen?.id { Label(words, systemImage: "checkmark") } else { Text(words) }
                    }
                }
            } label: {
                DashboardXFilterChip(look: look, glyph: "folder", title: chosen?.name ?? DashboardIdeasWords.allFolders, count: chosen?.count, isOn: chosen != nil)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Show the posts of one folder of X")
            .accessibilityIdentifier(DashboardXID.folders)
        }
    }
}

/// Card A1802. The search of the page: ideas by their title and text, posts by their text, name and @username.
private struct DashboardIdeasSearch: View {
    @ObservedObject var ideas: DashboardIdeas
    let look: DashboardLook
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").font(.system(size: 11.5, weight: .medium)).foregroundStyle(look.muted)
            TextField(DashboardIdeasWords.searchPrompt, text: Binding(get: { ideas.query }, set: { ideas.search($0) }))
                .textFieldStyle(.plain)
                .font(look.ui(DashboardMetrics.bodyFont))
                .foregroundStyle(look.strong)
                .focused($focused)
                .onExitCommand { ideas.search("") }
                .accessibilityIdentifier(DashboardXID.search)
            if !ideas.query.isEmpty {
                Button {
                    ideas.search("")
                } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 12)).foregroundStyle(look.muted)
                }
                .buttonStyle(.plain)
                .help("Clear the search")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: DashboardMetrics.filterHeight + 4)
        .background(RoundedRectangle(cornerRadius: DashboardMetrics.filterRadius, style: .continuous).fill(focused ? look.card : look.wash))
        .overlay(
            RoundedRectangle(cornerRadius: DashboardMetrics.filterRadius, style: .continuous)
                .strokeBorder(focused ? look.hairlineStrong : look.hairline, lineWidth: 0.5))
    }
}

// MARK: - The list

private struct IdeasList: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var ideas: DashboardIdeas
    @ObservedObject var x: DashboardX
    let media: DashboardXMedia
    let items: [DashboardIdeasItem]
    let front: DashboardIdeasItem.ID?

    var body: some View {
        let look = model.look
        let notes = ideas.lists.notes("ideas") + x.notes
        let sections = DashboardIdeas.sections(items, now: model.now, timeZone: model.timeZone)
        ScrollViewReader { proxy in
            LazyVStack(alignment: .leading, spacing: 0) {
                if !notes.isEmpty {
                    DashboardHostNotes(notes: notes, look: look).padding(.horizontal, 10).padding(.top, 10).padding(.bottom, 2)
                }
                // Oldest first: the older posts still being read go on top.
                if x.hasMore && ideas.showsPosts && ideas.oldestFirst {
                    IdeasOlderPosts(x: x, look: look).id(x.cutMs)
                }
                ForEach(Array(sections.enumerated()), id: \.element.title) { index, section in
                    // Card A1804. In line with the badges, past the gutter of a post's dot.
                    DashboardListHead(title: section.title, count: nil, look: look)
                        .padding(.leading, DashboardXRowMetrics.lead - 10)
                        .padding(.top, index == 0 ? 2 : 8)
                    ForEach(section.items) { item in
                        switch item {
                        case .idea(let row):
                            IdeaRowView(model: model, ideas: ideas, row: row, isOn: item.id == front).id(row.id)
                        case .post(let row):
                            DashboardXPostRow(
                                model: model, ideas: ideas, x: x, media: media, row: row, folders: x.folderNames(of: row), markError: x.markErrors[row.id],
                                isOn: item.id == front
                            )
                            .id(item.id)
                        }
                    }
                }
                // Card A1802. Older posts are read when the end of the list comes in sight.
                if x.hasMore && ideas.showsPosts && !ideas.oldestFirst {
                    IdeasOlderPosts(x: x, look: look).id(x.cutMs)
                }
            }
            .padding(.horizontal, 6)
            .padding(.top, 6)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            // Card A1102. An idea opened from its talk: its row in sight, once the list holds it. Card A1802: a post too.
            .onAppear { reveal(proxy) }
            .onChange(of: ideas.reveal) { _, _ in reveal(proxy) }
            .onChange(of: ideas.revealPost) { _, _ in reveal(proxy) }
            .onChange(of: items.map(\.id)) { _, _ in reveal(proxy) }
        }
        .accessibilityIdentifier(DashboardIdeasID.list)
    }

    private func reveal(_ proxy: ScrollViewProxy) {
        if let key = ideas.reveal, items.contains(where: { $0.id == .idea(key) }) {
            proxy.scrollTo(key, anchor: .center)
            ideas.reveal = nil
        }
        if let key = ideas.revealPost, items.contains(where: { $0.id == .post(key) }) {
            proxy.scrollTo(DashboardIdeasItem.ID.post(key), anchor: .center)
            ideas.revealPost = nil
        }
    }
}

/// Card A1802. The end of the list while a host has older posts: they are read as it comes in sight; a read that
/// failed says why, with Try again.
private struct IdeasOlderPosts: View {
    @ObservedObject var x: DashboardX
    let look: DashboardLook

    var body: some View {
        HStack(spacing: 8) {
            if let error = x.olderError {
                Image(systemName: "exclamationmark.circle").font(.system(size: 11, weight: .medium)).foregroundStyle(look.red)
                Text("Older posts could not be read. \(error)").font(look.ui(12)).foregroundStyle(look.red).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                DashboardGhostButton(title: "Try again", look: look, id: "ideas.olderAgain") { x.readOlder() }
            } else {
                ProgressView().controlSize(.mini)
                Text(DashboardXWords.olderPosts).font(look.ui(12)).foregroundStyle(look.soft)
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 12)
        .onAppear { x.readOlder() }
        .accessibilityIdentifier(DashboardXID.older)
    }
}

/// One idea: its badge (card A1802), its title and its date; under them the first line of its summary or body, and how
/// it came.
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
            HStack(alignment: .top, spacing: 10) {
                DashboardIdeaBadge(look: look)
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
            }
            // Card A1804. The gutter of a post's dot: the badges of ideas and posts line up.
            .padding(.leading, DashboardXRowMetrics.lead)
            .padding(.trailing, 10)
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

extension DashboardIdeas {
    /// Share only the revision on screen, even during a new selection or a refresh.
    func shareText(of row: DashboardIdeaRow) -> String? {
        let host = row.id.hostID
        guard newIdea == nil, case .idea(let current) = frontItem, current == row,
              !host.isEmpty, !row.id.id.isEmpty, !lists.waiting.contains(host),
              let commands, commands.isReady(host), commands.connectionID(host) == loadedConnections[host],
              commands.hosts().filter({ $0.chip.id == host }).count == 1,
              lists.lists[host]?.filter({ $0.ideaID == row.id.id }).count == 1 else { return nil }
        let idea = shown(row)
        guard idea.ideaID == row.id.id, idea.createdMs == row.idea.createdMs else { return nil }
        let text = IdeaShare.text(
            title: PairSheetModel.shown(idea.title),
            body: ChatRows.mark(idea.body.trimmingCharacters(in: .whitespacesAndNewlines)),
            summary: ChatRows.mark(idea.summary.trimmingCharacters(in: .whitespacesAndNewlines)),
            url: DashboardIdeaLink(idea.url)?.shareURL ?? "")
        return text.isEmpty ? nil : text
    }
}

private extension DashboardIdeaLink {
    /// The idea's link row shows the site, path and query, never credentials or a fragment.
    var shareURL: String? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.user == nil, parts.password == nil, parts.fragment == nil,
              let decoded = url.absoluteString.removingPercentEncoding,
              PairSheetModel.shown(decoded) == decoded else { return nil }
        return url.absoluteString
    }
}

private struct IdeaFront: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var ideas: DashboardIdeas
    /// Card A1802. Build it, and what it became.
    @ObservedObject var asks: DashboardAsks
    let row: DashboardIdeaRow
    /// Card A1503. The page's size, for the sheet of a photo.
    let room: CGSize
    /// Card A1503. The photo open in its sheet.
    @State private var opened: DashboardIdeaPhotoPick?
    /// Card A1802. The sheet of Build it.
    @State private var building: DashboardBuildDraft?
    @State private var ready: (target: DashboardIdeaDelete, generation: Int)?

    var body: some View {
        let look = model.look
        // The whole idea once read, unless the list holds a later edit; the list's until then (the same words,
        // without the talk).
        let whole = ideas.current(row)
        let idea = ideas.shown(row)
        let target = building == nil && opened == nil ? ideas.deleteTarget(row) : nil
        let source = DashboardIdeasWords.source(row)
        let body = whole?.body ?? ChatRows.mark(row.idea.body.trimmingCharacters(in: .whitespacesAndNewlines))
        let summary = whole?.summary ?? ChatRows.mark(row.idea.summary.trimmingCharacters(in: .whitespacesAndNewlines))
        let photos = ideas.photoKeys(of: row)
        let link = DashboardIdeaLink(idea.url)
        DashboardFrontColumn {
            VStack(alignment: .leading, spacing: 0) {
                // Card A1802. How and when it came, and Build it at the right.
                DashboardItemBar(look: look) {
                    Image(systemName: source.glyph).font(.system(size: 11, weight: .semibold))
                    Text("\(row.idea.source == "typed" ? "Typed" : DashboardIdeasWords.came(row)), \(DashboardDates.long(row.idea.createdMs, in: model))")
                        .lineLimit(1).truncationMode(.tail)
                    // Card A1503. When the owner last changed it on the phone.
                    if let edited = DashboardIdeasWords.edited(idea.editedMs, in: model) {
                        Text("·").foregroundStyle(look.faint)
                        Text(edited)
                            .lineLimit(1).fixedSize().layoutPriority(1)
                            .help("Edited \(DashboardDates.long(idea.editedMs, in: model))")
                            .accessibilityIdentifier(DashboardIdeasID.edited)
                    }
                } actions: {
                    if let text = ideas.shareText(of: row) {
                        ShareLink(item: text) {
                            Label("Share", systemImage: "square.and.arrow.up")
                                .font(look.ui(12.5)).foregroundStyle(look.body)
                        }
                        .id(idea.editedMs)
                        .buttonStyle(.plain)
                        .help("Share the idea’s text and link")
                        .accessibilityLabel("Share idea")
                        .accessibilityIdentifier("ideas.share")
                    }
                    if let target, let ready, ready.target == target {
                        Button(role: .destructive) {
                            if building == nil && opened == nil { ideas.askToDelete(target, generation: ready.generation) }
                        } label: {
                            Text("Delete…").font(look.ui(12.5, .medium)).foregroundStyle(look.red)
                        }
                        .buttonStyle(.plain)
                        .disabled(!ideas.canAskToDelete(row.id))
                        .accessibilityLabel("Delete idea…")
                        .accessibilityIdentifier("ideas.delete")
                    }
                    DashboardBuildItButton(look: look) {
                        if ideas.deleting != row.id { building = asks.draft(for: .idea(row)) }
                    }
                }
                if let hint = ideas.deleteHint(row), ideas.deleteNotice == nil {
                    Text(hint).font(look.ui(12.5)).foregroundStyle(look.soft).padding(.top, 8)
                        .accessibilityIdentifier("ideas.delete.hint")
                }
                if let state = asks.builds[.idea(row.id)] {
                    DashboardBuildLine(state: state, look: look, receipt: asks.receipt(for: .idea(row.id))) {
                        asks.openAsks()
                    }.padding(.top, 12)
                }
                Text(DashboardIdeaRow(id: row.id, idea: idea).title)
                    .font(look.ui(18, .medium)).foregroundStyle(look.strong)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .padding(.top, 8)
                // Card A1503. Its photos under its title, then its link.
                if !photos.isEmpty {
                    DashboardIdeaPhotoRow(look: look, keys: photos, states: ideas.photos) { index in
                        if ideas.deletePrompt == nil { opened = DashboardIdeaPhotoPick(index: index) }
                    }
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
        // The header can switch between two layouts. Resolve the generation once on the displayed idea.
        .task(id: target) {
            ready = nil
            guard let target, let generation = await target.machine.connection.chatActionGeneration,
                  !Task.isCancelled, ideas.deleteTarget(row) == target else { return }
            ready = (target, generation)
        }
        .onAppear { ideas.frontShown(row.id) }
        .onChange(of: row.id) { _, key in ideas.frontShown(key) }
        // Card A1503. A refresh brought a later edit: the idea is read again, and its new photos.
        .onChange(of: row.idea.editedMs) { _, _ in ideas.frontShown(row.id) }
        .sheet(item: $building) { draft in
            DashboardBuildSheet(look: look, draft: draft, hostName: asks.hostName(draft.source.hostID)) { asks.start($0) }
        }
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
    @ObservedObject var x: DashboardX

    var body: some View {
        // No Mac signed in to X: the X tab holds the sign-in itself, never a dead end.
        if DashboardXSetup.shows(ideas, x), let commands = DashboardCommands.of(model) {
            DashboardXSetupView(look: model.look, feed: DashboardXSetup.feed(of: model, commands: commands), x: x)
        } else {
            empty
        }
    }

    @ViewBuilder
    private var empty: some View {
        let look = model.look
        let loading = !ideas.lists.asked || ideas.lists.isLoading || !x.listing.isEmpty
        let notes = ideas.lists.notes("ideas") + x.notes
        let words = DashboardIdeas.folded(ideas.query)
        let (glyph, title, text): (String, String, String) =
            if loading {
                ("lightbulb", DashboardIdeasWords.reading, "Each connected Mac is asked for the ideas and the posts it keeps.")
            } else if !words.isEmpty {
                ("magnifyingglass", DashboardIdeasWords.noMatch(ideas.query.trimmingCharacters(in: .whitespacesAndNewlines)), DashboardIdeasWords.noMatchText)
            } else {
                switch ideas.kind {
                case .ideas: ("lightbulb", DashboardIdeasWords.emptyTitle, DashboardIdeasWords.emptyText)
                case .x where x.filter.unread: ("circle.inset.filled", DashboardXWords.emptyUnreadTitle, DashboardXWords.emptyUnreadText)
                case .x where !x.filter.category.isEmpty: ("tag", DashboardXWords.emptyCategoryTitle, DashboardXWords.emptyCategoryText)
                case .x: ("bookmark", DashboardIdeasWords.emptyPostsTitle, x.folderID.isEmpty ? DashboardIdeasWords.emptyPostsText : DashboardIdeasWords.emptyFolderText)
                case .all: ("lightbulb", DashboardIdeasWords.emptyAllTitle, DashboardIdeasWords.emptyAllText)
                }
            }
        DashboardPaneEmpty(look: look, glyph: glyph, title: title, text: text, isLoading: loading) {
            if !notes.isEmpty && !loading {
                DashboardHostNotes(notes: notes, look: look).frame(maxWidth: DashboardMetrics.emptyText).padding(.top, 18)
            }
        }
        .accessibilityIdentifier(DashboardIdeasID.empty)
    }
}
