import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a4198_secondClaudeAccountOwnsTheCaptionAndOnlyItsSession() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let model = setup.model
    let record = setup.record.id
    let chat = BastionID.make()
    var snapshot = phoneSnapshot(chat: chat)
    let studio = BNOrganization.with {
        $0.organizationID = BastionID.make()
        $0.createdMs = 1
        $0.name = "Studio"
        $0.accounts = ["Primary", "Reserve"].map { name in
            .with { $0.accountID = BastionID.make(); $0.agent = "claude"; $0.name = name }
        }
    }
    snapshot.organizations = [studio]
    snapshot.projects[0].organizationID = studio.organizationID
    snapshot.chats[0].agent = "claude"
    snapshot.chats[0].account = "Reserve"
    var session = phoneSession(chat: chat)
    session.chat = snapshot.chats[0]
    await setup.host.set(session: session, for: chat)
    await setup.host.set(snapshot: snapshot)
    model.start()
    model.setActive(true, chatID: nil)
    func current() -> PhoneDrawerUsage? { PhoneDrawerUsage(shown: true, model: model) }
    await phoneEventually("first account before the chat") { current()?.id.window.account == "Primary" }
    #expect(PhoneDrawerUsage(shown: false, model: model) == nil)
    model.watchChat(chat, on: record)
    await phoneEventually("active account in the drawer") { current()?.id.window.account == "Reserve" }
    let live = try #require(current())
    let caption = PhoneRoot.drawerAccount(hosts: model.hosts, usage: live)
    #expect(caption.name == studio.name && caption.detail == "Reserve")
    #expect(live.id.accountID == studio.accounts[1].accountID && live.request.recordID == record)
    let now = live.source.now
    let range = PhoneUsageRange(.today, now: now, timeZone: .current)
    var report = PhoneUsageReport(limitOwners: [studio], limitSource: live.source.homeLimits?.id)
    report.read(.with { history in
        history.samples = studio.accounts.map { account in
            .with {
                $0.agent = account.agent
                $0.account = account.name
                $0.standardWindow = "session"
                $0.usedPercent = account.name == "Reserve" ? 23 : 88
                $0.tsMs = range.toMs - 1
                $0.resetsAtMs = range.toMs + 60_000
            }
        }
    }, now: now, range: range)
    #expect(live.reading(report, now: Date())?.used == 0.23)
    model.unwatchChat()
    #expect(live.reading(report, now: Date()) == nil)
    #expect(PhoneRoot.drawerAccount(hosts: model.hosts, usage: live).detail == "Primary")
    #expect(current()?.id.window.account == "Primary")
    model.watchChat(chat, on: record)
    await phoneEventually("returned to Reserve") { current()?.id.window.account == "Reserve" }
    let prior = try #require(current())
    var duplicate = studio
    duplicate.organizationID = BastionID.make()
    duplicate.accounts = [studio.accounts[1]]
    duplicate.accounts[0].accountID = BastionID.make()
    snapshot.organizations.append(duplicate)
    await setup.host.set(snapshot: snapshot)
    await setup.host.dropAll()
    await phoneEventually("two possible owners") { model.hosts.first?.work.organizations.count == 2 }
    #expect(prior.reading(report, now: Date()) == nil)
    #expect(current()?.id.window.account != "Reserve")
}
