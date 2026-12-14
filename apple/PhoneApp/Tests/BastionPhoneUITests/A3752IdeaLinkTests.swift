import Foundation
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@Test func a3752_onlyTwoCanonicalUUIDsTravelInTheIdeaLink() throws {
    let host = BastionID.make()
    let idea = BastionID.make()
    let link = try #require(PhoneIdeaLink(hostID: host, ideaID: idea))
    let canonical = "bastion://idea/\(host)/\(idea)"
    #expect(link.id == canonical)
    #expect(try PhoneIdeaLink(#require(URL(string: canonical))) == link)
    for address in [canonical + "/", canonical + "?host=example", canonical + "#foo", canonical.uppercased(),
                    "bastion://pair/\(host)/\(idea)", "bastion://idea//\(host)/\(idea)",
                    "bastion://idea/\(host)/abc", "https://idea/\(host)/\(idea)",
                    "bastion://name@idea/\(host)/\(idea)", "bastion://idea/\(host)/%2f\(idea)"] {
        let url = try #require(URL(string: address))
        #expect(PhoneIdeaLink(url) == nil)
    }
}

#if DEBUG || targetEnvironment(simulator)
@MainActor @Test func a3752_copyRequiresOneConfirmedIdeaOnThePairedMacBeforeAndDuringCopy() async throws {
    let folder = try PhoneTempFolder().make()
    try folder.records.save([FixtureHost.record])
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in FixtureDialer() },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    defer { Task { await model.stop(); folder.remove() } }
    await phoneEventually("Keyed fixture is live") {
        model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false
    }
    let host = A1501Host()
    let ideas = IdeasStore(file: PendingIdeasFile(folder: folder.folder), host: host.seam)
    ideas.notices.active = true
    let idea = a1001_sample("Private words")
    let undo = PhoneArchiveUndo()
    #expect(PhoneIdeaLink.copyTarget(idea, model: model, ideas: ideas) == nil)
    ideas.save(idea)
    await a1001_until("The host confirmed the idea") { ideas.pending.isEmpty }
    let saved = try #require(ideas.saved.first)
    let target = try #require(PhoneIdeaLink.copyTarget(saved, model: model, ideas: ideas))
    let unrelated = try #require(PhoneIdeaLink(hostID: BastionID.make(), ideaID: idea.ideaID))
    #expect(unrelated.target(model, ideas: ideas) == nil)
    var copies = [String]()
    func copy() {
        PhoneIdeaLink.copy(target, idea: saved, model: model, ideas: ideas) { value in
            copies.append(value)
            return true
        }
    }
    copy()
    #expect(copies == ["bastion://idea/\(FixtureHost.hostID)/\(idea.ideaID)"])
    let notice = try #require(ideas.notices.visible(owner: ideas.x.hostVersion, undo: undo))
    #expect(notice.text == "Copied a link to this idea")
    ideas.notices.expire(notice.id)
    host.holds = { _ in true }
    defer { host.release() }
    var edited = saved
    edited.editedMs = edited.createdMs + 1
    edited.title = "Another draft"
    ideas.save(edited)
    await a1001_until("The edit is pending") { host.waiting == 1 }
    copy()
    #expect(copies.count == 1)
    #expect(ideas.notices.visible(owner: ideas.x.hostVersion, undo: undo) == nil)
}
#endif
