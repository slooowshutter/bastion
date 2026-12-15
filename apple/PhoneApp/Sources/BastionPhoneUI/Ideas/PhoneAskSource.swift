import BastionKit
import SwiftUI

/// A read-only view of what is already on this phone. Opening the normal
/// detail screen would request transcripts, photos or network media.
struct PhoneAskSource: Identifiable, Equatable {
    enum Content: Equatable {
        case idea(PhoneIdea)
        case post(PhoneXPost)
    }

    private let visit: UUID
    private let list: UUID
    private let machine: PhoneMachineLink.ID
    let ask: BNAsk
    let content: Content
    var id: String { ask.askID }
    var revision: [UUID] { [visit, list] }

    @MainActor static func available(_ owner: PhoneBuildReceipt?) -> [String: Self] {
        guard let owner, let visit = owner.visit(), visit.path.isEmpty, owner.model.presence.active,
              let target = PhoneAskTarget(owner.model, store: owner.ideas.x),
              let list = owner.ideas.x.sourceList(on: target.machine) else { return [:] }
        let ideas = owner.ideas
        let store = ideas.x
        let machine = target.machine
        let saved = Dictionary(grouping: ideas.all, by: \.id)
        let posts = Dictionary(grouping: store.posts, by: \.id)
        var sources: [String: Self] = [:]
        for (id, matches) in Dictionary(grouping: store.asks, by: \.askID) {
            guard matches.count == 1, let ask = matches.first, BastionID.isValid(id), ask.createdMs > 0,
                  !ask.sourceID.isEmpty, !ask.sourceTitle.isEmpty,
                  ask.state == "started" || ask.state == "starting" || ask.state == "failed" else { continue }
            let content: Content
            let key = ask.sourceID
            switch ask.door {
            case "idea":
                guard ideas.list == .loaded, ideas.listMachine == machine, BastionID.isValid(key),
                      !ideas.wasDeleted(key), !ideas.isPending(key), ideas.refused[key] == nil,
                      let rows = saved[key], rows.count == 1, let idea = rows.first,
                      idea.title.utf8.elementsEqual(ask.sourceTitle.utf8), idea.createdMs > 0, idea.createdMs <= ask.createdMs,
                      idea.editedMs == 0 || (idea.editedMs >= idea.createdMs && idea.editedMs <= ask.createdMs) else { continue }
                content = .idea(idea)
            case "x_post":
                guard store.sourcePost(key, on: machine), let rows = posts[key], rows.count == 1, let post = rows.first,
                      post.id.utf8.elementsEqual(key.utf8), post.seq > 0, post.savedMs > 0, post.savedMs <= ask.createdMs,
                      !post.content.username.isEmpty, matchesTitle(ask.sourceTitle, post.content) else { continue }
                content = .post(post)
            default: continue
            }
            sources[id] = Self(visit: visit.id, list: list, machine: machine, ask: ask, content: content)
        }
        return sources
    }

    private static func matchesTitle(_ title: String, _ post: XPostContent) -> Bool {
        let author = "@\(post.username): "
        if post.text.allSatisfy(\.isWhitespace) { return title == "@\(post.username)" }
        guard title.hasPrefix(author) else { return false }
        let excerpt = String(title.dropFirst(author.count))
        guard !excerpt.isEmpty else { return false }
        return [post.text, post.shown].contains { text in
            text.split(whereSeparator: \.isWhitespace).joined(separator: " ").hasPrefix(excerpt)
        }
    }

    func matches(_ row: AskRow) -> Bool {
        id == row.id && row.fromPost == (ask.door == "x_post") && ask.sourceTitle.utf8.elementsEqual(row.title.utf8)
            && ask.workspaceID == row.workspaceID && ask.deviceName == row.device && ask.note == row.note
    }

    @MainActor func current(_ owner: PhoneBuildReceipt?) -> Bool {
        Self.available(owner)[id] == self
    }
}

struct PhoneAskSourceSheet: View {
    private typealias H = PhoneTheme.Home
    let source: PhoneAskSource
    let back: @MainActor () -> Void

    var body: some View {
        VStack(spacing: H.gap) {
            HStack {
                Button(action: back) { Label("Back", systemImage: "chevron.left") }
                    .frame(minHeight: PhoneTheme.Metric.tap)
                    .accessibilityIdentifier("ask.source.back")
                Spacer(minLength: 0)
                Text(source.ask.door == "idea" ? "Idea" : "X bookmark")
                    .font(.headline).accessibilityAddTraits(.isHeader)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: H.gap) {
                    switch source.content {
                    case .idea(let idea):
                        Text(verbatim: idea.title).font(.title2.bold())
                        if !idea.body.isEmpty { Text(verbatim: idea.body) }
                        if !idea.summary.isEmpty { Text(verbatim: idea.summary) }
                        if let link = IdeaLinkValues.of(idea.url), link.opens != nil {
                            Text(verbatim: link.site + link.path)
                        }
                        if !idea.transcript.isEmpty {
                            Text("Transcript").font(.headline)
                            Text(verbatim: idea.transcript)
                        }
                        if !idea.photos.isEmpty { Text("Photos are available in Ideas.").foregroundStyle(.secondary) }
                    case .post(let post):
                        text(post.content)
                        if let quote = post.content.quoted {
                            Text("Quoted post").font(.headline)
                            text(quote)
                        }
                    }
                    if !source.ask.note.isEmpty {
                        Divider()
                        Text("Your build note").font(.headline)
                        Text(verbatim: source.ask.note)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(PhoneTheme.Metric.side)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ask.source.sheet")
    }

    @ViewBuilder private func text(_ post: XPostContent) -> some View {
        Text(verbatim: post.authorName + " @" + post.username).font(.headline)
        Text(verbatim: post.shown)
        if !post.media.isEmpty {
            ForEach(Array(post.media.enumerated()), id: \.offset) { _, media in
                if !media.altText.isEmpty { Text(verbatim: media.altText).foregroundStyle(.secondary) }
            }
            Text("Media is available in Bookmarks.").foregroundStyle(.secondary)
        }
    }
}
