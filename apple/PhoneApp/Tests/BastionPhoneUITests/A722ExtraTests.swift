import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

private struct A722Refused: Error {}

@MainActor private final class A722Log {
    var sent: [String] = []
    var selected: [String] = []
    var olderCalls = 0
}

@MainActor private func a722x_actions(_ log: A722Log, sendThrows: Bool = false) -> ChatActions {
    ChatActions(
        back: {}, openTerminal: {}, selectChat: { log.selected.append($0) },
        send: { text in
            if sendThrows { throw A722Refused() }
            log.sent.append(text)
        },
        stop: {}, answer: { _, _, _, _ in }, loadOlder: { log.olderCalls += 1 })
}

private func a722x_link(_ text: String) -> SafeLink? {
    URL(string: text).flatMap { SafeLink($0) }
}

private func a722x_runs(_ text: String) -> [PhoneRun] {
    ChatText.blocks(text).flatMap { block -> [PhoneRun] in
        switch block {
        case .agentText(let runs): runs
        case .agentList(let items): items.flatMap { $0 }
        default: []
        }
    }
}

@Test func a722_safeLinkLimits() {
    #expect(a722x_link("https://example.com") != nil)
    #expect(a722x_link("HtTp://example.com:8080/x") != nil, "any case of the scheme")
    #expect(a722x_link("MAILTO:a@b.example") != nil)
    #expect(a722x_link("https:///nohost") == nil, "no host")
    #expect(a722x_link("http://:pw@example.com/") == nil, "a password and no name")
    #expect(a722x_link("https://@example.com/") == nil, "empty user info")
    #expect(a722x_link("vbscript:x") == nil)
    #expect(a722x_link("//example.com/x") == nil, "no scheme")
}

@Test func a722_needsConfirmationOnlyWhenTheTextIsNotTheTarget() throws {
    let link = try #require(a722x_link("https://example.com/a"))
    #expect(link.needsConfirmation(shown: "https://example.com/a") == false)
    #expect(link.needsConfirmation(shown: "https://example.org/a"))
    #expect(link.needsConfirmation(shown: "docs"))
}

@Test func a722_bareUrlsEndAtTheEndOfASentence() {
    func targets(_ text: String) -> [String] {
        a722x_runs(text).compactMap { if case .link(_, let link) = $0 { link.url.absoluteString } else { nil } }
    }
    #expect(targets("go to https://example.com/a.") == ["https://example.com/a"])
    #expect(targets("(see https://example.com/a)") == ["https://example.com/a"])
    #expect(targets("see https://example.com/a_(b) now") == ["https://example.com/a_(b)"], "a closing mark that has its opening stays")
    #expect(targets("a https://example.com/x, b https://example.com/y") == ["https://example.com/x", "https://example.com/y"])
    #expect(targets("xhttps://example.com") == [], "no start inside a word")
    #expect(targets("HTTPS://EXAMPLE.COM/A") == ["HTTPS://EXAMPLE.COM/A"])
    #expect(targets("ftp://example.com and file:///etc/passwd and javascript:alert(1)") == [])
    #expect(targets("https://") == [], "a scheme alone")
}

@Test func a722_runsOfEveryStyleAndLink() {
    #expect(ChatText.runs([InlineRun("a "), InlineRun("b", style: .bold), InlineRun(" c")]) == [.plain("a "), .bold("b"), .plain(" c")])
    #expect(ChatText.runs([InlineRun("x", style: .code)]) == [.code("x")])
    #expect(ChatText.runs([InlineRun("x", style: [.bold, .code])]) == [.code("x")], "code wins")
    #expect(ChatText.runs([InlineRun("")]).isEmpty)
    #expect(ChatText.runs([InlineRun("a.swift:3", link: "file:///tmp/a.swift")]) == [.code("a.swift:3")], "a file reference shows as code")
    #expect(ChatText.runs([InlineRun("x", link: "not a url")]) == [.plain("x")])
    let empty = ChatText.runs([InlineRun("", link: "https://example.com")])
    #expect(empty.count == 1, "a link with no text shows its target")
    if case .link(let shown, _)? = empty.first { #expect(shown == "https://example.com") } else { Issue.record("no link: \(empty)") }
}

@Test func a722_blocksOfEveryKind() {
    #expect(ChatText.blocks("").isEmpty)
    #expect(ChatText.blocks("   \n ").isEmpty)
    #expect(ChatText.blocks("> quoted **text**") == [.agentText([.plain("quoted "), .bold("text")])])
    let table = ChatText.blocks("| a | b |\n|---|---|\n| 1 | 2 |\n| 3 | 4 |")
    #expect(table == [.agentText([.bold("a"), .plain(" · "), .bold("b")]), .agentText([.plain("1"), .plain(" · "), .plain("2")]),
        .agentText([.plain("3"), .plain(" · "), .plain("4")])])
    let nested = ChatText.blocks("1. one\n   - inner\n2. two\n\ntext")
    guard case .agentList(let items)? = nested.first else {
        Issue.record("no list: \(nested)")
        return
    }
    #expect(items.count == 3, "a nested item is an item of the same list")
    #expect(nested.count == 2)
    let split = ChatText.blocks("- a\n\ntext\n\n- b")
    #expect(split.count == 3, "a list that text splits is two lists")
    #expect(ChatText.blocks("---").isEmpty)
    let soft = a722x_runs("one\ntwo")
    #expect(soft == [.plain("one\ntwo")], "a line end stays in the text for the view")
}

@MainActor @Test func a722_sendThatThrowsLeavesTheError() async {
    let log = A722Log()
    do {
        _ = try await ChatScreen.send("hello", values: .sample, actions: a722x_actions(log, sendThrows: true))
        Issue.record("the throw was swallowed")
    } catch {
        #expect(error is A722Refused)
    }
    #expect(log.sent.isEmpty)
    #expect(ChatScreen.sendFailedLine == "Your message did not reach your Mac. Try again.")
}

@MainActor @Test func a722_sendRefusesEachWayAndSendsTheTextAsItIs() async throws {
    let log = A722Log()
    var values = ChatValues.sample
    #expect(try await ChatScreen.send("", values: values, actions: a722x_actions(log)) == false)
    #expect(try await ChatScreen.send("\t", values: values, actions: a722x_actions(log)) == false)
    #expect(try await ChatScreen.send("  keep my spaces \n", values: values, actions: a722x_actions(log)))
    #expect(log.sent == ["  keep my spaces \n"])
    values.running = true
    #expect(try await ChatScreen.send("x", values: values, actions: a722x_actions(log)) == false, "running alone refuses")
    values.running = false
    values.catchingUp = true
    #expect(try await ChatScreen.send("x", values: values, actions: a722x_actions(log)) == false, "catching up alone refuses")
    #expect(log.sent.count == 1)
}

@MainActor @Test func a722_tabsAndOlderEvents() {
    let log = A722Log()
    let values = ChatValues.sample
    let actions = a722x_actions(log)
    ChatScreen.select(values.tabs[0], values: values, actions: actions)
    #expect(log.selected.isEmpty, "the chat on screen is not selected again")
    ChatScreen.select(values.tabs[1], values: values, actions: actions)
    #expect(log.selected == [values.tabs[1].id])
    ChatScreen.loadOlder(values: values, actions: actions)
    #expect(log.olderCalls == 0, "nothing older")
    var older = values
    older.hasOlder = true
    ChatScreen.loadOlder(values: older, actions: actions)
    #expect(log.olderCalls == 1)
    older.loadingOlder = true
    ChatScreen.loadOlder(values: older, actions: actions)
    #expect(log.olderCalls == 1, "not while a page is on its way")
}

// MARK: One composer for each chat (round 2)

@MainActor private func a722x_values(chat: String) -> ChatValues {
    var values = ChatValues.sample
    values.chatID = chat
    return values
}

/// A tap on Send that must give a text.
@MainActor private func a722x_begin(_ composer: inout ChatComposer, _ chat: String, _ values: ChatValues) -> String {
    guard let text = composer.begin(chat: chat, values: values) else {
        Issue.record("Send gave no text on \(chat)")
        return ""
    }
    return text
}

@MainActor @Test func a722_whatIsTypedBelongsToItsChat() async throws {
    let log = A722Log()
    let actions = a722x_actions(log)
    var composer = ChatComposer()
    let a = a722x_values(chat: "chat-a"), b = a722x_values(chat: "chat-b")
    composer.edit("drop the table", chat: "chat-a")
    #expect(composer.text(of: "chat-b") == "", "B shows no text of A")
    #expect(composer.begin(chat: "chat-b", values: b) == nil, "nothing typed on B: nothing to send")
    composer.edit("hello from B", chat: "chat-b")
    let sent = a722x_begin(&composer, "chat-b", b)
    #expect(try await ChatScreen.send(sent, values: b, actions: actions))
    composer.finish(chat: "chat-b", sent: sent, delivered: true)
    #expect(log.sent == ["hello from B"], "B sent B's text only")
    #expect(composer.text(of: "chat-a") == "drop the table", "back on A the draft is there")
    #expect(composer.text(of: "chat-b") == "")
    #expect(composer.canSend(chat: "chat-a", values: a))
}

@MainActor @Test func a722_sendingAndTheErrorLineDoNotShowOnAnotherChat() {
    var composer = ChatComposer()
    let a = a722x_values(chat: "chat-a"), b = a722x_values(chat: "chat-b")
    composer.edit("one", chat: "chat-a")
    composer.edit("two", chat: "chat-b")
    #expect(composer.begin(chat: "chat-a", values: a) == "one")
    #expect(composer.isSending(chat: "chat-a"))
    #expect(composer.isSending(chat: "chat-b") == false)
    #expect(composer.canSend(chat: "chat-b", values: b), "a send on A does not turn Send off on B")
    composer.finish(chat: "chat-a", sent: "one", delivered: false)
    #expect(composer.showsError(chat: "chat-a"))
    #expect(composer.showsError(chat: "chat-b") == false)
}

@MainActor @Test func a722_oneTapSendsOnePrompt() async throws {
    let log = A722Log()
    let values = a722x_values(chat: "chat-a")
    var composer = ChatComposer()
    composer.edit("hello", chat: "chat-a")
    let first = a722x_begin(&composer, "chat-a", values)
    #expect(composer.begin(chat: "chat-a", values: values) == nil, "a second tap while a send is on its way sends nothing")
    #expect(composer.canSend(chat: "chat-a", values: values) == false)
    #expect(try await ChatScreen.send(first, values: values, actions: a722x_actions(log)))
    composer.finish(chat: "chat-a", sent: first, delivered: true)
    #expect(log.sent == ["hello"])
    #expect(composer.text(of: "chat-a") == "", "delivered: the field is empty")
    #expect(composer.begin(chat: "chat-a", values: values) == nil, "nothing left to send")
}

@MainActor @Test func a722_afterAFailureTheTextStaysAndTheNextTapSendsOnce() async throws {
    let log = A722Log()
    let values = a722x_values(chat: "chat-a")
    var composer = ChatComposer()
    composer.edit("keep me", chat: "chat-a")
    let first = a722x_begin(&composer, "chat-a", values)
    do {
        _ = try await ChatScreen.send(first, values: values, actions: a722x_actions(log, sendThrows: true))
        Issue.record("no throw")
    } catch {
        composer.finish(chat: "chat-a", sent: first, delivered: false)
    }
    #expect(composer.text(of: "chat-a") == "keep me")
    #expect(composer.showsError(chat: "chat-a"))
    #expect(composer.canSend(chat: "chat-a", values: values), "Send is on again")
    let again = a722x_begin(&composer, "chat-a", values)
    #expect(try await ChatScreen.send(again, values: values, actions: a722x_actions(log)))
    composer.finish(chat: "chat-a", sent: again, delivered: true)
    #expect(log.sent == ["keep me"], "sent once")
    #expect(composer.showsError(chat: "chat-a") == false)
    composer.edit("x", chat: "chat-a")
    composer.finish(chat: "chat-a", sent: "x", delivered: false)
    composer.edit("xy", chat: "chat-a")
    #expect(composer.showsError(chat: "chat-a") == false, "an edit takes the line away")
}

@MainActor @Test func a722_aTextTypedWhileSendingStaysWhenTheSendEnds() {
    var composer = ChatComposer()
    let values = a722x_values(chat: "chat-a")
    composer.edit("first", chat: "chat-a")
    _ = composer.begin(chat: "chat-a", values: values)
    composer.edit("first and more", chat: "chat-a")
    composer.finish(chat: "chat-a", sent: "first", delivered: true)
    #expect(composer.text(of: "chat-a") == "first and more")
}

@MainActor @Test func a722_theRowOfTheHostTurnsTheScreenOff() async throws {
    let log = A722Log()
    var values = ChatValues.sample
    values.hostRow = PairedHostRow(recordID: "r", name: "Home Mac", row: .unreachable)
    #expect(ChatScreen.isWaiting(values))
    #expect(ChatScreen.canSend("hi", values: values) == false, "Send is off while the row shows")
    #expect(try await ChatScreen.send("hi", values: values, actions: a722x_actions(log)) == false)
    #expect(log.sent.isEmpty)
    values.hostRow = nil
    #expect(ChatScreen.isWaiting(values) == false)
    values.catchingUp = true
    #expect(ChatScreen.isWaiting(values))
    #expect(ChatScreen.canSend("hi", values: values) == false)
}

@MainActor private final class A722Stops {
    var count = 0
}

@MainActor @Test func a722_oneTapOneInterruptUntilTheStateChanges() {
    let stops = A722Stops()
    let actions = ChatActions(
        back: {}, openTerminal: {}, selectChat: { _ in }, send: { _ in }, stop: { stops.count += 1 }, answer: { _, _, _, _ in },
        loadOlder: {})
    var values = a722x_values(chat: "chat-a")
    var composer = ChatComposer()
    composer.stop(chat: "chat-a", values: values, actions: actions)
    #expect(stops.count == 0, "no stop while the chat does not run")
    values.running = true
    composer.stop(chat: "chat-a", values: values, actions: actions)
    composer.stop(chat: "chat-a", values: values, actions: actions)
    #expect(stops.count == 1, "a second tap sends nothing")
    #expect(composer.stopWasAsked(chat: "chat-a"))
    composer.stop(chat: "chat-b", values: a722x_values(chat: "chat-b"), actions: actions)
    #expect(stops.count == 1)
    composer.stateChanged(chat: "chat-a")
    composer.stop(chat: "chat-a", values: values, actions: actions)
    #expect(stops.count == 2, "after the state changed, one more")
}

// MARK: The list rules (round 2)

@Test func a722_theListFollowsTheNewestOnlyAtTheBottom() {
    var scroll = ChatScroll()
    #expect(scroll.atBottom(newest: "c"), "a chat that just opened is at its end")
    for id in ["a", "b", "c"] { scroll.appeared(id) }
    #expect(scroll.atBottom(newest: "c"))
    #expect(ChatScroll.follow(atBottom: scroll.atBottom(newest: "c"), newestChanged: true), "rule 1: follow at the bottom")
    scroll.disappeared("c")
    scroll.disappeared("b")
    #expect(scroll.atBottom(newest: "c") == false, "reading older events")
    #expect(ChatScroll.follow(atBottom: scroll.atBottom(newest: "c"), newestChanged: true) == false, "rule 2: no jump while reading")
    #expect(ChatScroll.follow(atBottom: true, newestChanged: false) == false, "nothing changed: no move")
    #expect(scroll.atBottom(newest: nil))
}

@Test func a722_theRowThatWasReadStaysAfterOlderEventsLoad() {
    var scroll = ChatScroll()
    scroll.appeared("d")
    scroll.appeared("e")
    let ids = ["a", "b", "c", "d", "e", "f"]
    #expect(scroll.topVisible(in: ids) == "d")
    #expect(ChatScroll.keepPlace(oldFirst: "d", ids: ids, reading: "d") == "d", "rule 3: the row read comes back")
    #expect(ChatScroll.keepPlace(oldFirst: "d", ids: ids, reading: nil) == "d", "else the one that was first")
    #expect(ChatScroll.keepPlace(oldFirst: "d", ids: ids, reading: "gone") == "d")
    #expect(ChatScroll.keepPlace(oldFirst: "a", ids: ids, reading: "a") == nil, "nothing came before it")
    #expect(ChatScroll.keepPlace(oldFirst: "z", ids: ids, reading: nil) == nil, "its first row is gone: no place to keep")
    #expect(ChatScroll.keepPlace(oldFirst: nil, ids: ids, reading: nil) == nil)
}

// MARK: Links (round 2)

@MainActor @Test func a722_aTapOnALinkAsksOrOpensThroughOneFunction() throws {
    let link = try #require(a722x_link("https://example.com/a"))
    var opened: [URL] = []
    var asked: [SafeLink] = []
    link.activate(shown: "https://example.com/a", open: { opened.append($0) }, confirm: { asked.append($0) })
    #expect(opened.count == 1 && asked.isEmpty, "the shown text is the target: it opens")
    link.activate(shown: "the docs", open: { opened.append($0) }, confirm: { asked.append($0) })
    #expect(opened.count == 1, "a link that shows another text does not open at once")
    #expect(asked == [link], "its target shows first")
}

@Test func a722_aLinkIsOneRunHoweverManyWordsItHas() {
    let runs = a722x_runs("read [the long docs page](https://example.com/docs) now")
    let links = runs.filter { if case .link = $0 { true } else { false } }
    #expect(links.count == 1)
    if case .link(let shown, _)? = links.first { #expect(shown == "the long docs page") } else { Issue.record("no link") }
}

@Test func a722_smallCasesOfText() {
    #expect(ChatText.runs([InlineRun("", link: "file:///tmp/a.swift")]) == [.code("file:///tmp/a.swift")], "a file link with no text shows its target as code")
    let many = "https://a.example/x" + String(repeating: ")", count: 200_000)
    let runs = ChatText.runs([InlineRun(many)])
    if case .link(_, let link)? = runs.first { #expect(link.url.absoluteString == "https://a.example/x") } else { Issue.record("no link: \(runs.count) runs") }
    let text = "# T\n\nsome **bold** text"
    #expect(ChatText.blocks(text) == ChatText.blocks(text), "the same text, the same blocks, read once")
    #expect(ChatText.blocks("```\nls -la\n```") == [.agentText([.code("ls -la")])])
}

// MARK: The buttons of the row of the host (round 2)

@MainActor @Test func a722_theActionsCarryTheButtonsOfTheRow() async throws {
    #expect(ChatActions.none.hostRow.tryAgainIsNone, "the default does nothing")
    let host = PhoneTestHost()
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let model = phoneModel(folder, host: host, keys: MemoryDeviceKeys())
    let log = A722Log()
    let row = WorkspacesActions(
        open: { _ in }, tryAgain: { log.selected.append("try " + $0) }, pairAgain: { log.selected.append("pair " + $0) }, openSettings: {})
    let chat = PhoneRoot.chatActions(of: model, back: {}, openTerminal: {}, hostRow: row)
    chat.hostRow.tryAgain("r1")
    chat.hostRow.pairAgain("r2")
    let terminal = PhoneRoot.terminalActions(of: model, back: {}, hostRow: row)
    terminal.hostRow.tryAgain("r3")
    #expect(log.selected == ["try r1", "pair r2", "try r3"])
}

extension WorkspacesActions {
    @MainActor fileprivate var tryAgainIsNone: Bool {
        tryAgain("x")
        pairAgain("x")
        return true
    }
}

#if os(macOS)
import AppKit
import SwiftUI

@MainActor private func a722x_picture<V: View>(_ view: V) throws -> Data {
    let bitmap = try phonePicture(view)
    guard let data = bitmap.tiffRepresentation else { throw PhoneTestFailure("no picture") }
    return data
}

@MainActor @Test func a722_everyStateThatItNamesIsDrawn() throws {
    let base = try a722x_picture(ChatScreen(values: .sample, actions: .none))
    var values = ChatValues.sample
    values.running = true
    #expect(try a722x_picture(ChatScreen(values: values, actions: .none)) != base, "the stop button is drawn")
    values = .sample
    values.catchingUp = true
    #expect(try a722x_picture(ChatScreen(values: values, actions: .none)) != base, "the bar Catching up is drawn")
    values = .sample
    values.hostRow = PairedHostRow(recordID: "r", name: "Home Mac", row: .unreachable)
    #expect(try a722x_picture(ChatScreen(values: values, actions: .none)) != base, "the row of the host is drawn")
    values = .sample
    values.hasOlder = true
    values.blocks = Array(values.blocks.prefix(1))
    var short = values
    short.hasOlder = false
    #expect(try a722x_picture(ChatScreen(values: values, actions: .none)) != a722x_picture(ChatScreen(values: short, actions: .none)), "the row of older events is drawn")
    var draft = ChatScreen(values: .sample, actions: .none)
    draft.draft = ("typed", true)
    #expect(try a722x_picture(draft) != base, "a text and the line of a failed send are drawn")
}

@MainActor @Test func a722_aLinkIsDrawnAsALink() throws {
    let url = try #require(URL(string: "https://example.com"))
    let link = try #require(SafeLink(url))
    var asLink = ChatValues.sample
    asLink.blocks = [PhoneChatEntry(id: "l", block: .agentText([.plain("See "), .link(text: "the docs", link)]))]
    var asText = asLink
    asText.blocks = [PhoneChatEntry(id: "l", block: .agentText([.plain("See the docs")]))]
    #expect(try a722x_picture(ChatScreen(values: asLink, actions: .none)) != a722x_picture(ChatScreen(values: asText, actions: .none)), "a link has its underline")
}
#endif
