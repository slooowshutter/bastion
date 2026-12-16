import BastionKit
import SwiftUI

// Card A1802 (CONTRACTS-18.md 6.2). A post of X as X draws it, in the
// Dashboard's own look (testing-ui/app/dashboard/pages/bookmarks.tsx): the
// round photo of its author, the name, X's blue check, "@username · 3h",
// the text with its links, @names and #tags in the accent color, the photos
// laid out as X lays them out, a video, the quoted post in a card, and the
// counts as plain words. The row of the list is the same post, short: three
// lines, and its first picture as a small square at the right.
// Card A1804 (CONTRACTS-18.md 11.4): a row has a dot in the accent color at
// its leading edge while its post is not read, as Mail's, and its category
// as a small label beside its folders; a right click marks it. The post in
// front has Mark as read and its Category menu beside Open on X (`DashboardXMarks.swift`).

/// The ids that the tests and the pictures find the parts by.
enum DashboardXID {
    static func row(_ key: DashboardRowKey) -> String { "ideas.post.\(key.hostID).\(key.id)" }
    static let front = "ideas.post"
    static let openOnX = "ideas.post.openOnX"
    static let buildIt = "ideas.buildIt"
    static let buildLine = "ideas.buildLine"
    static let openAsks = "ideas.openAsks"
    static let quoted = "ideas.post.quoted"
    static let media = "ideas.post.media"
    static let counts = "ideas.post.counts"
    static let line = "ideas.syncLine"
    static let openVault = "ideas.openVault"
    static let older = "ideas.olderPosts"
    static let search = "ideas.search"
    static let folders = "ideas.folders"
    /// Card A1804. The filters Unread and Category; a row's dot and label; the controls of the post in front.
    static let unread = "ideas.unread"
    static let categories = "ideas.categories"
    static let unreadDot = "ideas.post.unreadDot"
    static let categoryLabel = "ideas.post.categoryLabel"
    static let markRead = "ideas.post.markRead"
    static let category = "ideas.post.category"
    static let newCategory = "ideas.post.newCategory"
    static let markError = "ideas.post.markError"
    static func kind(_ kind: DashboardIdeasKind) -> String { "ideas.kind.\(kind.rawValue)" }
}

/// X's mark, from its own drawing on a 24-point square.
struct DashboardXMark: View {
    var size: CGFloat = 12
    let color: Color

    var body: some View {
        Self.path(size).fill(color, style: FillStyle(eoFill: true))
            .frame(width: size, height: size)
            .accessibilityLabel("X")
    }

    static func path(_ size: CGFloat) -> Path {
        var path = Path()
        let outer: [CGPoint] = [
            CGPoint(x: 18.244, y: 2.25), CGPoint(x: 21.552, y: 2.25), CGPoint(x: 14.325, y: 10.51), CGPoint(x: 22.827, y: 21.75),
            CGPoint(x: 16.17, y: 21.75), CGPoint(x: 10.956, y: 14.933), CGPoint(x: 4.99, y: 21.75), CGPoint(x: 1.68, y: 21.75),
            CGPoint(x: 9.41, y: 12.915), CGPoint(x: 1.254, y: 2.25), CGPoint(x: 8.08, y: 2.25), CGPoint(x: 12.793, y: 8.481),
        ]
        let inner: [CGPoint] = [CGPoint(x: 17.083, y: 19.77), CGPoint(x: 18.916, y: 19.77), CGPoint(x: 7.084, y: 4.126), CGPoint(x: 5.117, y: 4.126)]
        path.addLines(outer)
        path.closeSubpath()
        path.addLines(inner)
        path.closeSubpath()
        return path.applying(CGAffineTransform(scaleX: size / 24, y: size / 24))
    }
}

/// X's check of a verified account: a white mark on its blue seal.
struct DashboardXVerified: View {
    var size: CGFloat = 13

    var body: some View {
        Image(systemName: "checkmark.seal.fill")
            .symbolRenderingMode(.palette)
            .foregroundStyle(DashboardXMetrics.onPicture, DashboardXMetrics.blue)
            .font(.system(size: size, weight: .regular))
            .accessibilityLabel("Verified account")
    }
}

/// The badge of an idea in the list: a bulb on a tile, where a post has its author's photo.
struct DashboardIdeaBadge: View {
    let look: DashboardLook
    var size: CGFloat = 32

    var body: some View {
        Image(systemName: "lightbulb")
            .font(.system(size: size * 0.4, weight: .medium))
            .foregroundStyle(look.body)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).fill(look.wash))
            .overlay(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).strokeBorder(look.hairline, lineWidth: 0.5))
            .accessibilityLabel("Idea")
    }
}

/// An author's round photo, from X; until it comes, or when it cannot, their initials on a color of their own. With
/// `badge`, X's mark at its corner: the row is a post of X.
struct DashboardXAvatar: View {
    @ObservedObject var media: DashboardXMedia
    let url: URL?
    let name: String
    let username: String
    let size: CGFloat
    let look: DashboardLook
    var badge = false

    var body: some View {
        let picture = url.flatMap { media.picture(.avatar($0)) }
        ZStack(alignment: .bottomTrailing) {
            Group {
                if let image = picture?.image {
                    Image(decorative: image, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
                } else {
                    monogram
                }
            }
            .frame(width: size, height: size)
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(look.hairline, lineWidth: 0.5))
            if badge {
                let side = (size * 0.44).rounded()
                DashboardXMark(size: side * 0.56, color: Color(look.tokens.window))
                    .frame(width: side, height: side)
                    .background(Circle().fill(look.strong))
                    .overlay(Circle().strokeBorder(DashboardLook.mix(look.tokens.raised, 0.16, look.tokens.sheet), lineWidth: 1.5))
                    .offset(x: side * 0.22, y: side * 0.18)
            }
        }
        .frame(width: size, height: size)
        .onAppear { media.want(avatar: url) }
        .accessibilityHidden(true)
    }

    /// The initials on a color made from the username, so an author keeps one color.
    private var monogram: some View {
        let words = name.split(separator: " ").prefix(2)
        let initials = words.compactMap(\.first).map(String.init).joined().uppercased()
        var hash: UInt32 = 5381
        for unit in username.lowercased().utf8 { hash = hash &* 33 &+ UInt32(unit) }
        let hue = Double(hash % 360) / 360
        return ZStack {
            Circle().fill(DashboardXMetrics.monogram(hue: hue))
            Text(initials.isEmpty ? "X" : initials)
                .font(.system(size: size * 0.38, weight: .semibold))
                .foregroundStyle(DashboardXMetrics.onPicture.opacity(0.92))
        }
    }
}

/// The text of a post: its links, @names and #tags in the accent color, each a link (to the page, to its profile on
/// X, to the tag on X). As the chat draws the links of an answer (`ChatListView`): only an `http` or `https` address
/// is a link, the whole address shows under the pointer before a click (the shown text is X's short form), AppKit
/// never opens one by itself, and a click opens only a web address.
struct DashboardXText: View {
    let segments: [XPostContent.Segment]
    let look: DashboardLook
    var size: CGFloat = 14.5

    var body: some View {
        DashboardXTextView(text: Self.attributed(segments, look: look, size: size), linkColor: look.tokens.accent.color())
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The text with its links: a link only for a web address, with that address as its tool tip.
    static func attributed(_ segments: [XPostContent.Segment], look: DashboardLook, size: CGFloat) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = (size * 0.3).rounded()
        let plain: [NSAttributedString.Key: Any] = [
            .font: look.tokens.font(size), .foregroundColor: look.tokens.text.color(0.97), .paragraphStyle: paragraph,
        ]
        let out = NSMutableAttributedString()
        for segment in segments {
            switch segment {
            case .text(let text):
                out.append(NSAttributedString(string: text, attributes: plain))
            case .link(let shown, let url), .mention(let shown, let url), .hashtag(let shown, let url):
                var attributes = plain
                if let web = DashboardXLinks.web(url) {
                    attributes[.link] = web
                    attributes[.toolTip] = web.absoluteString
                    attributes[.foregroundColor] = look.tokens.accent.color()
                }
                out.append(NSAttributedString(string: shown, attributes: attributes))
            }
        }
        return out
    }
}

/// The links of a post's text: which open, and how.
@MainActor
enum DashboardXLinks {
    /// Opens a web address in the browser. A test keeps the call instead.
    static var open: @MainActor (URL) -> Void = { NSWorkspace.shared.open($0) }

    /// `url` when it is an `http` or `https` address with a host; nil for anything else (`file:`, `javascript:`, an
    /// app's scheme), which is then plain text.
    nonisolated static func web(_ url: URL) -> URL? {
        guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), !(url.host ?? "").isEmpty else { return nil }
        return url
    }
}

/// The text of a post in a text view of AppKit, as the chat's: selectable, its links with their address as tool tip,
/// a click on one opened by the page, never by AppKit.
struct DashboardXTextView: NSViewRepresentable {
    let text: NSAttributedString
    let linkColor: NSColor

    func makeNSView(context: Context) -> NSTextView {
        let view = NSTextView(frame: .zero)
        view.isEditable = false
        view.isSelectable = true
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isRichText = true
        view.focusRingType = .none
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        view.delegate = context.coordinator
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        update(view)
        return view
    }

    func updateNSView(_ view: NSTextView, context: Context) {
        update(view)
    }

    private func update(_ view: NSTextView) {
        view.linkTextAttributes = [.foregroundColor: linkColor, .cursor: NSCursor.pointingHand]
        if view.textStorage?.isEqual(to: text) != true { view.textStorage?.setAttributedString(text) }
    }

    /// As high as the text at the width offered.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: NSTextView, context: Context) -> CGSize? {
        guard let container = view.textContainer, let layout = view.layoutManager else { return nil }
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 640
        let drawn = container.containerSize
        container.containerSize = NSSize(width: max(1, width), height: .greatestFiniteMagnitude)
        layout.ensureLayout(for: container)
        let height = ceil(layout.usedRect(for: container).height)
        // A width offered is only a question. Card A1804: left at a narrow one, a pane laid out again (a mark's line
        // under the bar) at the same width drew the text one letter a line, out of sight.
        container.containerSize = drawn
        return CGSize(width: width, height: height)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, NSTextViewDelegate {
        /// True always: AppKit never opens a link by itself. Only a web address opens.
        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            MainActor.assumeIsolated {
                if let url = link as? URL, let web = DashboardXLinks.web(url) { DashboardXLinks.open(web) }
            }
            return true
        }
    }
}

/// The author of a post on one line: the name, the check, "@username · 3h".
struct DashboardXAuthorLine: View {
    let values: DashboardXPostValues
    let look: DashboardLook
    var size: CGFloat = 13

    var body: some View {
        HStack(alignment: .center, spacing: 4) {
            Text(values.name).font(look.ui(size, .semibold)).foregroundStyle(look.strong).lineLimit(1).layoutPriority(2)
            if values.verified { DashboardXVerified(size: size) }
            if !values.username.isEmpty {
                Text(values.username).font(look.ui(size - 0.5)).foregroundStyle(look.soft).lineLimit(1).truncationMode(.tail).layoutPriority(0)
            }
            if !values.when.isEmpty {
                Text("·").font(look.ui(size - 0.5)).foregroundStyle(look.faint)
                Text(values.when).font(look.ui(size - 0.5)).monospacedDigit().foregroundStyle(look.soft).fixedSize().layoutPriority(1)
            }
        }
    }
}

// MARK: - The row

/// A post in the list: its author's photo with X's mark, the author's line, three lines of its text, its folders, and
/// its first picture as a small square at the right. Card A1804: the dot of a post not read in the row's leading
/// gutter, its category beside its folders, a mark that failed under its text, and Mark as Read and Category on a
/// right click.
struct DashboardXPostRow: View {
    @ObservedObject var model: DashboardModel
    let ideas: DashboardIdeas
    let x: DashboardX
    @ObservedObject var media: DashboardXMedia
    let row: DashboardXRow
    let folders: [String]
    /// Card A1804. Why its last mark did not take.
    let markError: String?
    let isOn: Bool
    @State private var hovering = false

    var body: some View {
        let look = model.look
        let values = DashboardXPostValues(row.content, in: model)
        Button {
            ideas.pickPost(row.id)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                DashboardXAvatar(media: media, url: values.avatarURL, name: values.name, username: row.content.username, size: 32, look: look, badge: true)
                VStack(alignment: .leading, spacing: 3) {
                    DashboardXAuthorLine(values: values, look: look)
                    Text(DashboardIdeasWords.plain(values.shown))
                        .font(look.ui(12.5)).foregroundStyle(look.body)
                        .lineLimit(3).lineSpacing(1.5)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if !folders.isEmpty || row.category != nil {
                        HStack(spacing: 8) {
                            if !folders.isEmpty {
                                HStack(spacing: 4) {
                                    Image(systemName: "folder").font(.system(size: 9.5, weight: .medium))
                                    Text(folders.joined(separator: " · ")).font(look.ui(11.5)).lineLimit(1)
                                }
                                .foregroundStyle(look.muted)
                            }
                            if let category = row.category { DashboardXCategoryLabel(name: category, look: look) }
                        }
                        .padding(.top, 1)
                    }
                    if let markError {
                        HStack(spacing: 4) {
                            Image(systemName: "exclamationmark.circle").font(.system(size: 10, weight: .semibold))
                            Text(DashboardXWords.notMarked(markError)).font(look.ui(11.5)).lineLimit(1).truncationMode(.tail)
                        }
                        .foregroundStyle(look.red)
                        .padding(.top, 1)
                    }
                }
                if let first = values.media.first {
                    DashboardXThumb(media: media, row: row, medium: first, look: look)
                }
            }
            .padding(.leading, DashboardXRowMetrics.lead)
            .padding(.trailing, 10)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .topLeading) {
                if !row.isRead { DashboardXUnreadDot(look: look) }
            }
            .dashboardRow(look, isOn: isOn, hovering: hovering)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .contextMenu {
            Button(DashboardXWords.markItem(isRead: row.isRead)) { x.toggleRead(row.id) }
            Menu(DashboardXWords.category) { DashboardXCategoryItems(x: x, ideas: ideas, row: row) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(DashboardXID.row(row.id))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// The first picture of a post in its row: the photo, or the still of a video with its play mark.
private struct DashboardXThumb: View {
    @ObservedObject var media: DashboardXMedia
    let row: DashboardXRow
    let medium: XPostContent.Media
    let look: DashboardLook
    var side: CGFloat = 46

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: side > 60 ? 10 : 7, style: .continuous)
        ZStack {
            shape.fill(look.wash)
            if let image = media.picture(DashboardXMedia.key(medium, of: row))?.image {
                Image(decorative: image, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
                    .frame(width: side, height: side).clipped()
            } else {
                Image(systemName: medium.kind == .photo ? "photo" : "play.rectangle").font(.system(size: 13)).foregroundStyle(look.faint)
            }
            if medium.kind != .photo {
                Image(systemName: "play.fill").font(.system(size: 9, weight: .bold)).foregroundStyle(DashboardXMetrics.onPicture)
                    .frame(width: 20, height: 20).background(Circle().fill(DashboardXMetrics.video.opacity(0.55)))
            }
        }
        .frame(width: side, height: side)
        .clipShape(shape)
        .overlay(shape.strokeBorder(look.hairline, lineWidth: 0.5))
        .onAppear { media.want(medium, of: row) }
    }
}

// MARK: - The post in front

/// The post in front, whole: when it was saved, its marks (card A1804), Open on X and Build it over it; its author, its
/// text, its media, the post it quotes, the moment it was posted, its counts, its folders.
struct DashboardXFront: View {
    @ObservedObject var model: DashboardModel
    /// Card A1804. Marks the post in front.
    let ideas: DashboardIdeas
    @ObservedObject var x: DashboardX
    @ObservedObject var media: DashboardXMedia
    @ObservedObject var asks: DashboardAsks
    let row: DashboardXRow
    /// The page's size, for the sheet of a photo.
    let room: CGSize
    @State private var building: DashboardBuildDraft? = nil
    @State private var opened: DashboardIdeaPhotoPick? = nil
    @Environment(\.openURL) private var openURL

    var body: some View {
        let look = model.look
        let values = DashboardXPostValues(row.content, in: model)
        let folders = x.folderNames(of: row)
        DashboardFrontColumn {
            VStack(alignment: .leading, spacing: 0) {
                DashboardItemBar(look: look) {
                    DashboardXMark(size: 11, color: look.soft)
                    Text(DashboardXWords.saved(row.savedMs, in: model)).lineLimit(1).truncationMode(.tail)
                } actions: {
                    // Card A1804. Its marks first: what the owner does most to a post read.
                    DashboardGhostButton(title: DashboardXWords.markButton(isRead: row.isRead), look: look, id: DashboardXID.markRead) { x.toggleRead(row.id) }
                        .help(row.isRead ? "Mark this post as not read" : "Mark this post as read")
                    DashboardXCategoryMenu(x: x, ideas: ideas, row: row, look: look)
                    DashboardGhostButton(title: "Open on X", glyph: "arrow.up.right", look: look, id: DashboardXID.openOnX) { openURL(values.link) }
                        .help("Open this post on x.com")
                    DashboardBuildItButton(look: look) { building = asks.draft(for: .post(row)) }
                }
                if let choice = DashboardXSourceChoice(row, in: ideas) {
                    Menu {
                        ForEach(choice.copies, id: \.id) { copy in
                            Button {
                                guard building == nil, opened == nil else { return }
                                choice.pick(copy.id, in: ideas)
                            } label: {
                                if copy.id == choice.current.id {
                                    Label(copy.name, systemImage: "checkmark")
                                } else {
                                    Text(verbatim: copy.name)
                                }
                            }
                        }
                    } label: {
                        Label("Saved on \(choice.current.name)", systemImage: "desktopcomputer")
                            .lineLimit(1).truncationMode(.middle)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .font(look.ui(12.5)).foregroundStyle(look.soft)
                    .padding(.top, 12)
                    .help("View a copy already saved on this Mac. Use Build it separately to start work.")
                    .accessibilityIdentifier("ideas.post.savedOn")
                }
                if x.naming == row.id {
                    DashboardXNewCategory(x: x, key: row.id, look: look).padding(.top, 12)
                }
                if let error = x.markErrors[row.id] {
                    DashboardXMarkError(why: error, look: look).padding(.top, 12)
                }
                if let state = asks.builds[.post(row.id)] {
                    DashboardBuildLine(state: state, look: look, receipt: asks.receipt(for: .post(row.id))) {
                        asks.openAsks()
                    }.padding(.top, 12)
                }
                HStack(spacing: 10) {
                    DashboardXAvatar(media: media, url: values.avatarURL, name: values.name, username: row.content.username, size: 44, look: look)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 4) {
                            Text(values.name).font(look.ui(15, .semibold)).foregroundStyle(look.strong).lineLimit(1)
                            if values.verified { DashboardXVerified(size: 15) }
                        }
                        if !values.username.isEmpty {
                            Text(values.username).font(look.ui(13.5)).foregroundStyle(look.soft).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.top, 20)
                if !values.text.isEmpty {
                    DashboardXText(segments: values.segments, look: look).padding(.top, 12)
                }
                if values.layout != .none {
                    DashboardXMediaGrid(media: media, row: row, items: values.media, look: look) { opened = DashboardIdeaPhotoPick(index: $0) }
                        .padding(.top, 14)
                }
                if let quoted = values.quoted {
                    DashboardXQuoted(media: media, row: row, values: quoted, look: look) { openURL(quoted.link) }.padding(.top, 14)
                }
                HStack(spacing: 14) {
                    if !values.posted.isEmpty {
                        Link(values.posted, destination: values.link)
                            .monospacedDigit().help("Open this post on X")
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "bookmark.fill").foregroundStyle(look.accent)
                        .accessibilityLabel("Bookmarked")
                    Button {
                        NSPasteboard.general.clearContents()
                        if !NSPasteboard.general.setString(values.link.absoluteString, forType: .string) {
                            NSSound.beep()
                        }
                    } label: {
                        Image(systemName: "link")
                    }
                    .help("Copy Link").accessibilityLabel("Copy Link").accessibilityIdentifier("ideas.post.copyLink")
                    ShareLink(item: values.link) { Image(systemName: "square.and.arrow.up") }
                        .help("Share").accessibilityLabel("Share").accessibilityIdentifier("ideas.post.share")
                }
                .buttonStyle(.plain)
                .font(look.ui(13)).foregroundStyle(look.soft).padding(.top, 14)
                DashboardXCounts(counts: values.counts, look: look)
                    .padding(.vertical, 11)
                    .overlay(alignment: .top) { Rectangle().fill(look.line).frame(height: 0.5) }
                    .overlay(alignment: .bottom) { Rectangle().fill(look.line).frame(height: 0.5) }
                    .padding(.top, 12)
                let place = [folders.isEmpty ? nil : folders.joined(separator: " · "), x.manyMacs ? "on \(x.names[row.id.hostID] ?? "a Mac")" : nil].compactMap { $0 }
                if !place.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: folders.isEmpty ? "desktopcomputer" : "folder").font(.system(size: 11, weight: .medium))
                        Text(place.joined(separator: ", ")).lineLimit(2)
                    }
                    .font(look.ui(12.5)).foregroundStyle(look.soft)
                    .padding(.top, 12)
                }
            }
        }
        .accessibilityIdentifier(DashboardXID.front)
        // Card A1804. Another post in front: the field of this one's new category closes.
        .onDisappear { if x.naming == row.id { x.naming = nil } }
        .sheet(item: $building) { draft in
            DashboardBuildSheet(look: look, draft: draft, hostName: asks.hostName(draft.source.hostID)) { asks.start($0) }
        }
        .sheet(item: $opened) { pick in
            DashboardXPhotoSheet(media: media, row: row, values: values, look: look, room: room, index: pick.index)
        }
    }
}

/// The counts under a post, as X shows them: replies, reposts, likes, bookmarks, views. Words, never buttons.
struct DashboardXCounts: View {
    let counts: [DashboardXCount]
    let look: DashboardLook

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(counts.enumerated()), id: \.element.id) { index, count in
                if index > 0 { Spacer(minLength: 8) }
                HStack(spacing: 5) {
                    Image(systemName: count.glyph).font(.system(size: 12.5, weight: .regular))
                    Text(count.value).font(look.ui(13)).monospacedDigit()
                }
                .foregroundStyle(look.soft)
                .help("\(count.value) \(count.label)")
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(count.value) \(count.label)")
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityIdentifier(DashboardXID.counts)
    }
}

/// The post that a post quotes, in a card: its author's line, then its first picture as a square beside its text, as X
/// shows a quoted post with media. A click opens it on X.
private struct DashboardXQuoted: View {
    @ObservedObject var media: DashboardXMedia
    /// The post that quotes it: its host holds the quoted post's media.
    let row: DashboardXRow
    let values: DashboardXPostValues
    let look: DashboardLook
    let open: () -> Void
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        Button(action: open) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    DashboardXAvatar(media: media, url: values.avatarURL, name: values.name, username: values.username, size: 20, look: look)
                    DashboardXAuthorLine(values: values, look: look, size: 13)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .padding(.top, 11)
                HStack(alignment: .top, spacing: 10) {
                    if let first = values.media.first {
                        DashboardXThumb(media: media, row: row, medium: first, look: look, side: 84)
                    }
                    if !values.text.isEmpty {
                        DashboardXText(segments: values.segments, look: look, size: 13.5).allowsHitTesting(false)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 7)
                .padding(.bottom, 12)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(hovering ? look.tint : Color.clear))
            .clipShape(shape)
            .overlay(shape.strokeBorder(look.hairlineStrong, lineWidth: 0.5))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Open the quoted post on x.com")
        .accessibilityIdentifier(DashboardXID.quoted)
    }
}

// MARK: - What the item in front shares, an idea or a post

/// The line over the item in front: where it came from and when, at the left; its actions at the right, or under it
/// when the pane is narrow.
struct DashboardItemBar<Words: View, Actions: View>: View {
    let look: DashboardLook
    @ViewBuilder var words: () -> Words
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                line
                Spacer(minLength: 8)
                HStack(spacing: 8) { actions() }.fixedSize()
            }
            VStack(alignment: .leading, spacing: 10) {
                line
                HStack(spacing: 8) { actions() }
            }
        }
    }

    private var line: some View {
        HStack(spacing: 6) { words() }
            .font(look.ui(12.5))
            .foregroundStyle(look.soft)
    }
}

/// "Build it": the item's main action, the ink of the page.
struct DashboardBuildItButton: View {
    let look: DashboardLook
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "hammer").font(.system(size: 11, weight: .semibold))
                Text("Build it").font(look.ui(12.5, .medium))
            }
            .foregroundStyle(DashboardLook.mix(look.tokens.raised, 0.16, look.tokens.sheet))
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(hovering ? look.strong : look.ink))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Start an agent on this in a new workspace")
        .accessibilityIdentifier(DashboardXID.buildIt)
    }
}

/// What the item's last Build it became: on its way, started (with the Asks page a click away), or why not.
struct DashboardBuildLine: View {
    let state: DashboardBuildState
    let look: DashboardLook
    var receipt: DashboardBuildReceipt.Action? = nil
    let openAsks: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            status
            if let receipt {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Button(receipt.checking ? "Checking…" : "Open chat", action: receipt.open)
                        .buttonStyle(.link)
                        .disabled(receipt.checking)
                        .fixedSize()
                        .accessibilityIdentifier("build.open.chat")
                    if let message = receipt.message {
                        Text(verbatim: message).foregroundStyle(look.body)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .onDisappear(perform: receipt.leave)
            }
        }
        .font(look.ui(12.5))
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: look.innerRadius, style: .continuous).fill(look.wash))
        .accessibilityIdentifier(DashboardXID.buildLine)
    }

    private var status: some View {
        HStack(spacing: 8) {
            switch state {
            case .starting(let project):
                ProgressView().controlSize(.mini).frame(width: 14, height: 14)
                Text(DashboardAsksWords.starting(project)).foregroundStyle(look.body)
            case .started(let project):
                Image(systemName: "checkmark.circle.fill").font(.system(size: 12, weight: .semibold)).foregroundStyle(look.green)
                Text(DashboardAsksWords.started(project)).foregroundStyle(look.ink)
            case .failed(let why):
                Image(systemName: "exclamationmark.circle").font(.system(size: 12, weight: .semibold)).foregroundStyle(look.red)
                Text(DashboardAsksWords.notStarted(why)).foregroundStyle(look.red).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if case .failed = state {
            } else {
                Button(action: openAsks) {
                    HStack(spacing: 4) {
                        Text("See it in Asks")
                        Image(systemName: "arrow.right").font(.system(size: 9.5, weight: .semibold))
                    }
                    .foregroundStyle(look.accent)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(DashboardXID.openAsks)
            }
        }
    }
}

/// The line under the filter: what the last sync brought, or what keeps X from syncing.
struct DashboardXSyncLineView: View {
    let line: DashboardXLine
    let look: DashboardLook
    let openVault: () -> Void

    var body: some View {
        HStack(spacing: 7) {
            switch line {
            case .syncing:
                ProgressView().controlSize(.mini).frame(width: 12, height: 12)
            case .problem:
                Image(systemName: "exclamationmark.triangle").font(.system(size: 11, weight: .medium)).foregroundStyle(look.amber)
            default:
                DashboardXMark(size: 10.5, color: look.soft)
            }
            Text(DashboardXWords.line(line))
                .font(look.ui(12.5))
                .foregroundStyle(isProblem ? look.amber : line == .signIn ? look.body : look.soft)
                .fixedSize(horizontal: false, vertical: true)
            if line.wantsSignIn {
                Button(action: openVault) {
                    HStack(spacing: 4) {
                        Text(DashboardXWords.openVault)
                        Image(systemName: "arrow.up.right").font(.system(size: 9, weight: .semibold))
                    }
                    .font(look.ui(12.5, .medium))
                    .foregroundStyle(look.accent)
                }
                .buttonStyle(.plain)
                .help("Open Settings → Vault, where Bastion signs in to X")
                .accessibilityIdentifier(DashboardXID.openVault)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(DashboardXID.line)
    }

    private var isProblem: Bool {
        if case .problem = line { return true }
        return false
    }
}
