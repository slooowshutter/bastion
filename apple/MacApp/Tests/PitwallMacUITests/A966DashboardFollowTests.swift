import AppKit
import Foundation
import PitwallKit
import Testing

@testable import PitwallMacUI

// Card A966: the Dashboard's pages read a chat that the chat controller
// follows in the background (no pane), by host and chat, and answer it
// through the controller's guarded answer: only while its stream is
// current. The fixture window on the dock, never on the screen, with no
// sample state, joined to a scripted host in memory (`A929Host`) for the
// answers; the controller gets its chat's stream as the app gives it
// (`ChatController.receive`), here from the test.

private let host = Fixture.workHostID
private let chatID = "c-bg"

private func a966dRecord() -> PWChat {
    var chat = PWChat()
    chat.chatID = chatID
    chat.workspaceID = "w-bg"
    chat.agent = "claude"
    chat.title = "Background chat"
    chat.model = "opus"
    chat.createdMs = a959NowMs - 3_600_000
    chat.activeMs = a959NowMs - 5 * 60_000
    chat.state = .requiresAction
    chat.pendingApprovals = 2
    return chat
}

private func a966dAsk(_ requestID: String, _ command: String, seq: UInt64) -> PWAgentEvent {
    var event = PWAgentEvent()
    event.seq = seq
    event.turnID = "t1"
    event.itemID = "tool-\(requestID)"
    event.tsMs = a959NowMs - 4 * 60_000 + seq
    event.body = .approvalRequested(a959Request(requestID, input: #"{"command":"\#(command)"}"#))
    return event
}

/// The clock of the Agents page's link: its delay passes when the test says so, its block in view.
@MainActor
private final class A966dClock {
    var now: TimeInterval = 1_000
    private var due: [(at: TimeInterval, work: @MainActor () -> Void)] = []

    init(_ link: AgentsLink) {
        link.clock = { [self] in now }
        link.after = { [self] delay, work in due.append((now + delay, work)) }
        link.appeared()
        link.saw(CGRect(x: 964, y: 130, width: 548, height: 420), in: CGRect(x: 0, y: 0, width: 1512, height: 900))
    }

    func pass(_ seconds: TimeInterval) {
        now += seconds
        let ready = due.filter { $0.at <= now }
        due.removeAll { $0.at <= now }
        for item in ready { item.work() }
    }
}

@MainActor @Test func a966_bothDashboardPagesShowAFollowedChatsApprovalAndAnswerItOnlyWhileItsStreamIsCurrent() async throws {
    let shell = try Fixture.shellModel()
    let window = FixtureDock(model: shell, state: WorkState())
    let record = a966dRecord()
    let hosts = shell.hosts.map { chip in
        var work = WorkState()
        if chip.id == host {
            var project = PWProject()
            project.projectID = "p-app"
            project.name = "App"
            project.kind = .git
            work.projects = [project]
            work.workspaces = [a959Workspace("w-bg", "Background")]
            work.chats = [record]
        }
        return WorkHost(chip: chip, work: work)
    }
    window.work.hosts = { hosts }
    window.chat.hosts = { hosts }
    window.review.hosts = { hosts }
    let link = try await A929Host()
    window.chat.connection = { $0 == host ? link.connection : nil }
    let notices = A959cNotices()
    window.chat.notice = { notices.texts.append($0) }
    window.refresh()
    let chat = window.chat
    do {
        // Followed in the background: no pane, so no sample and no pane holds it.
        #expect(chat.followedChats == [ShownChat(hostID: host, workspaceID: "w-bg", chatID: chatID)])
        #expect(chat.slots[chatID] == nil)
        try await a35Until("the chat is watched") { await link.host.subscribed.contains("session:\(chatID)") }

        let dashboard = try #require(window.dock.controller.dashboard)
        let box = A959States()
        dashboard.model.clock = { box.now }
        dashboard.model.needsYou.uptime = { box.uptime }
        dashboard.model.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        window.dock.controller.openDashboard(page: .needsYou)
        let model = dashboard.model
        let agents = AgentsLink(chat: chat)
        let clock = A966dClock(agents)
        @MainActor func agent() throws -> DashboardAgent { try #require(model.state.all.first { $0.id == chatID }) }
        @MainActor func detail() throws -> AgentsDetail {
            agents.detail(of: try agent(), timeZone: TimeZone(identifier: "UTC") ?? .gmt, locale: Locale(identifier: "en_US"))
        }
        @MainActor func answers() async -> [String] {
            await link.host.commands.compactMap { command -> String? in
                if case .answerApproval(let answer)? = command.body { "\(answer.chatID) \(answer.requestID) \(answer.decision)" } else { nil }
            }
        }

        // Before its first reset the app holds nothing of it: the record's words only.
        model.refresh()
        #expect(try a959Item(dashboard, chatID).kind == .waits)
        #expect(try !detail().known)

        // A reset of its stream carries two approvals; the stream still catches up. Both pages show the first
        // request, with every answer off and why.
        var reset = PWSessionReset()
        reset.seq = 2
        reset.chat = record
        reset.pendingApprovals = [a966dAsk("r1", "make deploy", seq: 1), a966dAsk("r2", "make clean", seq: 2)]
        chat.receive(.reset(chatID: chatID, reset), from: host)
        model.refresh()
        let behind = try a959Item(dashboard, chatID)
        #expect(behind.approval?.requestID == "r1")
        #expect(behind.offReason == AnswerRefusal.catchingUpWords)
        #expect(!behind.buttons.isEmpty && behind.buttons.allSatisfy { !$0.isOn })
        let behindRequest = try #require(try detail().request)
        #expect(behindRequest.requestID == "r1" && behindRequest.buttons.isEmpty && behindRequest.why == AnswerRefusal.catchingUpWords)
        #expect(chat.answer("r1", with: .decision(.allowOnce), ofChat: chatID, onHost: host) { _ in } == .catchingUp)
        var said: String?
        DashboardController.send(.approval(requestID: "r1", .decision(.allowOnce)), for: behind, chat: chat) { said = $0 }
        #expect(said == AnswerRefusal.catchingUp.words)

        // Current: both pages offer the chat card's own buttons.
        chat.receive(.catchingUp(chatID: chatID, false), from: host)
        model.refresh()
        let drawn = try await a959Front(window, dashboard, box, chatID)
        #expect(drawn.offReason == nil && drawn.buttons.map(\.title) == ["Allow", "Deny"] && drawn.buttons.allSatisfy(\.isOn))
        let request = try #require(try detail().request)
        #expect(request.requestID == "r1" && request.why == nil && request.buttons.map(\.title) == ["Deny", "Allow"])
        clock.pass(0.9)
        #expect(agents.isArmed(request, of: try agent()))

        // Behind again (a reconnect): what each page drew before answers nothing, and the host gets nothing.
        chat.receive(.catchingUp(chatID: chatID, true), from: host)
        #expect(!agents.answer(try #require(request.buttons.first { $0.title == "Allow" }), request: request, of: try agent()))
        #expect(agents.refusal(of: "r1", of: try agent()) == "Not answered: the chat is catching up with its host.")
        #expect(!model.perform(try a959Button(drawn, "Allow").action, for: drawn))
        #expect(model.needsYouDone.isEmpty && !model.needsYouAnswer(NeedsYouKey.request(host, chatID, "r1")).sending)

        // Current again: "Needs you" answers the first request, as the chat's card does.
        chat.receive(.catchingUp(chatID: chatID, false), from: host)
        model.refresh()
        let front = try await a959Front(window, dashboard, box, chatID)
        #expect(model.perform(try a959Button(front, "Allow").action, for: front))
        try await a35Until("the host got the allow") { await answers() == ["\(chatID) r1 allowOnce"] }

        // The host resolves it: the second request is in front of the Agents page, which answers it.
        var resolved = PWAgentEvent()
        resolved.seq = 3
        resolved.body = .approvalResolved(PWApprovalResolved.with { $0.requestID = "r1" })
        chat.receive(.event(chatID: chatID, resolved), from: host)
        let second = try #require(try detail().request)
        #expect(second.requestID == "r2")
        clock.pass(0.9)
        #expect(agents.answer(try #require(second.buttons.first { $0.title == "Deny" }), request: second, of: try agent()))
        #expect(agents.isSending("r2", of: try agent()))
        try await a35Until("the host got the deny") { await answers() == ["\(chatID) r1 allowOnce", "\(chatID) r2 deny"] }
        #expect(!notices.texts.contains { $0.hasPrefix("The answer was not sent") })
    } catch {
        await link.stop()
        throw error
    }
    await link.stop()
}

/// A chat of the sample workspace that no sample state holds: its card comes from its stream.
private func a966dLiveChat() -> PWChat {
    var chat = PWChat()
    chat.chatID = "chat-live"
    chat.workspaceID = Fixture.chatWorkspaceID
    chat.agent = "claude"
    chat.model = "opus"
    chat.title = "Live chat"
    chat.createdMs = 1_794_493_390_000
    chat.activeMs = chat.createdMs
    chat.state = .requiresAction
    chat.pendingApprovals = 1
    return chat
}

@MainActor @Test func a966_needsYouRedrawsWhenTheStreamOfAChatWithAPaneFallsBehindAndCatchesUp() async throws {
    try await withA35 { bench in
        let live = a966dLiveChat()
        a35ChangeWork(bench) { $0.chats.append(live) }
        let window = bench.window
        let dashboard = try #require(window.dock.controller.dashboard)
        let box = A959States()
        dashboard.model.clock = { box.now }
        dashboard.model.needsYou.uptime = { box.uptime }
        // As the app joins it (`AppWindow.open`): each change of the app reads the tab again. No tick reads it here.
        let changed = bench.chat.changed
        bench.chat.changed = { [weak dashboard] in
            changed()
            dashboard?.refresh()
        }
        // The Dashboard in a group of its own, the live chat in front of the chats' group: it has a pane.
        let view = window.view
        let chats = try #require(view.model.groups.first { $0.tabs.contains { $0.hasPrefix("chat:") } }).id
        window.dock.controller.openDashboard(page: .needsYou)
        let tab = DashboardController.panelID
        view.change(using: tab) { $0.move(tab, to: chats, edge: .right) }
        bench.layout()
        bench.chat.send(ChatTabsAction.select(live.chatID))
        bench.layout()
        try await a35Until("the live chat is watched") { await bench.host.subscribed.contains("session:\(live.chatID)") }
        // Its stream starts with its record and a request; each new watch gets the start again, as a host gives it.
        var started = 0
        try await a35Until("the item asks, its answers on") {
            bench.layout()
            let watches = await bench.host.subscribed.filter { $0 == "session:\(live.chatID)" }.count
            if watches > started {
                started = watches
                await bench.host.resetSession(live)
                await bench.host.sendSession(a966dAsk("req-p", "make deploy", seq: 1), of: live.chatID)
            }
            dashboard.refresh()
            let item = dashboard.model.needsYouItems.first { $0.agent.id == live.chatID }
            return item?.approval?.requestID == "req-p" && item?.offReason == nil
        }
        #expect(bench.chat.slots[live.chatID]?.model != nil, "a chat with a pane")

        // Its stream falls behind (a reconnect), as the connection says it: the page draws again with its answers off.
        bench.chat.receive(.catchingUp(chatID: live.chatID, true), from: Fixture.workHostID)
        let behind = try a959Item(dashboard, live.chatID)
        #expect(behind.offReason == AnswerRefusal.catchingUpWords)
        #expect(!behind.buttons.isEmpty && behind.buttons.allSatisfy { !$0.isOn })

        // It catches up: the page draws again with its answers on.
        bench.chat.receive(.catchingUp(chatID: live.chatID, false), from: Fixture.workHostID)
        let current = try a959Item(dashboard, live.chatID)
        #expect(current.offReason == nil)
        #expect(current.buttons.map(\.title) == ["Allow", "Deny"] && current.buttons.allSatisfy(\.isOn))
    }
}
