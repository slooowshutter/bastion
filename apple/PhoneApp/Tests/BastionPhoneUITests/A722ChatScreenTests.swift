import Foundation
import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

#if os(macOS)
import AppKit
#endif

// Acceptance tests of card A722: the chat screen of a host (CONTRACTS-7.md
// 9.1, 9.4, section 10), through its values, its actions, `ChatText` and
// `SafeLink`. They run bodies of the cards built before (A716 for the
// approval buttons) and of A722. Each test first calls the chat screen,
// `ChatText` or `SafeLink`, so before the card it stops at `notBuilt("A722")`.

/// What the actions of the chat were asked, in order.
@MainActor
final class A722Calls {
    private(set) var sent: [String] = []
    private(set) var stops = 0
    func send(_ text: String) { sent.append(text) }
    func stop() { stops += 1 }
}

@MainActor private func a722_actions(_ calls: A722Calls) -> ChatActions {
    ChatActions(
        back: {}, openTerminal: {}, selectChat: { _ in }, send: { calls.send($0) }, stop: { calls.stop() }, answer: { _, _, _, _ in },
        loadOlder: {})
}

/// Every run of the blocks of `text`, in order.
private func a722_runs(_ text: String) -> [PhoneRun] {
    ChatText.blocks(text).flatMap { block -> [PhoneRun] in
        switch block {
        case .agentText(let runs): runs
        case .agentList(let items): items.flatMap { $0 }
        default: []
        }
    }
}

/// The links of the runs of `text`, as text and target.
private func a722_links(_ text: String) -> [(String, String)] {
    a722_runs(text).compactMap { if case .link(let shown, let link) = $0 { (shown, link.url.absoluteString) } else { nil } }
}

private func a722_text(_ text: String) -> String {
    a722_runs(text).map { run in
        switch run {
        case .plain(let text), .bold(let text), .code(let text), .link(let text, _): text
        case .file(let name, let line): "\(name):\(line)"
        }
    }.joined()
}

@MainActor @Test func a722_chatSendsPrompt() async throws {
    let calls = A722Calls()
    #expect(try await ChatScreen.send("hello", values: .sample, actions: a722_actions(calls)))
    #expect(calls.sent == ["hello"], "one send_prompt with the text")
    #expect(try await ChatScreen.send("  \n ", values: .sample, actions: a722_actions(calls)) == false, "white space sends nothing")
    #expect(calls.sent == ["hello"])
    #expect(ChatScreen.canSend("hello", values: .sample))
    #expect(ChatScreen.canSend("", values: .sample) == false)
}

@MainActor @Test func a722_stopSendsInterrupt() {
    let calls = A722Calls()
    var running = ChatValues.sample
    running.running = true
    ChatScreen.stop(values: running, actions: a722_actions(calls))
    #expect(calls.stops == 1, "interrupt_chat once")
    ChatScreen.stop(values: .sample, actions: a722_actions(calls))
    #expect(calls.stops == 1, "no stop button when the chat does not run")
    #expect(ChatScreen.canSend("hello", values: running) == false, "the stop button shows in place of Send")
}

@MainActor @Test func a722_onlySafeLinksOpen() throws {
    for text in ["http://home-mac:3000", "https://example.com/a?b=c", "mailto:owner@example.com", "HTTPS://EXAMPLE.COM"] {
        let url = try #require(URL(string: text))
        #expect(SafeLink(url) != nil, "\(text) opens")
    }
    for text in ["javascript:alert(1)", "file:///etc/passwd", "bastion://pair?v=1", "tel:+15551234", "ftp://example.com", "data:text/html,hi",
                 "https://user@example.com/", "https://user:secret@example.com/", "relative/path"] {
        let url = try #require(URL(string: text))
        #expect(SafeLink(url) == nil, "\(text) does not open")
    }
    var opened: [URL] = []
    let target = try #require(URL(string: "https://example.com"))
    let link = try #require(SafeLink(target))
    link.open { opened.append($0) }
    #expect(opened.map(\.absoluteString) == ["https://example.com"])
}

@Test func a722_chatTextLinks() {
    #expect(a722_links("x").isEmpty)
    #expect(a722_links("[x](javascript:alert(1))").isEmpty, "a javascript link gives no link run")
    #expect(a722_text("[x](javascript:alert(1))") == "x", "it shows as its text")
    #expect(a722_links("see https://user@host.example/ now").isEmpty, "a link with user info gives no link")
    #expect(a722_links("open https://example.com/a now").map(\.1) == ["https://example.com/a"], "a bare https URL")
    #expect(a722_links("the [docs](https://example.com/docs)").map(\.0) == ["docs"], "a Markdown link keeps its text")
    #expect(a722_links("the [docs](https://example.com/docs)").map(\.1) == ["https://example.com/docs"])
    #expect(a722_links("write to mailto:owner@example.com").map(\.1) == ["mailto:owner@example.com"], "a bare mailto")
    #expect(a722_links("[mail me](mailto:owner@example.com)").map(\.1) == ["mailto:owner@example.com"])
    #expect(a722_text("**bold** and `code`") == "bold and code")
    // The one function over the inline runs of BastionKit.
    #expect(ChatText.runs([InlineRun("x", link: "javascript:alert(1)")]) == [.plain("x")])
}

@Test func a722_chatTextBlocks() {
    let list = ChatText.blocks("- see [the docs](https://example.com/docs)\n- and [x](javascript:alert(1))")
    guard case .agentList(let items)? = list.first, list.count == 1 else {
        Issue.record("one list, not \(list)")
        return
    }
    #expect(items.count == 2)
    #expect(items[0].contains { if case .link("the docs", let link) = $0 { link.url.absoluteString == "https://example.com/docs" } else { false } },
            "a link inside a list item")
    #expect(!items[1].contains { if case .link = $0 { true } else { false } }, "a link that may not open is text in a list")
    let heading = ChatText.blocks("# Read [this](https://example.com/h)")
    guard case .agentText(let runs)? = heading.first, heading.count == 1 else {
        Issue.record("one heading, not \(heading)")
        return
    }
    #expect(runs.contains { if case .link(_, let link) = $0 { link.url.absoluteString == "https://example.com/h" } else { false } },
            "a link inside a heading")
    #expect(runs.contains { if case .bold = $0 { true } else { false } }, "a heading is bold")
    let code = ChatText.blocks("```\nls -la\n```")
    #expect(code == [.agentText([.code("ls -la")])], "a code block")
    #expect(ChatText.blocks("one\n\n---\n\ntwo").count == 2, "a rule draws nothing")
}

@MainActor @Test func a722_sendOffWhileCatchingUp() async throws {
    let calls = A722Calls()
    var behind = ChatValues.sample
    behind.catchingUp = true
    #expect(ChatScreen.canSend("hello", values: behind) == false, "Send is off while the chat catches up")
    #expect(try await ChatScreen.send("hello", values: behind, actions: a722_actions(calls)) == false)
    #expect(calls.sent.isEmpty)
    behind.catchingUp = false
    #expect(try await ChatScreen.send("hello", values: behind, actions: a722_actions(calls)))
    #expect(calls.sent == ["hello"], "on again when current")
}

#if os(macOS)
@MainActor @Test func a722_pictureOfAChatThatRuns() throws {
    var running = ChatValues.sample
    running.running = true
    expectThemePicture(try phonePicture(ChatScreen(values: running, actions: .none)), "a chat that runs, with the stop button", colors: 40)
}

@MainActor @Test func a722_pictureWhileCatchingUp() throws {
    var behind = ChatValues.sample
    behind.catchingUp = true
    expectThemePicture(try phonePicture(ChatScreen(values: behind, actions: .none)), "a chat that catches up", colors: 40)
}

@MainActor @Test func a722_pictureOfALink() throws {
    var values = ChatValues.sample
    let target = try #require(URL(string: "https://example.com"))
    let link = try #require(SafeLink(target))
    values.blocks.append(PhoneChatEntry(id: "link", block: .agentText([.plain("See "), .link(text: "the docs", link)])))
    expectThemePicture(try phonePicture(ChatScreen(values: values, actions: .none)), "a chat with a link", colors: 40)
}
#endif
