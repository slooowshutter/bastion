import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a3692_theHeaderWrapsItsCountsBeforeItCutsTheirWords() throws {
    let bench = try A2207Bench(A959States())
    let tokens = bench.model.look.tokens
    let kinds = HomeOverviewData.kinds(bench.entries)
    try #require(kinds.count == 3)
    let header = HomeOverviewHead(title: "Needs you", count: bench.entries.count,
                                  button: ("Open Needs you", HomeOverviewID.openNeedsYou, { bench.model.page = .needsYou })) {
        DashboardFlow(spacing: HomeOverviewMetrics.tagGap, lineSpacing: HomeOverviewMetrics.tagGap) {
            ForEach(kinds, id: \.kind) { kind in
                NotionTag("\(kind.count) \(kind.kind.label.lowercased())", tone: kind.kind.tone)
            }
        }
    }.notionTokens(tokens)
    func height(at width: CGFloat) throws -> CGFloat {
        let view = NSHostingView(rootView: header.frame(width: width, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            .background(Color(tokens.work.color())))
        let size = view.fittingSize
        let png = try Snapshotter.png(of: view, size: size, scale: 1)
        Attachment.record(png, named: "a3692-head-\(Int(width)).png")
        #expect(size.width == width && size.height > 0)
        return size.height
    }
    let full = try height(at: 720)
    let compact = try height(at: 320)
    let tight = try height(at: 196)
    #expect(compact > full)
    #expect(tight > compact)
}
