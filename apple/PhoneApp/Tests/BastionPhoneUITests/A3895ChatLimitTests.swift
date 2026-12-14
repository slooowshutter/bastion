import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

#if DEBUG || targetEnvironment(simulator)
@MainActor private final class A3895Route {
    var active = true
}

@MainActor @Test(arguments: ["covered", "connection", "wait", "same chat reopened"])
func a3895_onlyTheVisibleWatchCanRecoverItsOwnManualWait(_ change: String) async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let model = setup.model
    let snapshot = try FixtureContent.make(now: Date(), usageMove: true).snapshot
    let waits = snapshot.chats.filter { $0.state == .limitWait }
    let scheduled = try #require(waits.first { $0.continuesAtMs != 0 })
    let manual = try #require(waits.first { $0.continuesAtMs == 0 })
    let record = setup.record.id
    await setup.host.set(snapshot: snapshot)
    for chat in waits {
        var reset = BNSessionReset()
        reset.chat = chat
        reset.seq = chat.lastSeq
        await setup.host.set(session: reset, for: chat.chatID)
    }
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("paired Mac") { model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false }
    let route = A3895Route()
    func open(_ chat: BNChat) async throws -> PhoneChatLimit {
        model.watchChat(chat.chatID, on: record)
        await phoneEventually("current session") {
            model.chat?.state.chat.chatID == chat.chatID && !model.chatCatchingUp
        }
        let values = try #require(PhoneRoot.chatValues(of: model, recordID: record, workspaceID: chat.workspaceID))
        return PhoneChatLimit(model: model, values: values, active: { route.active })
    }

    let automatic = try await open(scheduled)
    #expect(automatic.waiting == scheduled && automatic.choice(for: scheduled) == nil)
    let line = NeedsYouLimitCard.explanation(scheduled, now: model.hostNow(of: record))
    #expect(line.contains("resets at") && line.contains("Automatically restart at"))
    let bar = try await open(manual)
    let watches = await setup.host.subscribes
    #expect(bar.waiting == manual && automatic.waiting == nil)
    #expect(bar.choice(for: scheduled) == nil)
    let choice = try #require(bar.choice(for: manual))
    #expect(choice.current(in: model) == choice.target && choice.target.chat == manual)
    #expect(choice.ask.workspaceID == manual.workspaceID && choice.ask.chatID == manual.chatID)
    var different = bar.values
    different.tabs = []
    #expect(PhoneChatLimit(model: model, values: different, active: { true }).waiting == nil)
    #expect(await setup.host.subscribes == watches)
    switch change {
    case "covered":
        route.active = false
        #expect(bar.waiting == nil)
    case "connection":
        model.modelListsConnection[record, default: 0] += 1
    case "wait":
        var changed = manual
        changed.lastSeq += 1
        changed.continuesAtMs = scheduled.continuesAtMs
        try await setup.host.pushHostEvent(.with { $0.chatUpserted = changed })
        await phoneEventually("host scheduled a restart") { model.limitTarget(choice.ask)?.chat == changed }
    default:
        model.unwatchChat()
        let reopened = try await open(manual)
        #expect(reopened.choice(for: manual) != nil)
    }
    #expect(choice.current(in: model) != choice.target)
    let account = try #require(choice.target.alternatives.first)
    let pick = NeedsYouLimitChoice(target: choice.target, account: account)
    let result = try await model.changeLimitAccount(choice.ask, choice: pick, visit: choice)
    #expect(result == nil)
    let retry = try await model.retryLimit(choice.ask, target: choice.target, visit: choice)
    #expect(!retry)
    let commands = await setup.host.commands.filter {
        switch $0 {
        case .limitHistory, .updateChat, .retryChat, .sendPrompt, .answerApproval, .checkedChatAction: true
        default: false
        }
    }
    #expect(commands.isEmpty)
}
#endif
