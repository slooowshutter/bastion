import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

// Fix wave "mac", item 4. A keystroke in the composer no longer tears down
// and makes again the pills, menus and buttons of its row: only what a
// changed input shows is made again.

/// A composer with every kind of control: pickers, an account menu, a
/// chip, a prompt that waits and "Runs on", owned as the chat owns it
/// (`.draftChanged` sets `model`).
@MainActor
private final class Bench {
    let composer: ComposerView
    private var window: NSWindow?

    init() {
        var model = ComposerModel()
        model.modelID = "opus"
        model.effort = "xhigh"
        model.account = "a"
        model.accounts = ["a", "work"]
        model.hostName = "Home Mac"
        model.attachments = [ComposerAttachment(id: "f1", name: "notes.txt", bytes: 120, isImage: false, state: .ready(path: "notes.txt"))]
        model.queue = [ChatQueueRow(id: "q1", text: "Then run the tests", attachments: 0, sending: false, cut: false)]
        composer = ComposerView(model: model)
        composer.onAction = { [composer] action in
            guard case .draftChanged(let text) = action else { return }
            var next = composer.model
            next.draft = text
            composer.model = next
        }
        window = host(composer, size: NSSize(width: Theme.Metric.referenceSize.width, height: composer.preferredHeight))
    }

    var textView: NSTextView? { find(composer, ComposerID.text) as? NSTextView }

    func type(_ text: String) {
        guard let view = textView else { return }
        view.insertText(text, replacementRange: NSRange(location: (view.string as NSString).length, length: 0))
        composer.layoutSubtreeIfNeeded()
    }

    func set(_ change: (inout ComposerModel) -> Void) {
        var model = composer.model
        change(&model)
        composer.model = model
        composer.layoutSubtreeIfNeeded()
    }

    /// The views of the row, the chip and the queue row, by identifier.
    func views(_ ids: [String]) -> [String: NSView] {
        var found: [String: NSView] = [:]
        for id in ids { found[id] = find(composer, id) }
        return found
    }
}

private let row = [ComposerID.model, ComposerID.effort, ComposerID.account, ComposerID.attach, ComposerID.dictate, ComposerID.host]
private let others = [ComposerID.attachment("f1"), ComposerID.queueRow("q1")]

@MainActor
private func same(_ before: [String: NSView], _ after: [String: NSView]) -> Bool {
    before.count == after.count && before.allSatisfy { id, view in after[id] === view }
}

@Test @MainActor func fixComposer_keystrokesKeepEveryControl() throws {
    let bench = Bench()
    bench.type("F")
    let before = bench.views(row + others + [ComposerID.send])
    #expect(before.count == row.count + others.count + 1, "every control is there")
    for letter in "ix the tie" { bench.type(String(letter)) }
    #expect(same(before, bench.views(row + others + [ComposerID.send])), "no keystroke makes a control again")
    #expect(bench.composer.model.draft == "Fix the tie")
}

@Test @MainActor func fixComposer_sendChangesAloneWhenTheTextStartsOrEnds() throws {
    let bench = Bench()
    bench.set { $0.attachments = [] }
    let before = bench.views(row + others)
    let off = try #require(find(bench.composer, ComposerID.send) as? NSButton)
    #expect(!off.isEnabled)
    bench.type("a")
    let on = try #require(find(bench.composer, ComposerID.send) as? NSButton)
    #expect(on.isEnabled, "send is on with text")
    #expect(same(before, bench.views(row + others)), "only send was made again")
    bench.set { $0.isRunning = true }
    #expect(find(bench.composer, ComposerID.stop) == nil, "text in the box: send, not stop")
    bench.textView?.selectAll(nil)
    bench.textView?.insertText("", replacementRange: bench.textView?.selectedRange() ?? NSRange())
    bench.composer.layoutSubtreeIfNeeded()
    #expect(find(bench.composer, ComposerID.stop) != nil, "an empty box of a running turn shows stop")
}

@Test @MainActor func fixComposer_aChangedInputStillMakesItsViewsAgain() throws {
    let bench = Bench()
    let before = bench.views(row + others)
    // An equal model changes nothing.
    bench.composer.model = bench.composer.model
    #expect(same(before, bench.views(row + others)))
    bench.set { $0.effort = "high" }
    let effort = try #require(find(bench.composer, ComposerID.effort))
    #expect(effort !== before[ComposerID.effort], "the effort pill is made again")
    #expect(effort.menu?.items.first { $0.state == NSControl.StateValue.on }?.representedObject as? String == "high")
    #expect(find(bench.composer, ComposerID.attachment("f1")) === before[ComposerID.attachment("f1")], "the chip stays")
    #expect(find(bench.composer, ComposerID.queueRow("q1")) === before[ComposerID.queueRow("q1")], "the queue stays")
    bench.set { $0.queue = [] }
    #expect(find(bench.composer, ComposerID.queueRow("q1")) == nil)
    bench.set { $0.attachments = [] }
    #expect(find(bench.composer, ComposerID.attachment("f1")) == nil)
    let host = try #require(find(bench.composer, ComposerID.host))
    bench.set { $0.isEnabled = false }
    #expect((find(bench.composer, ComposerID.model) as? NSControl)?.isEnabled == false, "a host that is not connected turns the row off")
    #expect(find(bench.composer, ComposerID.host) !== host)
}

@Test @MainActor func fixComposer_aNewThemeMakesEveryViewAgain() throws {
    let bench = Bench()
    let before = bench.views(row + others + [ComposerID.send])
    bench.composer.applyColors()
    let after = bench.views(row + others + [ComposerID.send])
    #expect(after.count == before.count)
    #expect(before.allSatisfy { id, view in after[id] !== view }, "the colors of the theme are read again")
}
