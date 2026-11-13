import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Extra tests of card A27 for the body of the Changes drawer, beyond the
// acceptance tests in `A27ChangesDrawerTests.swift`.

/// A drawer in a window that is never shown, at the size of a drawer body.
@MainActor
private final class A27Bench {
    let view: ChangesDrawerView
    private var window: NSWindow?

    init(_ model: ChangesDrawerModel) {
        view = ChangesDrawerView(model: model)
        window = host(view, size: drawerBodySize)
    }

    var scroll: NSScrollView? { (find(view, ChangesID.diff) as? NSTableView)?.enclosingScrollView }

    func set(_ change: (inout ChangesDrawerModel) -> Void) {
        var model = view.model
        change(&model)
        view.model = model
        view.layoutSubtreeIfNeeded()
    }
}

private func a27LongDiff(_ lines: Int) -> [DiffHunk] {
    var text = "@@ -1,\(lines) +1,\(lines) @@\n"
    for index in 0..<lines { text += " context line \(index)\n" }
    return UnifiedDiff.parse(text)
}

/// A new model with the same selected file keeps the scroll place of the
/// diff; another selected file starts at the top.
@MainActor @Test func a27_theSameSelectedFileKeepsTheScrollPlace() throws {
    var model = ChangesDrawerModel()
    model.files = [ChangedFile(path: "a.ts", added: 1, removed: 1), ChangedFile(path: "b.ts", added: 1, removed: 1)]
    model.selectedPath = "a.ts"
    model.hunks = a27LongDiff(400)
    let bench = A27Bench(model)
    let scroll = try #require(bench.scroll)

    scroll.contentView.scroll(to: NSPoint(x: 0, y: 300))
    scroll.reflectScrolledClipView(scroll.contentView)
    #expect(abs(scroll.contentView.bounds.origin.y - 300) <= 1, "the diff scrolled")

    bench.set { $0.selectedPath = "a.ts" }
    #expect(abs(scroll.contentView.bounds.origin.y - 300) <= 1, "the same file keeps the scroll place")

    bench.set { $0.selectedPath = "b.ts" }
    #expect(abs(scroll.contentView.bounds.origin.y) <= 1, "another file starts at the top")
}

/// A tab in a line is drawn as four spaces.
@MainActor @Test func a27_aTabIsDrawnAsFourSpaces() throws {
    var model = ChangesDrawerModel()
    model.files = [ChangedFile(path: "a.ts", added: 1, removed: 1)]
    model.selectedPath = "a.ts"
    model.hunks = UnifiedDiff.parse("@@ -1 +1 @@\n-old\n+\tnew\n")
    let bench = A27Bench(model)

    let row = try #require(find(bench.view, ChangesID.diffRow(2)))
    let text = shownText(row)
    #expect(text.contains("    new"), "\(text)")
    #expect(!text.contains("\t"), "\(text)")
}
