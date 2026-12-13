import BastionKit
import SwiftUI

// Card A1803 (CONTRACTS-18.md 6.2, 7). The parts of the merged list: the row
// of a post as X draws it in a timeline, the filter All · Ideas · X with the
// menu of the folders, the line of the sync, and the row that reads older
// posts. Card A1805 (11.5): the unread dot and the category of a row, and the
// filters Unread and Category.

private typealias C = PhoneTheme.Color
private typealias W = PhoneTheme.Workspaces
private typealias X = PhoneTheme.X

/// One post in the list: the author's photo with X's mark, the name, the
/// check, `@username` and the date, three lines of text, the first picture
/// at the right, and the folders. Card A1805: the dot of a post not read in
/// the gutter at its left, its category beside its folders, and why its
/// last mark did not hold.
struct XPostRowView: View {
    var row: XPostRow
    var load: @MainActor @Sendable (_ id: String) async -> Void = { _ in }

    @Environment(\.dynamicTypeSize) private var setting

    var body: some View {
        HStack(alignment: .top, spacing: X.avatarGap) {
            XAvatar(tile: row.avatar, name: row.name, size: X.avatar, marked: true, load: load)
            VStack(alignment: .leading, spacing: X.lineGap) {
                XAuthorLine(name: row.name, username: row.username, verified: row.verified, date: row.date, size: X.nameSize)
                    .overlay(alignment: .leading) {
                        if row.unread { XUnreadDot().offset(x: -dotOffset) }
                    }
                if !row.text.isEmpty {
                    // The text of a post: shown as X sent it, never read as Markdown.
                    Text(verbatim: row.text)
                        .phoneFont(X.textSize, lineHeight: X.textLine)
                        .foregroundStyle(C.body)
                        .lineLimit(X.textLines)
                        .truncationMode(.tail)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if !row.category.isEmpty || foot != nil {
                    HStack(spacing: X.footGap) {
                        if !row.category.isEmpty {
                            XCategoryLabel(name: row.category)
                                .layoutPriority(1)
                        }
                        if let foot {
                            foot
                                .phoneFont(X.footSize)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    }
                    .padding(.top, X.footTop - X.lineGap)
                }
                if let failure = row.failure {
                    XMarkFailureLine(text: failure)
                        .padding(.top, X.footTop - X.lineGap)
                }
            }
            if let thumb = row.thumb {
                XThumb(tile: thumb, kind: row.thumbKind, load: load)
            }
        }
        .padding(.vertical, X.rowVertical)
        .frame(maxWidth: .infinity, minHeight: W.rowMinHeight, alignment: .leading)
    }

    /// "Quoting @lena" and the folders, in one quiet line.
    private var foot: Text? {
        var parts: [Text] = []
        if let quoting = row.quoting {
            parts.append(Text(Image(systemName: "quote.bubble")).foregroundColor(C.mute) + Text(verbatim: " \(quoting)").foregroundColor(C.mute))
        }
        if !row.folders.isEmpty {
            parts.append(
                Text(Image(systemName: "folder")).foregroundColor(C.mute)
                    + Text(verbatim: " " + row.folders.joined(separator: ", ")).foregroundColor(C.mute))
        }
        guard let first = parts.first else { return nil }
        return parts.dropFirst().reduce(first) { $0 + Text("   ") + $1 }
    }

    /// From the author's line to the middle of the gutter at the left of
    /// the card, where Mail draws its dot: past the photo, as wide as it is
    /// drawn at this text size.
    private var dotOffset: CGFloat {
        X.avatar * min(PhoneTheme.factor(setting), 1.3) + X.avatarGap + (PhoneTheme.Metric.cardInside + X.unreadDot) / 2
    }

    /// The owner's marks, for VoiceOver after the row: "Unread, category To try".
    nonisolated static func spokenMarks(_ row: XPostRow) -> String {
        [row.unread ? "Unread" : "", row.category.isEmpty ? "" : "category \(row.category)", row.failure ?? ""]
            .filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// What VoiceOver says of the row.
    nonisolated static func spoken(_ row: XPostRow) -> String {
        let media = row.mediaCount == 0 ? "" : row.thumbKind == .video ? "video" : row.thumbKind == .gif ? "GIF"
            : row.mediaCount == 1 ? "1 photo" : "\(row.mediaCount) photos"
        let folders = row.folders.isEmpty ? "" : "in " + row.folders.joined(separator: ", ")
        return ["Post on X by \(row.name)", row.verified ? "verified" : "", "@\(row.username)", row.date, row.text, media, row.quoting ?? "", folders]
            .filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

/// "Sam Rivera ✓ @samrivera · 3h", in one line: the name stays whole as
/// long as it can, `@username` is cut first.
struct XAuthorLine: View {
    var name: String
    var username: String
    var verified: Bool
    var date: String
    var size: CGFloat

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(verbatim: name)
                .phoneFont(size, .semibold)
                .foregroundStyle(C.text)
                .lineLimit(1)
                .layoutPriority(2)
            if verified {
                XVerified(size: size * X.check / X.nameSize)
                    .padding(.leading, X.checkGap)
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + size * 0.33 }
                    .layoutPriority(2)
            }
            Text(verbatim: " @\(username)")
                .phoneFont(size)
                .foregroundStyle(C.mute)
                .lineLimit(1)
                .truncationMode(.tail)
            if !date.isEmpty {
                Text(verbatim: " · \(date)")
                    .phoneFont(size)
                    .foregroundStyle(C.mute)
                    .lineLimit(1)
                    .fixedSize()
                    .layoutPriority(3)
            }
            Spacer(minLength: 0)
        }
    }
}

/// The first picture of a post, small and square, with a play mark for a
/// video and "GIF" for a GIF.
struct XThumb: View {
    var tile: IdeaPhotoTile
    var kind: XPostContent.MediaKind?
    var load: @MainActor @Sendable (_ id: String) async -> Void = { _ in }

    @Environment(\.dynamicTypeSize) private var setting

    var body: some View {
        let side = X.thumb * min(PhoneTheme.factor(setting), 1.3)
        RoundedRectangle(cornerRadius: X.thumbRadius, style: .continuous)
            .fill(C.raised)
            .overlay {
                if let picture = tile.picture {
                    picture.swiftUI.resizable().scaledToFill()
                } else if tile.failed {
                    Image(systemName: kind == .photo ? "photo" : "play.rectangle")
                        .phoneFont(16)
                        .foregroundStyle(C.faint)
                }
            }
            .overlay {
                if kind == .video {
                    Circle()
                        .fill(SwiftUI.Color.black.opacity(0.55))
                        .frame(width: X.playSmall, height: X.playSmall)
                        .overlay(Image(systemName: "play.fill").font(.system(size: 9, weight: .bold)).foregroundStyle(.white).offset(x: 1))
                }
            }
            .overlay(alignment: .bottomLeading) {
                if kind == .gif {
                    Text("GIF")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(RoundedRectangle(cornerRadius: 3, style: .continuous).fill(SwiftUI.Color.black.opacity(0.65)))
                        .padding(4)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: X.thumbRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: X.thumbRadius, style: .continuous).strokeBorder(C.line, lineWidth: PhoneTheme.Metric.hairline))
            .frame(width: side, height: side)
            .task(id: tile.id) {
                if tile.picture == nil, !tile.failed { await load(tile.id) }
            }
            .accessibilityHidden(true)
    }
}

/// All · Ideas · X, and while posts show: Unread at the right (card A1805),
/// and under them the menus of the folders and of the categories. Unread and
/// a category, as a folder, show the posts alone; All and Ideas take every
/// filter of posts off.
struct IdeasFilterRow: View {
    @Binding var filter: IdeasFilter
    var folders: [PhoneXFolder]
    /// Card A1805 (CONTRACTS-18.md 11.5): the filters of the host, its
    /// categories and its count of unread posts; `choose` reads the list
    /// again with other filters.
    var postFilter = XPostFilter()
    var categories: [PhoneXCategory] = []
    var unread = 0
    var choose: @MainActor (XPostFilter) -> Void = { _ in }

    private var postsShown: Bool { filter != .ideas }
    private var foldersShown: Bool { !folders.isEmpty || !postFilter.folderID.isEmpty }
    private var categoriesShown: Bool { !categories.isEmpty || !postFilter.category.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: X.filterGap) {
            HStack(spacing: X.chipGap) {
                ForEach(IdeasFilter.allCases, id: \.self) { item in
                    chip(item)
                }
                Spacer(minLength: X.chipGap)
                if postsShown { unreadChip }
            }
            if postsShown, foldersShown || categoriesShown {
                HStack(spacing: X.chipGap) {
                    if foldersShown { folderMenu }
                    if categoriesShown { categoryMenu }
                    Spacer(minLength: 0)
                }
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.18), value: filter)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ideas.filter")
    }

    private func chip(_ item: IdeasFilter) -> some View {
        let on = item == filter
        return Button {
            filter = item
            if item != .x, postFilter.isOn { choose(XPostFilter()) }
        } label: {
            Group {
                // X is its mark, as the app of X writes its name.
                if item == .x {
                    XLogo().mark(on ? C.text : C.soft)
                        .frame(width: X.chipIcon + 1, height: X.chipIcon + 1)
                        .frame(minWidth: X.chipSize)
                } else {
                    Text(item.title)
                        .phoneFont(X.chipSize, on ? .semibold : .medium)
                }
            }
            .foregroundStyle(on ? C.text : C.soft)
            .padding(.horizontal, X.chipSide)
            .modifier(XChipFace(on: on))
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityLabel(item == .x ? "Posts from X" : item.title)
        .accessibilityAddTraits(on ? [.isSelected] : [])
        .accessibilityIdentifier("ideas.filter.\(item.rawValue)")
    }

    /// Unread, with the count of the host's posts not read: on, the list
    /// holds only those, and the posts alone show.
    private var unreadChip: some View {
        let on = postFilter.unread
        return Button {
            var next = postFilter
            next.unread.toggle()
            if next.unread { filter = .x }
            choose(next)
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(unread > 0 ? C.accent : C.faint)
                    .frame(width: X.unreadChipDot, height: X.unreadChipDot)
                Text(XMarkWords.unread)
                    .phoneFont(X.chipSize, on ? .semibold : .medium)
                if unread > 0 {
                    Text(verbatim: "\(unread)")
                        .phoneFont(X.chipSize, .medium)
                        .foregroundStyle(on ? C.soft : C.mute)
                }
            }
            .foregroundStyle(on ? C.text : C.soft)
            .padding(.horizontal, X.chipSide - 1)
            .modifier(XChipFace(on: on))
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityLabel("Unread posts")
        .accessibilityValue(unread == 1 ? "1 post" : "\(unread) posts")
        .accessibilityAddTraits(on ? [.isSelected] : [])
        .accessibilityIdentifier("ideas.unread")
    }

    private func selectFolder(_ id: String) {
        var next = postFilter
        next.folderID = id
        if !id.isEmpty { filter = .x }
        choose(next)
    }

    private var folderMenu: some View {
        let id = postFilter.folderID
        let name = id.isEmpty ? "All folders" : folders.first { $0.id == id }?.name ?? "Selected folder"
        return Menu {
            Button {
                selectFolder("")
            } label: {
                if id.isEmpty { Label("All folders", systemImage: "checkmark") } else { Text("All folders") }
            }
            Divider()
            ForEach(folders) { item in
                Button {
                    selectFolder(item.id)
                } label: {
                    if id == item.id {
                        Label("\(item.name)  ·  \(item.count)", systemImage: "checkmark")
                    } else {
                        Text("\(item.name)  ·  \(item.count)")
                    }
                }
            }
        } label: {
            menuLabel(icon: "folder", title: name, on: !id.isEmpty)
        }
        .menuStyle(.button)
        .buttonStyle(PhonePlainStyle())
        .accessibilityLabel("Folder")
        .accessibilityValue(name)
        .accessibilityIdentifier("ideas.folders")
    }

    /// All categories, then each with its count of posts.
    private var categoryMenu: some View {
        let chosen = postFilter.category
        return Menu {
            Button {
                var next = postFilter
                next.category = ""
                choose(next)
            } label: {
                if chosen.isEmpty { Label(XMarkWords.allCategories, systemImage: "checkmark") } else { Text(XMarkWords.allCategories) }
            }
            Divider()
            ForEach(categories) { item in
                Button {
                    var next = postFilter
                    next.category = item.name
                    filter = .x
                    choose(next)
                } label: {
                    if XCategoryName.same(item.name, chosen) {
                        Label("\(item.name)  ·  \(item.count)", systemImage: "checkmark")
                    } else {
                        Text(verbatim: "\(item.name)  ·  \(item.count)")
                    }
                }
            }
        } label: {
            menuLabel(icon: "tag", title: chosen.isEmpty ? XMarkWords.allCategories : chosen, on: !chosen.isEmpty)
        }
        .menuStyle(.button)
        .buttonStyle(PhonePlainStyle())
        .accessibilityLabel(XMarkWords.category)
        .accessibilityValue(chosen.isEmpty ? XMarkWords.allCategories : chosen)
        .accessibilityIdentifier("ideas.categories")
    }

    /// The face of a menu of the filter: its mark, what it shows, a chevron.
    private func menuLabel(icon: String, title: String, on: Bool) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .phoneFont(X.chipIcon + 1)
            Text(verbatim: title)
                .phoneFont(X.chipSize, .medium)
                .lineLimit(1)
            Image(systemName: "chevron.down")
                .phoneFont(X.chipIcon - 1, .semibold)
                .foregroundStyle(C.mute)
        }
        .foregroundStyle(on ? C.text : C.soft)
        .padding(.horizontal, X.chipSide - 1)
        .modifier(XChipFace(on: on))
    }
}

/// The capsule of a chip or a menu of the filter: filled while it is on.
private struct XChipFace: ViewModifier {
    var on: Bool

    func body(content: Content) -> some View {
        content
            .phoneMinHeight(X.chipHeight, text: X.chipSize)
            .background {
                Capsule().fill(on ? C.hover : .clear)
                Capsule().strokeBorder(on ? C.lineStrong : C.line, lineWidth: PhoneTheme.Metric.hairline)
            }
            // As the Resume pill: a capsule's border is clipped to it.
            .clipShape(Capsule())
            .contentShape(Capsule())
            .tapTarget(height: X.chipHeight)
    }
}

struct XBookmarkSearch: View {
    @Binding var text: String
    var filter = IdeasFilter.x

    var label: String {
        switch filter {
        case .all: "Search ideas and bookmarks"
        case .ideas: "Search ideas"
        case .x: "Search bookmarks"
        }
    }

    var body: some View {
        HStack(spacing: X.filterGap) {
            Image(systemName: "magnifyingglass")
                .phoneFont(PhoneTheme.Drawer.searchIcon, .medium)
                .foregroundStyle(C.mute)
                .accessibilityHidden(true)
            TextField("", text: $text, prompt: Text(filter == .x ? "Search by text, name or @handle" : label).foregroundStyle(C.placeholder))
                .textFieldStyle(.plain)
                .phoneFont(PhoneTheme.Drawer.searchSize)
                .foregroundStyle(C.text)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .accessibilityLabel(label)
                .accessibilityIdentifier(filter == .x ? "ideas.searchBookmarks" : "ideas.search")
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(C.mute)
                }
                .buttonStyle(PhonePlainStyle())
                .accessibilityLabel(filter == .x ? "Clear bookmark search" : "Clear search")
            }
        }
        .padding(.horizontal, PhoneTheme.Drawer.searchRadius)
        .frame(minHeight: PhoneTheme.Drawer.searchHeight)
        .background(RoundedRectangle(cornerRadius: PhoneTheme.Drawer.searchRadius, style: .continuous).fill(C.line))
    }
}

/// The account total includes bookmarks outside the current page and filters.
struct XBookmarkFacts: Equatable, Sendable {
    let total: Int
    let synced: Date?

    init(_ account: BNXAccount, now: Date) {
        total = Int(account.postCount)
        let last = Date(timeIntervalSince1970: Double(account.lastSyncMs) / 1000)
        synced = account.lastSyncMs > 0 && last <= now ? last : nil
    }

    var title: String { total == 1 ? "1 bookmark from X" : "\(total) bookmarks from X" }

    @MainActor var line: some View {
        Group {
            if let synced {
                Text("\(title) · Synced \(synced, style: .relative) ago")
            } else {
                Text(verbatim: title)
            }
        }
        .phoneFont(X.lineSize, .medium)
        .foregroundStyle(C.soft)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier("ideas.bookmarkSummary")
    }
}

/// Where the sync of X stands, under the filter.
struct XSyncLineView: View {
    var line: XSyncLine

    var body: some View {
        HStack(alignment: .center, spacing: 7) {
            if line == .syncing {
                ProgressView().controlSize(.mini).tint(C.mute)
            } else {
                XLogo().mark(line.isWarning ? C.amber : C.mute)
                    .frame(width: X.lineMark, height: X.lineMark)
                    .accessibilityHidden(true)
            }
            Text(line.text)
                .phoneFont(X.lineSize)
                .foregroundStyle(line.isWarning ? C.amber : C.mute)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("ideas.xLine")
    }
}

/// The end of the list while the host holds older posts: they are read
/// when it shows, and "Try again" after a failure.
struct MorePostsRow: View {
    var failure: String?
    var load: @MainActor @Sendable () async -> Void
    var manual = false

    var body: some View {
        HStack(spacing: 10) {
            if let failure {
                Text("Older posts could not be loaded. \(failure)")
                    .phoneFont(W.detailSize)
                    .foregroundStyle(C.mute)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button { Task { await load() } } label: {
                    Text(PairingTexts.tryAgain)
                        .phoneFont(W.detailSize, .medium)
                        .foregroundStyle(C.text)
                        .tapTarget()
                }
                .buttonStyle(PhonePlainStyle())
            } else if manual {
                Button { Task { await load() } } label: {
                    Label("Load older bookmarks", systemImage: "arrow.down")
                        .phoneFont(W.detailSize, .medium)
                        .foregroundStyle(C.text)
                        .tapTarget()
                }
                .buttonStyle(PhonePlainStyle())
            } else {
                ProgressView().controlSize(.small).tint(C.mute)
                Text("Loading older posts…")
                    .phoneFont(W.detailSize)
                    .foregroundStyle(C.mute)
            }
        }
        .frame(maxWidth: .infinity, alignment: failure == nil ? .center : .leading)
        .padding(.horizontal, PhoneTheme.Metric.side)
        .padding(.top, W.groupTop)
        .accessibilityIdentifier("ideas.morePosts")
    }
}
