import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

#if DEBUG || targetEnvironment(simulator)
@MainActor private final class A3887Panel {
    var visible = true
}

@MainActor @Test(arguments: ["hidden", "dismissed", "reconnected", "account"])
func a3887_laterWaitHasNoAutomaticReadsAndStaleChoicesCannotDispatch(_ change: String) async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let model = setup.model
    let sample = try FixtureContent.make(now: Date(), usageMove: true, railWait: true)
    await setup.host.set(snapshot: sample.snapshot)
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("published account and approval cards") {
        model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false
    }
    let rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: model.chatFacts, now: Date())
    let values = NeedsYouValues.of(hosts: model.hosts, facts: model.chatFacts, answers: .init(), now: Date())
    let cards = PhoneHomeNeedsChat.live(rows, model: model, allWaiting: true)
    let visible = A3887Panel()
    func panel(_ queue: NeedsYouValues) -> PhoneRailNeeds {
        PhoneRailNeeds(values: queue, cards: cards, waiting: PhoneHomeNeeds(queue, machines: [], attention: cards),
                       source: setup.notifier, open: {}, back: {}, chat: { _ in false }, active: { visible.visible })
    }
    let rail = panel(values)
    let first = PhoneHomeNeedsChat.shortlist(cards, preview: true)
    let card = try #require(cards.first(where: { $0.status == .limit }))
    let watches = await setup.host.subscribes
    #expect(first.count == 2 && first.allSatisfy { $0.status == .approval(1) })
    #expect(rail.actionable == Set(first.map(\.ref)))
    #expect(!rail.actionable.contains(card.ref))
    #expect(first.allSatisfy { rail.choice(for: $0) == nil })
    let ask = try #require(rail.waiting.asks[card.ref])
    var duplicate = values
    duplicate.asks.append(ask)
    #expect(panel(duplicate).choice(for: card) == nil)
    let pick = try #require(rail.choice(for: card))
    let inlineChoice = PhoneUsageWaitChoice.forAsk(ask, model: model) { visible.visible }
    let inline = try #require(inlineChoice)
    #expect(inline.target == pick.target && inline.link == pick.link)
    var wrong = ask
    wrong.stoppedAtLimit?.lastSeq += 1
    let mismatch = PhoneUsageWaitChoice.forAsk(wrong, model: model) { true }
    #expect(mismatch == nil)
    let other = try #require(pick.target.alternatives.first)
    let choice = NeedsYouLimitChoice(target: pick.target, account: other)

    switch change {
    case "hidden":
        visible.visible = false
        #expect(rail.choice(for: card) == nil)
    case "dismissed":
        pick.close()
        inline.close()
    case "reconnected":
        model.modelListsConnection[ask.recordID, default: 0] += 1
    default:
        var changed = pick.target.chat
        changed.account = other
        changed.lastSeq += 1
        try await setup.host.pushHostEvent(.with { $0.chatUpserted = changed })
        await phoneEventually("another machine changed the account") { model.limitTarget(ask)?.chat == changed }
        #expect(rail.choice(for: card) == nil)
    }
    for visit in [pick, inline] {
        #expect(visit.current(in: model) != visit.target)
        let result = try await model.changeLimitAccount(visit.ask, choice: choice, visit: visit)
        #expect(result == nil)
        let retry = try await model.retryLimit(visit.ask, target: visit.target, visit: visit)
        #expect(!retry)
    }
    let operations = await setup.host.commands.filter {
        switch $0 {
        case .limitHistory, .updateChat, .retryChat, .answerApproval, .sendPrompt: true
        default: false
        }
    }
    #expect(operations.isEmpty)
    #expect(await setup.host.subscribes == watches)
    #expect(model.chat == nil)
}
#endif
