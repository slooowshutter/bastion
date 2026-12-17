import Foundation
import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test
func a4596_onlyTheMacCanReportAnOverlongReset() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    var wait = BNChat()
    wait.account = "a"
    wait.state = .limitWait
    wait.continueAtReset = "on"
    func explanation() -> String { NeedsYouLimitCard.explanation(wait, now: now) }
    #expect(!explanation().contains(UsageWait.resetTooFarReason))
    wait.resetsAtMs = 1_850_000_000_000
    #expect(!explanation().contains(UsageWait.resetTooFarReason))
    wait.resetTooFar = true
    #expect(explanation().contains("Waits for you, the reset is too far"))
    #expect(!explanation().contains("Automatically restart"))
    wait.continuesAtMs = 1_850_000_100_000
    #expect(!explanation().contains(UsageWait.resetTooFarReason))
    #expect(!explanation().contains("Automatically restart"))
    wait.clearResetTooFar()
    #expect(explanation().contains("Automatically restart at"))
}

#if DEBUG || targetEnvironment(simulator)
@MainActor @Test
func a4596_manualAccountRecoveryFromAHeldChatRequiresItsCurrentWait() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let model = setup.model
    var snapshot = try FixtureContent.make(now: Date(), usageMove: true).snapshot
    let index = try #require(snapshot.chats.firstIndex { $0.state == .limitWait && $0.continuesAtMs == 0 })
    snapshot.chats[index].resetTooFar = true
    snapshot.chats[index].continueAtReset = "on"
    let held = snapshot.chats[index]
    let record = setup.record.id
    await setup.host.set(snapshot: snapshot)
    await setup.host.set(session: .with { $0.chat = held; $0.seq = held.lastSeq }, for: held.chatID)
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("ready Mac") { model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false }
    model.watchChat(held.chatID, on: record)
    await phoneEventually("held chat") { model.chat?.state.chat == held && !model.chatCatchingUp }
    let values = try #require(PhoneRoot.chatValues(of: model, recordID: record, workspaceID: held.workspaceID))
    let bar = PhoneChatLimit(model: model, values: values, active: { true })
    let visit = try #require(bar.choice(for: held))
    let other = try #require(visit.target.alternatives.first)
    let choice = NeedsYouLimitChoice(target: visit.target, account: other)
    var switched = held
    switched.lastSeq += 1
    switched.account = other
    #expect(choice.switched(switched) == nil)
    switched.clearResetTooFar()
    let matching = try #require(choice.switched(switched))
    var action = NeedsYouLimitAction.wait(choice, switched)
    action.observe(matching)
    #expect(action == .retry(matching))
    switched.continueAtReset = "off"
    #expect(choice.switched(switched) == nil)

    #if os(macOS)
    let (window, root) = PhoneSnapshot.laidOutView(of: bar.frame(width: 320), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let button = try #require(a3012Nodes(root).first { $0.id == "chat.limit.choose" })
    let label = button.object.accessibilityLabel?() ?? ""
    #expect(label.contains(UsageWait.resetTooFarReason) && label.contains("Choose another account"))
    #expect(!label.contains("No automatic restart is scheduled."))
    #endif

    var scheduled = held
    scheduled.clearResetTooFar()
    scheduled.continuesAtMs = 1_850_000_100_000
    try await setup.host.pushHostEvent(.with { $0.chatUpserted = scheduled })
    await phoneEventually("restart scheduled") { bar.waiting == scheduled }
    #expect(bar.choice(for: scheduled) == nil && visit.current(in: model) != visit.target)
    let receipt = try await model.changeLimitAccount(visit.ask, choice: choice, visit: visit)
    #expect(receipt == nil)
    let attempts = await setup.host.commands.filter {
        switch $0 {
        case .limitHistory, .updateChat, .retryChat, .sendPrompt, .answerApproval, .checkedChatAction: true
        default: false
        }
    }
    #expect(attempts.isEmpty)
}
#endif
