import AppKit
import Foundation
import BastionKit
import Testing

@testable import BastionMacUI

// Tests of card A929b: every call that a chat makes to its host leaves in
// the order it was made (CONTRACTS.md 8.1), the commands of `command` and
// the prompts, model changes and retries alike, and none waits for the
// answer of the one before. The chat controller of a fixture window that
// is never shown is joined to hosts in memory (`A929Host`).

// MARK: - The probe of train 1's check

/// The check of A929 found that the `a929_` tests pass with the queue
/// taken out. This one does not: the calls are made from main-actor tasks
/// of two priorities, which the connection's actor would run in the order
/// of their priority without the queue.
@MainActor @Test func a929b_fortyCallsFromTasksOfTwoPrioritiesLeaveInTheOrderOfTheCalls() async throws {
    let window = try FixtureDock.chat()
    let host = try await A929Host()
    let chat = window.chat
    chat.connection = { _ in host.connection }
    let calls = Shared<[String]>([])
    do {
        for round in 1...20 {
            var tasks: [Task<Void, Never>] = []
            for index in 0..<40 {
                let id = "r\(round).\(index)"
                tasks.append(
                    Task(priority: index.isMultiple(of: 2) ? .background : .high) { @MainActor in
                        calls.change { $0.append(id) }
                        chat.command("Answer \(id)", onHost: "h1") { try await $0.answerApproval(id, in: "c1", decision: .deny) }
                    })
            }
            for task in tasks { await task.value }
            try await a35Until("the 40 calls of round \(round)") { await host.requests().count == 40 * round }
            let arrived = await Array(host.requests().suffix(40))
            let called = Array(calls.value.suffix(40))
            guard arrived == called else {
                Issue.record("round \(round): called \(called), arrived \(arrived)")
                break
            }
        }
    } catch {
        await host.stop()
        throw error
    }
    await host.stop()
}

// MARK: - Pairs of the owner

/// The commands of the pairs, by what they are.
private func a929bName(_ command: BNCommand) -> String? {
    switch command.body {
    case .sendPrompt(let send)?: "prompt \(send.blocks.first?.text ?? "")"
    case .interruptChat?: "stop"
    case .updateChat(let update)? where update.hasModel: "model \(update.model)"
    case .retryChat?: "retry"
    default: nil
    }
}

/// The first call of each pair: its send is slow, and its answer waits
/// until the round ends.
private let a929bIsFirst: @Sendable (BNCommand) -> Bool = { command in
    switch command.body {
    case .sendPrompt?, .retryChat?: true
    case .updateChat(let update)?: update.hasModel
    default: false
    }
}

/// One call of a pair: what the host sees of it, and how the owner makes it.
private struct A929bCall: Sendable {
    var name: @Sendable (Int) -> String
    var make: @MainActor @Sendable (ChatController, Int) -> Void
}

/// A hundred rounds on the fixture window, its chat in front on a host in
/// memory. Each round makes the two calls at once, from main-actor tasks
/// of two priorities (the first from a `.background` one, the second from
/// a `.high` one, as the probe above), and checks that they arrived in the
/// order they were made. The first one's send is slow and its answer waits
/// until the round ends: the second must not wait for either.
@MainActor
private func a929bHundredRounds(_ first: A929bCall, then second: A929bCall) async throws {
    let host = try await A929Host(slowSend: { a929bIsFirst($0) ? .milliseconds(2) : nil })
    await host.host.set { command in
        switch command.body {
        case .sendPrompt(let send)?:
            var status = BNPromptStatus()
            status.promptID = send.promptID
            status.state = .accepted
            return .prompt(status)
        case .updateChat(let update)?:
            var chat = BNChat()
            chat.chatID = update.chatID
            chat.model = update.model
            return .chat(chat)
        default:
            return nil
        }
    }
    await host.host.hold(a929bIsFirst)
    let window = try FixtureDock.chat()
    window.connect(host.connection)
    window.root.layoutSubtreeIfNeeded()
    let chat = window.chat
    func names() async -> [String] { await host.host.commands.compactMap(a929bName) }
    let made = Shared<[String]>([])
    do {
        _ = try #require(chat.model, "the chat in front has its model: a prompt shows as Sending")
        for round in 1...100 {
            let calls = [(first, TaskPriority.background), (second, TaskPriority.high)].map { call, priority in
                Task(priority: priority) { @MainActor in
                    made.change { $0.append(call.name(round)) }
                    call.make(chat, round)
                }
            }
            for call in calls { await call.value }
            try await a35Until("the pair of round \(round)") { await names().count == 2 * round }
            let arrived = await Array(names().suffix(2))
            let order = Array(made.value.suffix(2))
            guard arrived == order else {
                Issue.record("round \(round): made \(order), arrived \(arrived)")
                break
            }
            await host.host.release()
            await host.host.hold(a929bIsFirst)
        }
        #expect(chat.lastError == nil, "\(chat.lastError ?? "")")
    } catch {
        await host.stop()
        throw error
    }
    await host.stop()
}

private let a929bPrompt = A929bCall(name: { "prompt p\($0)" }, make: { chat, round in chat.send(ComposerAction.send("p\(round)")) })
private let a929bStop = A929bCall(name: { _ in "stop" }, make: { chat, _ in chat.send(ComposerAction.stop) })

@MainActor @Test func a929b_aPromptThenAStopArriveInTheirOrderAHundredTimes() async throws {
    try await a929bHundredRounds(a929bPrompt, then: a929bStop)
}

@MainActor @Test func a929b_aModelChangeThenAPromptArriveInTheirOrderAHundredTimes() async throws {
    let model = A929bCall(name: { "model m\($0)" }, make: { chat, round in chat.send(ComposerAction.pickModel("m\(round)")) })
    try await a929bHundredRounds(model, then: a929bPrompt)
}

@MainActor @Test func a929b_aRetryThenAStopArriveInTheirOrderAHundredTimes() async throws {
    let retry = A929bCall(
        name: { _ in "retry" },
        make: { chat, _ in
            guard let shown = chat.shown else { return }
            chat.retry(shown.chatID, onHost: shown.hostID)
        })
    try await a929bHundredRounds(retry, then: a929bStop)
}
