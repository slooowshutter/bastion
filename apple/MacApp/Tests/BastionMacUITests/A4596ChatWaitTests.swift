import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

@MainActor @Test
func a4596_blockedWaitInvalidatesTheDisplayedSwitchButKeepsManualActions() async throws {
    let dock = try FixtureDock.chat()
    let controller = dock.chat
    let shown = try #require(controller.shown)
    let host = A923Host()
    await host.set { command in
        if case .checkedChatAction = command.body { return .done(BNDone()) }
        return nil
    }
    let link = try await a923Connect(host)
    defer { Task { await link.stop() } }
    let original = controller.hosts()
    let index = try #require(original.firstIndex { $0.chip.id == shown.hostID })
    var wait = try #require(controller.record(of: shown))
    wait.state = .limitWait
    wait.pendingApprovals = 0
    wait.continueAtReset = "on"
    wait.account = "a"
    controller.sampleState = { _ in nil }
    dock.connect(link)
    controller.receive(.reset(chatID: shown.chatID, .with {
        $0.chat = wait
        $0.seq = wait.lastSeq
    }), from: shown.hostID)

    @MainActor func publish(_ row: BNChat) throws -> ProjectsSwitchButton {
        var hosts = original
        hosts[index].work.chats = [row]
        let updated = hosts
        controller.hosts = { updated }
        controller.render()
        dock.root.layoutSubtreeIfNeeded()
        return try #require(find(dock.root, LimitWaitID.goOn) as? ProjectsSwitchButton)
    }
    let first = try publish(wait)
    #expect(first.isOn && first.isEnabled)
    #expect(text(dock.root, LimitWaitID.goOnLabel) == "Automatically restart")
    #expect(first.accessibilityPerformPress())
    // Change the limit before the command reaches its place in the Mac queue.
    wait.resetTooFar = true
    let held = try publish(wait)
    #expect(!first.accessibilityPerformPress())
    #expect(!held.isOn && !held.isEnabled && !held.accessibilityPerformPress())
    #expect(held.toolTip == "Waits for you, the reset is too far")
    #expect(text(dock.root, LimitWaitID.text)?.contains(UsageWait.resetTooFarReason) == true)
    #expect(isOn(dock.root, LimitWaitID.continueOn("Claude Max 1")))
    #expect(isOn(dock.root, LimitWaitID.wait))
    controller.send(LimitWaitAction.goOn(true))
    wait.continuesAtMs = 1_850_000_000_000
    let inconsistent = try publish(wait)
    #expect(!inconsistent.isEnabled)
    #expect(text(dock.root, LimitWaitID.text)?.contains(UsageWait.resetTooFarReason) == false)

    wait.clearResetTooFar()
    let scheduled = try publish(wait)
    #expect(scheduled.isEnabled && scheduled.isOn)
    #expect(text(dock.root, LimitWaitID.goOnLabel)?.hasPrefix("Automatically restart at ") == true)
    #expect(text(dock.root, LimitWaitID.text)?.contains(UsageWait.resetTooFarReason) == false)
    #expect(!held.accessibilityPerformPress())
    #expect(scheduled.accessibilityPerformPress())
    try await a923Until("the current switch sent a checked command") {
        await host.commands.contains { if case .checkedChatAction = $0.command.body { true } else { false } }
    }
    let commands = await host.commands.map(\.command)
    let sent = commands.compactMap { if case .checkedChatAction(let command) = $0.body { command } else { nil } }
    #expect(sent.count == 1 && sent.first?.expected == wait && sent.first?.action == .continueAtReset(false))
    #expect(!commands.contains { if case .updateChat = $0.body { true } else { false } })
    #expect(scheduled.isOn, "The host has not published a changed choice.")
}
