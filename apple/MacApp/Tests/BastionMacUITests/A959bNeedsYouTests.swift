import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

// Tests of card A959b, what A959's check found: a double click never answers
// the request that comes in the place of the one answered; the item in front
// stays in front; a request ID of Codex that two chats share answers only its
// chat; an answer that fails shows its card again with the error, and only an
// answer the host took goes to "Done today"; the end of a hold is drawn; an
// "Allow" of a cut input and a "Retry" of a moving workspace are off; a chat's
// rows are made again only when it changed. On the scripted hosts of
// A959NeedsYouTests, never on the screen.

/// One machine, one workspace: "Two" asks twice in a row, "X" and "Y" each ask with the same Codex request ID.
@MainActor
private func a959bHosts(_ chips: [HostChip], _ box: A959States) -> [WorkHost] {
    var work = WorkState()
    var project = BNProject()
    project.projectID = "p-app"
    project.name = "App"
    project.kind = .git
    work.projects = [project]
    work.workspaces = [a959Workspace("w-one", "One")]
    let two = a959Chat("c-two", "w-one", minutesAgo: 9, approvals: 2)
    var x = a959Chat("c-x", "w-one", minutesAgo: 6)
    x.agent = "codex"
    var y = a959Chat("c-y", "w-one", minutesAgo: 3)
    y.agent = "codex"
    work.chats = [two, x, y]
    box.states = [
        "c-two": a959Asking(two, said: "", [a959Request("req-1", input: #"{"command":"make test"}"#), a959Request("req-2", input: #"{"command":"make release"}"#)]),
        "c-x": a959Asking(x, said: "", [a959Request("1:0", input: #"{"command":"ls x"}"#)]),
        "c-y": a959Asking(y, said: "", [a959Request("1:0", input: #"{"command":"ls y"}"#)]),
    ]
    return [WorkHost(chip: chips[0], work: work)]
}

// MARK: - A double click

@MainActor @Test func a959b_aDoubleClickSendsOneAnswerAndTheNextRequestWaitsItsDelay() async throws {
    let box = A959States()
    let (window, dashboard) = try a959Window(box, hosts: a959bHosts)
    let host = try await A929Host()
    window.connect(host.connection)
    let model = dashboard.model
    do {
        let drawn = try await a959Front(window, dashboard, box, "c-two")
        #expect(drawn.approval?.requestID == "req-1")
        let allow = try a959Button(drawn, "Allow").action
        // The first click sends; the second, at the same spot, sends nothing: the card shows "Sending…".
        #expect(model.perform(allow, for: drawn))
        #expect(!model.perform(allow, for: drawn))
        let key1 = NeedsYouKey.request(drawn.agent.hostID, "c-two", "req-1")
        #expect(model.needsYouAnswer(key1).sending)
        // The host takes it: the chat's next request comes in its place, and a click at once answers nothing.
        box.states["c-two"]?.approvals.removeFirst()
        model.refresh()
        let next = try a959Item(dashboard, "c-two")
        #expect(next.approval?.requestID == "req-2")
        let key2 = NeedsYouKey.request(next.agent.hostID, "c-two", "req-2")
        try await waitUntil("req-2 is drawn in front", seconds: 30) {
            window.root.layoutSubtreeIfNeeded()
            return model.needsYou.shownSince[key2] != nil
        }
        #expect(!model.needsYouArmed(key2))
        #expect(!model.perform(try a959Button(next, "Allow").action, for: next))
        #expect(model.needsYou.refusal?.text == "Not sent: it just came in front. Read it, then click again.")
        try await a35Until("the one answer") { await a959Answers(host).count == 1 }
        #expect(await a959Answers(host) == ["c-two req-1 allowOnce"])
        // Read for the delay, it takes its click.
        box.advance(NeedsYouModel.armDelay)
        #expect(model.needsYouArmed(key2))
        #expect(model.perform(try a959Button(next, "Deny").action, for: next))
        try await a35Until("the second answer") { await a959Answers(host).count == 2 }
        #expect(await a959Answers(host) == ["c-two req-1 allowOnce", "c-two req-2 deny"])
        // Drawn: the card of an answer on its way.
        _ = try a959Draw(dashboard, "sending")
    } catch {
        await host.stop()
        throw error
    }
    await host.stop()
}

@MainActor @Test func a959b_theItemInFrontStaysWhenAnOlderWaitArrives() async throws {
    let box = A959States()
    let (window, dashboard) = try a959Window(box, hosts: a959bHosts)
    let model = dashboard.model
    let front = try await a959Front(window, dashboard, box, "c-y")
    #expect(model.needsYouFront?.id == front.id)
    // A reconnect brings an older wait to the top of the list: the front stays where the pointer is.
    var hosts = window.chat.hosts()
    var old = a959Chat("c-old", "w-one", minutesAgo: 60)
    old.agent = "claude"
    hosts[0].work.chats.append(old)
    box.states["c-old"] = a959Asking(old, said: "", [a959Request("req-o")])
    let fixed = hosts
    window.work.hosts = { fixed }
    window.chat.hosts = { fixed }
    window.refresh()
    model.refresh()
    #expect(model.needsYouItems.first?.agent.id == "c-old")
    #expect(model.needsYouFront?.id == front.id)
}

// MARK: - Keyed by host, chat and request

@MainActor @Test func a959b_aCodexRequestIDThatTwoChatsShareAnswersOnlyItsChat() async throws {
    let box = A959States()
    let (window, dashboard) = try a959Window(box, hosts: a959bHosts)
    let host = try await A929Host()
    window.connect(host.connection)
    let model = dashboard.model
    do {
        let x = try await a959Front(window, dashboard, box, "c-x")
        let y = try a959Item(dashboard, "c-y")
        #expect(x.approval?.requestID == "1:0" && y.approval?.requestID == "1:0")
        let keyX = NeedsYouKey.request(x.agent.hostID, "c-x", "1:0")
        let keyY = NeedsYouKey.request(y.agent.hostID, "c-y", "1:0")
        #expect(keyX != keyY)
        #expect(model.perform(try a959Button(x, "Allow").action, for: x))
        #expect(model.needsYouAnswer(keyX).sending)
        #expect(!model.needsYouAnswer(keyY).sending)
        // Y's card is its own: drawn, it waits its own delay, then takes its own click.
        let drawnY = try await a959Front(window, dashboard, box, "c-y")
        #expect(model.perform(try a959Button(drawnY, "Deny").action, for: drawnY))
        try await a35Until("the two answers") { await a959Answers(host).count == 2 }
        #expect(await a959Answers(host) == ["c-x 1:0 allowOnce", "c-y 1:0 deny"])
        // X's request leaves its chat: only X is done; Y still shows "Sending…".
        a959Resolve(box, "c-x")
        model.refresh()
        #expect(model.needsYouDone.map(\.id) == [keyX])
        #expect(model.needsYouDone.first?.title == "Run a command: ls x")
        #expect(model.needsYouAnswer(keyY).sending)
    } catch {
        await host.stop()
        throw error
    }
    await host.stop()
}

// MARK: - An answer that fails, and the end of a hold

@MainActor @Test func a959b_anAnswerThatFailsShowsItsCardAgainWithTheErrorAndIsNotDone() async throws {
    let box = A959States()
    let (window, dashboard) = try a959Window(box, hosts: a959bHosts)
    let host = try await A929Host()
    await host.host.set { command in
        guard case .answerApproval? = command.body else { return nil }
        return a35Error(.failedPrecondition, "the request is gone")
    }
    window.connect(host.connection)
    let notices = A959cNotices()
    window.chat.notice = { notices.texts.append($0) }
    let model = dashboard.model
    do {
        let item = try await a959Front(window, dashboard, box, "c-x")
        let key = NeedsYouKey.request(item.agent.hostID, "c-x", "1:0")
        #expect(model.perform(try a959Button(item, "Allow").action, for: item))
        try await a35Until("the answer failed") { model.needsYouAnswer(key).error != nil }
        #expect(model.needsYouAnswer(key).error?.contains("the request is gone") == true)
        #expect(!model.needsYouAnswer(key).sending)
        // The card is back, as it was, and waits its delay again; nothing is done.
        #expect(try a959Item(dashboard, "c-x").approval?.requestID == "1:0")
        #expect(!model.needsYouArmed(key))
        box.advance(NeedsYouModel.armDelay)
        #expect(model.needsYouArmed(key))
        #expect(model.needsYouDone.isEmpty)
        // The chat says it too, as for an answer of its own card (A959c: checked, not only when it says something).
        #expect(notices.texts.contains { $0.hasPrefix("The answer was not sent:") && $0.contains("the request is gone") })
        _ = try a959Draw(dashboard, "failed-answer")
    } catch {
        await host.stop()
        throw error
    }
    await host.stop()
}

@MainActor @Test func a959b_theEndOfAHoldIsDrawnAndTheCardIsBack() async throws {
    let box = A959States()
    let (window, dashboard) = try a959Window(box, hosts: a959bHosts)
    let host = try await A929Host()
    window.connect(host.connection)
    let model = dashboard.model
    do {
        let item = try await a959Front(window, dashboard, box, "c-y")
        let key = NeedsYouKey.request(item.agent.hostID, "c-y", "1:0")
        #expect(model.perform(try a959Button(item, "Allow").action, for: item))
        try await a35Until("the host took it") {
            if case .sent? = model.needsYou.answers[key]?.state { true } else { false }
        }
        // A redraw waits for the end of the hold.
        #expect(model.needsYou.redraw != nil)
        #expect(model.needsYou.deadlines.contains { $0 >= box.uptime + NeedsYouModel.sendingHold - 1 })
        #expect(model.needsYouAnswer(key).sending)
        // The host never closed the request: past the hold, the card is back and takes a click.
        box.advance(NeedsYouModel.sendingHold + 1)
        #expect(!model.needsYouAnswer(key).sending)
        #expect(model.needsYouArmed(key))
        #expect(model.needsYouDone.isEmpty)
    } catch {
        await host.stop()
        throw error
    }
    await host.stop()
}

// MARK: - Off as the chat's card has them off

@MainActor @Test func a959b_anAllowOfACutInputAndARetryOfAMovingWorkspaceAreOff() async throws {
    let box = A959States()
    let (window, dashboard) = try a959Window(box)
    let host = try await A929Host()
    window.connect(host.connection)
    let model = dashboard.model
    do {
        // The host cut the input of c-ask's request: "Allow" is off, "Deny" is on, as on the chat's card.
        box.states["c-ask"]?.approvals = [ChatApproval(itemID: "tool-req-a", request: a959Request("req-a", cut: true))]
        model.refresh()
        let ask = try await a959Front(window, dashboard, box, "c-ask")
        #expect(try a959Button(ask, "Allow").isOn == false)
        #expect(try a959Button(ask, "Deny").isOn)
        #expect(!model.perform(try a959Button(ask, "Allow").action, for: ask))
        // A failed chat of the moving workspace: its "Retry" sends for the workspace, so it is off.
        let moving = try await a959Front(window, dashboard, box, "c-mfail")
        #expect(moving.offReason == "Moving to Work Mac")
        #expect(try a959Button(moving, "Retry").isOn == false)
        #expect(!model.perform(try a959Button(moving, "Retry").action, for: moving))
        let again = try await a959Front(window, dashboard, box, "c-ask")
        #expect(model.perform(try a959Button(again, "Deny").action, for: again))
        try await a35Until("the deny") { await a959Answers(host).count == 1 }
        #expect(await a959Answers(host) == ["c-ask req-a deny"])
        #expect(!(await host.host.commands.contains { if case .retryChat? = $0.body { true } else { false } }))
    } catch {
        await host.stop()
        throw error
    }
    await host.stop()
}

// MARK: - The cost of a read

@MainActor @Test func a959b_aChatsRowsAreMadeAgainOnlyWhenItChanged() throws {
    let box = A959States()
    let (window, dashboard) = try a959Window(box)
    let reader = NeedsYouReader()
    let hosts = window.chat.hosts()
    let state = DashboardState.make(hosts: hosts, dots: window.chat.railDots())
    let first = NeedsYouItem.items(of: state, chat: window.chat, hosts: hosts, reader: reader)
    let held = reader.made
    // Six chats wait whose state the app holds; read again with nothing changed, none is made again.
    #expect(held == 6)
    let again = NeedsYouItem.items(of: state, chat: window.chat, hosts: hosts, reader: reader)
    #expect(reader.made == held)
    #expect(again == first)
    // One chat changes: only it is made again.
    box.states["c-ask"]?.approvals.append(ChatApproval(itemID: "tool-req-z", request: a959Request("req-z")))
    _ = NeedsYouItem.items(of: state, chat: window.chat, hosts: hosts, reader: reader)
    #expect(reader.made == held + 1)
    _ = dashboard
}

// MARK: - Drawn whole, or answered in the chat

@MainActor @Test func a959b_aTwoLineCommandShowsBothLinesAndAChangeInItsSecondLineAfterDrawingSendsNothing() async throws {
    let box = A959States()
    let (window, dashboard) = try a959Window(box)
    let host = try await A929Host()
    window.connect(host.connection)
    let model = dashboard.model
    do {
        box.states["c-ask"]?.approvals = [
            ChatApproval(itemID: "tool-req-a", request: a959Request("req-a", input: #"{"command":"make build\nmake install","description":"build it"}"#))
        ]
        model.refresh()
        let drawn = try await a959Front(window, dashboard, box, "c-ask")
        let approval = try #require(drawn.approval)
        // The card draws the command whole, both lines, with the chat card's detail beside the agent's words.
        #expect(NeedsYouItem.whole(approval) == ["make build\nmake install"])
        #expect(ChatBlockViews.shownSummary(approval.summary).detail == "build it")
        #expect(try a959Button(drawn, "Allow").isOn)
        // Its second line changes after it was drawn: the click sends nothing, and says why.
        box.states["c-ask"]?.approvals = [
            ChatApproval(itemID: "tool-req-a", request: a959Request("req-a", input: #"{"command":"make build\nrm -rf ~","description":"build it"}"#))
        ]
        #expect(!model.perform(try a959Button(drawn, "Allow").action, for: drawn))
        #expect(model.needsYou.refusal?.text == "Not sent: it changed, or was answered elsewhere. Read it again.")
        // Its detail changing is a change too.
        let again = try await a959Front(window, dashboard, box, "c-ask")
        box.states["c-ask"]?.approvals = [
            ChatApproval(itemID: "tool-req-a", request: a959Request("req-a", input: #"{"command":"make build\nrm -rf ~","description":"clean up"}"#))
        ]
        #expect(!model.perform(try a959Button(again, "Allow").action, for: again))
        #expect(await a959Answers(host).isEmpty)
        // The card alone, at the width of the page's column, for the eye (drawn last: it is a card of the same model).
        let card = NSHostingView(rootView: NeedsYouFront(model: model, item: drawn).frame(width: 640, height: 560, alignment: .top).background(Color(model.look.tokens.sheet)))
        card.frame = NSRect(x: 0, y: 0, width: 640, height: 560)
        try FileManager.default.createDirectory(at: URL(fileURLWithPath: "/tmp/a959-shots"), withIntermediateDirectories: true)
        try Snapshotter.png(of: card, size: card.frame.size).write(to: URL(fileURLWithPath: "/tmp/a959-shots/test-two-lines-card.png"))
    } catch {
        await host.stop()
        throw error
    }
    await host.stop()
}

@MainActor @Test func a959b_anInputTooLongToDrawWholeHasItsAllowOffAndIsAnsweredInTheChat() async throws {
    let box = A959States()
    let (window, dashboard) = try a959Window(box)
    let host = try await A929Host()
    window.connect(host.connection)
    let model = dashboard.model
    do {
        let lines = (1...(NeedsYouItem.wholeLines + 1)).map { "echo \($0)" }.joined(separator: "\\n")
        box.states["c-ask"]?.approvals = [ChatApproval(itemID: "tool-req-a", request: a959Request("req-a", input: #"{"command":""# + lines + #""}"#))]
        model.refresh()
        let drawn = try await a959Front(window, dashboard, box, "c-ask")
        let approval = try #require(drawn.approval)
        #expect(NeedsYouItem.whole(approval) == nil)
        #expect(try a959Button(drawn, "Allow").isOn == false)
        #expect(try a959Button(drawn, "Deny").isOn)
        #expect(!model.perform(try a959Button(drawn, "Allow").action, for: drawn))
        _ = try a959Draw(dashboard, "too-long")
        // Just under the limit, it is drawn whole; taller than this tab with its buttons (card A959g), it is answered in
        // the chat. The limit is now moot in a tab of this size: a card too tall for its tab is answered in the chat
        // whatever its count of lines (card A959h).
        let fits = (1...NeedsYouItem.wholeLines).map { "echo \($0)" }.joined(separator: "\\n")
        box.states["c-ask"]?.approvals = [ChatApproval(itemID: "tool-req-b", request: a959Request("req-b", input: #"{"command":""# + fits + #""}"#))]
        model.refresh()
        let whole = try await a959Front(window, dashboard, box, "c-ask")
        let keyB = NeedsYouKey.request(whole.agent.hostID, "c-ask", "req-b")
        #expect(NeedsYouItem.whole(try #require(whole.approval))?.first?.split(separator: "\n").count == NeedsYouItem.wholeLines)
        try await waitUntil("too tall for the tab", seconds: 30) {
            window.root.layoutSubtreeIfNeeded()
            return model.needsYou.tooTall.contains(keyB)
        }
        #expect(!model.perform(try a959Button(whole, "Allow").action, for: whole))
        // A short command, drawn whole and wholly in view, takes its "Allow".
        box.states["c-ask"]?.approvals = [ChatApproval(itemID: "tool-req-c", request: a959Request("req-c", input: #"{"command":"echo 1\necho 2"}"#))]
        model.refresh()
        let short = try await a959Front(window, dashboard, box, "c-ask")
        #expect(model.perform(try a959Button(short, "Allow").action, for: short))
        try await a35Until("the allow") { await a959Answers(host).count == 1 }
        #expect(await a959Answers(host) == ["c-ask req-c allowOnce"])
    } catch {
        await host.stop()
        throw error
    }
    await host.stop()
}
