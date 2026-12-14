import AppKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a3892_clearEdgeUsesTheClosestSafeLineWithoutSplittingOverlappingLabels() {
    func adjust(_ top: CGFloat, spare: CGFloat = 16) -> CGFloat {
        TourChatEdge.adjustment(top: top, blocks: [
            CGRect(x: 0, y: 30, width: 90, height: 20),
            CGRect(x: 0, y: 20, width: 80, height: 15),
            CGRect(x: 0, y: 56, width: 80, height: 17),
        ], spare: spare)
    }
    #expect(adjust(0) == 0)
    #expect(adjust(16) == 0)
    #expect(adjust(20) == 0)
    #expect(adjust(31) == -11)
    #expect(adjust(31, spare: 0) == 19)
    #expect(adjust(38) == 12)
    #expect(adjust(53) == 0)
    #expect(adjust(63) == -7)
}

@MainActor @Test func a3892_repositioningKeepsTheSampleChatAtTheEndUntilItIsScrolledByHand() async throws {
    let bench = try A962Bench()
    defer { bench.finish() }
    bench.tour.setPlaying(false)
    bench.tour.start(at: .changes)
    try await bench.done(.changes)
    let list = try #require(bench.scene.controller.chat?.slots[TourSample.chatID]?.pane.list)
    let scroll = try #require(descendant(NSScrollView.self, of: list))
    let table = try #require(scroll.documentView as? NSTableView)
    let clip = scroll.contentView
    func placed() async {
        bench.tour.refresh()
        await withCheckedContinuation { wait in DispatchQueue.main.async { wait.resume() } }
    }
    list.scrollToBottom()
    await placed()
    let inset = scroll.contentInsets.bottom
    let top = clip.bounds.minY
    #expect(top > 0)
    let blocks = TourChatEdge.blocks(in: table)
    #expect(!blocks.isEmpty)
    let cut = blocks.filter { $0.minY < top && $0.maxY > top }
    #expect(cut.isEmpty, "top \(top), end \(table.frame.height + inset - clip.bounds.height), inset \(inset), cut \(cut)")
    await placed()
    #expect(scroll.contentInsets.bottom == inset)
    #expect(clip.bounds.minY == top)
    clip.scroll(to: .zero)
    scroll.reflectScrolledClipView(clip)
    let manual = clip.bounds.minY
    await placed()
    #expect(clip.bounds.minY == manual && manual < top)
}
