import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Extra tests of card A21, beside `A21ComposerTests`: the composer grows and
// scrolls, and the details of the keys, the paste and the queue that the
// acceptance tests do not reach.

private typealias Look = Theme.Chat

private let returnKey: UInt16 = 36

/// A composer in a window that is never shown, with the keyboard on its text
/// view, so that a key event takes the whole path of the app.
@MainActor
private final class KeyboardBench {
    let composer: ComposerView
    let seen = Seen<ComposerAction>()
    let window: NSWindow

    init(_ model: ComposerModel) {
        composer = ComposerView(model: model)
        composer.onAction = { [seen] in seen.actions.append($0) }
        let width = Theme.Metric.referenceSize.width
        window = host(composer, size: NSSize(width: width, height: composer.preferredHeight))
        window.makeFirstResponder(textView)
    }

    var textView: NSTextView { find(composer, ComposerID.text) as? NSTextView ?? NSTextView() }

    func layout() {
        composer.frame = NSRect(x: 0, y: 0, width: Theme.Metric.referenceSize.width, height: composer.preferredHeight)
        composer.layoutSubtreeIfNeeded()
    }

    func type(_ text: String) {
        textView.insertText(text, replacementRange: NSRange(location: (textView.string as NSString).length, length: 0))
        layout()
    }

    func press(_ code: UInt16, _ flags: NSEvent.ModifierFlags = []) {
        guard
            let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: code)
        else { return }
        textView.keyDown(with: event)
        layout()
    }

    func handle(_ code: UInt16, _ flags: NSEvent.ModifierFlags = []) -> Bool {
        guard
            let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: code)
        else { return false }
        let taken = composer.handleKey(event)
        layout()
        return taken
    }

    func enabled(_ id: String) -> Bool {
        isShown(composer, id) && (find(composer, id) as? NSControl)?.isEnabled == true
    }
}

private var reference: ComposerModel {
    var model = ComposerModel()
    model.modelID = "opus"
    model.effort = "xhigh"
    model.hostName = "Home Mac"
    model.hostColorHex = "#4ade80"
    return model
}

@MainActor @Test func a21_shiftReturnAddsALineAndSendsNothing() {
    let bench = KeyboardBench(reference)
    bench.type("first")
    bench.seen.actions = []
    bench.press(returnKey, .shift)
    #expect(bench.textView.string == "first\n", "the text view adds the line")
    #expect(bench.seen.actions == [.draftChanged("first\n")], "no send for Shift+Return")
    #expect(!bench.seen.actions.contains { if case .send = $0 { true } else { false } })
}

@MainActor @Test func a21_aTextOfOnlySpacesDoesNotSend() {
    let bench = KeyboardBench(reference)
    bench.type(" \t ")
    bench.seen.actions = []
    #expect(!bench.enabled(ComposerID.send), "white space alone is nothing to send")
    #expect(bench.handle(returnKey))
    #expect(bench.seen.actions.isEmpty && bench.textView.string == " \t ", "Return is taken and adds no line")
}

@MainActor @Test func a21_theBoxGrowsThenScrolls() {
    let bench = KeyboardBench(reference)
    let base = bench.composer.preferredHeight
    bench.type("one\ntwo")
    #expect(abs(bench.composer.preferredHeight - base) < 0.5, "two lines are the minimum")
    bench.type("\nthree")
    #expect(abs(bench.composer.preferredHeight - (base + Look.composerLineHeight)) < 0.5, "a third line grows the box")
    bench.type("\nfour\nfive\nsix\nseven\neight\nnine\nten\neleven")
    let most = 2 + Look.composerPaddingTop + CGFloat(Look.composerMaxLines) * Look.composerLineHeight
        + Look.controlRowTop + Look.controlRowHeight + Look.controlRowBottom + Look.composerBottomPadding
    #expect(abs(bench.composer.preferredHeight - most) < 0.5, "the box stops at its maximum")
    if let scroll = bench.textView.enclosingScrollView {
        #expect(bench.textView.frame.height > scroll.frame.height, "then the text scrolls")
    } else {
        Issue.record("the text view is not in a scroll view")
    }
}

@MainActor @Test func a21_anUploadingAttachmentKeepsSendOff() {
    var model = reference
    model.attachments = [ComposerAttachment(id: "a1", name: "build.log", bytes: 2_048, isImage: false, state: .uploading(0.5))]
    let bench = KeyboardBench(model)
    bench.type("look at this")
    #expect(!bench.enabled(ComposerID.send), "a file on its way keeps Send off")
    var ready = model
    ready.attachments[0].state = .ready(path: ".context/attachments/a1/build.log")
    bench.composer.model = ready
    bench.layout()
    #expect(bench.enabled(ComposerID.send) && find(bench.composer, ComposerID.attachment("a1")) != nil)
}

@MainActor @Test func a21_aQueueOfThreeShowsThreeRows() {
    var model = reference
    model.queue = [
        ChatQueueRow(id: "p1", text: "first", attachments: 0, sending: false, cut: false),
        ChatQueueRow(id: "p2", text: "second", attachments: 0, sending: false, cut: false),
        ChatQueueRow(id: "p3", text: "", attachments: 2, sending: true, cut: false),
    ]
    let bench = KeyboardBench(model)
    bench.layout()
    #expect(findAll(bench.composer, prefix: "composer.queueRow.").count == 3)
    let box = find(bench.composer, ComposerID.box)
    let first = find(bench.composer, ComposerID.queueRow("p1"))
    let third = find(bench.composer, ComposerID.queueRow("p3"))
    #expect(first != nil && third != nil)
    if let box, let first, let third {
        #expect(topFrame(first, in: bench.composer).minY <= 0.5, "the first row is at the top")
        #expect(topFrame(third, in: bench.composer).maxY + Look.queueBottom <= topFrame(box, in: bench.composer).minY + 0.5)
    }
}
