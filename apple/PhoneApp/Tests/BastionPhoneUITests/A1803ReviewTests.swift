import Foundation
import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

// Card A1803, the review of 25 Nov: an older host is asked again, Build it
// follows choices that come late, an unreadable page does not stall older
// posts, one read of a video for each key, and a second Build it keeps its note.

@MainActor @Test func a1803_anOlderHostIsAskedAgain() async throws {
    // Only the engine's own answers mean an older host.
    func error(_ code: BNErrorCode, _ message: String) -> BNError {
        var error = BNError()
        error.code = code
        error.message = message
        return error
    }
    #expect(IdeasStore.isOlderHost(error(.invalidArgument, "the command has no body")))
    #expect(IdeasStore.isOlderHost(error(.invalidArgument, "This command needs protocol 2.")))
    #expect(!IdeasStore.isOlderHost(error(.invalidArgument, "unknown command")))
    #expect(!IdeasStore.isOlderHost(error(.invalidArgument, "Unknown project: blend")))
    #expect(!IdeasStore.isOlderHost(error(.notFound, "the command has no body")))

    // An older host, then the same host updated: its next answer clears it.
    let host = A1803Host()
    host.answer = { _ in a1803_error(.invalidArgument, "the command has no body") }
    let store = a1803_store(host)
    await store.refresh()
    #expect(store.olderHost && store.line == .olderHost)
    host.answer = A1803Host.samples
    await store.refresh()
    #expect(!store.olderHost && store.line == .upToDate)
    #expect(host.names.suffix(3).contains("sync_x") && host.names.suffix(3).contains("list_asks"))

    // A refusal that is not an older host's does not make one.
    host.answer = { body in
        if case .listXPosts = body { return a1803_error(.invalidArgument, "unknown folder") }
        return A1803Host.samples(body)
    }
    await store.refreshPosts()
    #expect(!store.olderHost)

    // A new connection asks again: the tab's store clears it at once.
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let older = A1803Host()
    older.answer = { _ in a1803_error(.invalidArgument, "This command needs protocol 2.") }
    let x = a1803_store(older)
    let ideas = IdeasStore(file: PendingIdeasFile(folder: temp.folder), host: older.seam, x: x)
    await x.refresh()
    #expect(x.olderHost)
    older.ready = false
    ideas.connected()
    #expect(!x.olderHost)
}

@Test func a1803_buildItFollowsChoicesThatComeLate() {
    // The sheet opened before the host's projects and agents came: nothing picked.
    let empty = BuildItChoices(host: "Home Mac", ready: true)
    #expect(!BuildItSheet.canStart(empty, project: "", agent: ""))
    let source = BuildItSource.idea(id: "i", title: "Weekly leagues")
    #expect(BuildItSheet.footnote(empty, project: "", agent: "", source: source, failure: nil, tooLong: false)
        == "Home Mac has no git project yet. Add one on your Mac, then come back.")

    // They come: the empty picks take the host's, and Start can run.
    let offered = BuildItChoices.of(PhoneXSample.work, host: "Home Mac", ready: true, lastProject: "p-ide", lastAgent: "codex")
    let project = BuildItSheet.kept("", in: offered.projects, else: offered.project)
    let agent = BuildItSheet.kept("", in: offered.agents, else: offered.agent)
    #expect(project == "p-ide" && agent == "codex")
    #expect(BuildItSheet.canStart(offered, project: project, agent: agent))
    #expect(BuildItSheet.footnote(offered, project: project, agent: agent, source: source, failure: nil, tooLong: false)
        == "Home Mac makes a new workspace in ide, puts the idea and its photos in its .context folder, and starts Codex with your note.")

    // A pick still offered stays; one the host no longer lists takes the host's.
    #expect(BuildItSheet.kept("p-blend", in: offered.projects, else: offered.project) == "p-blend")
    #expect(BuildItSheet.kept("p-gone", in: offered.projects, else: offered.project) == "p-ide")
    #expect(!BuildItSheet.canStart(offered, project: "p-gone", agent: agent))
    #expect(BuildItSheet.footnote(offered, project: "p-gone", agent: agent, source: source, failure: nil, tooLong: false) == "Pick a project.")
    #expect(BuildItSheet.footnote(offered, project: project, agent: "gone", source: source, failure: nil, tooLong: false) == "Pick an agent.")

    // A host that is not connected cannot start, and says so.
    var away = offered
    away.ready = false
    #expect(!BuildItSheet.canStart(away, project: project, agent: agent))
    #expect(BuildItSheet.footnote(away, project: project, agent: agent, source: source, failure: nil, tooLong: false)
        == "Home Mac is not connected. Build it can start once it is.")
}

@MainActor @Test func a1803_anUnreadablePageDoesNotStallOlderPosts() async {
    // Pages: 108 to 105; then 104 and 103, which do not read as posts; then 102 and 101.
    let host = A1803Host()
    host.answer = { body in
        guard case .listXPosts(let list) = body else { return A1803Host.samples(body) }
        var page = PhoneXSample.page()
        let all = page.posts
        switch list.beforeSeq {
        case 0:
            page.posts = all.filter { $0.seq >= 105 }
            page.more = true
        case 105:
            page.posts = all.filter { $0.seq == 104 || $0.seq == 103 }.map { post in
                var broken = post
                broken.json = "{\"errors\": [\"not a post\"]}"
                return broken
            }
            page.more = true
        default:
            page.posts = all.filter { $0.seq < list.beforeSeq }
            page.more = false
        }
        return .xPosts(page)
    }
    let store = a1803_store(host)
    await store.refreshPosts()
    #expect(store.posts.map(\.seq) == [108, 107, 106, 105] && store.more)
    // One call reads past the page that adds nothing.
    await store.loadMore()
    #expect(host.names.suffix(2) == ["list_x_posts before 105", "list_x_posts before 103"])
    #expect(store.posts.map(\.seq) == [108, 107, 106, 105, 102, 101] && !store.more)

    // An empty page ends the list.
    let empty = A1803Host()
    empty.answer = { body in
        guard case .listXPosts(let list) = body else { return A1803Host.samples(body) }
        var page = PhoneXSample.page()
        page.posts = list.beforeSeq == 0 ? Array(page.posts.prefix(2)) : []
        page.more = true
        return .xPosts(page)
    }
    let other = a1803_store(empty)
    await other.refreshPosts()
    await other.loadMore()
    #expect(!other.more && other.posts.count == 2 && empty.names.count == 2)
}

@MainActor @Test func a1803_aVideoIsReadOncePerKeyAndItsFolderIsEmptiedAtStart() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("a1803-videos-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    // What a run before left: gone when the store starts.
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let left = folder.appendingPathComponent("13_old.part")
    try Data("half a video".utf8).write(to: left)
    let host = A1803Host()
    let bytes = Data((0..<2_000).map { UInt8($0 % 251) })
    host.answer = { body in
        guard case .readXMedia(let read) = body else { return A1803Host.samples(body) }
        var answer = PWXMediaChunk()
        answer.totalBytes = UInt64(bytes.count)
        answer.data = bytes.subdata(in: Int(read.offset)..<min(bytes.count, Int(read.offset) + 700))
        return .xMediaChunk(answer)
    }
    let store = a1803_store(host, videos: folder)
    #expect(!FileManager.default.fileExists(atPath: left.path))

    // Two asks at once: one read of the host, one writer, the same file.
    async let first = store.videoFile("13_same")
    async let second = store.videoFile("13_same")
    let (one, two) = try await (first, second)
    #expect(one == two && one == folder.appendingPathComponent("13_same.mp4"))
    #expect(host.names == ["read_x_media 13_same 0", "read_x_media 13_same 700", "read_x_media 13_same 1400"])
    #expect(try Data(contentsOf: one) == bytes)
}

@MainActor @Test func a1803_aSecondBuildItKeepsItsNote() async throws {
    final class Shown {
        var note: BuildStartedNote?
    }
    let shown = Shown()
    let binding = Binding(get: { shown.note }, set: { shown.note = $0 })
    let first = BuildStartedNote(askID: "a1", project: "ide")
    let second = BuildStartedNote(askID: "a2", project: "ide")
    BuildStartedNote.show(first, in: binding, for: 0.05)
    BuildStartedNote.show(second, in: binding, for: 0.6)
    try await Task.sleep(for: .milliseconds(250))
    #expect(shown.note == second, "the first one's timer leaves the second note")
    await phoneEventually("the second note goes after its own time") { shown.note == nil }
}
