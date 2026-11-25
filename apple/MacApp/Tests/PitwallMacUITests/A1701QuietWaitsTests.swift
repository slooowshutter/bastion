import AppKit
import Foundation
import PitwallKit
import Testing

@testable import PitwallMacUI

// Tests of card A1701 (CONTRACTS-17.md 2.3): the Changes drawer says what it
// reads and, after `Limits.slowHintAfter`, how long and the likely cause; its
// error is the engine's message as it comes; a queued prompt says why it
// waits. Each switch at `slowHintAfter` is checked with a test clock, and the
// live count with the real one. No window comes on the screen.

private let base = Date(timeIntervalSince1970: 1_794_493_380)

private func queued(_ id: String, _ text: String = "Rank tied fighters by head-to-head result first.", sending: Bool = false) -> ChatQueueRow {
    ChatQueueRow(id: id, text: text, attachments: 0, sending: sending, cut: false)
}

/// The words before the prompt in the row of `id`: its first label.
@MainActor
private func reason(_ composer: ComposerView, _ id: String) -> String? {
    guard let row = find(composer, ComposerID.queueRow(id)) else { return nil }
    return row.subviews.compactMap { $0 as? NSTextField }.first?.stringValue
}

/// A composer of `width` in a window that is never shown, laid out at the height it asks for.
@MainActor
private func composer(_ model: ComposerModel, width: CGFloat = Theme.Metric.referenceSize.width) -> (view: ComposerView, window: NSWindow) {
    let view = ComposerView(model: model)
    return (view, host(view, size: NSSize(width: width, height: view.preferredHeight)))
}

@MainActor
private func relayout(_ view: ComposerView) {
    view.frame.size.height = view.preferredHeight
    view.layoutSubtreeIfNeeded()
}

// MARK: - A queued prompt

@Test func a1701_aQueuedPromptSaysWhyItWaits() {
    // What it waits for: the workspace first, then a turn, then the machine.
    let setup = WorkspaceList.stepText(.setup)
    #expect(QueueReason.wait(workspaceStep: setup, isRunning: true, session: .running) == .workspace(step: "Starting setup"))
    #expect(QueueReason.wait(workspaceStep: nil, isRunning: true, session: nil) == .turn)
    for session: PWSessionState in [.starting, .running, .requiresAction, .compacting, .limitWait] {
        #expect(QueueReason.wait(workspaceStep: nil, isRunning: false, session: session) == .turn, "\(session)")
    }
    #expect(QueueReason.wait(workspaceStep: nil, isRunning: false, session: .idle) == .machine)
    #expect(QueueReason.wait(workspaceStep: nil, isRunning: false, session: .unspecified) == .machine)
    #expect(QueueReason.wait(workspaceStep: nil, isRunning: false, session: nil) == .unknown, "not given: never blame the machine")
    #expect(QueueReason.wait(workspaceStep: nil, isRunning: false, session: .UNRECOGNIZED(42)) == .unknown)

    // The words.
    #expect(QueueReason.text(.workspace(step: setup), machine: "Home Mac", waited: 60) == "Starts when the workspace is ready · Starting setup")
    #expect(QueueReason.text(.turn, machine: "Home Mac", waited: 60) == "Sends when this turn ends")
    #expect(QueueReason.text(.machine, machine: "Home Mac", waited: 0) == "Queued")
    #expect(QueueReason.text(.machine, machine: "Home Mac", waited: Limits.slowHintAfter - 0.01) == "Queued")
    #expect(QueueReason.text(.machine, machine: "Home Mac", waited: Limits.slowHintAfter) == "Waiting for Home Mac · 5 s")
    #expect(QueueReason.text(.machine, machine: "Studio. Mac: 2", waited: 12.9) == "Waiting for Studio. Mac: 2 · 12 s")
    #expect(QueueReason.text(.machine, machine: "", waited: 7) == "Waiting for its machine · 7 s")
    #expect(QueueReason.text(.unknown, machine: "Home Mac", waited: 600) == "Queued")
}

@MainActor @Test func a1701_theRowOfAQueuedPromptSwitchesAtTheSlowHint() {
    let clock = Shared(base)
    var model = ComposerModel()
    model.hostName = "Home Mac"
    model.sessionState = .idle
    let bench = composer(model)
    let view = bench.view
    view.now = { clock.value }
    model.queue = [queued("p1")]
    view.model = model
    relayout(view)
    #expect(reason(view, "p1") == "Queued", "a turn starts at once as a rule")
    #expect(view.waitStarts == ["p1": base])

    // The test clock: the words switch at `slowHintAfter`, then count whole seconds.
    clock.value = base.addingTimeInterval(4.9)
    view.refreshQueueStates()
    #expect(reason(view, "p1") == "Queued")
    clock.value = base.addingTimeInterval(Limits.slowHintAfter)
    view.refreshQueueStates()
    #expect(reason(view, "p1") == "Waiting for Home Mac · 5 s")
    clock.value = base.addingTimeInterval(12.7)
    view.refreshQueueStates()
    #expect(reason(view, "p1") == "Waiting for Home Mac · 12 s")
    #expect(shownText(find(view, ComposerID.queueRow("p1"))).contains("Rank tied fighters"), "the prompt stays")

    // A turn of this chat runs: the prompt waits for its end, and its count is forgotten.
    model.isRunning = true
    model.sessionState = .running
    view.model = model
    #expect(reason(view, "p1") == "Sends when this turn ends" && view.waitStarts.isEmpty)
    // The turn waits for an approval: it still runs.
    model.isRunning = false
    model.sessionState = .requiresAction
    view.model = model
    #expect(reason(view, "p1") == "Sends when this turn ends" && view.waitStarts.isEmpty)
    // The turn ended and the prompt is still there: its count starts again.
    model.sessionState = .idle
    view.model = model
    #expect(reason(view, "p1") == "Queued" && view.waitStarts == ["p1": clock.value])
    clock.value = clock.value.addingTimeInterval(6)
    view.refreshQueueStates()
    #expect(reason(view, "p1") == "Waiting for Home Mac · 6 s")

    // The workspace is not ready: its step, before a turn.
    model.workspaceStep = WorkspaceList.stepText(.copy)
    model.isRunning = true
    view.model = model
    #expect(reason(view, "p1") == "Starts when the workspace is ready · Copying files")
    model.workspaceStep = WorkspaceList.stepText(.setup)
    view.model = model
    #expect(reason(view, "p1") == "Starts when the workspace is ready · Starting setup")

    // A prompt that the host does not have yet says so, whatever the rest.
    model.workspaceStep = nil
    model.isRunning = false
    model.queue = [queued("p1"), queued("p2", sending: true)]
    view.model = model
    relayout(view)
    #expect(reason(view, "p2") == "Sending" && view.waitStarts.keys.sorted() == ["p1"])
    clock.value = clock.value.addingTimeInterval(30)
    view.refreshQueueStates()
    #expect(reason(view, "p1") == "Waiting for Home Mac · 30 s" && reason(view, "p2") == "Sending")

    // The machine is the name of the chat's host in the app.
    model.hostName = "Studio"
    view.model = model
    #expect(reason(view, "p1") == "Waiting for Studio · 30 s")

    // An owner that gives no session state: the prompt never blames the machine.
    model.sessionState = nil
    view.model = model
    clock.value = clock.value.addingTimeInterval(600)
    view.refreshQueueStates()
    #expect(reason(view, "p1") == "Queued" && view.waitStarts.isEmpty)
    _ = bench.window
}

@MainActor @Test func a1701_theCountOfAQueuedPromptIsLive() async throws {
    var model = ComposerModel()
    model.hostName = "Home Mac"
    model.sessionState = .idle
    let bench = composer(model)
    let view = bench.view
    view.waitStarts = ["p1": Date().addingTimeInterval(-6.5)]
    model.queue = [queued("p1")]
    view.model = model
    #expect(reason(view, "p1") == "Waiting for Home Mac · 6 s")
    // Nothing draws it again but its own count.
    try await waitUntil("the count grows by itself", seconds: 10) {
        guard let words = reason(view, "p1"), words.hasPrefix("Waiting for Home Mac · "), let n = Int(words.dropFirst("Waiting for Home Mac · ".count).dropLast(2))
        else { return false }
        return n > 6
    }
    _ = bench.window
}

@MainActor @Test func a1701_aLongReasonLeavesRoomForThePrompt() throws {
    var model = ComposerModel()
    model.hostName = "Home Mac"
    model.workspaceStep = WorkspaceList.stepText(.shared)
    model.queue = [queued("long", String(repeating: "Rank tied fighters by head-to-head result first, then by points difference. ", count: 3))]
    let bench = composer(model, width: 640)
    let view = bench.view
    relayout(view)

    func parts(_ id: String) throws -> (row: NSView, state: NSTextField, prompt: NSTextField, cancel: NSView) {
        let row = try #require(find(view, ComposerID.queueRow(id)))
        let fields = row.subviews.compactMap { $0 as? NSTextField }
        let cancel = try #require(find(row, ComposerID.cancelQueued(id)))
        return (row, fields[0], fields[1], cancel)
    }

    // With a long prompt the reason takes half of the room, cut with "…".
    var long = try parts("long")
    let room = long.cancel.frame.minX - Theme.Chat.queueRowInnerGap - Theme.Chat.queueRowPaddingX
    #expect(long.state.stringValue == "Starts when the workspace is ready · Linking shared folders")
    #expect(abs(long.state.frame.width - (room / 2).rounded(.down)) <= 0.5, "\(long.state.frame.width) of \(room)")
    #expect(long.state.lineBreakMode == .byTruncatingTail && long.state.frame.width < ceil(long.state.fittingSize.width))
    #expect(long.prompt.frame.minX >= long.state.frame.maxX + Theme.Chat.queueRowInnerGap - 0.5 && long.prompt.frame.maxX <= long.cancel.frame.minX + 0.5)
    #expect(cutLabels(long.row).isEmpty, "\(cutLabels(long.row))")

    // With a short prompt the reason shows whole, and the prompt after it.
    model.queue = [queued("short", "Go on.")]
    view.model = model
    relayout(view)
    long = try parts("short")
    #expect(long.state.frame.width >= ceil(long.state.fittingSize.width) && long.prompt.stringValue == "Go on.")
    #expect(long.prompt.frame.minX >= long.state.frame.maxX + Theme.Chat.queueRowInnerGap - 0.5)

    let page = NSView()
    page.wantsLayer = true
    page.layer?.backgroundColor = Theme.Color.bg.cgColor
    page.addSubview(view)
    try shoot(page, size: NSSize(width: 640, height: view.preferredHeight), as: "a1701-queue-reason.png")
    _ = bench.window
}

// MARK: - The Changes drawer

@Test func a1701_theChangesDrawerSaysWhatItReads() {
    let before = ReviewController.readingText(machine: "Home Mac", waited: nil)
    #expect(before.title == "Reading the changes on Home Mac…" && before.detail.isEmpty, "at once, before a read began")
    let start = ReviewController.readingText(machine: "Home Mac", waited: 0)
    #expect(start.title == "Reading the changes on Home Mac…" && start.detail.isEmpty)
    #expect(ReviewController.readingText(machine: "Home Mac", waited: Limits.slowHintAfter - 0.01).detail.isEmpty)
    #expect(
        ReviewController.readingText(machine: "Home Mac", waited: Limits.slowHintAfter).detail
            == "No answer from git for 5 s. macOS may be waiting for an approval on Home Mac.")
    let long = ReviewController.readingText(machine: "Studio", waited: 125.9)
    #expect(long.title == "Reading the changes on Studio…")
    #expect(long.detail == "No answer from git for 125 s. macOS may be waiting for an approval on Studio.")
}

@MainActor @Test func a1701_theChangesDrawerFailsInTheEnginesWordsAndCountsItsWait() async throws {
    // The text of the engine's look (CONTRACTS-2.md 5.3b), as it comes: it starts with "macOS".
    let cause = "macOS may ask on the screen of the host for access to the Documents folder: click Allow there. Then try again"
    let fails = Shared(true)
    try await withA35(
        drawer: .changes,
        answer: { command in
            guard case .diffWorkspace = command.body else { return nil }
            if fails.value { return a35Error(.failedPrecondition, cause) }
            var diff = PWWorkspaceDiff()
            diff.base = "origin/main"
            var entry = PWDiffEntry()
            entry.path = "web/lib/standings.ts"
            entry.status = .modified
            entry.added = 3
            diff.files = [entry]
            diff.added = 3
            return .diff(diff)
        }
    ) { bench in
        // Only the commands of this test: no read of the poll.
        bench.review.listPollInterval = .infinity
        let clock = Shared(base)
        bench.review.now = { clock.value }
        let panel = try #require(bench.window.dock.panelView("changes"))

        // The error: the engine's message whole, and "Try again".
        try await a35Until("the error shows") { text(panel, DrawerHintView.detailID) == cause }
        #expect(text(panel, ReviewID.hintText) == "The changes were not read.")
        #expect(text(panel, ReviewID.hintButton) == "Try again" && isOn(panel, ReviewID.hintButton))

        // "Try again" while git does not answer: what it reads, at once.
        await bench.host.hold { if case .diffWorkspace = $0.body { true } else { false } }
        fails.value = false
        #expect(press(panel, ReviewID.hintButton))
        #expect(text(panel, ReviewID.hintText) == "Reading the changes on Home Mac…")
        #expect(!isShown(panel, DrawerHintView.detailID) && !isShown(panel, ReviewID.hintButton))
        #expect(bench.review.diffAsked == base)
        try await a35Until("the read is asked again") { await bench.commands { if case .diffWorkspace = $0 { true } else { nil } }.count >= 2 }

        // The test clock: the second line comes at `slowHintAfter`, in the secondary color.
        clock.value = base.addingTimeInterval(4.9)
        bench.review.render()
        #expect(!isShown(panel, DrawerHintView.detailID))
        clock.value = base.addingTimeInterval(Limits.slowHintAfter)
        bench.review.render()
        #expect(text(panel, ReviewID.hintText) == "Reading the changes on Home Mac…")
        #expect(text(panel, DrawerHintView.detailID) == "No answer from git for 5 s. macOS may be waiting for an approval on Home Mac.")
        #expect(isShown(panel, DrawerHintView.detailID))
        let detail = try #require(find(panel, DrawerHintView.detailID) as? NSTextField)
        let color = detail.attributedStringValue.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
        // The lead: the detail is drawn now, in the theme of now; the first line was drawn before an await, while
        // another suite may have changed the theme, so it is only checked to differ from the detail.
        #expect(color == Theme.Review.mute && textColor(panel, ReviewID.hintText) != color)
        clock.value = base.addingTimeInterval(12.7)
        bench.review.render()
        #expect(text(panel, DrawerHintView.detailID) == "No answer from git for 12 s. macOS may be waiting for an approval on Home Mac.")

        // The count is live: the drawer draws it again by itself.
        let shift = base.addingTimeInterval(20.5).timeIntervalSince(Date())
        bench.review.now = { Date().addingTimeInterval(shift) }
        try await a35Until("the count grows by itself") {
            let words = text(panel, DrawerHintView.detailID) ?? ""
            let lead = "No answer from git for "
            return words.hasPrefix(lead) && (Int(words.dropFirst(lead.count).prefix { $0.isNumber }) ?? 0) > 20
        }

        // The diff comes: the files, and no hint.
        await bench.host.release()
        try await a35Until("the changed file shows") { find(panel, ChangesID.file("web/lib/standings.ts")) != nil }
        #expect(!isShown(panel, ReviewID.hintText))
    }
}
