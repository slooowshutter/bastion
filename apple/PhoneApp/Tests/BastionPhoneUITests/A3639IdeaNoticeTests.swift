import Foundation
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a3639_onlyTheHostAnswerForTheLatestScreenEditCanAnnounceIt() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let host = A1501Host()
    let store = IdeasStore(file: PendingIdeasFile(folder: temp.folder), host: host.seam)
    let undo = PhoneArchiveUndo()
    store.notices.active = true
    func visible() -> PhoneIdeaNotices.Notice? { store.notices.visible(owner: store.x.hostVersion, undo: undo) }
    host.holds = { _ in true }
    defer { host.release() }
    var idea = a1001_sample("Ski")
    store.saveFromScreen(idea)
    await a1001_until("The first save is in flight") { host.waiting == 1 }
    #expect(visible() == nil)
    idea.title = "Ski trips"
    idea.editedMs = idea.createdMs + 1
    store.saveFromScreen(idea)
    host.release()
    await a1001_until("The edited save is confirmed") { store.pending.isEmpty }
    let first = try #require(visible())
    #expect(first.text == "Saved “Ski trips” to Ideas")
    #expect(host.saves.map(\.title) == ["Ski", "Ski trips"])
    store.saveFromScreen(a1001_sample("New idea"))
    await a1001_until("Second confirmation") { store.pending.isEmpty }
    store.notices.expire(first.id)
    #expect(visible()?.text == "Saved “New idea” to Ideas")
    store.notices.active = false
    store.notices.active = true
    #expect(visible() == nil)
    store.save(a1001_sample("From a background import"))
    await a1001_until("The background save is done") { store.pending.isEmpty }
    #expect(visible() == nil)
}

@MainActor @Test func a3639_noSuccessForARejectionDifferentVersionOrChangedHost() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let host = A1501Host()
    let store = IdeasStore(file: PendingIdeasFile(folder: temp.folder), host: host.seam)
    let undo = PhoneArchiveUndo()
    store.notices.active = true
    func visible() -> PhoneIdeaNotices.Notice? { store.notices.visible(owner: store.x.hostVersion, undo: undo) }
    let idea = a1001_sample()
    host.answer = { _ in A1501Host.error(.failedPrecondition, "Refused") }
    store.saveFromScreen(idea)
    await a1001_until("The host refused the save") { store.refused[idea.ideaID] != nil }
    #expect(visible() == nil)
    host.answer = { body in
        guard case .saveIdea(let save) = body else { return nil }
        var result = a1501_stored(save)
        result.editedMs += 1
        result.title = "More recent"
        return .idea(result)
    }
    store.send()
    await a1001_until("The host kept a newer version") { store.pending.isEmpty }
    #expect(visible() == nil)
    host.answer = A1501Host.stores
    host.holds = { _ in true }
    defer { host.release() }
    store.saveFromScreen(a1001_sample("Owner A"))
    await a1001_until("A save is in flight") { host.waiting == 1 }
    store.x.selectHost("owner B")
    host.release()
    await a1001_until("The previous host answered") { store.pending.isEmpty }
    #expect(visible() == nil)
}

@MainActor @Test func a3639_aVoiceSaveWaitsBehindUndoAndCannotRepeatForAnExistingIdea() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let host = A1101Host()
    let store = IdeasStore(file: PendingIdeasFile(folder: temp.folder), host: host.seam)
    store.notices.active = true
    let sound = A1101Sound()
    let talk = VoiceTalk(store: store, permission: { true }, makeSound: { sound })
    let undo = PhoneArchiveUndo()
    undo.active = true
    var mac = NeedsYouChiefSample.host
    mac.work.chief = ChiefState()
    let project = BNProject.with { $0.projectID = "project"; $0.name = "IDE"; $0.kind = .git }
    mac.work.projects = [project]
    let saved = BNWorkspace.with {
        $0.workspaceID = "archived"
        $0.projectID = project.projectID
        $0.name = "Navigation"
        $0.state = .archived
        $0.archivedMs = 100
    }
    let row = try #require(PhoneArchiveTarget(saved, on: mac))
    let source = PhoneArchiveConnection(id: ObjectIdentifier(store), preview: { BNArchivePreview() },
                                        archive: { _ in saved }, restore: { saved })
    undo.show(row, source: source)
    let offer = try #require(undo.offer)
    func visible() -> PhoneIdeaNotices.Notice? { store.notices.visible(owner: store.x.hostVersion, undo: undo) }
    talk.start()
    defer { talk.stop() }
    await phoneEventually("Voice is subscribed") { host.last != nil }
    let line = try #require(host.last)
    line.reset()
    await phoneEventually("Voice is running") { talk.phase == .talking }
    var idea = BNIdea()
    idea.ideaID = BastionID.make()
    idea.title = "Maps"
    idea.source = "voice"
    idea.talkID = try #require(talk.talkID)
    line.send(.event(.ideaSaved(idea)))
    await phoneEventually("The saved idea appeared") { store.version(idea.ideaID) != nil }
    #expect(visible() == nil)
    undo.expire(offer, now: offer.deadline)
    let notice = try #require(visible())
    #expect(notice.text == "Saved one idea from your talk")
    store.notices.expire(notice.id)
    line.send(.event(.ideaSaved(idea)))
    line.line(1, "agent", "Ready")
    await phoneEventually("Both events arrived") { !talk.lines.isEmpty }
    #expect(visible() == nil)
}
