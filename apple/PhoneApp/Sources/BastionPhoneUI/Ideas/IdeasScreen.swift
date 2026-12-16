import BastionKit
import SwiftUI

// Card A1001 (CONTRACTS-10.md 5.1, 5.3). The Ideas tab: the Talk button with
// the last two lines of the talk under it, the field "Type an idea", then
// every idea, newest first. Card A1101 (CONTRACTS-11.md 7.2 to 7.7): the end
// of a talk with Resume, a Talk that waits for its host, the row of the
// voice settings, and the switch Ideas | Talks. Card A1501 (CONTRACTS-15.md
// 4.1, 4.5): the button that opens the editor beside the field, and a row
// with the first photo of its idea, or the mark and site of its link. Card
// A1803 (CONTRACTS-18.md 7): the posts bookmarked on X in the same list, the
// filter All · Ideas · X with the folders, the line of the sync, Build it
// from a long press, and the Asks page. Card A1805 (CONTRACTS-18.md 11.5):
// the filters Unread and Category, the unread dot and the category of a
// post's row, its swipes, and its marks from a long press.

private typealias C = PhoneTheme.Color
private typealias W = PhoneTheme.Workspaces
private typealias I = PhoneTheme.Ideas
private typealias T = PhoneTheme.Talks
private typealias X = PhoneTheme.X

/// One row of the list.
struct IdeaRow: Identifiable, Equatable, Sendable {
    var id: String
    var title: String
    /// The first line of the summary, else of the body; may be empty.
    var line: String
    /// "now", "12m", "3h", "2d".
    var age: String
    /// Still in the pending file: "Not sent yet".
    var pending: Bool
    /// "Voice", "Typed" or "Shared": the second line of an idea with no
    /// summary and no body.
    var source: String
    /// Card A1501: the first photo, as a square at the right of the row.
    var thumb: IdeaPhotoTile? = nil
    /// The site of the link of an idea with no photo: "x.com".
    var site: String? = nil
    /// How many photos the idea has.
    var photoCount = 0
    /// What Share sends: `IdeaShare.text` of the idea.
    var share = ""
    /// Card A1803: when it was made, for its place among the posts.
    var createdMs: Int64 = 0
    /// Search the actual text, even when the row shows only the first line.
    var body = ""
    var summary = ""
    var transcript = ""
    var buildIdea: PhoneIdea?

    func matches(_ query: String) -> Bool {
        query.isEmpty || [title, body, summary, transcript].contains {
            $0.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }
}

/// The rows of one day or span, under its head.
struct IdeaSection: Identifiable, Equatable, Sendable {
    var title: String
    var rows: [IdeaRow]
    var id: String { title }
}

/// The talk, as the Ideas tab shows it.
struct IdeasTalkValues: Equatable, Sendable {
    var phase: VoiceTalkPhase
    /// The whole transcript of the talk on screen, or of the last one.
    var lines: [String]
    var end: VoiceTalkEnd?
    /// The title of a resumed talk, on the panel while it runs.
    var title: String? = nil
    /// The end line is followed by Resume (7.2).
    var resumable = false
    /// The name of the ideas host, for the end lines.
    var host = ""
    /// "Talk needs charlot. …" while the ideas host is not ready: the Talk
    /// button is dimmed and does nothing (7.3).
    var unavailable: String? = nil

    static let idle = IdeasTalkValues(phase: .idle, lines: [], end: nil)

    var available: Bool { unavailable == nil }

    /// The last two lines, as "who" and "what was said" (5.3).
    var lastTwo: [(who: String, said: String, owner: Bool)] {
        lines.suffix(2).map(IdeasScreen.turn)
    }
}

/// Where the list of the host stands, in one line above the rows; nil when
/// the list is there.
enum IdeasNote: Equatable, Sendable {
    case notConnected(host: String)
    case loading
    case failed(String)

    var text: String { text(.ideas) }

    /// The line for the list of `page`.
    func text(_ page: IdeasPage) -> String {
        text(of: page.rawValue)
    }

    /// The line for a list of `what`: "ideas", "talks", "asks", "posts".
    func text(of what: String) -> String {
        switch self {
        case .notConnected(let host): return "\(what.prefix(1).uppercased() + what.dropFirst()) kept on \(host.isEmpty ? "your Mac" : host) show here when it is connected."
        case .loading: return "Loading your \(what)…"
        case .failed(let reason): return "Your \(what) could not be loaded. \(reason)"
        }
    }

    var isFailure: Bool {
        if case .failed = self { return true }
        return false
    }
}

/// The row under the Talk button that shows the voice settings and opens
/// the Voice sheet (7.6).
struct IdeasVoiceValues: Equatable, Sendable {
    var voiceName: String
    var music: MusicDuck

    static let standard = IdeasVoiceValues(voiceName: PhoneVoiceSettings.defaults.voiceName, music: PhoneVoiceSettings.defaults.music)

    /// "Voice: Emma · music lower it more".
    var text: String { "Voice: \(voiceName) · music \(music.inLine)" }
}

/// A place of the drawer asks the list for a filter: X Bookmarks for the posts alone, Ideas for everything again.
/// The list takes it on the Ideas page each time `count` grows.
struct IdeasFilterRequest: Equatable, Sendable {
    var count = 0
    var filter = IdeasFilter.all
    var page = IdeasPage.ideas

    func next(_ filter: IdeasFilter, page: IdeasPage = .ideas) -> IdeasFilterRequest {
        IdeasFilterRequest(count: count + 1, filter: filter, page: page)
    }

    /// A rail shortcut names its page. The drawer keeps the current page
    /// unless it is taking the owner back from X Bookmarks.
    func openingIdeas(showingBookmarks: Bool, page: IdeasPage? = nil) -> Self {
        guard showingBookmarks || page != nil else { return self }
        return next(.all, page: page ?? .ideas)
    }
}

/// What the Ideas tab shows.
struct IdeasValues: Equatable, Sendable {
    /// The Mac that keeps the ideas, in the pill.
    var host: PhoneMachine
    var hostMuted: Bool
    var sections: [IdeaSection]
    var note: IdeasNote?
    var talk: IdeasTalkValues
    /// Card A1101: the row of the voice settings.
    var voice = IdeasVoiceValues.standard
    /// The talks of the host, newest first by their last part.
    var talks: [TalkSection] = []
    var talksNote: IdeasNote? = nil
    /// The host is not ready and the lists are the last ones read: "Not up
    /// to date" in the head (7.3).
    var stale = false
    /// The page shown first (the pictures; the app keeps the owner's).
    var page = IdeasPage.ideas

    // Card A1803 (CONTRACTS-18.md 7).
    /// The posts of X listed so far, the newest bookmark first.
    var posts: [XPostRow] = []
    var xHostVersion = 0
    var listingPosts = false
    var loadingMorePosts = false
    /// The host holds older posts than the last one listed.
    var morePosts = false
    /// Why the last page of older posts did not come.
    var moreFailure: String? = nil
    var folders: [PhoneXFolder] = []
    /// The posts that the host keeps, listed or not.
    var postCount = 0
    var bookmarks: XBookmarkFacts?
    var ideaBuildVersion: Int?
    var xLine: XSyncLine? = nil
    /// Where the list of the posts stands; nil when it is there.
    var postsNote: IdeasNote? = nil
    var asks: [AskSection] = []
    var askRetries: [String: AskRetryState] = [:]
    var asksNote: IdeasNote? = nil
    /// The host does not know Build it and Asks.
    var asksOlderHost = false
    /// What Build it offers on the ideas host.
    var build = BuildItChoices.none
    /// Grows each time a link asks for the Asks page.
    var asksRequest = 0
    /// The filter and the folder shown first (the pictures).
    var filter = IdeasFilter.all
    /// The filter the drawer asks for last.
    var filterRequest = IdeasFilterRequest()
    var folder: String? {
        get { postFilter.folderID.isEmpty ? nil : postFilter.folderID }
        set { postFilter.folderID = newValue ?? "" }
    }
    // Card A1805 (CONTRACTS-18.md 11.5).
    /// Every category in use on the host, by name.
    var categories: [PhoneXCategory] = []
    /// The posts of the host not read, whatever the filters.
    var unreadPosts = 0
    /// What the host filters the posts by.
    var postFilter = XPostFilter()

    var count: Int { sections.reduce(0) { $0 + $1.rows.count } }
    var askCount: Int { asks.reduce(0) { $0 + $1.rows.count } }
    var talkCount: Int { talks.reduce(0) { $0 + $1.rows.count } }
    var pendingCount: Int { sections.reduce(0) { $0 + $1.rows.filter(\.pending).count } }

    /// The line under "Ideas": "14 ideas · 9 posts · 1 not sent yet".
    var summary: String {
        let posts = max(postCount, self.posts.count)
        guard count > 0 || posts > 0 else { return "No ideas yet" }
        var parts: [String] = []
        if count > 0 { parts.append(count == 1 ? "1 idea" : "\(count) ideas") }
        if posts > 0 { parts.append(posts == 1 ? "1 post" : "\(posts) posts") }
        if pendingCount > 0 { parts.append("\(pendingCount) not sent yet") }
        return parts.joined(separator: " · ")
    }

    /// The line under "Ideas" on the Asks page: "5 asks · 1 starting".
    var asksSummary: String {
        let starting = asks.reduce(0) { $0 + $1.rows.filter { $0.state == .starting }.count }
        switch askCount {
        case 0: return "No asks yet"
        case 1: return starting > 0 ? "1 ask · starting" : "1 ask"
        default: return "\(askCount) asks" + (starting > 0 ? " · \(starting) starting" : "")
        }
    }

    /// The line under "Ideas" on the Talks page: "6 talks".
    var talksSummary: String {
        switch talkCount {
        case 0: "No talks yet"
        case 1: "1 talk"
        default: "\(talkCount) talks"
        }
    }

    nonisolated static let notUpToDate = "Not up to date"

    /// The line under "Ideas" for `page`. While the lists are not up to
    /// date, the count alone: the rows still say which idea waits.
    func headSummary(_ page: IdeasPage) -> String {
        guard stale else { return page == .ideas ? summary : page == .talks ? talksSummary : asksSummary }
        switch page {
        case .ideas: return count == 0 ? summary : count == 1 ? "1 idea" : "\(count) ideas"
        case .talks: return talksSummary
        case .asks: return asksSummary
        }
    }
}

/// What the Ideas tab does.
struct IdeasActions: Sendable {
    var controls: TalkControls? = nil
    var talk: @MainActor @Sendable () -> Void
    var stop: @MainActor @Sendable () -> Void
    /// Return in the field: the idea is saved (`source` `typed`); false when
    /// the text holds nothing, and the field keeps it.
    var save: @MainActor @Sendable (String) -> Bool
    var open: @MainActor @Sendable (_ ideaID: String) -> Void
    /// Pull to refresh, and "Try again" of a list that failed.
    var refresh: @MainActor @Sendable () async -> Void
    /// Resume after the end line: the talk that just ended goes on (7.2).
    var resume: @MainActor @Sendable () -> Void = {}
    /// A row of the Talks list opens its talk.
    var openTalk: @MainActor @Sendable (_ talkID: String) -> Void = { _ in }
    /// The row of the voice settings opens the Voice sheet.
    var voice: @MainActor @Sendable () -> Void = {}
    /// Card A1501: the button beside the field opens the editor with the
    /// text of the field as the title (4.1).
    var compose: @MainActor @Sendable (String) -> Void = { _ in }
    /// The first photo of a row on screen that the phone does not have yet.
    var loadPhoto: @MainActor @Sendable (_ photoID: String) async -> Void = { _ in }
    /// Card A1803: a post's row opens its screen.
    var openPost: @MainActor @Sendable (_ postID: String) -> Void = { _ in }
    /// A picture of a post's row on screen (its author, its first photo or
    /// still) that the phone does not have yet.
    var loadPicture: @MainActor @Sendable (_ id: String) async -> Void = { _ in }
    /// The end of the list shows while the host holds older posts.
    var morePosts: @MainActor @Sendable () async -> Void = {}
    /// The Asks page comes forward: its list is read again.
    var refreshAsks: @MainActor @Sendable () async -> Void = {}
    /// A started ask opens its workspace.
    var openAsk: @MainActor @Sendable (_ askID: String) -> Void = { _ in }
    var retryDraft: @MainActor @Sendable (String) -> AskRetryDraft? = { _ in nil }
    var startRetry: @MainActor @Sendable (AskRetryDraft, BuildRequest, String) async throws -> Void = { _, _, _ in throw IdeasError.noHost }
    var resendRetry: @MainActor @Sendable (String) async -> Void = { _ in }
    /// Start of Build it: `start_build` with the ask's ID (CONTRACTS-18.md 5.1).
    var startBuild: @MainActor @Sendable (_ request: BuildRequest, _ askID: String) async throws -> Void = { _, _ in }
    var canBuildIdea: @MainActor @Sendable (IdeaBuildTarget, BuildRequest?) -> Bool = { _, _ in false }
    /// Card A1805: the posts read again with other filters (CONTRACTS-18.md 11.2).
    var filterPosts: @MainActor @Sendable (XPostFilter) async -> Void = { _ in }
    /// A mark of a post (11.3): on the row at once, then on the host.
    var markPost: @MainActor @Sendable (_ postID: String, _ mark: XMark) -> Void = { _, _ in }

    static let none = IdeasActions(talk: {}, stop: {}, save: { _ in false }, open: { _ in }, refresh: {})
}

struct IdeasScreen: View {
    var values: IdeasValues
    var actions: IdeasActions = .none
    /// What the field holds at first: the pictures.
    @State var draft: String

    @State private var moved = false
    @State private var page: IdeasPage
    @State private var filter: IdeasFilter
    @Binding private var showingBookmarks: Bool
    @State private var search = ""
    @State private var building: IdeaBuildPresentation?
    @State private var retrying: AskRetryDraft?
    @State private var refreshingAsks: UUID?
    /// "Started in <project>", for a while after a Build it.
    @State private var started: BuildStartedNote?
    /// One row open at a time across both ideas and posts.
    @State private var swiped: String?
    /// The post that "New category…" asks a name for.
    @State private var naming: String?
    @Environment(\.phoneDeleteIdea) private var deletion
    @Environment(\.phoneBuildReceipt) private var receipt
    @Environment(\.openURL) private var openURL

    init(values: IdeasValues, actions: IdeasActions = .none, draft: String = "", showingBookmarks: Binding<Bool> = .constant(false)) {
        _showingBookmarks = showingBookmarks
        self.values = values
        self.actions = actions
        _draft = State(initialValue: draft)
        _page = State(initialValue: values.page)
        // The filters of the host are of posts: with one on, the posts alone show.
        _filter = State(initialValue: values.postFilter.isOn ? .x : values.filter)
    }

    var body: some View {
        VStack(spacing: 0) {
            IdeasHead(values: values, summary: values.headSummary(page))
                .overlay(alignment: .bottom) { PhoneHairline().opacity(moved ? 1 : 0) }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    TalkPanel(talk: values.talk, voice: values.voice, actions: actions)
                        .padding(.horizontal, PhoneTheme.Metric.side)
                        .padding(.top, I.talkTop)
                    IdeasPageSwitch(page: $page)
                        .padding(.horizontal, PhoneTheme.Metric.side)
                        .padding(.top, T.switchTop)
                    switch page {
                    case .ideas:
                        IdeaField(save: actions.save, compose: actions.compose, text: $draft)
                            .padding(.horizontal, PhoneTheme.Metric.side)
                            .padding(.top, T.fieldTop)
                        IdeasFilterRow(
                            filter: $filter, folders: values.folders, postFilter: values.postFilter,
                            categories: values.categories, unread: values.unreadPosts,
                            choose: { [actions] next in Task { await actions.filterPosts(next) } }
                        )
                        .padding(.horizontal, PhoneTheme.Metric.side)
                        .padding(.top, X.filterTop)
                        XBookmarkSearch(text: $search, filter: filter)
                            .padding(.horizontal, PhoneTheme.Metric.side)
                            .padding(.top, X.filterGap)
                        if filter == .x, let bookmarks = values.bookmarks {
                            bookmarks.line
                                .padding(.horizontal, PhoneTheme.Metric.side)
                                .padding(.top, X.lineTop)
                        }
                        if filter != .ideas, let line = values.xLine {
                            XSyncLineView(line: line)
                                .padding(.horizontal, PhoneTheme.Metric.side + 2)
                                .padding(.top, X.lineTop)
                        }
                        list
                            .padding(.top, I.listTop - W.groupTopFirst / 2)
                    case .talks:
                        TalksPage(sections: values.talks, note: values.talksNote, open: actions.openTalk, refresh: actions.refresh)
                            .padding(.top, I.listTop - W.groupTopFirst / 2)
                    case .asks:
                        AsksScreen(
                            sections: values.asks, note: values.asksNote, olderHost: values.asksOlderHost, open: actions.openAsk,
                            refresh: actions.refresh, retries: values.askRetries,
                            review: { retrying = actions.retryDraft($0) }, resend: actions.resendRetry
                        )
                        .environment(\.phoneBuildReceipt, refreshingAsks == nil ? receipt : nil)
                        .padding(.top, I.listTop - W.groupTopFirst / 2)
                    }
                }
                .background(
                    GeometryReader { proxy in
                        Color.clear.preference(key: ListOffsetKey.self, value: proxy.frame(in: .named(Self.space)).minY)
                    }
                )
            }
            .contentMargins(.bottom, W.listBottom, for: .scrollContent)
            .scrollDismissesKeyboard(.interactively)
            .coordinateSpace(name: Self.space)
            .onPreferenceChange(ListOffsetKey.self) { offset in
                moved = offset < -PhoneTheme.Metric.moved
                // A scroll closes the row swiped open, as in Mail.
                if swiped != nil { swiped = nil }
            }
            .refreshable { await actions.refresh() }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if started != nil {
                    BuildStartedBanner(shown: $started, showAsks: { [$page] in
                        $page.wrappedValue = .asks
                    })
                    .padding(.horizontal, PhoneTheme.Metric.side)
                    .padding(.bottom, X.bannerBottom)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(C.bg.ignoresSafeArea())
        .onChange(of: page) { _, shown in
            started = nil
            clearSwipe()
            // The previous list can still be on screen before the entry refresh starts.
            // Keep chat and retry available, but wait for the new source identities.
            guard shown == .asks else { refreshingAsks = nil; return }
            let visit = UUID()
            refreshingAsks = visit
            Task {
                await actions.refreshAsks()
                if refreshingAsks == visit { refreshingAsks = nil }
            }
        }
        .onChange(of: values.asksRequest) { _, _ in page = .asks }
        .onChange(of: values.xHostVersion) { _, _ in
            search = ""
            swiped = nil
            naming = nil
            building = nil
            retrying = nil
            started = nil
        }
        // A local selection changes the drawer highlight without issuing a new filter request.
        .onChange(of: page == .ideas && filter == .x, initial: true) { _, visible in showingBookmarks = visible }
        .onChange(of: filter) { started = nil; clearSwipe() }
        .onChange(of: search) { started = nil; clearSwipe() }
        .onChange(of: building?.id) { if building != nil { started = nil } }
        .onChange(of: naming) { started = nil }
        .onChange(of: values.ideaBuildVersion) { _, _ in clearSwipe() }
        .onChange(of: values.filterRequest, initial: true) { _, request in
            guard request.count > 0 else { return }
            clearSwipe()
            page = request.page
            guard page == .ideas else { return }
            filter = request.filter
            if request.filter != .x, values.postFilter.isOn {
                Task { await actions.filterPosts(XPostFilter()) }
            }
        }
        .sheet(item: $retrying) { draft in
            BuildItSheet(
                source: draft.source, choices: draft.choices,
                start: { [actions] request, askID in try await actions.startRetry(draft, request, askID) },
                draft: draft.failed.note)
        }
        .sheet(item: $building) { proposal in
            BuildItSheet(
                source: proposal.source, choices: values.build,
                start: { [values, actions, $started] request, askID in
                    if let target = proposal.target, !actions.canBuildIdea(target, request) {
                        throw IdeasError.refused("The idea or Mac changed. Reopen Build it.")
                    }
                    try await BuildStartedNote.start(request, askID, choices: values.build, receipt: receipt, in: $started) {
                        try await actions.startBuild(request, askID)
                    }
                })
        }
        .xNewCategoryAlert(postID: $naming) { [actions] postID, name in actions.markPost(postID, .category(name)) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.ideas")
    }

    private static let space = "ideas.list"

    private func clearSwipe() {
        swiped = nil
        if let deletion, deletion.source.owner.path.isEmpty { deletion.session.invalidate() }
        if building?.target != nil { building = nil }
    }

    /// The line above a row starts under its text, past the badge.
    private static let badgeInset = X.avatar + X.avatarGap

    /// The line above the list: the ideas' note, else the posts' when only
    /// posts show or when they failed.
    private var listNote: (text: String, failed: Bool)? {
        if filter != .x, let note = values.note { return (note.text(.ideas), note.isFailure) }
        if filter != .ideas, let note = values.postsNote, filter == .x || note.isFailure { return (note.text(of: "posts"), note.isFailure) }
        return nil
    }

    @ViewBuilder private var list: some View {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let feed = Self.feed(
            sections: values.sections, posts: values.posts, filter: filter, folder: values.folder, morePosts: values.morePosts, query: query)
        if let note = listNote {
            IdeasNoteLine(text: note.text, failed: note.failed, refresh: actions.refresh)
        }
        if !query.isEmpty, listNote == nil, let message = Self.searchNote(
            empty: feed.isEmpty, more: values.morePosts, filter: filter, olderHost: values.xLine == .olderHost
        ) {
            Text(message)
                .phoneFont(W.detailSize)
                .foregroundStyle(C.mute)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, PhoneTheme.Metric.side)
                .padding(.top, X.lineTop)
                .accessibilityIdentifier("ideas.searchNote")
        } else if query.isEmpty, feed.isEmpty, listNote == nil, !(values.morePosts && filter != .ideas) {
            if filter == .x {
                Text(Self.noPostsText(folder: values.folder, filter: values.postFilter))
                    .phoneFont(I.stepSize, lineHeight: I.stepLine)
                    .foregroundStyle(C.mute)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, PhoneTheme.Metric.side)
                    .padding(.top, W.groupTopFirst)
                    .accessibilityIdentifier("ideas.noPosts")
            } else {
                EmptyIdeas()
            }
        }
        // Lazy: the photo of a row is read only once the row comes on screen (4.5).
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(Array(feed.enumerated()), id: \.element.id) { index, section in
                WorkspaceGroupHead(title: section.title, count: section.items.count, first: index == 0)
                ForEach(Array(section.items.enumerated()), id: \.element.id) { place, item in
                    row(item, first: place == 0, last: place == section.items.count - 1)
                }
            }
            if values.morePosts, filter != .ideas, !values.listingPosts {
                if query.isEmpty {
                    MorePostsRow(failure: values.moreFailure, load: actions.morePosts)
                        .task(id: values.posts.count) { await actions.morePosts() }
                } else {
                    MorePostsRow(failure: values.moreFailure, load: actions.morePosts, manual: !values.loadingMorePosts)
                }
            }
        }
    }

    @ViewBuilder private func row(_ item: IdeasItem, first: Bool, last: Bool) -> some View {
        switch item {
        case .idea(let row):
            let removal = page == .ideas && filter != .x && !values.postFilter.isOn && !row.pending
                && building == nil && retrying == nil && naming == nil && deletion?.source.owner.path.isEmpty == true
                ? row.buildIdea.flatMap { deletion?.action($0) } : nil
            let face = Button { actions.open(row.id) } label: { IdeaRowView(row: row, load: actions.loadPhoto) }
                .contextMenu {
                    buildButton(.idea(id: row.id, title: row.title))
                    if !row.share.isEmpty {
                        ShareLink(item: row.share) { Label("Share", systemImage: "square.and.arrow.up") }
                    }
                    if let removal {
                        Button("Delete…", systemImage: "trash", role: .destructive, action: removal.ask)
                    }
                }
                .accessibilityLabel(Self.spoken(row))
                .accessibilityIdentifier("idea.\(row.id)")
            let target = IdeaBuildTarget(row, values: values, filter: filter, query: search)
            if target != nil || removal != nil {
                IdeaBuildSwipe(target: target, removal: removal, first: first, last: last, inset: Self.badgeInset, open: $swiped, build: {
                    guard let target, page == .ideas, target.matches(filter, query: search, request: values.filterRequest),
                        actions.canBuildIdea(target, nil) else { return }
                    swiped = nil
                    building = IdeaBuildPresentation(source: target.source, target: target)
                }) {
                    face.buttonStyle(XCardFaceStyle())
                }
            } else {
                face.buttonStyle(PhoneCardRowStyle(first: first, last: last, inset: Self.badgeInset))
            }
        case .post(let row):
            XSwipeRow(
                row: row, first: first, last: last, inset: Self.badgeInset, categories: values.categories, open: $swiped,
                mark: { [actions] in actions.markPost(row.id, $0) }, newCategory: { [$naming] in $naming.wrappedValue = row.id }
            ) {
                Button { actions.openPost(row.id) } label: { XPostRowView(row: row, load: actions.loadPicture) }
                    .buttonStyle(XCardFaceStyle())
                    .accessibilityLabel(XPostRowView.spoken(row))
                    .accessibilityValue(XPostRowView.spokenMarks(row))
                    .accessibilityHint("Opens the post")
                    .accessibilityAction(named: XMarkWords.toggle(unread: row.unread)) { actions.markPost(row.id, .read(row.unread)) }
                    .accessibilityIdentifier("post.\(row.id)")
            }
            .contextMenu {
                Button { actions.markPost(row.id, .read(row.unread)) } label: {
                    Label(XMarkWords.toggle(unread: row.unread), systemImage: row.unread ? "envelope.open" : "envelope.badge")
                }
                XCategoryMenu(
                    current: row.category, categories: values.categories, choose: { [actions] in actions.markPost(row.id, .category($0)) },
                    new: { [$naming] in $naming.wrappedValue = row.id })
                Divider()
                buildButton(Self.source(row))
                Button { XOpen.onX(row.link, openURL: openURL) } label: { Label("Open on X", systemImage: "arrow.up.right") }
                ShareLink(item: row.link) { Label("Share", systemImage: "square.and.arrow.up") }
            }
        }
    }

    private func buildButton(_ source: BuildItSource) -> some View {
        Button { building = IdeaBuildPresentation(source: source) } label: { Label("Build it", systemImage: "hammer") }
    }

    nonisolated static let noPosts = "Posts you bookmark on X show here, newest first, with their photos and videos."
    nonisolated static let noPostsInFolder = "No post of this folder is on your Mac yet."
    nonisolated static let noUnreadPosts = "No unread posts."
    nonisolated static let noPostsInCategory = "No post is in this category yet."

    nonisolated static func searchNote(empty: Bool, more: Bool, filter: IdeasFilter = .x, olderHost: Bool = false) -> String? {
        if filter == .ideas || (filter == .all && olderHost) {
            return empty ? "No matches in loaded ideas or transcripts." : "Searching loaded ideas and transcripts only."
        }
        if filter == .all {
            return empty ? "No matches in loaded ideas, transcripts or bookmarks." : "Searching loaded ideas, transcripts and bookmarks only."
        }
        if olderHost { return nil }
        if empty { return more ? "No matches in loaded bookmarks." : "No matching bookmarks." }
        return more ? "Searching loaded bookmarks only." : nil
    }

    /// What shows when no post is left by the filters.
    nonisolated static func noPostsText(folder: String?, filter: XPostFilter) -> String {
        if filter.unread { return noUnreadPosts }
        if !filter.category.isEmpty { return noPostsInCategory }
        return folder == nil ? noPosts : noPostsInFolder
    }

    /// What Build it shows of a post's row.
    nonisolated static func source(_ row: XPostRow) -> BuildItSource {
        .post(
            id: row.id, name: row.name, username: row.username, verified: row.verified,
            line: row.text.split(whereSeparator: \.isNewline).first.map(String.init) ?? "", avatar: row.avatar)
    }

    /// The ideas and the posts of `filter` in one list, newest first, by
    /// day: the posts keep the host's order and go between the ideas by when
    /// they were saved. While the host holds older posts, an idea older than
    /// the last post listed waits for them. A search includes every loaded idea.
    nonisolated static func feed(
        sections: [IdeaSection], posts: [XPostRow], filter: IdeasFilter, folder: String?, morePosts: Bool, query: String = ""
    ) -> [IdeasItemSection] {
        // A folder belongs to X. Switching to All clears it asynchronously.
        let term = filter == .all && folder != nil ? "" : query.trimmingCharacters(in: .whitespacesAndNewlines)
        let oldest = morePosts && filter == .all && term.isEmpty ? posts.last?.savedMs : nil
        let ideas = filter == .x ? [] : sections.flatMap { section in section.rows.map { (section.title, $0) } }
            .filter { (oldest == nil || $0.1.createdMs >= oldest ?? 0) && $0.1.matches(term) }
        let shown = filter == .ideas ? [] : posts.filter {
            (filter != .x || folder == nil || $0.folderIDs.contains(folder ?? "")) && $0.matches(term)
        }
        var items: [(title: String, item: IdeasItem)] = []
        var (idea, post) = (0, 0)
        while idea < ideas.count || post < shown.count {
            if post < shown.count, idea == ideas.count || shown[post].savedMs > ideas[idea].1.createdMs {
                items.append((shown[post].section, .post(shown[post])))
                post += 1
            } else {
                items.append((ideas[idea].0, .idea(ideas[idea].1)))
                idea += 1
            }
        }
        var sections: [IdeasItemSection] = []
        for (title, item) in items {
            if sections.last?.title == title {
                sections[sections.count - 1].items.append(item)
            } else {
                sections.append(IdeasItemSection(title: title, items: [item], place: sections.count))
            }
        }
        return sections
    }

    nonisolated static func spoken(_ row: IdeaRow) -> String {
        let photos = row.photoCount == 0 ? "" : row.photoCount == 1 ? "1 photo" : "\(row.photoCount) photos"
        return [row.title, row.line, row.site.map { "link to \($0)" } ?? "", photos, row.age, row.pending ? IdeaRowView.pendingText : ""]
            .filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// One line of a transcript as who said it and what: "Owner: …" is the
    /// owner, "Agent: …" the voice agent (Bastion).
    nonisolated static func turn(_ line: String) -> (who: String, said: String, owner: Bool) {
        if line.hasPrefix("Owner: ") { return ("You", String(line.dropFirst(7)), true) }
        if line.hasPrefix("Agent: ") { return ("Bastion", String(line.dropFirst(7)), false) }
        return ("", line, false)
    }
}

// MARK: Head

private struct IdeasHead: View {
    var values: IdeasValues
    /// The count of the page on screen.
    var summary: String

    @Environment(\.dynamicTypeSize) private var setting

    var body: some View {
        let factor = PhoneTheme.factor(setting)
        HStack(spacing: 0) {
            PhoneDrawerMenuButton(id: "ideas.menu")
            RoundedRectangle(cornerRadius: W.orgRadius * factor, style: .continuous)
                .fill(C.accent)
                .frame(width: W.orgSquare * factor, height: W.orgSquare * factor)
                .overlay {
                    Image(systemName: "lightbulb.fill")
                        .phoneFont(I.headIcon, .semibold)
                        .foregroundStyle(C.bg)
                }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text("Ideas")
                    .phoneFont(W.orgNameSize, .semibold)
                    .foregroundStyle(C.text)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                head
                    .phoneFont(W.orgMetaSize)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("ideas.summary")
            }
            .padding(.leading, W.orgGap)
            Spacer(minLength: W.orgGap)
            PhoneCommandButton(id: "ideas.commands")
            HostPill(machine: values.host, muted: values.hostMuted)
        }
        .padding(.horizontal, PhoneTheme.Metric.side)
        .frame(minHeight: W.headHeight)
    }

    /// The count, and "Not up to date" while the lists are the last ones read.
    private var head: Text {
        let count = Text(summary).foregroundColor(C.mute)
        guard values.stale else { return count }
        return count + Text(" · ").foregroundColor(C.faint) + Text(IdeasValues.notUpToDate).foregroundColor(C.amber)
    }
}

// MARK: Talk

private struct TalkPanel: View {
    var talk: IdeasTalkValues
    var voice: IdeasVoiceValues
    var actions: IdeasActions

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if talk.phase == .idle {
                talkButton
            } else {
                livePanel
            }
            if let controls = actions.controls {
                TalkControlStrip(controls: controls)
                    .id(controls.part)
            }
            if let unavailable = talk.unavailable, talk.phase == .idle {
                Text(verbatim: unavailable)
                    .phoneFont(I.noteSize)
                    .foregroundStyle(C.mute)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, I.noteTop)
                    .accessibilityIdentifier("talk.unavailable")
            }
            if !talk.lines.isEmpty {
                VStack(alignment: .leading, spacing: I.lineGap) {
                    ForEach(Array(talk.lastTwo.enumerated()), id: \.offset) { _, turn in
                        TalkLine(who: turn.who, said: turn.said, owner: turn.owner, live: talk.phase != .idle)
                    }
                }
                .padding(.top, I.linesTop)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("talk.lines")
            }
            if let end = talk.end, talk.phase == .idle {
                endLine(end)
                    .padding(.top, I.noteTop)
            }
            VoiceRow(voice: voice, open: actions.voice)
                .padding(.top, I.noteTop)
        }
    }

    private var talkButton: some View {
        Button { actions.talk() } label: {
            HStack(spacing: I.talkGap) {
                Image(systemName: "waveform")
                    .phoneFont(I.talkIcon, .semibold)
                Text("Talk")
                    .phoneFont(I.talkSize, .semibold)
            }
            .foregroundStyle(C.bg)
            .frame(maxWidth: .infinity)
            .phoneMinHeight(I.talkHeight, text: I.talkSize)
            .background(RoundedRectangle(cornerRadius: I.talkRadius, style: .continuous).fill(C.accent))
            .contentShape(RoundedRectangle(cornerRadius: I.talkRadius, style: .continuous))
        }
        .buttonStyle(PhonePlainStyle())
        .disabled(!talk.available)
        .opacity(talk.available ? 1 : T.dimmed)
        .accessibilityLabel("Talk")
        .accessibilityHint(talk.unavailable ?? "Starts a talk with your voice agent")
        .accessibilityIdentifier("talk.start")
    }

    private var livePanel: some View {
        let connecting = talk.phase == .connecting
        return HStack(spacing: 0) {
            PhoneDot(color: connecting ? C.amber : C.add, size: I.liveDot, pulses: true)
                .padding(.trailing, I.liveDotGap)
            VStack(alignment: .leading, spacing: I.whoGap) {
                Text(connecting ? "Connecting…" : "Talking")
                    .phoneFont(I.liveSize, .semibold)
                    .foregroundStyle(C.text)
                    .lineLimit(1)
                    .accessibilityIdentifier("talk.state")
                if let title = talk.title {
                    Text(verbatim: title)
                        .phoneFont(T.liveTitleSize)
                        .foregroundStyle(C.soft)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .accessibilityIdentifier("talk.title")
                }
            }
            Spacer(minLength: I.talkGap)
            Button { actions.stop() } label: {
                Text("Stop")
                    .phoneFont(I.stopSize, .semibold)
                    .foregroundStyle(C.bg)
                    .padding(.horizontal, I.stopSide)
                    .phoneMinHeight(I.stopHeight, text: I.stopSize)
                    .background(Capsule().fill(C.text))
                    .tapTarget(height: I.stopHeight)
            }
            .buttonStyle(PhonePlainStyle())
            .accessibilityLabel("Stop the talk")
            .accessibilityIdentifier("talk.stop")
        }
        .padding(.leading, I.liveSide)
        .padding(.trailing, (I.talkHeight - I.stopHeight) / 2)
        .frame(maxWidth: .infinity)
        .phoneMinHeight(I.talkHeight, text: I.liveSize)
        .background(RoundedRectangle(cornerRadius: I.talkRadius, style: .continuous).fill(C.raised))
        .overlay(
            RoundedRectangle(cornerRadius: I.talkRadius, style: .continuous)
                .strokeBorder(C.lineStrong, lineWidth: PhoneTheme.Metric.hairline))
        .accessibilityElement(children: .contain)
    }

    /// How the talk ended, then Resume when it can go on (7.2).
    private func endLine(_ end: VoiceTalkEnd) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: I.talkGap) {
                endText(end)
                if talk.resumable { resumeButton }
            }
            VStack(alignment: .leading, spacing: I.noteTop) {
                endText(end)
                if talk.resumable { resumeButton }
            }
        }
    }

    private func endText(_ end: VoiceTalkEnd) -> some View {
        Text(verbatim: end.text(host: talk.host))
            .phoneFont(I.noteSize)
            .foregroundStyle(end.isError ? C.del : C.mute)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("talk.end")
    }

    private var resumeButton: some View {
        Button { actions.resume() } label: {
            HStack(spacing: I.whoGap * 3) {
                Image(systemName: "arrow.clockwise")
                    .phoneFont(T.resumeIcon, .semibold)
                    .accessibilityHidden(true)
                Text("Resume")
                    .phoneFont(I.noteSize, .semibold)
            }
            .foregroundStyle(C.text)
            .padding(.horizontal, T.resumeSide)
            .phoneMinHeight(T.resumeHeight, text: I.noteSize)
            .background {
                Capsule().fill(C.raised)
                Capsule().strokeBorder(C.lineStrong, lineWidth: PhoneTheme.Metric.hairline)
            }
            .clipShape(Capsule())
            .fixedSize()
            .tapTarget(height: T.resumeHeight)
        }
        .buttonStyle(PhonePlainStyle())
        .disabled(!talk.available)
        .opacity(talk.available ? 1 : T.dimmed)
        .accessibilityLabel("Resume the talk")
        .accessibilityHint(talk.unavailable ?? "Takes up the talk that just ended")
        .accessibilityIdentifier("talk.resume")
    }
}

/// The voice settings in one line; a tap opens the Voice sheet (7.6).
private struct VoiceRow: View {
    var voice: IdeasVoiceValues
    var open: @MainActor @Sendable () -> Void

    var body: some View {
        Button { open() } label: {
            HStack(spacing: I.talkGap / 2) {
                Image(systemName: "person.wave.2")
                    .phoneFont(T.voiceIcon)
                    .accessibilityHidden(true)
                // Two lines at the large text sizes rather than a cut.
                Text(verbatim: voice.text)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Image(systemName: "chevron.right")
                    .phoneFont(T.chevron, .semibold)
                    .foregroundStyle(C.faint)
                    .accessibilityHidden(true)
            }
            .phoneFont(I.noteSize)
            .foregroundStyle(C.mute)
            .contentShape(Rectangle())
            .tapTarget(height: I.stopHeight)
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityLabel("Voice and music")
        .accessibilityValue("\(voice.voiceName), your music: \(voice.music.title)")
        .accessibilityHint("Opens the voice settings")
        .accessibilityIdentifier("talk.voice")
    }
}

struct TalkLine: View {
    var who: String
    var said: String
    var owner: Bool
    /// The talk runs: the lines are bright; after it they are quieter.
    var live: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: I.whoGap) {
            if !who.isEmpty {
                Text(who)
                    .phoneFont(I.whoSize, .medium)
                    .foregroundStyle(C.mute)
            }
            // What was said is text of a talk: shown as it is, never read as Markdown.
            Text(verbatim: said)
                .phoneFont(I.saidSize, owner ? .medium : .regular, lineHeight: I.saidLine)
                .foregroundStyle(live ? (owner ? C.text : C.body) : C.soft)
                .lineLimit(I.saidMaxLines)
                .truncationMode(.head)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: The field

private struct IdeaField: View {
    var save: @MainActor @Sendable (String) -> Bool
    /// Card A1501: the editor, with the text of the field as the title.
    var compose: @MainActor @Sendable (String) -> Void

    @Binding var text: String
    @FocusState private var focused: Bool
    @Environment(\.dynamicTypeSize) private var setting

    private var empty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func submit() {
        guard save(text) else { return }
        text = ""
    }

    var body: some View {
        let side = I.saveButton * PhoneTheme.factor(setting)
        HStack(spacing: 0) {
            ZStack(alignment: .leading) {
                if text.isEmpty {
                    Text(Self.placeholder)
                        .phoneFont(I.fieldSize)
                        .foregroundStyle(C.placeholder)
                        .lineLimit(1)
                        .accessibilityHidden(true)
                }
                TextField("", text: $text)
                    .textFieldStyle(.plain)
                    .phoneFont(I.fieldSize)
                    .foregroundStyle(C.text)
                    .tint(C.text)
                    .focused($focused)
                    .submitLabel(.done)
                    .onSubmit(submit)
                    .accessibilityLabel(Self.placeholder)
                    .accessibilityIdentifier("ideas.field")
            }
            .padding(.leading, I.fieldSide)
            // The whole editor: a title, details and photos. The text moves into it.
            Button {
                let moved = text
                text = ""
                focused = false
                compose(moved)
            } label: {
                Image(systemName: "square.and.pencil")
                    .phoneFont(PhoneTheme.Editor.composeIcon, .medium)
                    .foregroundStyle(C.soft)
                    .frame(width: side, height: side)
                    .tapTarget(width: side, height: side)
            }
            .buttonStyle(PhonePlainStyle())
            .padding(.leading, I.fieldButtonSide)
            .padding(.trailing, empty ? I.fieldButtonSide : 0)
            .accessibilityLabel("Write an idea")
            .accessibilityHint("Opens the editor, with a title, details and photos")
            .accessibilityIdentifier("ideas.compose")
            if !empty {
                Button(action: submit) {
                    Image(systemName: "arrow.up")
                        .phoneFont(I.saveIcon, .semibold)
                        .foregroundStyle(C.bg)
                        .frame(width: side, height: side)
                        .background(Circle().fill(C.text))
                        .tapTarget(width: side, height: side)
                }
                .buttonStyle(PhonePlainStyle())
                .padding(.horizontal, I.fieldButtonSide)
                .accessibilityLabel("Save the idea")
                .accessibilityIdentifier("ideas.save")
            }
        }
        .phoneMinHeight(I.fieldHeight, text: I.fieldSize)
        .background(RoundedRectangle(cornerRadius: I.fieldRadius, style: .continuous).fill(C.surface))
        .overlay(
            RoundedRectangle(cornerRadius: I.fieldRadius, style: .continuous)
                .strokeBorder(C.lineStrong, lineWidth: PhoneTheme.Metric.hairline))
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
    }

    static let placeholder = "Type an idea"
}

// MARK: The list

/// The tab before the first idea: how a talk goes, in three lines.
private struct EmptyIdeas: View {
    static let steps: [(symbol: String, text: String)] = [
        ("figure.walk", "Talk while you walk. Your music keeps playing, and the phone can lock."),
        ("bubble.left.and.text.bubble.right", "Bastion asks one sharp question at a time, pushes back, and saves each idea by itself."),
        ("macbook.and.iphone", "Every idea is kept on your Mac, with its transcript. Read it here or there."),
    ]

    @Environment(\.dynamicTypeSize) private var setting

    var body: some View {
        let box = I.stepBox * PhoneTheme.factor(setting)
        VStack(alignment: .leading, spacing: I.stepsGap) {
            ForEach(Array(Self.steps.enumerated()), id: \.offset) { _, step in
                HStack(alignment: .center, spacing: I.stepGap) {
                    Image(systemName: step.symbol)
                        .phoneFont(I.stepIcon, .medium)
                        .foregroundStyle(C.soft)
                        .frame(width: box, height: box)
                        .background(RoundedRectangle(cornerRadius: I.stepRadius, style: .continuous).fill(C.raised))
                        .accessibilityHidden(true)
                    Text(step.text)
                        .phoneFont(I.stepSize, lineHeight: I.stepLine)
                        .foregroundStyle(C.body)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(.horizontal, PhoneTheme.Metric.side)
        .padding(.top, I.stepsTop)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("ideas.empty")
    }
}

struct IdeaRowView: View {
    var row: IdeaRow
    /// Card A1501: reads the first photo when the row comes on screen.
    var load: @MainActor @Sendable (_ photoID: String) async -> Void = { _ in }

    nonisolated static let pendingText = "Not sent yet"

    var body: some View {
        HStack(alignment: .center, spacing: PhoneTheme.Editor.thumbGap) {
            // Card A1803: the bulb, as a post has its author's photo.
            IdeaBadge()
            lines
            if let thumb = row.thumb {
                IdeaPhotoSquare(tile: thumb, side: PhoneTheme.Editor.thumb, radius: PhoneTheme.Editor.thumbRadius)
                    .task(id: thumb.id) {
                        if thumb.picture == nil { await load(thumb.id) }
                    }
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, W.rowVertical)
        .frame(maxWidth: .infinity, minHeight: W.rowMinHeight, alignment: .leading)
    }

    private var lines: some View {
        VStack(alignment: .leading, spacing: W.rowLineGap) {
            HStack(alignment: .firstTextBaseline, spacing: W.detailGap) {
                Text(verbatim: row.title)
                    .phoneFont(W.nameSize, .medium)
                    .foregroundStyle(C.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                Text(row.age)
                    .phoneFont(W.ageSize)
                    .foregroundStyle(C.mute)
                    .lineLimit(1)
                    .fixedSize()
            }
            HStack(alignment: .firstTextBaseline, spacing: W.detailGap) {
                // An idea of one line says where it came from, so every row has two lines.
                secondLine
                    .phoneFont(W.detailSize)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                if row.pending {
                    Text(Self.pendingText)
                        .phoneFont(I.pendingSize, .medium)
                        .foregroundStyle(C.amber)
                        .lineLimit(1)
                        .fixedSize()
                        .accessibilityIdentifier("idea.\(row.id).pending")
                }
            }
        }
    }

    /// The first line of the idea, else its source; with the mark and site
    /// of its link first, for an idea with a link and no photo.
    private var secondLine: Text {
        let said = row.line.isEmpty
            ? Text(verbatim: row.source).foregroundColor(C.mute) : Text(verbatim: row.line).foregroundColor(C.soft)
        guard let site = row.site else { return said }
        let link = Text(Image(systemName: "link")).foregroundColor(C.mute) + Text(verbatim: " \(site)").foregroundColor(C.mute)
        return row.line.isEmpty ? link : link + Text("  ·  ").foregroundColor(C.faint) + said
    }
}

// MARK: The values from the store

extension IdeasScreen {
    /// The sections of the list: Today, Yesterday, Previous 7 days and
    /// Earlier, each newest first, with the age of each idea at `now`.
    /// `tile` gives the first photo of an idea as the phone has it (card
    /// A1501): the root fills it from the cache, a picture from the sample.
    nonisolated static func sections(
        _ ideas: [PhoneIdea], pending: Set<String>, now: Date, calendar: Calendar = .current,
        tile: (PhoneIdeaPhoto) -> IdeaPhotoTile = { IdeaPhotoTile(id: $0.photoID, width: $0.width, height: $0.height) }
    ) -> [IdeaSection] {
        var sections: [IdeaSection] = []
        for idea in ideas.sorted(by: IdeasStore.newestFirst) {
            let title = sectionTitle(idea.created, now: now, calendar: calendar)
            let row = IdeaRow(
                id: idea.ideaID, title: idea.title, line: idea.firstLine,
                age: PhoneFormat.age(seconds: max(0, Int(now.timeIntervalSince(idea.created)))), pending: pending.contains(idea.ideaID),
                source: IdeaValues.sourceName(idea.source), thumb: idea.photos.first.map(tile),
                site: idea.photos.isEmpty ? IdeaLinkValues.of(idea.url)?.site : nil, photoCount: idea.photos.count,
                share: IdeaShare.text(title: idea.title, body: idea.body, summary: idea.summary, url: idea.url), createdMs: idea.createdMs,
                body: idea.body, summary: idea.summary, transcript: idea.transcript,
                buildIdea: pending.contains(idea.ideaID) ? nil : idea)
            if sections.last?.title == title {
                sections[sections.count - 1].rows.append(row)
            } else {
                sections.append(IdeaSection(title: title, rows: [row]))
            }
        }
        return sections
    }

    nonisolated static func sectionTitle(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let today = calendar.startOfDay(for: now)
        let day = calendar.startOfDay(for: date)
        let days = calendar.dateComponents([.day], from: day, to: today).day ?? 0
        switch days {
        case ..<1: return "Today"
        case 1: return "Yesterday"
        case ..<8: return "Previous 7 days"
        default: return "Earlier"
        }
    }

    /// The note above the list: none once the list came; else why it did not.
    nonisolated static func note(list: IdeasListState, hostReady: Bool, hostName: String) -> IdeasNote? {
        switch list {
        case .loaded: return nil
        case .loading: return .loading
        case .failed(let reason): return .failed(reason)
        case .notLoaded: return hostReady ? .loading : .notConnected(host: hostName)
        }
    }
}
