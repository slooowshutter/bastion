import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Tests of card A959c, what A959b's check found in the delay of a card: an
// answer that fails does not arm a card that is not on the screen; new words
// under the same request wait the delay again; a double click on "Retry"
// sends one retry; a card that moves in a narrow tab waits its delay again.
// Each of these sent a second answer before its fix. On the scripted hosts of
// A959NeedsYouTests, never on the screen.

/// What the chat said in the app's log.
@MainActor
final class A959cNotices {
    var texts: [String] = []
}

/// The two Codex chats that share the request ID "1:0" (A959bNeedsYouTests' hosts, rebuilt here).
@MainActor
private func a959cHosts(_ chips: [HostChip], _ box: A959States) -> [WorkHost] {
    var work = WorkState()
    var project = PWProject()
    project.projectID = "p-app"
    project.name = "App"
    project.kind = .git
    work.projects = [project]
    work.workspaces = [a959Workspace("w-one", "One")]
    var x = a959Chat("c-x", "w-one", minutesAgo: 6)
    x.agent = "codex"
    var y = a959Chat("c-y", "w-one", minutesAgo: 3)
    y.agent = "codex"
    work.chats = [x, y]
    box.states = [
        "c-x": a959Asking(x, said: "", [a959Request("1:0", input: #"{"command":"ls x"}"#)]),
        "c-y": a959Asking(y, said: "", [a959Request("1:0", input: #"{"command":"ls y"}"#)]),
    ]
    return [WorkHost(chip: chips[0], work: work)]
}

/// Counts the sends of the page: what perform hands to the chat. A refused click adds none, at once.
@MainActor
final class A959Sends {
    var count = 0
}

@MainActor
func a959CountSends(_ model: DashboardModel) -> A959Sends {
    let sends = A959Sends()
    let send = model.needsYou.send
    model.needsYou.send = { item, action, done in
        sends.count += 1
        send(item, action, done)
    }
    return sends
}

@MainActor @Test func a959c_anAnswerThatFailsDoesNotArmACardThatIsNotOnTheScreen() async throws {
    let box = A959States()
    let (window, dashboard) = try a959Window(box, hosts: a959cHosts)
    let host = try await A929Host()
    await host.host.set { command in
        guard case .answerApproval(let answer)? = command.body, answer.chatID == "c-x" else { return nil }
        return a35Error(.failedPrecondition, "the request is gone")
    }
    window.connect(host.connection)
    let model = dashboard.model
    let sends = a959CountSends(model)
    do {
        let x = try await a959Front(window, dashboard, box, "c-x")
        let keyX = NeedsYouKey.request(x.agent.hostID, "c-x", "1:0")
        #expect(model.perform(try a959Button(x, "Allow").action, for: x))
        // The owner goes on to Y before X's answer comes back; it fails while X is not on the screen.
        _ = try await a959Front(window, dashboard, box, "c-y")
        try await a35Until("X's answer failed") { model.needsYouAnswer(keyX).error != nil }
        #expect(!model.needsYouArmed(keyX), "a card not on the screen is not armed")
        // A second later X comes in front at the same spot: a click at once answers nothing.
        box.advance(1)
        model.pickNeedsYou(x.id)
        try await waitUntil("X is drawn again", seconds: 30) {
            window.root.layoutSubtreeIfNeeded()
            return model.needsYou.shownSince[keyX] != nil
        }
        let drawn = try a959Item(dashboard, "c-x")
        #expect(!model.perform(try a959Button(drawn, "Allow").action, for: drawn))
        #expect(sends.count == 1)
    } catch {
        await host.stop()
        throw error
    }
    await host.stop()
}

@MainActor @Test func a959c_newWordsUnderTheSameRequestWaitTheDelayAgain() async throws {
    let box = A959States()
    let (window, dashboard) = try a959Window(box, hosts: a959cHosts)
    let host = try await A929Host()
    window.connect(host.connection)
    let model = dashboard.model
    let sends = a959CountSends(model)
    do {
        let x = try await a959Front(window, dashboard, box, "c-x")
        let keyX = NeedsYouKey.request(x.agent.hostID, "c-x", "1:0")
        #expect(model.needsYouArmed(keyX))
        // The host replaces the request in place, the same ID with other words; the page draws them.
        box.states["c-x"]?.approvals = [ChatApproval(itemID: "tool-1:0", request: a959Request("1:0", input: #"{"command":"rm -rf ~"}"#))]
        model.refresh()
        let drawn = try a959Item(dashboard, "c-x")
        let words = try #require(drawn.approval)
        #expect(words.summary.box == "rm -rf ~")
        try await waitUntil("the new words are drawn", seconds: 30) {
            window.root.layoutSubtreeIfNeeded()
            return model.needsYou.shown[keyX]?.card == .approval(words)
        }
        // Clicked at once, on the new words: nothing is sent.
        #expect(!model.perform(try a959Button(drawn, "Allow").action, for: drawn))
        #expect(sends.count == 0)
        // Read for the delay, they take the click.
        box.advance(1)
        #expect(model.perform(try a959Button(drawn, "Allow").action, for: drawn))
        #expect(sends.count == 1)
        try await a35Until("the answer") { await a959Answers(host).count == 1 }
    } catch {
        await host.stop()
        throw error
    }
    await host.stop()
}

@MainActor @Test func a959c_aDoubleClickOnRetrySendsOneRetry() async throws {
    let box = A959States()
    let (window, dashboard) = try a959Window(box)
    let host = try await A929Host()
    window.connect(host.connection)
    let model = dashboard.model
    let sends = a959CountSends(model)
    do {
        let fail = try await a959Front(window, dashboard, box, "c-fail")
        let retry = try a959Button(fail, "Retry").action
        #expect(model.perform(retry, for: fail))
        #expect(!model.perform(retry, for: fail), "the second click of a double click")
        #expect(sends.count == 1)
        // A second later the button takes a click again.
        box.advance(NeedsYouModel.noticeHold + 0.01)
        #expect(model.perform(retry, for: try a959Item(dashboard, "c-fail")))
        #expect(sends.count == 2)
        try await a35Until("the two retries") {
            await host.host.commands.filter { if case .retryChat? = $0.body { true } else { false } }.count == 2
        }
    } catch {
        await host.stop()
        throw error
    }
    await host.stop()
}

@MainActor @Test func a959c_aCardThatMovesInANarrowTabWaitsItsDelayAgain() async throws {
    let box = A959States()
    let (window, dashboard) = try a959Window(box)
    let host = try await A929Host()
    window.connect(host.connection)
    let model = dashboard.model
    let sends = a959CountSends(model)
    do {
        // Narrow: the item in front is under the list.
        #expect(dashboard.view.bounds.width < NeedsYouMetrics.splitFrom)
        let ask = try await a959Front(window, dashboard, box, "c-ask")
        let key = NeedsYouKey.request(ask.agent.hostID, "c-ask", "req-a")
        try await waitUntil("its buttons' place is known", seconds: 30) {
            window.root.layoutSubtreeIfNeeded()
            return model.needsYou.places[key] != nil
        }
        let before = try #require(model.needsYou.places[key])
        #expect(model.needsYouArmed(key))
        // An older wait joins the list above it: the card moves down by a row.
        var hosts = window.chat.hosts()
        let older = a959Chat("c-older", "w-alpha", minutesAgo: 30)
        hosts[0].work.chats.append(older)
        box.states["c-older"] = a959Asking(older, said: "", [a959Request("req-o")])
        let fixed = hosts
        window.work.hosts = { fixed }
        window.chat.hosts = { fixed }
        window.review.hosts = { fixed }
        window.refresh()
        model.refresh()
        try await waitUntil("the card moved", seconds: 30) {
            window.root.layoutSubtreeIfNeeded()
            return (model.needsYou.places[key]?.y ?? before.y) > before.y + 0.5
        }
        #expect(model.needsYouItems.first?.agent.id == "c-older")
        #expect(model.needsYouFront?.agent.id == "c-ask", "the front stays")
        // A click aimed at what was there answers nothing.
        let drawn = try a959Item(dashboard, "c-ask")
        #expect(!model.perform(try a959Button(drawn, "Allow").action, for: drawn))
        #expect(sends.count == 0)
    } catch {
        await host.stop()
        throw error
    }
    await host.stop()
}
