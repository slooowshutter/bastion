import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Acceptance tests of card A407 in MacApp: the buttons of an engine
// question (CONTRACTS-4.md 9 rules 2 and 3, 11.5). The rules are in the
// doc comments of `Chat/NestedRunViews.swift`.

private func question(server: String, options: [PWApprovalOption] = [.allowOnce, .allowAlways, .deny]) -> PWApprovalRequested {
    var request = PWApprovalRequested()
    request.requestID = "hub-1"
    request.toolName = "mcp__pitwall__notion__create_page"
    request.title = "Make a page under a parent page."
    request.inputJson = #"{"parent":"p1","title":"Notes"}"#
    request.options = options
    request.server = server
    return request
}

@MainActor
private final class Box {
    var answers: [PWApprovalOption] = []
}

@MainActor
private func buttons(_ request: PWApprovalRequested) -> (EngineQuestionButtons, NSWindow, Box) {
    let view = EngineQuestionButtons(request: request)
    let box = Box()
    view.onAnswer = { box.answers.append($0) }
    let window = host(view, size: NSSize(width: 520, height: 120))
    return (view, window, box)
}

@MainActor @Test func a407_approvalWithServerHasThreeButtons() throws {
    let (view, window, _) = buttons(question(server: "notion"))
    #expect(text(view, NestedRunID.server("hub-1")) == "notion")
    #expect(text(view, NestedRunID.allowOnce("hub-1")) == "Allow once")
    #expect(text(view, NestedRunID.always("hub-1")) == "Always")
    #expect(text(view, NestedRunID.deny("hub-1")) == "Deny")
    // Left to right in that order, the server name before them.
    let order = [NestedRunID.allowOnce("hub-1"), NestedRunID.always("hub-1"), NestedRunID.deny("hub-1")].compactMap { find(view, $0) }
    #expect(order.count == 3 && order.map { topFrame($0, in: view).minX } == order.map { topFrame($0, in: view).minX }.sorted())

    // A question of the agent shows no server and no "Always", whatever its options.
    view.request = question(server: "")
    view.layoutSubtreeIfNeeded()
    #expect(!isShown(view, NestedRunID.server("hub-1")))
    #expect(!isShown(view, NestedRunID.always("hub-1")))
    #expect(isShown(view, NestedRunID.allowOnce("hub-1")) && isShown(view, NestedRunID.deny("hub-1")))

    // Only the options of the request show.
    view.request = question(server: "notion", options: [.allowOnce, .deny])
    view.layoutSubtreeIfNeeded()
    #expect(!isShown(view, NestedRunID.always("hub-1")))
    _ = window
}

@MainActor @Test func a407_alwaysSendsAllowAlways() throws {
    let (view, window, box) = buttons(question(server: "notion"))
    #expect(press(view, NestedRunID.always("hub-1")))
    #expect(box.answers == [.allowAlways])
    #expect(press(view, NestedRunID.allowOnce("hub-1")))
    #expect(press(view, NestedRunID.deny("hub-1")))
    #expect(box.answers == [.allowAlways, .allowOnce, .deny])
    _ = window
}
