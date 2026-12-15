import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

@MainActor @Test func a3617_allLedgerChoicesStaySeparateWhenResizing() throws {
    let bench = LedgerBench(UsageSheetModel())
    let ledger = bench.sheet
    let ids = UsageView.allCases.map { UsageSheetID.tab($0) }
    for view in UsageView.allCases {
        bench.set {
            $0.view = view
            $0.cut = true
            $0.range = .week
        }
        let visible = ids + [UsageSheetID.split, UsageSheetID.grain, UsageSheetID.gridSource, UsageSheetID.range].filter { isShown(ledger, $0) }
        for width in [CGFloat(290), CGFloat(205), LedgerBench.width] {
            ledger.frame.size.width = width
            ledger.layoutSubtreeIfNeeded()
            var frames = [NSRect]()
            for id in visible {
                let control = try #require(find(ledger, id))
                let frame = topFrame(control, in: ledger)
                #expect(ledger.bounds.contains(frame) && !frame.isEmpty, "\(view) \(width) \(id) \(frame)")
                #expect(frames.allSatisfy { !$0.intersects(frame) }, "Overlap in \(view) at \(width) on \(id)")
                frames.append(frame)
            }
            let status = topFrame(try #require(find(ledger, UsageSheetID.status)), in: ledger)
            let note = try #require(find(ledger, UsageSheetID.note) as? NSTextField)
            #expect(isShown(ledger, UsageSheetID.note) && ledger.bounds.contains(note.frame))
            let required = try #require(note.cell?.cellSize(forBounds: ledger.bounds).height)
            #expect(note.frame.height >= required)
            #expect(frames.allSatisfy { $0.maxY < status.minY } && status.maxY < note.frame.minY)
            if width == LedgerBench.width {
                #expect(frames.allSatisfy { $0.maxY <= UsageLedgerMetrics.rowHeight })
            } else {
                let range = try #require(frames.last)
                #expect(range.minY > UsageLedgerMetrics.tabsPadding)
            }
        }
    }
    #expect(bench.seen.actions.isEmpty)
}

@MainActor @Test func a3617_wrappedPickersAndTabsStillSendOnlyTheirOwnAction() throws {
    let bench = LedgerBench(UsageSheetModel())
    let ledger = bench.sheet
    ledger.frame.size.width = 290
    bench.set {
        $0.view = .tokens
        $0.range = .week
        $0.cut = true
    }
    #expect(press(ledger, UsageSheetID.tab(.hours)))
    #expect(pickItem(menuOf(ledger, UsageSheetID.grain), "hour"))
    #expect(pickItem(menuOf(ledger, UsageSheetID.split), "model"))
    #expect(pickItem(menuOf(ledger, UsageSheetID.range), "month"))
    #expect(bench.seen.actions == [.selectView(.hours), .selectGrain(.hour), .selectSplit(.model), .selectRange(.month)])
    #expect(ledger.model.view == .tokens && ledger.model.range == .week)
    Attachment.record(try Snapshotter.png(of: ledger, size: ledger.frame.size), named: "a3617-wrapped.png")
}
