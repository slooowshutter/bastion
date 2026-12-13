import SwiftUI

// Card A3156. Search the same local rows as the Ideas screen. No paging,
// image cache, transcript reads or marking a bookmark read in the drawer.
struct PhoneDrawerSearch {
    var rows: [PhoneDrawerResult] = []
    var note: String?

    @MainActor static func find(_ query: String, in ideas: IdeasStore) -> Self {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return Self() }
        let now = Date()
        let x = ideas.x
        let sections = IdeasScreen.sections(ideas.all, pending: Set(ideas.pending.map(\.ideaID)), now: now)
        let posts = x.olderHost ? [] : x.posts.map { XPostRow.of($0, folders: [], now: now) }
        let feed = IdeasScreen.feed(sections: sections, posts: posts, filter: .all, folder: nil, morePosts: x.more, query: term)
        let rows = feed.flatMap(\.items).map { PhoneDrawerResult(item: $0, owner: x.hostVersion) }
        var note = IdeasScreen.searchNote(empty: rows.isEmpty, more: x.more, filter: .all, olderHost: x.olderHost)
        let staleIdeas = !ideas.saved.isEmpty && (!ideas.hostReady || ideas.list != .loaded)
        let stalePosts = !posts.isEmpty && (!ideas.hostReady || x.list != .loaded)
        if staleIdeas || stalePosts, let text = note {
            note = "\(text) \(IdeasValues.notUpToDate)."
        }
        return Self(rows: rows, note: note)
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

struct PhoneDrawerSearchRow: View {
    let result: PhoneDrawerResult
    let open: @MainActor () -> Void
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        Button(action: open) {
            HStack(spacing: D.placeGap) {
                Group {
                    switch result.item {
                    case .idea: Image(systemName: "lightbulb").phoneFont(D.placeIcon).foregroundStyle(C.text)
                    case .post: XLogo().mark(C.text)
                    }
                }
                .frame(width: D.placeIcon, height: D.placeIcon)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: result.title)
                        .phoneFont(D.nameSize, .medium)
                        .foregroundStyle(C.text)
                    Text(verbatim: result.detail)
                        .phoneFont(D.detailSize)
                        .foregroundStyle(C.soft)
                }
                .lineLimit(size.isAccessibilitySize ? nil : 1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, D.sectionSide)
            .padding(.vertical, D.workspaceVertical)
            .frame(minHeight: D.placeHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityLabel(Text(verbatim: result.spoken))
        .accessibilityIdentifier("drawer.\(result.id)")
    }
}
