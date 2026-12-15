import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a4293_commandSearchMatchesWordPrefixesAcrossLoadedFieldsWithoutReadingMore() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let host = A1803Host()
    let store = IdeasStore(file: PendingIdeasFile(folder: temp.folder), host: host.seam, x: a1803_store(host))
    var idea = a1001_sample("Approve a re\u{301}sume\u{301}", ms: 1)
    idea.body = "First line\nAn orchard"
    idea.summary = "Headline\nCafé"
    idea.transcript = "Owner: A second agent"
    let full = a1001_idea(idea.command)
    var listed = BNIdeaList()
    listed.ideas = [full]
    listed.ideas[0].transcript = ""
    host.answer = { body in
        if case .listIdeas = body { return .ideas(listed) }
        if case .readIdea = body { return .idea(full) }
        if case .listXPosts = body {
            var page = PhoneXSample.page()
            page.more = true
            return .xPosts(page)
        }
        return A1803Host.samples(body)
    }
    store.x.selectHost("office")
    await store.refresh()
    await store.x.refreshPosts()
    let posts = store.x.posts
    let lena = try #require(posts.first { $0.content.username == "lenaortiz_dev" })
    let mara = try #require(posts.first { $0.content.username == "maralindqvist" })
    func ids(_ query: String) -> [String] {
        PhoneDrawerSearch.find(query, in: store).rows.map(\.id)
    }

    #expect(ids("resu pr").isEmpty)
    #expect(ids("  orc  RESU\ncafe ") == ["idea." + idea.id])
    #expect(ids("resu second").isEmpty)
    #expect(ids("@LÉNAORTIZ_DE diff") == ["post." + lena.id])
    #expect(ids("naortiz").isEmpty)
    #expect(ids("repli maralind") == ["post." + mara.id])
    #expect(host.names == ["list_ideas", "list_x_posts"])

    _ = try await store.read(idea.ideaID)
    let calls = host.names
    let results = PhoneDrawerSearch.find("AGÉ sec", in: store)
    #expect(results.rows.map(\.id) == ["post." + lena.id, "idea." + idea.id])
    #expect(results.note == IdeasScreen.searchNote(empty: false, more: true, filter: .all))
    #expect(results.rows.last?.route(in: store) == .idea(idea.ideaID))
    #expect(host.names == calls && store.x.posts == posts)
}
