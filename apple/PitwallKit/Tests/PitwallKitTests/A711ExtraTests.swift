import Foundation
import Testing

@testable import PitwallKit

// Extra tests of card A711. They cover the rows of the 11.4 table that the
// acceptance tests reach only inside their loop, the points decided after the
// review of A711, and a random model of the host and one view.

private typealias Size = TerminalSizeRule.Size

private let a = Size(cols: 80, rows: 24)
private let b = Size(cols: 100, rows: 30)
private let c = Size(cols: 120, rows: 40)
private let d = Size(cols: 132, rows: 50)

/// `fitted` as the rule keeps it: within `Limits`.
private func limited(_ size: Size) -> Size {
    Size(
        cols: min(max(size.cols, Limits.minTerminalSize), Limits.maxTerminalSize),
        rows: min(max(size.rows, Limits.minTerminalSize), Limits.maxTerminalSize)
    )
}

/// A tiny deterministic generator, so a failing random run can be repeated.
private struct Generator {
    private var state: UInt64

    init(seed: UInt64) {
        self.state = seed
    }

    mutating func next(_ bound: Int) -> Int {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Int(state >> 33) % bound
    }
}

@Test func a711_currentEmptiesSentThenSendsFitted() {
    var rule = TerminalSizeRule(fitted: a)
    #expect(rule.frameChanged(fitted: b) == b)
    #expect(rule.frameChanged(fitted: c) == c)
    #expect(rule.sent == [b, c])
    // A new connection: b is forgotten with the older entry, c is sent again.
    #expect(rule.becameCurrent() == c)
    #expect(rule.sent == [c])
}

@Test func a711_currentWhileYieldedKeepsTheYield() {
    var rule = TerminalSizeRule(fitted: a)
    let took = rule.hostSize(b)
    #expect(took)
    #expect(rule.becameCurrent() == nil)
    #expect(rule.yielded, "a reconnect does not take the size back while yielded")
}

@Test func a711_ownerUsedWhileYieldedSendsFittedAndEndsTheYield() {
    var rule = TerminalSizeRule(fitted: a)
    let took = rule.hostSize(b)
    #expect(took)
    #expect(rule.yielded)
    #expect(rule.ownerUsed() == a, "the frame's size, not the yield's")
    #expect(!rule.yielded)

    // When the frame's size is already on its way, the click sends nothing:
    // the host will have it. The yield still ends (point 1 of the review).
    var inflight = TerminalSizeRule(fitted: a)
    #expect(inflight.frameChanged(fitted: c) == c)
    let tookB = inflight.hostSize(b)
    #expect(tookB)
    #expect(inflight.yielded)
    #expect(inflight.ownerUsed() == nil)
    #expect(!inflight.yielded)
    #expect(inflight.sent == [c])
}

@Test func a711_frameToTheHostSizeWhileYieldedOnlyEndsTheYield() {
    var rule = TerminalSizeRule(fitted: a)
    let took = rule.hostSize(b)
    #expect(took)
    #expect(rule.yielded)
    // The frame now fits the size the host has: nothing to send, and the
    // Mac's own size is back.
    #expect(rule.frameChanged(fitted: b) == nil)
    #expect(!rule.yielded)
    #expect(rule.sent.isEmpty)
}

@Test func a711_frameToAnotherSizeWhileYieldedSendsAndEndsTheYield() {
    var rule = TerminalSizeRule(fitted: a)
    let took = rule.hostSize(b)
    #expect(took)
    #expect(rule.yielded)
    #expect(rule.frameChanged(fitted: c) == c)
    #expect(!rule.yielded)
    let tookC = rule.hostSize(c)
    #expect(!tookC, "c was sent by this view")
}

@Test func a711_hostUpsertPrunesEveryOlderEntry() {
    var rule = TerminalSizeRule(fitted: a)
    #expect(rule.frameChanged(fitted: b) == b)
    #expect(rule.frameChanged(fitted: c) == c)
    #expect(rule.frameChanged(fitted: d) == d)
    #expect(rule.sent == [b, c, d])
    let tookC = rule.hostSize(c)
    #expect(!tookC)
    #expect(rule.sent == [d], "c and the older b leave; d stays in flight")
    #expect(!rule.yielded, "c is not the fitted a")
}

/// A burst that comes back to the start size sends it again: the comparison is
/// with the size that the host will have once the burst lands, not with the
/// old host size (finding 1 of the review, point 1).
@Test func a711_burstBackToTheStartSizeSendsIt() {
    var rule = TerminalSizeRule(fitted: a)
    let tookA0 = rule.hostSize(a)
    #expect(!tookA0)
    #expect(rule.frameChanged(fitted: b) == b)
    #expect(rule.frameChanged(fitted: c) == c)
    #expect(rule.frameChanged(fitted: a) == a, "a is not the size the host will have: c is")
    #expect(rule.sent == [b, c, a])
    for size in [b, c, a] {
        let sent = rule.hostSize(size)
        #expect(!sent, "\(size) was sent by this view")
    }
    #expect(rule.sent.isEmpty)
    #expect(!rule.yielded)
    #expect(rule.ownerUsed() == nil, "the host has the fitted size")
}

/// A yielded view that takes one of this Mac's own older sizes that comes
/// back: the yield stays and the view takes it (finding 2, point 2).
@Test func a711_yieldedViewTakesAnOlderOwnSizeThatComesBack() {
    var rule = TerminalSizeRule(fitted: a)
    let tookA0 = rule.hostSize(a)
    #expect(!tookA0)
    #expect(rule.frameChanged(fitted: b) == b)
    #expect(rule.frameChanged(fitted: c) == c)
    let tookD = rule.hostSize(d)
    #expect(tookD, "another device's size yields")
    #expect(rule.yielded)
    let tookB = rule.hostSize(b)
    #expect(tookB, "b is an older own size: the view takes it while it stays yielded")
    #expect(rule.yielded, "b is not the fitted size c")
    #expect(rule.sent == [c], "b and every older entry leave sent")
}

/// `fitted` stays within `Limits`: a frame outside them counts as the nearest
/// size inside (point 3).
@Test func a711_frameOutsideLimitsCountsAsTheNearestSize() {
    var rule = TerminalSizeRule(fitted: a)
    let tookA0 = rule.hostSize(a)
    #expect(!tookA0)
    let zero = Size(cols: 0, rows: 0)
    #expect(rule.frameChanged(fitted: zero) == Size(cols: Limits.minTerminalSize, rows: Limits.minTerminalSize))
    let huge = Size(cols: 1_001, rows: 5)
    #expect(rule.frameChanged(fitted: huge) == Size(cols: Limits.maxTerminalSize, rows: 5))
    let tookHuge = rule.hostSize(Size(cols: Limits.maxTerminalSize, rows: 5))
    #expect(!tookHuge, "the huge frame was sent, clamped")

    // The clamp applies at the init too.
    var fromZero = TerminalSizeRule(fitted: zero)
    #expect(fromZero.ownerUsed() == Size(cols: Limits.minTerminalSize, rows: Limits.minTerminalSize))
}

/// Fault "`frameChanged` sets `fitted` only when it sends". After point 1 the
/// rows keep `fitted` equal to the size the host will have whenever nothing is
/// in flight and the view is not yielded, so the fault is not observable from
/// the outside. This walks the frozen sequence: the frame back to the start
/// size is sent, and the view ends quiet.
@Test func a711_frameChangeKeepsTheFrameEvenWhenItSendsNothing() {
    var rule = TerminalSizeRule(fitted: a)
    let tookA0 = rule.hostSize(a)
    #expect(!tookA0)
    #expect(rule.frameChanged(fitted: b) == b)
    #expect(rule.frameChanged(fitted: a) == a)
    let tookB = rule.hostSize(b)
    #expect(!tookB)
    let tookA = rule.hostSize(a)
    #expect(!tookA)
    #expect(rule.ownerUsed() == nil)
    #expect(rule.sent.isEmpty)
}

/// Fault "`hostSize` row 1 uses `lastIndex(of:)`": a burst that comes back to
/// an earlier size must take that entry and every older one, not the newest.
@Test func a711_burstBackToAnEarlierSizePrunesFromTheFirst() {
    var rule = TerminalSizeRule(fitted: a)
    let tookA0 = rule.hostSize(a)
    #expect(!tookA0)
    #expect(rule.frameChanged(fitted: b) == b)
    #expect(rule.frameChanged(fitted: c) == c)
    #expect(rule.frameChanged(fitted: b) == b)
    #expect(rule.sent == [b, c, b])
    let tookB0 = rule.hostSize(b)
    #expect(!tookB0, "the first b leaves, with nothing older")
    #expect(rule.sent == [c, b])
    let tookC = rule.hostSize(c)
    #expect(!tookC)
    #expect(!rule.yielded)
    let tookB1 = rule.hostSize(b)
    #expect(!tookB1)
    #expect(rule.sent.isEmpty)
    #expect(!rule.yielded)
}

/// Fault "`becameCurrent` empties `sent` only when it sends": a new connection
/// empties `sent` even when the view is yielded and sends nothing.
@Test func a711_becameCurrentEmptiesSentEvenWhenItSendsNothing() {
    var rule = TerminalSizeRule(fitted: a)
    #expect(rule.frameChanged(fitted: b) == b)
    #expect(rule.sent == [b])
    let tookC = rule.hostSize(c)
    #expect(tookC, "another device's size yields")
    #expect(rule.yielded)
    #expect(rule.becameCurrent() == nil)
    #expect(rule.sent.isEmpty, "a new connection empties sent even when it sends nothing")
    #expect(rule.yielded)
}

/// 20,000 runs of 12 steps of a small model: the host keeps a terminal size
/// `pty`, the view shows the taken size while yielded and its frame otherwise.
/// At the end of a run, when nothing is on its way, the view must show the
/// host's size or be yielded: it is never stuck.
@Test func a711_randomSystemNeverStaysStuck() {
    let sizes = [a, b, c, d, Size(cols: 90, rows: 25), Size(cols: 111, rows: 33)]
    var generator = Generator(seed: 0xA711_5EED)
    for run in 0..<20_000 {
        var rule = TerminalSizeRule(fitted: a)
        var fitted = a
        var pty = a
        var taken = a
        for _ in 0..<12 {
            switch generator.next(5) {
            case 0:
                let f = sizes[generator.next(sizes.count)]
                fitted = limited(f)
                _ = rule.frameChanged(fitted: f)
            case 1:
                _ = rule.ownerUsed()
            case 2:
                _ = rule.becameCurrent()
            case 3:
                let s = sizes[generator.next(sizes.count)]
                if rule.hostSize(s) { taken = s }
                pty = s
            default:
                if let s = rule.sent.first {
                    if rule.hostSize(s) { taken = s }
                    pty = s
                }
            }
        }
        let viewed = rule.yielded ? taken : fitted
        if rule.sent.isEmpty {
            #expect(
                rule.yielded || viewed == pty,
                "run \(run): the view shows \(viewed), the host has \(pty), and it is not yielded"
            )
        }
    }
}
