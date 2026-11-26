import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Acceptance tests of card A21: the composer. The rules are in the doc
// comments of `Chat/ComposerView.swift`.

private typealias Look = Theme.Chat

/// The height of the box with this many lines of text, with its border.
private func boxHeight(lines: Int, chips: Bool = false) -> CGFloat {
    2 + Look.composerPaddingTop + (chips ? Look.chipHeight + Look.chipsSpace : 0) + CGFloat(lines) * Look.composerLineHeight + Look.controlRowTop + Look.controlRowHeight + Look.controlRowBottom
}

private func queueHeight(_ rows: Int) -> CGFloat {
    rows == 0 ? 0 : CGFloat(rows) * Look.queueRowHeight + CGFloat(rows - 1) * Look.queueGap + Look.queueBottom
}

private var reference: ComposerModel {
    var model = ComposerModel()
    // The host's Claude list (the fixture's, as the engine gives it): the app has none of its own since 25 Nov 2026.
    model.modelList = .loaded(AgentSamples.claudeModels)
    model.modelID = "opus"
    model.effort = "xhigh"
    model.hostName = "Home Mac"
    model.hostColorHex = "#4ade80"
    return model
}

/// A composer in a window that is never shown.
@MainActor
private final class Bench {
    let composer: ComposerView
    let seen = Seen<ComposerAction>()
    let width: CGFloat
    private var window: NSWindow?

    init(_ model: ComposerModel, width: CGFloat = Theme.Metric.referenceSize.width) {
        composer = ComposerView(model: model)
        self.width = width
        composer.onAction = { [seen] in seen.actions.append($0) }
        window = host(composer, size: NSSize(width: width, height: composer.preferredHeight))
    }

    /// Gives the view the height that it asks for, as its owner does.
    func layout() {
        composer.frame = NSRect(x: 0, y: 0, width: width, height: composer.preferredHeight)
        composer.layoutSubtreeIfNeeded()
    }

    var textView: NSTextView? { find(composer, ComposerID.text) as? NSTextView }

    /// Types at the end of the text, as the keyboard does.
    func type(_ text: String) {
        guard let view = textView else { return }
        view.insertText(text, replacementRange: NSRange(location: (view.string as NSString).length, length: 0))
        layout()
    }

    func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags = []) -> Bool {
        guard
            let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: code)
        else { return false }
        let taken = composer.handleKey(event)
        layout()
        return taken
    }

    func set(_ change: (inout ComposerModel) -> Void) {
        var model = composer.model
        change(&model)
        composer.model = model
        layout()
    }

    func enabled(_ id: String) -> Bool {
        isShown(composer, id) && (find(composer, id) as? NSControl)?.isEnabled == true
    }
}

private let returnKey: UInt16 = 36
private let enterKey: UInt16 = 76

/// The menu of a picker: of a pop up button, or of a button that opens its menu.
@MainActor
private func menu(_ root: NSView, _ id: String) -> NSMenu? {
    let view = find(root, id)
    return (view as? NSPopUpButton)?.menu ?? view?.menu
}

/// The items of a menu that are choices, by their ID.
@MainActor
private func choices(_ menu: NSMenu?) -> [(id: String, item: NSMenuItem)] {
    (menu?.items ?? []).compactMap { item in (item.representedObject as? String).map { ($0, item) } }
}

@MainActor
private func pick(_ menu: NSMenu?, _ id: String) -> Bool {
    guard let menu, let index = menu.items.firstIndex(where: { $0.representedObject as? String == id }) else { return false }
    menu.performActionForItem(at: index)
    return true
}

@MainActor @Test func a21_theComposerOfTheReference() throws {
    let bench = Bench(reference)
    let composer = bench.composer
    #expect(abs(composer.preferredHeight - (boxHeight(lines: Look.composerMinLines) + Look.composerBottomPadding)) < 0.5)
    #expect(abs(composer.intrinsicContentSize.height - composer.preferredHeight) < 0.5)

    let view = try #require(bench.textView)
    #expect(view.string.isEmpty && view.isEditable && !view.isRichText)
    // Card A921: the web's placeholder (712) in place of the default one.
    #expect(text(composer, ComposerID.placeholder) == "Ask for a change" && isShown(composer, ComposerID.placeholder))
    #expect(shownText(find(composer, ComposerID.model)).contains("Opus 5.5") && shownText(find(composer, ComposerID.effort)).contains("Extra high"))
    #expect(text(composer, ComposerID.host) == "Runs on Home Mac")
    #expect(isShown(composer, ComposerID.send) && !bench.enabled(ComposerID.send), "nothing to send yet")
    #expect(!isShown(composer, ComposerID.stop))
    #expect(bench.enabled(ComposerID.attach) && bench.enabled(ComposerID.dictate))
    #expect(cutLabels(composer).isEmpty, "\(cutLabels(composer))")
    #expect(strays(composer).isEmpty, "\(strays(composer))")

    // The web's box is in the middle, 1024 wide, 16 above the bottom.
    let box = try #require(find(composer, ComposerID.box))
    let frame = topFrame(box, in: composer)
    #expect(abs(frame.minX - (bench.width - Look.composerMaxWidth) / 2) <= 0.5 && abs(frame.width - Look.composerMaxWidth) <= 0.5)
    #expect(abs(frame.minY) <= 0.5 && abs(frame.height - boxHeight(lines: 2)) <= 0.5)

    // On the black of the window, for the picture that the lead puts beside the design.
    let page = NSView()
    page.wantsLayer = true
    page.layer?.backgroundColor = Theme.Color.bg.cgColor
    page.addSubview(composer)
    let size = NSSize(width: bench.width, height: composer.preferredHeight)
    let png = try Snapshotter.png(of: page, size: size)
    try png.write(to: shotsDir.appendingPathComponent("a21-composer.png"))
    #expect(inkShare(of: png, background: Theme.Color.bg) > 0.005)
    // Everything drawn is in the box (its ground and ring are the web's
    // quiet `raised` and white at 5 percent: the ink from the theme's ground).
    let ink = try #require(inkBounds(of: png, background: Theme.Color.bg))
    #expect(ink.minX >= frame.minX - 0.5 && ink.maxX <= frame.maxX + 0.5 && ink.minY >= -0.5 && ink.maxY <= boxHeight(lines: 2) + 0.5, "\(ink)")

    // A narrow pane: 16 at each side.
    let narrow = Bench(reference, width: 500)
    let small = topFrame(try #require(find(narrow.composer, ComposerID.box)), in: narrow.composer)
    #expect(abs(small.minX - Look.composerSidePadding) <= 0.5 && abs(small.width - (500 - 2 * Look.composerSidePadding)) <= 0.5)
    #expect(strays(narrow.composer).isEmpty && cutLabels(narrow.composer).isEmpty)
}

@MainActor @Test func a21_returnSendsTheTextAndShiftReturnDoesNot() throws {
    let bench = Bench(reference)
    let view = try #require(bench.textView)

    bench.type("  Fix the tie")
    #expect(bench.seen.actions == [.draftChanged("  Fix the tie")])
    #expect(!isShown(bench.composer, ComposerID.placeholder) && bench.enabled(ComposerID.send))
    bench.type(" rule \n")
    #expect(bench.seen.actions == [.draftChanged("  Fix the tie"), .draftChanged("  Fix the tie rule \n")])

    // Shift, Option or Control with Return: the key is for the text view.
    bench.seen.actions = []
    #expect(!bench.key(returnKey, [.shift]) && !bench.key(returnKey, [.option]) && !bench.key(returnKey, [.control]) && !bench.key(enterKey, [.shift]))
    #expect(!bench.key(0), "any other key")
    #expect(bench.seen.actions.isEmpty && view.string == "  Fix the tie rule \n")

    // Return sends the text without the white space at its ends, and the box is empty again.
    #expect(bench.key(returnKey))
    #expect(bench.seen.actions == [.send("Fix the tie rule"), .draftChanged("")])
    #expect(view.string.isEmpty && isShown(bench.composer, ComposerID.placeholder) && !bench.enabled(ComposerID.send))

    // With nothing to send, Return is taken and does nothing.
    bench.seen.actions = []
    #expect(bench.key(returnKey))
    bench.type(" \n\t ")
    #expect(!bench.enabled(ComposerID.send) && bench.key(returnKey) && bench.key(enterKey))
    #expect(bench.seen.actions == [.draftChanged(" \n\t ")] && view.string == " \n\t ", "only white space is not sent, and no line is added")

    // The Enter of the number pad and the button send as Return does.
    bench.type("one")
    bench.seen.actions = []
    #expect(bench.key(enterKey))
    bench.type("two\nlines")
    #expect(press(bench.composer, ComposerID.send))
    #expect(bench.seen.actions == [.send("one"), .draftChanged(""), .draftChanged("two\nlines"), .send("two\nlines"), .draftChanged("")])
}

@MainActor @Test func a21_aTextThatAnInputMethodStillComposesIsNotSent() throws {
    let bench = Bench(reference)
    let view = try #require(bench.textView)
    bench.type("go ")
    bench.seen.actions = []
    view.setMarkedText("にほん", selectedRange: NSRange(location: 3, length: 0), replacementRange: NSRange(location: 3, length: 0))
    #expect(view.hasMarkedText())
    #expect(!bench.key(returnKey), "the Return ends the marking")
    #expect(!bench.seen.actions.contains { if case .send = $0 { true } else { false } })
    view.unmarkText()
    #expect(bench.key(returnKey))
    #expect(bench.seen.actions.last == .draftChanged("") && bench.seen.actions.contains(.send("go にほん")))
}

@MainActor @Test func a21_theBoxGrowsWithItsText() {
    let bench = Bench(reference)
    let base = bench.composer.preferredHeight
    bench.type("one\ntwo")
    #expect(abs(bench.composer.preferredHeight - base) < 0.5, "two lines are there from the start")
    bench.type("\nthree\nfour")
    #expect(abs(bench.composer.preferredHeight - (base + 2 * Look.composerLineHeight)) < 0.5)
    bench.type(String(repeating: "\nmore", count: 30))
    let most = boxHeight(lines: Look.composerMaxLines) + Look.composerBottomPadding
    #expect(abs(bench.composer.preferredHeight - most) < 0.5, "then the text scrolls")
    #expect(abs(bench.composer.intrinsicContentSize.height - most) < 0.5 && strays(bench.composer).isEmpty)
    #expect(bench.key(returnKey))
    #expect(abs(bench.composer.preferredHeight - base) < 0.5, "empty again")
}

@MainActor @Test func a21_aNewModelSendsNothingAndKeepsWhatIsTyped() throws {
    let bench = Bench(reference)
    let view = try #require(bench.textView)
    bench.type("half a thou")
    bench.seen.actions = []

    // The owner changes something else: the text stays, also when its copy of the draft is old.
    bench.set { $0.isRunning = true }
    bench.set { $0.modelID = "haiku"; $0.effort = "" }
    #expect(view.string == "half a thou" && bench.seen.actions.isEmpty)
    #expect(shownText(find(bench.composer, ComposerID.model)).contains("Haiku 5.5") && shownText(find(bench.composer, ComposerID.effort)).contains("Default"))

    // The owner follows the text, as card A23 does: nothing changes.
    bench.set { $0.draft = "half a thou" }
    #expect(view.string == "half a thou" && bench.seen.actions.isEmpty)

    // Another chat: its draft is shown, and no action is sent for it.
    bench.set { $0.draft = "the draft of the other chat" }
    #expect(view.string == "the draft of the other chat" && bench.seen.actions.isEmpty && !isShown(bench.composer, ComposerID.placeholder))
    bench.set { $0.draft = "" }
    #expect(view.string.isEmpty && bench.seen.actions.isEmpty && isShown(bench.composer, ComposerID.placeholder))

    var start = reference
    start.draft = "there from the start"
    start.placeholder = "This chat is read only"
    start.hostName = ""
    let other = Bench(start)
    #expect(other.textView?.string == "there from the start" && other.enabled(ComposerID.send))
    #expect(text(other.composer, ComposerID.placeholder) == "This chat is read only" && !isShown(other.composer, ComposerID.host), "no machine, no \"Runs on\"")
}

@MainActor @Test func a21_thePickersSendTheChoice() throws {
    let bench = Bench(reference)
    let models = try #require(menu(bench.composer, ComposerID.model))
    #expect(choices(models).map(\.id) == ["", "fable", "opus", "sonnet", "haiku"])
    #expect(choices(models).map(\.item.title) == ["Default", "Fable 5.2", "Opus 5.5", "Sonnet 5.5", "Haiku 5.5"])
    #expect(choices(models).filter { $0.item.state == .on }.map(\.id) == ["opus"])
    let efforts = try #require(menu(bench.composer, ComposerID.effort))
    #expect(choices(efforts).map(\.id) == ["", "low", "medium", "high", "xhigh", "max"])
    #expect(choices(efforts).map(\.item.title) == ["Default", "Low", "Medium", "High", "Extra high", "Max"])
    #expect(choices(efforts).filter { $0.item.state == .on }.map(\.id) == ["xhigh"])

    #expect(pick(models, "opus") && pick(models, "sonnet") && pick(models, "") && pick(efforts, "high"))
    #expect(bench.seen.actions == [.pickModel("opus"), .pickModel("sonnet"), .pickModel(""), .pickEffort("high")])
    #expect(bench.composer.model == reference && shownText(find(bench.composer, ComposerID.model)).contains("Opus 5.5"), "the view waits for its owner")

    bench.set { $0.modelID = "sonnet"; $0.effort = "high" }
    #expect(choices(menu(bench.composer, ComposerID.model)).filter { $0.item.state == .on }.map(\.id) == ["sonnet"])
    #expect(choices(menu(bench.composer, ComposerID.effort)).filter { $0.item.state == .on }.map(\.id) == ["high"])

    // A model that is no choice of the list is shown by its name, and no model of the list is checked: it is
    // one more choice, "Not in the list of the agent" (card A39, now for every agent).
    bench.set { $0.modelID = "claude-opus-4-10" }
    #expect(shownText(find(bench.composer, ComposerID.model)).contains("Opus 4.10"))
    #expect(choices(menu(bench.composer, ComposerID.model)).filter { $0.item.state == .on }.map(\.id) == ["claude-opus-4-10"])
}

@MainActor @Test func a21_theButtonStopsATurnWhileTheBoxIsEmpty() {
    var model = reference
    model.isRunning = true
    let bench = Bench(model)
    #expect(bench.enabled(ComposerID.stop) && !isShown(bench.composer, ComposerID.send))
    #expect(press(bench.composer, ComposerID.stop))
    #expect(bench.seen.actions == [.stop])
    #expect(bench.key(returnKey))
    #expect(bench.seen.actions == [.stop], "Return with an empty box does not stop")

    // With text, the button sends: the prompt waits in the queue of the host.
    bench.type("and then the tests")
    #expect(bench.enabled(ComposerID.send) && !isShown(bench.composer, ComposerID.stop))
    #expect(press(bench.composer, ComposerID.send))
    #expect(bench.seen.actions == [.stop, .draftChanged("and then the tests"), .send("and then the tests"), .draftChanged("")])
    #expect(bench.enabled(ComposerID.stop), "empty again")

    bench.type("  ")
    #expect(bench.enabled(ComposerID.stop), "white space is an empty box")
    bench.set { $0.isRunning = false }
    #expect(isShown(bench.composer, ComposerID.send) && !bench.enabled(ComposerID.send) && !isShown(bench.composer, ComposerID.stop))
}

@MainActor @Test func a21_attachmentsAndThePromptsThatWait() throws {
    var model = reference
    model.attachments = [
        ComposerAttachment(id: "a1", name: "Screen Shot.png", bytes: 1_234_567, isImage: true, state: .ready(path: ".context/attachments/a1/Screen Shot.png")),
        ComposerAttachment(id: "a2", name: "build.log", bytes: 2_048, isImage: false, state: .uploading(0.4)),
    ]
    model.queue = [
        ChatQueueRow(id: "p1", text: "Then run the tests and tell me.", attachments: 0, sending: false, cut: false),
        ChatQueueRow(id: "p2", text: "", attachments: 2, sending: true, cut: false),
    ]
    let bench = Bench(model)
    let composer = bench.composer
    #expect(abs(composer.preferredHeight - (queueHeight(2) + boxHeight(lines: 2, chips: true) + Look.composerBottomPadding)) < 0.5)
    #expect(strays(composer).isEmpty, "\(strays(composer))")
    #expect(cutLabels(composer).isEmpty, "\(cutLabels(composer))")

    // The chips.
    let ready = shownText(find(composer, ComposerID.attachment("a1")))
    #expect(ready.contains("Screen Shot.png") && ready.contains(ByteCountFormatter.string(fromByteCount: 1_234_567, countStyle: .file)))
    #expect(shownText(find(composer, ComposerID.attachment("a2"))).contains("40%"))
    #expect(isShown(composer, ComposerID.stop) == false && !bench.enabled(ComposerID.send), "a file is still on its way")
    bench.type("look")
    #expect(!bench.enabled(ComposerID.send) && bench.key(returnKey))
    #expect(bench.seen.actions == [.draftChanged("look")], "Return waits for the upload too")

    bench.set { $0.attachments[1].state = .failed("The host has no room") }
    #expect(shownText(find(composer, ComposerID.attachment("a2"))).contains("The host has no room") && !bench.enabled(ComposerID.send))
    bench.seen.actions = []
    #expect(press(composer, ComposerID.removeAttachment("a2")) && press(composer, ComposerID.attach) && press(composer, ComposerID.dictate))
    #expect(bench.seen.actions == [.removeAttachment("a2"), .attach, .dictate])
    #expect(find(composer, ComposerID.attachment("a2")) != nil, "the owner removes it")

    // Only ready files, and no text: that can be sent.
    bench.set { $0.attachments.removeLast() }
    #expect(find(composer, ComposerID.attachment("a2")) == nil && bench.enabled(ComposerID.send))
    #expect(bench.key(returnKey))
    bench.seen.actions = []
    #expect(bench.enabled(ComposerID.send) && bench.key(returnKey))
    #expect(bench.seen.actions == [.send(""), .draftChanged("")])

    // The queue, above the box.
    let first = try #require(find(composer, ComposerID.queueRow("p1")))
    let second = try #require(find(composer, ComposerID.queueRow("p2")))
    let box = try #require(find(composer, ComposerID.box))
    #expect(shownText(first).contains("Queued") && shownText(first).contains("Then run the tests and tell me."))
    #expect(shownText(second).contains("Sending") && shownText(second).contains("2 files"))
    let top = topFrame(first, in: composer), next = topFrame(second, in: composer), under = topFrame(box, in: composer)
    #expect(abs(top.minY) <= 0.5 && abs(top.height - Look.queueRowHeight) <= 0.5 && abs(next.minY - top.maxY - Look.queueGap) <= 0.5 && abs(under.minY - next.maxY - Look.queueBottom) <= 0.5)
    #expect(abs(top.minX - under.minX) <= 0.5 && abs(top.width - under.width) <= 0.5)
    bench.seen.actions = []
    #expect(press(composer, ComposerID.cancelQueued("p1")))
    #expect(!press(composer, ComposerID.cancelQueued("p2")), "the host does not have it yet")
    #expect(bench.seen.actions == [.cancelQueued("p1")] && find(composer, ComposerID.queueRow("p1")) != nil)

    let page = NSView()
    page.wantsLayer = true
    page.layer?.backgroundColor = Theme.Color.bg.cgColor
    page.addSubview(composer)
    try Snapshotter.png(of: page, size: NSSize(width: bench.width, height: composer.preferredHeight)).write(to: shotsDir.appendingPathComponent("a21-queue.png"))

    bench.set { $0.queue = []; $0.attachments = [] }
    #expect(abs(composer.preferredHeight - (boxHeight(lines: 2) + Look.composerBottomPadding)) < 0.5 && find(composer, ComposerID.queueRow("p1")) == nil)
}

@MainActor @Test func a21_aPasteOfAPictureOrAFileIsNotText() throws {
    let board = testPasteboard("a21")
    let bench = Bench(reference)
    bench.composer.pasteboard = board
    let view = try #require(bench.textView)
    bench.type("See ")
    bench.seen.actions = []

    // A screenshot: PNG data.
    let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    let png = try #require(bitmap.representation(using: .png, properties: [:]))
    board.clearContents()
    board.setData(png, forType: .png)
    view.paste(nil)
    #expect(bench.seen.actions == [.paste([.image(png, mediaType: "image/png")])] && view.string == "See ")

    // A picture that is only TIFF goes out as PNG.
    bench.seen.actions = []
    board.clearContents()
    board.setData(bitmap.tiffRepresentation, forType: .tiff)
    view.paste(nil)
    if case .paste(let items)? = bench.seen.actions.first, case .image(let data, let mediaType)? = items.first {
        #expect(mediaType == "image/png" && data.starts(with: [0x89, 0x50, 0x4E, 0x47]) && items.count == 1 && bench.seen.actions.count == 1)
    } else {
        Issue.record("a TIFF picture is one .paste with one .image: \(bench.seen.actions)")
    }

    // Files from Finder.
    bench.seen.actions = []
    let files = [URL(fileURLWithPath: "/tmp/pitwall-a21/build.log"), URL(fileURLWithPath: "/tmp/pitwall-a21/Screen Shot.png")]
    board.clearContents()
    board.writeObjects(files.map { $0 as NSURL })
    view.paste(nil)
    #expect(bench.seen.actions == [.paste(files.map { .file($0) })] && view.string == "See ")

    // Text is text.
    bench.seen.actions = []
    board.clearContents()
    board.setString("the log\nof the build", forType: .string)
    view.paste(nil)
    #expect(view.string == "See the log\nof the build" && bench.seen.actions == [.draftChanged("See the log\nof the build")])
}

@MainActor @Test func a21_aComposerThatIsOffTakesNothing() throws {
    var model = reference
    model.isEnabled = false
    model.draft = "typed before the host went away"
    model.attachments = [ComposerAttachment(id: "a1", name: "a.png", bytes: 10, isImage: true, state: .ready(path: ".context/attachments/a1/a.png"))]
    let board = testPasteboard("a21-off")
    board.setString("more", forType: .string)
    let bench = Bench(model)
    bench.composer.pasteboard = board
    let view = try #require(bench.textView)
    #expect(!view.isEditable && view.string == "typed before the host went away")
    for id in [ComposerID.send, ComposerID.attach, ComposerID.dictate, ComposerID.model, ComposerID.effort] {
        #expect(!bench.enabled(id) && !press(bench.composer, id), "\(id)")
    }
    #expect(bench.key(returnKey))
    view.paste(nil)
    #expect(bench.seen.actions.isEmpty && view.string == "typed before the host went away")
    bench.set { $0.isEnabled = true }
    #expect(view.isEditable && bench.enabled(ComposerID.send) && bench.seen.actions.isEmpty)
}
