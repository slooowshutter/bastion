import AppKit
import Foundation
import PitwallKit
import Testing

@testable import PitwallMacUI

// Tests of card A1901 (to-do 24, CONTRACTS-3.md 5.11): the retry line in
// place of "Working" at the end of a chat, its tries that a click opens, the
// "retrying" mark of a workspace, and the line of many chats at the top of
// the window. No window comes on the screen.

private let at: UInt64 = 1_794_493_380_000

private func retry(_ attempt: UInt32, wait: UInt64, status: UInt32 = 529) -> PWApiRetry {
    var retry = PWApiRetry()
    retry.attempt = attempt
    retry.maxRetries = 10
    retry.retryDelayMs = wait
    retry.errorStatus = status
    retry.error = "overloaded"
    return retry
}

/// A chat whose turn runs, its agent said a text, then the tries came.
private func working(tries: [(PWApiRetry, UInt64)], after more: [PWAgentEvent.OneOf_Body] = []) -> ChatState {
    var state = ChatState()
    var reset = PWSessionReset()
    reset.chat.chatID = "c-retry"
    ChatStore.reset(&state, reset)
    var seq: UInt64 = 0
    func stored(_ body: PWAgentEvent.OneOf_Body, ts: UInt64 = at) {
        seq += 1
        var event = PWAgentEvent()
        event.seq = seq
        event.tsMs = ts
        event.turnID = "t1"
        event.body = body
        ChatStore.apply(&state, event)
    }
    var running = PWSessionStateChanged()
    running.state = .running
    stored(.sessionState(running))
    var text = PWItem()
    text.itemID = "text-1"
    text.kind = .assistantText
    text.text = "I am checking the order of two members."
    var completed = PWItemCompleted()
    completed.item = text
    stored(.itemCompleted(completed))
    for (event, ts) in tries { stored(.apiRetry(event), ts: ts) }
    for body in more { stored(body) }
    return state
}

/// The list of `state`, laid out, and its last cell.
@MainActor
private func lastCell(_ state: ChatState, expanded: Set<String> = []) throws -> (list: ChatListView, cell: NSView) {
    let list = ChatListView()
    list.settings = ChatSettings(defaults: MemoryDefaults())
    _ = host(list, size: Theme.Metric.referenceSize)
    list.expanded = expanded
    list.setRows(chatRows(state), hasOlder: false)
    list.applyPending()
    list.layoutSubtreeIfNeeded()
    let index = try #require(list.tableView.numberOfRows > 0 ? list.tableView.numberOfRows - 1 : nil)
    let cell = try #require(list.tableView.view(atColumn: 0, row: index, makeIfNecessary: true))
    return (list, cell)
}

@MainActor @Test func a1901_theRetryLineTakesThePlaceOfWorkingAndCountsDown() throws {
    var now = Date(timeIntervalSince1970: Double(at) / 1000)
    RetryLineView.now = { now }
    defer { RetryLineView.now = { Date() } }
    let state = working(tries: [(retry(1, wait: 509), at - 3_000), (retry(2, wait: 4_000), at - 2_500), (retry(3, wait: 8_000), at)])
    let (_, cell) = try lastCell(state)
    let line = try #require(find(cell, RetryLineID.line) as? RetryLineView)
    #expect(line.text == "Retrying (3/10) · Anthropic is overloaded · next try in 8 s")
    #expect(shownText(cell).hasPrefix("Retrying (3/10) · Anthropic is overloaded · next try in 8 s"))
    #expect(!shownText(cell).contains("Working"))
    #expect(line.accessibilityRole() == .button)
    now = now.addingTimeInterval(5.2)
    #expect(line.text == "Retrying (3/10) · Anthropic is overloaded · next try in 3 s")
    now = now.addingTimeInterval(10)
    #expect(line.text == "Retrying (3/10) · Anthropic is overloaded · trying now")
    // The count is in the warning color.
    let label = try #require(find(cell, RetryLineID.text) as? NSTextField)
    let color = label.attributedStringValue.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
    #expect(color == Theme.Color.amber)
}

@MainActor @Test func a1901_aQuickFirstRetryKeepsWorking() throws {
    let (_, cell) = try lastCell(working(tries: [(retry(1, wait: 509), at)]))
    #expect(find(cell, RetryLineID.line) == nil, "under 3 s and the first try: no line")
    #expect(shownText(cell).contains("Working"))
}

@MainActor @Test func a1901_theNextFrameOfTheModelEndsTheLine() throws {
    var started = PWItemStarted()
    started.item.itemID = "text-2"
    started.item.kind = .assistantText
    let state = working(tries: [(retry(2, wait: 4_000), at)], after: [.itemStarted(started)])
    #expect(state.retry == nil)
    let rows = chatRows(state)
    #expect(!rows.contains { if case .working(let working) = $0 { working.retry != nil } else { false } })
}

@MainActor @Test func a1901_aClickOpensEachTryWithItsTimeAndError() throws {
    RetryLineView.now = { Date(timeIntervalSince1970: Double(at) / 1000) }
    defer { RetryLineView.now = { Date() } }
    let state = working(tries: [(retry(1, wait: 2_000, status: 0), at - 4_600), (retry(2, wait: 8_000), at)])
    let (list, cell) = try lastCell(state)
    var asked: [ChatListAction] = []
    list.onAction = { asked.append($0) }
    let closedLine = try #require(find(cell, RetryLineID.line) as? RetryLineView)
    #expect(find(cell, RetryLineID.row(0)) == nil, "closed at first")
    #expect(closedLine.accessibilityPerformPress())
    let key = try #require(state.retry.map { RetryLine.row($0, timeZone: chatTimeZone, locale: chatLocale).key })
    #expect(asked == [.toggle(key)])
    #expect(key == "working#\(at - 4_600)")

    let (_, open) = try lastCell(state, expanded: [key])
    #expect(shownText(find(open, RetryLineID.row(0))) == "2:22:55 PM\nTry 1 of 10\noverloaded · wait 2 s")
    #expect(shownText(find(open, RetryLineID.row(1))) == "2:23:00 PM\nTry 2 of 10\n529 · overloaded · wait 8 s")
    #expect(shownText(find(open, RetryLineID.note)) == RetryLine.note)
    let line = try #require(find(open, RetryLineID.line))
    #expect(line.frame.height == RetryLineView.height(try #require(chatRows(state).compactMap { row -> RetryRow? in
        if case .working(let working) = row { return working.retry }
        return nil
    }.first), open: true))
}

@MainActor @Test func a1901_theWorkspacesMarkTheirRetryAndManyChatsMakeTheLineAtTheTop() throws {
    let window = try FixtureDock.chat()
    let chat = window.chat
    #expect(chat.retryingChats() == 0)
    #expect(window.root.retryBanner == nil)

    // "Review before merge" retries by its stream; "Conductor IDE rebuild" by its record.
    let reviewID = Fixture.chatIDs[1]
    let samples = chat.sampleState
    var review = try #require(samples(reviewID))
    var event = PWAgentEvent()
    event.seq = review.lastSeq + 1
    event.tsMs = at
    event.body = .apiRetry(retry(3, wait: 8_000))
    ChatStore.apply(&review, event)
    chat.sampleState = { $0 == reviewID ? review : samples($0) }
    #expect(chat.retryingWorkspaces(onHost: Fixture.workHostID) == [Fixture.chatWorkspaceID])
    #expect(chat.retryingChats() == 1)
    #expect(RetryLine.banner(retrying: chat.retryingChats()) == nil, "one chat has its own line")

    let hosts = chat.hosts
    chat.hosts = {
        hosts().map { host in
            var work = host.work
            for index in work.chats.indices where work.chats[index].chatID == "chat-ws-ide-rebuild" {
                work.chats[index].retry = retry(5, wait: 16_000)
            }
            for index in work.chats.indices where work.chats[index].chatID == "chat-ws-strava" {
                // Under the threshold: no mark.
                work.chats[index].retry = retry(1, wait: 600)
            }
            return WorkHost(chip: host.chip, work: work)
        }
    }
    #expect(chat.retryingWorkspaces(onHost: Fixture.workHostID) == [Fixture.chatWorkspaceID, "ws-ide-rebuild"])
    #expect(chat.retryingChats() == 2)

    // The line at the top: under the title bar, the dock under it.
    let text = try #require(RetryLine.banner(retrying: chat.retryingChats()))
    #expect(text == "Anthropic is having trouble · 2 chats are retrying")
    var opened = 0
    window.root.setRetryBanner(text) { opened += 1 }
    window.root.layoutSubtreeIfNeeded()
    let banner = try #require(window.root.retryBanner)
    #expect(banner.frame.minY == DockMetrics.titleBar)
    #expect(banner.frame.height == DockRetryBannerView.height)
    #expect(window.root.dock.frame.minY == DockMetrics.titleBar + DockRetryBannerView.height)
    let link = try #require(find(window.root, DockRetryBannerLink.id))
    #expect(link.accessibilityPerformPress())
    #expect(opened == 1)
    window.root.setRetryBanner(nil) {}
    window.root.layoutSubtreeIfNeeded()
    #expect(window.root.retryBanner == nil)
    #expect(window.root.dock.frame.minY == DockMetrics.titleBar)
}

@MainActor @Test func a1901_aWorkspaceRowSaysRetryingBesideItsMark() throws {
    let window = try FixtureDock.chat()
    let list = WorkspaceListView(sections: window.work.sections, selectedWorkspaceID: window.work.selectedWorkspaceID)
    _ = host(list, size: NSSize(width: 300, height: 900))
    list.agentDots = ["ws-ide-rebuild": .working, "ws-strava": .working]
    list.retrying = ["ws-ide-rebuild"]
    list.layoutSubtreeIfNeeded()
    let chip = try #require(find(list, WorkID.rowRetrying("ws-ide-rebuild")) as? NSTextField)
    #expect(chip.stringValue == "retrying")
    #expect(chip.textColor == Theme.Color.amber)
    #expect(find(list, WorkID.mark("ws-ide-rebuild")) != nil, "the working mark stays")
    #expect(find(list, WorkID.rowRetrying("ws-strava")) == nil)
    let row = try #require(find(list, WorkID.row("ws-ide-rebuild")))
    #expect(row.accessibilityLabel() == "Conductor IDE rebuild, working, retrying")
    let name = try #require(find(list, WorkID.rowName("ws-ide-rebuild")))
    let box = try #require(chip.superview)
    #expect(box.convert(box.bounds, to: list).minX >= name.convert(name.bounds, to: list).minX, "at the right of the name")
}
