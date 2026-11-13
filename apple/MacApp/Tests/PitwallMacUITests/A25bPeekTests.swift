import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Acceptance tests of card A25b: the peek. The rules are in the doc
// comments of `Review/PeekView.swift`. The code view is card A26b.

private typealias Look = Theme.Review

/// The middle pane of the reference window: between the rail and the icon
/// bar, under the header.
private let paneSize = NSSize(
    width: Theme.Metric.referenceSize.width - Theme.Metric.railWidth - Theme.Metric.iconBarWidth,
    height: Theme.Metric.referenceSize.height - Theme.Metric.headerHeight)

private let scoreFight = "web/lib/scoring/score-fight.ts"

private var reference: PeekModel {
    var model = PeekModel()
    model.path = scoreFight
    model.openPaths = ["web/lib/http.ts", scoreFight, "AGENTS.md"]
    model.text = a26SampleCode
    model.canGoBack = true
    model.hostName = "Home Mac"
    model.hostColorHex = "#4ade80"
    return model
}

@MainActor
private final class Bench {
    let view: PeekView
    let seen = Seen<PeekAction>()
    private var window: NSWindow?

    init(_ model: PeekModel, size: NSSize = paneSize) {
        view = PeekView(model: model)
        view.onAction = { [seen] in seen.actions.append($0) }
        window = host(view, size: size)
    }

    var code: CodeView? { find(view, PeekID.code) as? CodeView }

    func set(_ change: (inout PeekModel) -> Void) {
        var model = view.model
        change(&model)
        view.model = model
        view.layoutSubtreeIfNeeded()
    }
}

@MainActor @Test func a25b_thePeekOfTheReference() throws {
    let bench = Bench(reference)
    let view = bench.view

    // The panel: 80 percent by 76 percent, in the middle.
    let panel = topFrame(try #require(find(view, PeekID.panel)), in: view)
    #expect(abs(panel.width - (paneSize.width * Look.peekWidthShare).rounded()) <= 1 && abs(panel.height - (paneSize.height * Look.peekHeightShare).rounded()) <= 1)
    #expect(abs(panel.midX - paneSize.width / 2) <= 1 && abs(panel.midY - paneSize.height / 2) <= 1)
    let scrim = topFrame(try #require(find(view, PeekID.scrim)), in: view)
    #expect(scrim == NSRect(origin: .zero, size: paneSize))

    // The head.
    let path = try #require(find(view, PeekID.path) as? NSTextField)
    #expect(path.stringValue == scoreFight && path.lineBreakMode == .byTruncatingHead && !isCut(view, PeekID.path))
    let colors = path.attributedStringValue
    #expect(close(colors.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, Theme.Color.mute, tolerance: 1), "the folder")
    #expect(close(colors.attribute(.foregroundColor, at: (scoreFight as NSString).length - 3, effectiveRange: nil) as? NSColor, Theme.Color.text, tolerance: 1), "the name")
    #expect(shownText(find(view, PeekID.openFull)).contains("Open full") && shownText(find(view, PeekID.close)).contains("esc"))
    #expect(isOn(view, PeekID.back) && isOn(view, PeekID.openFull) && isOn(view, PeekID.close))
    let back = topFrame(try #require(find(view, PeekID.back)), in: view)
    #expect(abs(back.minX - (panel.minX + Look.peekHeadPaddingLeft)) <= 1.5 && back.minY >= panel.minY && back.maxY <= panel.minY + Look.peekHeadHeight)
    let closeButton = topFrame(try #require(find(view, PeekID.close)), in: view)
    let openFull = topFrame(try #require(find(view, PeekID.openFull)), in: view)
    #expect(abs(closeButton.maxX - (panel.maxX - Look.peekHeadPaddingRight)) <= 1.5 && abs(closeButton.minX - openFull.maxX - Look.peekButtonsGap) <= 1)
    #expect(abs(openFull.height - Look.peekButtonHeight) <= 0.5 && abs(openFull.midY - (panel.minY + Look.peekHeadHeight / 2)) <= 1)

    // The tabs: three, the open file selected.
    #expect(findAll(view, prefix: "peek.tab.").count == 3)
    #expect(shownText(find(view, PeekID.tab(scoreFight))).contains("score-fight.ts") && shownText(find(view, PeekID.tab("AGENTS.md"))).contains("AGENTS.md"))
    #expect(!shownText(find(view, PeekID.tab(scoreFight))).contains("web/"), "a tab shows the name only")
    let firstTab = topFrame(try #require(find(view, PeekID.tab("web/lib/http.ts"))), in: view)
    let secondTab = topFrame(try #require(find(view, PeekID.tab(scoreFight))), in: view)
    #expect(abs(firstTab.minX - (panel.minX + Look.peekTabsPaddingX)) <= 1.5 && abs(secondTab.minX - firstTab.maxX - Look.peekTabGap) <= 1)
    #expect(abs(firstTab.height - Look.peekTabHeight) <= 0.5 && abs(firstTab.midY - (panel.minY + Look.peekHeadHeight + Look.peekTabsHeight / 2)) <= 1.5)

    // The code: read-only, from the tabs to the foot.
    let code = try #require(bench.code)
    #expect(code.text == a26SampleCode && code.language == .typescript && !code.isEditable)
    let codeFrame = topFrame(code, in: view)
    #expect(abs(codeFrame.minY - (panel.minY + Look.peekHeadHeight + Look.peekTabsHeight)) <= 1.5 && abs(codeFrame.maxY - (panel.maxY - Look.peekFootHeight)) <= 1.5)
    #expect(abs(codeFrame.minX - panel.minX) <= 1.5 && abs(codeFrame.maxX - panel.maxX) <= 1.5)

    // The foot.
    #expect(text(view, PeekID.language) == "TypeScript" && text(view, PeekID.host) == "Home Mac" && !isShown(view, PeekID.status))
    let language = topFrame(try #require(find(view, PeekID.language)), in: view)
    let hostLabel = topFrame(try #require(find(view, PeekID.host)), in: view)
    #expect(abs(language.minX - (panel.minX + Look.peekFootPaddingX)) <= 1.5 && abs(hostLabel.maxX - (panel.maxX - Look.peekFootPaddingX)) <= 1.5)
    #expect(language.minY >= panel.maxY - Look.peekFootHeight && language.maxY <= panel.maxY)
    #expect(cutLabels(view).isEmpty, "\(cutLabels(view))")
    #expect(strays(view).isEmpty, "\(strays(view))")

    // Over a white page, so that the scrim shows: white under black at 62 percent.
    let page = TopDownView(frame: NSRect(origin: .zero, size: paneSize))
    page.wantsLayer = true
    page.layer?.backgroundColor = NSColor.white.cgColor
    page.addSubview(view)
    let png = try shoot(page, size: paneSize, as: "a25b-peek.png")
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: 20, y: 20)), NSColor(srgbRed: 0.38, green: 0.38, blue: 0.38, alpha: 1), tolerance: 4))
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: panel.midX, y: panel.minY + 4)), Theme.Color.surface), "the head is on `surface`")
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: panel.maxX - 60, y: panel.midY)), Theme.Color.bg), "the code is on `bg`")
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: secondTab.minX + 4, y: secondTab.midY)), Theme.Color.hover), "the selected tab")
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: firstTab.minX + 4, y: firstTab.midY)), Theme.Color.surface))
}

@MainActor @Test func a25b_everyClickSendsAnActionAndChangesNothing() throws {
    let bench = Bench(reference)
    let view = bench.view
    #expect(press(view, PeekID.back) && press(view, PeekID.openFull) && press(view, PeekID.close) && press(view, PeekID.scrim))
    #expect(press(view, PeekID.tab("AGENTS.md")) && press(view, PeekID.tabClose("web/lib/http.ts")))
    #expect(bench.seen.actions == [.back, .openFull, .close, .close, .selectTab("AGENTS.md"), .closeTab("web/lib/http.ts")])
    #expect(view.model == reference && findAll(view, prefix: "peek.tab.").count == 3)

    bench.set { $0.canGoBack = false }
    #expect(isShown(view, PeekID.back) && !isOn(view, PeekID.back))
    #expect(bench.seen.actions.count == 6, "a new model sends nothing")
}

@MainActor @Test func a25b_escapeClosesTheBarOfTheCodeFirstAndThenThePeek() throws {
    let bench = Bench(reference)
    let escape = try #require(keyEvent("\u{1b}", [], code: escapeKey))
    let find = try #require(keyEvent("f", .command))
    #expect(bench.view.handleKey(find) && isShown(bench.view, CodeViewID.findBar))
    #expect(bench.view.handleKey(escape) && !isShown(bench.view, CodeViewID.findBar) && bench.seen.actions.isEmpty)
    #expect(bench.view.handleKey(escape) && bench.seen.actions == [.close])
    #expect(!bench.view.handleKey(try #require(keyEvent("x", []))))
    // The file of the peek cannot be saved from it.
    #expect(bench.view.handleKey(try #require(keyEvent("s", .command))) && bench.seen.actions == [.close])
}

@MainActor @Test func a25b_theLineOfADiffIsShownOnce() throws {
    let long = (1...300).map { "const line\($0) = \($0);" }.joined(separator: "\n")
    var model = reference
    model.text = long
    model.line = 120
    let bench = Bench(model)
    let code = try #require(bench.code)
    #expect(code.cursorLine == 120)

    // The owner moves on. The same model again does not take him back.
    code.show(line: 7, flash: false)
    bench.view.model = model
    #expect(code.cursorLine == 7)
    bench.set { $0.canGoBack = false }
    #expect(code.cursorLine == 7 && code.text == long)

    bench.set { $0.line = 200 }
    #expect(code.cursorLine == 200)
    // Another file: its text, and its line.
    bench.set {
        $0.path = "AGENTS.md"
        $0.text = "# Rules\n\nOne.\nTwo.\n"
        $0.line = 3
    }
    #expect(code.text == "# Rules\n\nOne.\nTwo.\n" && code.language == .markdown && code.cursorLine == 3)
    #expect(text(bench.view, PeekID.language) == "Markdown" && text(bench.view, PeekID.path) == "AGENTS.md")
    bench.set { $0.line = nil }
    #expect(code.cursorLine == 3)
}

@MainActor @Test func a25b_theStatusAndAFileWithNoLanguage() throws {
    var model = PeekModel()
    model.path = "LICENSE"
    model.openPaths = ["LICENSE"]
    model.status = "Loading…"
    let bench = Bench(model)
    #expect(text(bench.view, PeekID.language) == "Plain text" && text(bench.view, PeekID.status) == "Loading…")
    #expect(textColor(bench.view, PeekID.status) == Theme.Color.mute && !isShown(bench.view, PeekID.host))
    #expect(text(bench.view, PeekID.path) == "LICENSE" && bench.code?.language == nil)
    let language = topFrame(try #require(find(bench.view, PeekID.language)), in: bench.view)
    let status = topFrame(try #require(find(bench.view, PeekID.status)), in: bench.view)
    #expect(abs(status.minX - language.maxX - Look.peekFootGap) <= 2)

    bench.set {
        $0.status = "The file could not be read: not found"
        $0.statusIsError = true
    }
    #expect(textColor(bench.view, PeekID.status) == Theme.Color.del)
}

@MainActor @Test func a25b_aLongPathAndManyTabsStayInsideThePanel() throws {
    var model = reference
    let deep = (1...30).map { "folder\($0)" }.joined(separator: "/") + "/the-name-of-the-file.ts"
    model.path = deep
    model.openPaths = (1...40).map { "src/file\($0).ts" } + [deep]
    let bench = Bench(model, size: NSSize(width: 900, height: 600))
    let view = bench.view
    let panel = topFrame(try #require(find(view, PeekID.panel)), in: view)
    let path = topFrame(try #require(find(view, PeekID.path)), in: view)
    let openFull = topFrame(try #require(find(view, PeekID.openFull)), in: view)
    #expect(path.maxX <= openFull.minX - Look.peekHeadGap + 1 && path.minX > panel.minX, "\(path) \(openFull)")
    #expect(isCut(view, PeekID.path), "cut at its start, the name shows")
    #expect(strays(view).isEmpty, "\(strays(view))")
    let (page, size) = blackPage(view, size: NSSize(width: 900, height: 600))
    try shoot(page, size: size, as: "a25b-narrow.png")
}
