import SwiftUI

// Card A3156. Search the same local rows as the Ideas screen. No paging,
// image cache, transcript reads or marking a bookmark read in the drawer.
struct PhoneDrawerSearch {
    var rows: [PhoneDrawerResult] = []
    var note: String?
    var loadedIdeas = 0

    @MainActor static func find(_ query: String, in ideas: IdeasStore) -> Self {
        guard let terms = PhoneDrawerSearchTerms(query) else { return Self() }
        let now = Date()
        let x = ideas.x
        let all = ideas.all
        let matches = all.filter { terms.matches([$0.title, $0.body, $0.summary, $0.transcript].joined(separator: " ")) }
        let sections = IdeasScreen.sections(matches, pending: Set(ideas.pending.map(\.ideaID)), now: now)
        let loadedPosts = x.olderHost ? [] : x.posts
        let posts = loadedPosts.compactMap { post -> XPostRow? in
            let content = post.content
            guard terms.matches([content.shown, content.authorName, content.username].joined(separator: " ")) else { return nil }
            return XPostRow.of(post, folders: [], now: now)
        }
        // Merge all local matches, including ideas older than the last loaded bookmark.
        // The note below still reports whether the Mac has another page.
        let feed = IdeasScreen.feed(sections: sections, posts: posts, filter: .all, folder: nil, morePosts: false)
        let rows = feed.flatMap(\.items).map { PhoneDrawerResult(item: $0, owner: x.hostVersion) }
        var note = IdeasScreen.searchNote(empty: rows.isEmpty, more: x.more, filter: .all, olderHost: x.olderHost)
        let staleIdeas = !ideas.saved.isEmpty && (!ideas.hostReady || ideas.list != .loaded)
        let stalePosts = !loadedPosts.isEmpty && (!ideas.hostReady || x.list != .loaded)
        if staleIdeas || stalePosts, let text = note {
            note = "\(text) \(IdeasValues.notUpToDate)."
        }
        return Self(rows: rows, note: note, loadedIdeas: all.count)
    }
}

struct PhoneDrawerResult: Identifiable, Equatable, Sendable {
    let item: IdeasItem
    let owner: Int
    var id: String { item.id }

    var title: String {
        switch item {
        case .idea(let row): row.title
        case .post(let row): PhoneIdea.firstLine(of: row.text) ?? "Saved post"
        }
    }

    var detail: String {
        switch item {
        case .idea(let row):
            let line = row.line.isEmpty ? row.source : row.line
            return row.pending ? "\(IdeaRowView.pendingText) · \(line)" : line
        case .post(let row):
            return "\(row.name.isEmpty ? "@" + row.username : row.name) on X"
        }
    }

    var spoken: String {
        switch item {
        case .idea: "Idea, \(title), \(detail)"
        case .post: "Bookmark, \(title), \(detail)"
        }
    }

    /// The drawer can outlive a Mac pairing, a page refresh or a local edit.
    @MainActor func route(in ideas: IdeasStore) -> IdeasRoute? {
        guard owner == ideas.x.hostVersion else { return nil }
        switch item {
        case .idea(let row):
            guard let idea = ideas.all.first(where: { $0.ideaID == row.id }),
                idea.createdMs == row.createdMs, idea.title == row.title, idea.body == row.body,
                idea.summary == row.summary, idea.transcript == row.transcript else { return nil }
            return .idea(row.id)
        case .post(let row):
            guard !ideas.x.olderHost, let post = ideas.x.post(row.id), post.savedMs == row.savedMs,
                post.content.shown == row.text, post.content.username == row.username, post.content.authorName == row.name
            else { return nil }
            return .post(row.id)
        }
    }
}

private typealias C = PhoneTheme.Color
private typealias D = PhoneTheme.Drawer

struct PhoneDrawerReturnMark: View {
    var body: some View {
        Image(systemName: "return")
            .phoneFont(D.noteSize, .semibold)
            .foregroundStyle(C.accent)
            .accessibilityHidden(true)
    }
}

struct PhoneDrawerSearchRow: View {
    let title: String
    let detail: String
    let symbol: String?
    let spoken: String
    let id: String
    let marked: Bool
    let open: @MainActor () -> Void
    @Environment(\.dynamicTypeSize) private var size

    init(recent: PhoneCommandRecent, open: @escaping @MainActor () -> Void) {
        marked = false
        title = recent.title
        detail = recent.detail
        symbol = recent.sibling ? "bubble.left" : "folder"
        spoken = "Recent, \(recent.title), \(recent.detail)"
        id = "commands.recent.\(recent.source.recordID).\(recent.row.workspace.id).\(recent.chat.id)"
        self.open = open
    }

    init(action: PhoneDrawerSearchAction, marked: Bool = false, open: @escaping @MainActor () -> Void) {
        self.marked = marked
        title = action.title
        detail = action.detail
        symbol = action.symbol
        spoken = action.spoken
        id = "drawer.action.\(action.id.action).\(action.id.record).\(action.id.item)"
        self.open = open
    }

    init(chat result: PhoneDrawerSearchChat, marked: Bool = false, open: @escaping @MainActor () -> Void) {
        self.marked = marked
        title = result.chat.title
        detail = result.detail
        symbol = "bubble.left"
        spoken = "Chat, \(title), \(detail), \(result.chat.state.spoken)"
        id = "drawer.result.\(result.row.recordID).\(result.row.workspace.id).\(result.chat.id)"
        self.open = open
    }

    init(result: PhoneDrawerResult, marked: Bool = false, open: @escaping @MainActor () -> Void) {
        self.marked = marked
        title = result.title
        detail = result.detail
        symbol = if case .idea = result.item { "lightbulb" } else { nil }
        spoken = result.spoken
        id = "drawer.\(result.id)"
        self.open = open
    }

    init(place: PhoneDrawerSearchPlace, marked: Bool = false, open: @escaping @MainActor () -> Void) {
        self.marked = marked
        title = place.title
        detail = place.detail
        symbol = place.symbol
        spoken = "Place, \(title), \(detail)"
        id = "drawer.place.\(place.id.rawValue)"
        self.open = open
    }

    var body: some View {
        Button(action: open) {
            HStack(spacing: D.placeGap) {
                Group {
                    if let symbol { Image(systemName: symbol).phoneFont(D.placeIcon).foregroundStyle(C.text) }
                    else { XLogo().mark(C.text) }
                }
                .frame(width: D.placeIcon, height: D.placeIcon)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    PhoneDrawerMatch(text: title)
                        .phoneFont(D.nameSize, .medium)
                        .foregroundStyle(C.text)
                    PhoneDrawerMatch(text: detail)
                        .phoneFont(D.detailSize)
                        .foregroundStyle(C.soft)
                }
                .lineLimit(size.isAccessibilitySize ? nil : 1)
                Spacer(minLength: 0)
                if marked { PhoneDrawerReturnMark() }
            }
            .padding(.horizontal, D.sectionSide)
            .padding(.vertical, D.workspaceVertical)
            .frame(minHeight: D.placeHeight)
            .background(RoundedRectangle(cornerRadius: D.rowRadius).fill(marked ? C.hover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityLabel(Text(verbatim: spoken))
        .accessibilityHint(marked ? "Press Return to open" : "")
        .accessibilityIdentifier(id)
    }
}
