import BastionKit
import SwiftUI

#if os(iOS)
import UIKit
#endif

// Card A1803 (CONTRACTS-18.md 7). One post bookmarked on X, as X draws it,
// in one column: the author, the text with its links, `@names` and `#tags`,
// the photos (a tap opens them full screen, as the photos of an idea), a
// video played inline, the quoted post, the date and the counts as plain
// text, the folders, then Open on X and Build it. Card A1805 (CONTRACTS-18.md
// 11.5): Read / Unread and the Category menu in its bar, the category beside
// the folders, and why a mark did not hold over Open on X.

private typealias C = PhoneTheme.Color
private typealias H = PhoneTheme.Head
private typealias I = PhoneTheme.Ideas
private typealias T = PhoneTheme.Talks
private typealias X = PhoneTheme.X

/// What the screen of a post does.
struct XPostActions: Sendable {
    var back: @MainActor @Sendable () -> Void = {}
    /// Loads a picture at a size: the photos of the screen, then full screen.
    var load: @MainActor @Sendable (_ id: String, _ size: PhotoSize) async -> Void = { _, _ in }
    var videoFile: @MainActor @Sendable (_ key: String) async throws -> URL = { _ in throw XMediaError.unknown }
    /// `start_build` with the ask's ID (5.1).
    var startBuild: @MainActor @Sendable (_ request: BuildRequest, _ askID: String) async throws -> Void = { _, _ in }
    /// The link of "Started in <project>": the Asks page.
    var showAsks: @MainActor @Sendable () -> Void = {}
    /// The tile of a picture at full size, for the viewer.
    var fullTile: @MainActor @Sendable (_ tile: IdeaPhotoTile) -> IdeaPhotoTile = { $0 }
    /// Card A1805: a mark of the post (11.3), on screen at once, then on the host.
    var mark: @MainActor @Sendable (_ postID: String, _ mark: XMark) -> Void = { _, _ in }
}

struct XPostScreen: View {
    var values: XPostValues
    var build: BuildItChoices
    var actions = XPostActions()
    /// The Build it sheet shows at first: the pictures.
    var building = false

    @State private var sheet: Bool
    @State private var viewing: Int?
    @State private var started: BuildStartedNote?
    @Environment(\.phoneBuildReceipt) private var receipt
    /// The post that "New category…" asks a name for.
    @State private var naming: String?

    init(values: XPostValues, build: BuildItChoices, actions: XPostActions = XPostActions(), building: Bool = false) {
        self.values = values
        self.build = build
        self.actions = actions
        self.building = building
        _sheet = State(initialValue: building)
    }

    private var post: XPostContent { values.post }

    var body: some View {
        VStack(spacing: 0) {
            head
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    author
                        .padding(.top, X.postTop)
                    if !post.text.isEmpty {
                        XPostText(post: post, size: X.postTextSize, line: X.postTextLine)
                            .padding(.top, X.postTextTop)
                            .accessibilityIdentifier("xPost.text")
                    }
                    if !post.media.isEmpty {
                        XMediaGrid(media: post.media, tiles: values.media, actions: mediaActions)
                            .padding(.top, X.mediaTop)
                    }
                    if let quoted = post.quoted {
                        XQuotedCard(post: quoted, avatar: values.quotedAvatar, media: values.quotedMedia, date: values.quotedDate, actions: mediaActions)
                            .padding(.top, X.quoteTop)
                    }
                    dateLine
                        .padding(.top, X.dateTop)
                    stats
                    folders
                    Text(values.saved)
                        .phoneFont(I.metaSize)
                        .foregroundStyle(C.mute)
                        .padding(.top, values.folders.isEmpty && values.category.isEmpty ? X.foldersTop : X.savedTop)
                        .accessibilityIdentifier("xPost.saved")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, PhoneTheme.Metric.side)
                .padding(.bottom, I.bottom)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { bar }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(C.bg.ignoresSafeArea())
        .phoneKeepsSwipeBack()
        .sheet(isPresented: $sheet) {
            BuildItSheet(
                source: source, choices: build,
                start: { [build, $started] request, askID in
                    try await BuildStartedNote.start(request, askID, choices: build, receipt: receipt, in: $started) {
                        try await actions.startBuild(request, askID)
                    }
                })
        }
        #if os(iOS)
        .fullScreenCover(isPresented: Binding(get: { viewing != nil }, set: { if !$0 { viewing = nil } })) {
            let photos = values.photos
            IdeaPhotoViewer(
                values: IdeaPhotoViewerValues(
                    photos: photos.map { actions.fullTile($0.tile) }, start: photos.firstIndex { $0.place == viewing } ?? 0),
                close: { viewing = nil }, load: { await actions.load($0, .full) })
        }
        #endif
        .xNewCategoryAlert(postID: $naming) { [actions] postID, name in actions.mark(postID, .category(name)) }
        .onChange(of: viewing) { started = nil }
        .onChange(of: naming) { started = nil }
        .onChange(of: sheet) { if sheet { started = nil } }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.xPost")
    }

    private var mediaActions: XMediaActions {
        XMediaActions(
            open: { [$viewing] place in $viewing.wrappedValue = place }, load: { [actions] in await actions.load($0, .large) },
            videoFile: actions.videoFile)
    }

    private var source: BuildItSource {
        .post(
            id: post.id, name: post.authorName, username: post.username, verified: post.verified,
            line: post.shown.split(whereSeparator: \.isNewline).first.map(String.init) ?? "", avatar: values.avatar)
    }

    // MARK: Parts

    private var head: some View {
        HStack(spacing: 0) {
            Button { actions.back() } label: {
                HStack(spacing: 0) {
                    Image(systemName: "chevron.left")
                        .phoneFont(H.backIcon, .semibold)
                        .frame(minWidth: PhoneTheme.Metric.tap, minHeight: PhoneTheme.Metric.tap)
                    Text("Ideas")
                        .phoneFont(H.titleSize, .medium)
                }
                .foregroundStyle(C.soft)
                .padding(.trailing, PhoneTheme.Metric.side)
                .contentShape(Rectangle())
            }
            .buttonStyle(PhonePlainStyle())
            .accessibilityLabel("Back to the ideas")
            .accessibilityIdentifier("back")
            Spacer(minLength: 0)
            readButton
            categoryMenu
            ShareLink(item: post.link) {
                Image(systemName: "square.and.arrow.up")
                    .phoneFont(H.terminalIcon, .medium)
                    .foregroundStyle(C.soft)
                    .frame(minWidth: PhoneTheme.Metric.tap, minHeight: PhoneTheme.Metric.tap)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PhonePlainStyle())
            .padding(.trailing, PhoneTheme.Metric.side - 12)
            .accessibilityLabel("Share the post")
            .accessibilityIdentifier("xPost.share")
        }
        .frame(minHeight: H.height)
    }

    /// The photo, the name with its check, and `@username` under it; X's
    /// mark at the right.
    private var author: some View {
        HStack(alignment: .center, spacing: X.avatarGap) {
            XAvatar(tile: values.avatar, name: post.authorName, size: X.headAvatar, ring: C.bg, load: { [actions] in await actions.load($0, .thumb) })
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: X.checkGap + 1) {
                    Text(verbatim: post.authorName)
                        .phoneFont(X.headNameSize, .bold)
                        .foregroundStyle(C.text)
                        .lineLimit(1)
                    if post.verified { XVerified(size: X.headCheck) }
                }
                Text(verbatim: "@\(post.username)")
                    .phoneFont(X.headHandleSize)
                    .foregroundStyle(C.mute)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            XLogo().mark(C.soft)
                .frame(width: X.headLogo, height: X.headLogo)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(post.authorName)\(post.verified ? ", verified" : ""), @\(post.username)")
        .accessibilityIdentifier("xPost.author")
    }

    /// "09:12 · 24 Nov 2026 · 112K Views".
    private var dateLine: some View {
        var line = Text(values.posted).foregroundColor(C.mute)
        if post.metrics.views > 0 {
            line = line + Text(" · ").foregroundColor(C.mute) + Text(XFormat.count(post.metrics.views)).foregroundColor(C.text).fontWeight(.semibold)
                + Text(" Views").foregroundColor(C.mute)
        }
        return line
            .phoneFont(X.dateSize)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("xPost.date")
    }

    /// The counts of the day it was saved, as text: never buttons.
    @ViewBuilder private var stats: some View {
        let counts = XPostScreen.counts(post.metrics)
        if !counts.isEmpty {
            counts.enumerated().reduce(Text("")) { line, item in
                let (index, count) = item
                return line + Text(index == 0 ? "" : "    ") + Text(count.value).foregroundColor(C.text).fontWeight(.semibold)
                    + Text("\u{00A0}\(count.label)").foregroundColor(C.mute)
            }
            .phoneFont(X.statsSize, lineHeight: 22)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, X.statsVertical)
            .overlay(alignment: .top) { PhoneHairline() }
            .overlay(alignment: .bottom) { PhoneHairline() }
            .padding(.top, X.statsTop)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(counts.map { "\($0.value) \($0.label)" }.joined(separator: ", "))
            .accessibilityIdentifier("xPost.stats")
        }
    }

    /// Each count that is not zero, with its name as X writes it.
    nonisolated static func counts(_ metrics: XPostContent.Metrics) -> [(value: String, label: String)] {
        [
            (metrics.replies, "Replies", "Reply"), (metrics.reposts, "Reposts", "Repost"), (metrics.quotes, "Quotes", "Quote"),
            (metrics.likes, "Likes", "Like"), (metrics.bookmarks, "Bookmarks", "Bookmark"),
        ]
        .filter { $0.0 > 0 }
        .map { (XFormat.count($0.0), $0.0 == 1 ? $0.2 : $0.1) }
    }

    /// Read or Unread: the envelope with the dot of a post not read; a tap
    /// marks it the other way.
    private var readButton: some View {
        Button { actions.mark(post.id, .read(!values.isRead)) } label: {
            Image(systemName: values.isRead ? "envelope.open" : "envelope")
                .phoneFont(H.terminalIcon - 1, .medium)
                .foregroundStyle(C.soft)
                .overlay(alignment: .topTrailing) {
                    if !values.isRead { XUnreadDot().offset(x: X.unreadDot / 2, y: -X.unreadDot / 3) }
                }
                .frame(minWidth: PhoneTheme.Metric.tap, minHeight: PhoneTheme.Metric.tap)
                .contentShape(Rectangle())
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityLabel(XMarkWords.toggle(unread: !values.isRead))
        .accessibilityValue(values.isRead ? "Read" : "Unread")
        .accessibilityIdentifier("xPost.read")
    }

    /// Category: None, each category of the host, New category…
    private var categoryMenu: some View {
        Menu {
            XCategoryItems(
                current: values.category, categories: values.categories, choose: { [actions, post] in actions.mark(post.id, .category($0)) },
                new: { [$naming, post] in $naming.wrappedValue = post.id })
        } label: {
            Image(systemName: values.category.isEmpty ? "tag" : "tag.fill")
                .phoneFont(H.terminalIcon - 1, .medium)
                .foregroundStyle(C.soft)
                .frame(minWidth: PhoneTheme.Metric.tap, minHeight: PhoneTheme.Metric.tap)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(PhonePlainStyle())
        .accessibilityLabel(XMarkWords.category)
        .accessibilityValue(values.category.isEmpty ? XMarkWords.none : values.category)
        .accessibilityIdentifier("xPost.category")
    }

    @ViewBuilder private var folders: some View {
        if !values.folders.isEmpty || !values.category.isEmpty {
            HStack(spacing: 6) {
                if !values.category.isEmpty { XPostChip(icon: "tag.fill", name: values.category) }
                ForEach(values.folders, id: \.self) { name in
                    XPostChip(icon: "folder", name: name)
                }
            }
            .padding(.top, X.foldersTop)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(spokenChips)
            .accessibilityIdentifier("xPost.folders")
        }
    }

    /// "Category: To try, folders: Agents".
    private var spokenChips: String {
        [
            values.category.isEmpty ? "" : "Category: \(values.category)",
            values.folders.isEmpty ? "" : (values.category.isEmpty ? "Folders: " : "folders: ") + values.folders.joined(separator: ", "),
        ].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// Open on X and Build it, pinned at the bottom; "Started in <project>"
    /// over them after a Build it.
    private var bar: some View {
        VStack(spacing: 0) {
            if started != nil {
                BuildStartedBanner(shown: $started, showAsks: actions.showAsks)
                    .padding(.bottom, X.bannerBottom)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if let failure = values.failure {
                XMarkFailureLine(text: failure)
                    .padding(.horizontal, 2)
                    .padding(.bottom, X.bannerBottom)
            }
            HStack(spacing: X.barGap) {
                OpenOnXButton(link: post.link)
                Button { sheet = true } label: {
                    HStack(spacing: I.talkGap - 2) {
                        Image(systemName: "hammer.fill")
                            .phoneFont(X.barIcon, .semibold)
                        Text("Build it")
                            .phoneFont(T.barSize, .semibold)
                    }
                    .foregroundStyle(C.bg)
                    .frame(maxWidth: .infinity)
                    .phoneMinHeight(T.barHeight, text: T.barSize)
                    .background(RoundedRectangle(cornerRadius: T.barRadius, style: .continuous).fill(C.accent))
                    .contentShape(RoundedRectangle(cornerRadius: T.barRadius, style: .continuous))
                }
                .buttonStyle(PhonePlainStyle())
                .accessibilityHint("Starts an agent on this post in one of your projects")
                .accessibilityIdentifier("xPost.build")
            }
        }
        .padding(.horizontal, PhoneTheme.Metric.side)
        .padding(.top, T.barTop)
        .padding(.bottom, T.barBottom)
        .background(C.bg.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) {
            LinearGradient(colors: [C.bg.opacity(0), C.bg], startPoint: .top, endPoint: .bottom)
                .frame(height: PhoneTheme.Chat.fade)
                .offset(y: -PhoneTheme.Chat.fade)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

/// The text of a post with its links, `@names` and `#tags` in the color of
/// links. The JSON is data of the host (CONTRACTS-7.md 9.4): a part is a link
/// only when `SafeLink` takes its target, and a tap goes through
/// `SafeLink.activate`, so the target shows first when the text differs.
struct XPostText: View {
    var post: XPostContent
    var size: CGFloat
    var line: CGFloat

    @Environment(\.openURL) private var openURL
    /// The link whose target shows before it opens.
    @State private var confirming: SafeLink?

    var body: some View {
        Text(Self.attributed(post.segments))
            .phoneFont(size, lineHeight: line)
            .foregroundStyle(C.text)
            .tint(X.link)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.openURL, OpenURLAction { url in
                switch Self.tap(url, in: post.segments) {
                case .open(let link):
                    link.open { openURL($0) }
                    return .handled
                case .confirm(let link):
                    confirming = link
                    return .handled
                case .ignore:
                    return .discarded
                }
            })
            .confirmationDialog(
                confirming?.url.absoluteString ?? "", isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
                titleVisibility: .visible, presenting: confirming
            ) { link in
                Button("Open") { link.open { openURL($0) } }
                Button("Cancel", role: .cancel) {}
            }
    }

    /// The segments as one text: the plain parts as they are (never read
    /// as Markdown); a link, a name or a tag as a link when `SafeLink` takes
    /// its target, else as plain text.
    nonisolated static func attributed(_ segments: [XPostContent.Segment]) -> AttributedString {
        var text = AttributedString()
        for segment in segments {
            switch segment {
            case .text(let plain):
                text += AttributedString(plain)
            case .link(let shown, let url), .mention(let shown, let url), .hashtag(let shown, let url):
                var part = AttributedString(shown)
                if let link = SafeLink(url) {
                    part.link = link.url
                    part.foregroundColor = X.link
                }
                text += part
            }
        }
        return text
    }

    /// What a tap on `url` does.
    enum Tap: Equatable {
        /// Its text is its target: it opens.
        case open(SafeLink)
        /// Its text is not its target: the target shows first.
        case confirm(SafeLink)
        /// Not a link of this post that may open: nothing.
        case ignore
    }

    /// A tap on `url` in the text: only a link of the post that `SafeLink`
    /// takes, through `SafeLink.activate`. A tap names its target, not its
    /// part: when several parts go to it, the target shows first if any of
    /// them reads otherwise.
    @MainActor static func tap(_ url: URL, in segments: [XPostContent.Segment]) -> Tap {
        let shown = segments.compactMap { segment -> String? in
            switch segment {
            case .text: nil
            case .link(let text, let target), .mention(let text, let target), .hashtag(let text, let target): target == url ? text : nil
            }
        }
        guard let first = shown.first, let link = SafeLink(url) else { return .ignore }
        var result = Tap.ignore
        link.activate(
            shown: shown.first { link.needsConfirmation(shown: $0) } ?? first, open: { _ in result = .open(link) },
            confirm: { result = .confirm($0) })
        return result
    }
}

/// A post quoted inside another: its author in one line, its text, its
/// media; a tap opens it on X.
struct XQuotedCard: View {
    var post: XPostContent
    var avatar: IdeaPhotoTile?
    var media: [IdeaPhotoTile]
    var date: String
    var actions: XMediaActions

    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { XOpen.onX(post.link, openURL: openURL) } label: {
                VStack(alignment: .leading, spacing: X.quoteGap) {
                    HStack(spacing: X.quoteGap) {
                        XAvatar(tile: avatar, name: post.authorName, size: X.quoteAvatar, load: actions.load)
                        XAuthorLine(name: post.authorName, username: post.username, verified: post.verified, date: date, size: X.quoteTextSize)
                    }
                    if !post.text.isEmpty {
                        Text(verbatim: post.shown)
                            .phoneFont(X.quoteTextSize, lineHeight: X.quoteTextLine)
                            .foregroundStyle(C.body)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(X.quoteInside)
                .contentShape(Rectangle())
            }
            .buttonStyle(PhonePlainStyle())
            .accessibilityElement(children: .combine)
            .accessibilityHint("Opens the quoted post on X")
            if !post.media.isEmpty {
                XMediaGrid(media: post.media, tiles: media, radius: 0, actions: XMediaActions(load: actions.load, videoFile: actions.videoFile))
                    .overlay(alignment: .top) { PhoneHairline() }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: X.mediaRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: X.mediaRadius, style: .continuous).strokeBorder(C.lineStrong, lineWidth: PhoneTheme.Metric.hairline))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("xPost.quoted")
    }
}

/// Opens a post on X: in the app of X when the phone has it, else in Safari.
/// The address is the post's own (`https://x.com/<username>/status/<id>`),
/// and still opens only when `SafeLink` takes it.
enum XOpen {
    @MainActor static func onX(_ address: URL, openURL: OpenURLAction) {
        guard let link = SafeLink(address) else { return }
        link.open { url in
            #if os(iOS)
            UIApplication.shared.open(url, options: [.universalLinksOnly: true]) { opened in
                if !opened { UIApplication.shared.open(url) }
            }
            #else
            openURL(url)
            #endif
        }
    }
}

/// "Open on X", beside Build it.
struct OpenOnXButton: View {
    var link: URL

    @Environment(\.openURL) private var openURL

    var body: some View {
        Button { XOpen.onX(link, openURL: openURL) } label: {
            HStack(spacing: I.talkGap - 2) {
                XLogo().mark(C.text)
                    .frame(width: X.barIcon - 1, height: X.barIcon - 1)
                Text("Open on X")
                    .phoneFont(T.barSize, .semibold)
            }
            .foregroundStyle(C.text)
            .frame(maxWidth: .infinity)
            .phoneMinHeight(T.barHeight, text: T.barSize)
            .background(RoundedRectangle(cornerRadius: T.barRadius, style: .continuous).fill(C.raised))
            .overlay(RoundedRectangle(cornerRadius: T.barRadius, style: .continuous).strokeBorder(C.lineStrong, lineWidth: PhoneTheme.Metric.hairline))
            .contentShape(RoundedRectangle(cornerRadius: T.barRadius, style: .continuous))
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityHint("Opens the post in the app of X, or in Safari")
        .accessibilityIdentifier("xPost.openOnX")
    }
}

/// "Started in <project>" after a Build it (6.3), by its ask.
struct BuildStartedNote: Equatable, Sendable {
    var askID: String
    var project: String
    var receipt: PhoneBuildReceipt.Confirmed?
    var checking = false
    var message: String?

    @MainActor static func start(_ request: BuildRequest, _ askID: String, choices: BuildItChoices,
                                 receipt: PhoneBuildReceipt?, in shown: Binding<BuildStartedNote?>,
                                 submit: @MainActor () async throws -> Void) async throws {
        let target = receipt?.target(request.source, request.projectID, request.agent)
        shown.wrappedValue = nil
        try await submit()
        if let receipt, receipt.ideas.x.latestBuild != askID { return }
        let project = choices.projects.first { $0.id == request.projectID }?.name ?? ""
        var note = BuildStartedNote(askID: askID, project: project)
        if let target, target.version == request.version {
            note.receipt = receipt?.confirm(target, askID: askID)
        }
        if receipt != nil && note.receipt == nil { note.message = "Chat unconfirmed. Check Asks." }
        show(note, in: shown)
    }

    /// A verified build may take longer than a toast to produce a chat.
    /// Its actions stay with this visit. Other notices still expire.
    @MainActor static func show(_ note: BuildStartedNote, in shown: Binding<BuildStartedNote?>, for seconds: Double = 6) {
        withAnimation(.spring(duration: 0.35)) { shown.wrappedValue = note }
        guard note.receipt == nil else { return }
        Task {
            do { try await Task.sleep(for: .seconds(seconds)) }
            catch is CancellationError { return }
            catch { ideasLog.error("Build receipt delay failed: \(String(describing: error), privacy: .private)") }
            note.dismiss(in: shown)
        }
    }

    @MainActor func dismiss(in shown: Binding<BuildStartedNote?>) {
        guard shown.wrappedValue == self else { return }
        withAnimation(.easeOut(duration: 0.25)) { shown.wrappedValue = nil }
    }
}

/// "Started in <project>" with a link to Asks, after a Build it (6.3).
struct BuildStartedBanner: View {
    @Binding var shown: BuildStartedNote?
    var showAsks: @MainActor @Sendable () -> Void
    @Environment(\.phoneBuildReceipt) private var receipt

    var body: some View {
        if let note = shown {
            let current = note.receipt.map { $0.askID == note.askID && receipt?.isCurrent($0) == true } ?? true
            VStack(alignment: .leading, spacing: 0) {
                line(note)
                if let receipt, note.receipt != nil {
                    Divider()
                    HStack {
                        Button {
                            Task { await receipt.open(note, in: $shown) }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "bubble.left")
                                Text(note.checking ? "Checking…" : "Open chat")
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right").phoneFont(X.bannerSize - 3, .bold)
                            }
                            .phoneFont(X.bannerSize, .semibold)
                            .foregroundStyle(C.accent)
                            .frame(minHeight: PhoneTheme.Metric.tap)
                            .contentShape(Rectangle())
                        }
                        .disabled(note.checking)
                        .accessibilityLabel(note.checking ? "Checking…" : "Open chat")
                        .accessibilityIdentifier("build.started.chat")
                        Button { note.dismiss(in: $shown) } label: {
                            Image(systemName: "xmark")
                                .phoneFont(X.bannerSize, .semibold)
                                .foregroundStyle(C.soft)
                                .frame(minWidth: PhoneTheme.Metric.tap, minHeight: PhoneTheme.Metric.tap)
                                .contentShape(Rectangle())
                        }
                        .keyboardShortcut(.cancelAction)
                        .accessibilityLabel("Dismiss build receipt")
                        .accessibilityIdentifier("build.started.dismiss")
                    }
                    .buttonStyle(PhonePlainStyle())
                    .accessibilityAction(.escape) { note.dismiss(in: $shown) }
                }
                if let message = note.message {
                    Text(verbatim: message)
                        .phoneFont(X.bannerSize)
                        .foregroundStyle(C.soft)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, X.bannerBottom)
                        .accessibilityIdentifier("build.started.message")
                }
            }
            .padding(.leading, 14)
            .padding(.trailing, 16)
            .background(RoundedRectangle(cornerRadius: X.bannerRadius, style: .continuous).fill(C.surface))
            .overlay(RoundedRectangle(cornerRadius: X.bannerRadius, style: .continuous).strokeBorder(C.lineStrong, lineWidth: PhoneTheme.Metric.hairline))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("build.started")
            .disabled(!current)
            .onChange(of: current, initial: true) { if !current { note.dismiss(in: $shown) } }
            .onDisappear { if note.receipt != nil { note.dismiss(in: $shown) } }
        }
    }

    private func line(_ note: BuildStartedNote) -> some View {
        let project = note.project
        return HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .phoneFont(X.bannerSize + 2)
                .foregroundStyle(C.add)
            Text(project.isEmpty ? "Started" : "Started in \(project)")
                .phoneFont(X.bannerSize, .medium)
                .foregroundStyle(C.text)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            Button {
                guard shown == note else { return }
                shown = nil
                showAsks()
            } label: {
                HStack(spacing: 3) {
                    Text("Asks")
                        .phoneFont(X.bannerSize, .semibold)
                    Image(systemName: "chevron.right")
                        .phoneFont(X.bannerSize - 3, .bold)
                }
                .foregroundStyle(C.accent)
                .frame(minHeight: PhoneTheme.Metric.tap)
                .contentShape(Rectangle())
            }
            .buttonStyle(PhonePlainStyle())
            .accessibilityLabel("See the asks")
            .accessibilityIdentifier("build.started.asks")
        }
        .phoneMinHeight(X.bannerHeight, text: X.bannerSize)
    }
}

/// A folder or the category of a post, under its counts.
private struct XPostChip: View {
    var icon: String
    var name: String

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .phoneFont(X.folderSize - 1)
                .foregroundStyle(C.mute)
            Text(verbatim: name)
                .phoneFont(X.folderSize, .medium)
                .foregroundStyle(C.body)
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .phoneMinHeight(X.folderHeight, text: X.folderSize)
        .background {
            Capsule().fill(C.raised)
            Capsule().strokeBorder(C.line, lineWidth: PhoneTheme.Metric.hairline)
        }
        .clipShape(Capsule())
    }
}
