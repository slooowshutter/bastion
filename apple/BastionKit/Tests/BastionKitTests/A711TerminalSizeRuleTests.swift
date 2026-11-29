import Foundation
import Testing

@testable import BastionKit

// Acceptance tests of card A711: the size rule of a terminal view of the Mac
// (CONTRACTS-7.md 11.4), as a table.

private typealias Size = TerminalSizeRule.Size

private let a = Size(cols: 80, rows: 24)
private let b = Size(cols: 100, rows: 30)
private let c = Size(cols: 120, rows: 40)
private let d = Size(cols: 132, rows: 50)

/// One call of the rule, with what it must return and `yielded` after it.
private enum Step {
    case frame(Size, sends: Size?)
    case owner(sends: Size?)
    case current(sends: Size?)
    case host(Size, take: Bool)
}

private struct Case {
    var name: String
    var fitted: Size
    /// Each step with `yielded` after it.
    var steps: [(Step, yielded: Bool)]
}

private let table: [Case] = [
    Case(name: "a host size that this Mac sent leaves sent, and is not taken", fitted: a, steps: [
        (.frame(b, sends: b), false),
        (.host(b, take: false), false),
        (.owner(sends: nil), false),
    ]),
    Case(name: "a host size in sent takes every older entry out with it", fitted: a, steps: [
        (.frame(b, sends: b), false),
        (.frame(c, sends: c), false),
        (.host(c, take: false), false),
        (.host(b, take: true), true),
    ]),
    Case(name: "a host size that is the fitted size ends the yield", fitted: a, steps: [
        (.host(b, take: true), true),
        (.host(a, take: false), false),
    ]),
    Case(name: "any other host size yields", fitted: a, steps: [
        (.host(a, take: false), false),
        (.host(c, take: true), true),
        (.host(b, take: true), true),
    ]),
    Case(name: "a frame change while yielded sends the frame", fitted: a, steps: [
        (.host(b, take: true), true),
        (.frame(c, sends: c), false),
        (.host(c, take: false), false),
    ]),
    Case(name: "a frame change to the host size while yielded sends nothing and ends the yield", fitted: a, steps: [
        (.host(b, take: true), true),
        (.frame(b, sends: nil), false),
    ]),
    Case(name: "a frame change to the host size, not yielded, sends nothing", fitted: a, steps: [
        (.host(a, take: false), false),
        (.frame(a, sends: nil), false),
    ]),
    Case(name: "a frame change to another size, not yielded, sends it", fitted: a, steps: [
        (.host(a, take: false), false),
        (.frame(b, sends: b), false),
    ]),
    Case(name: "the owner uses a yielded view: it sends its fitted size", fitted: a, steps: [
        (.host(b, take: true), true),
        (.owner(sends: a), false),
        (.host(a, take: false), false),
        (.owner(sends: nil), false),
    ]),
    Case(name: "the owner uses a view whose fitted size the host does not have", fitted: a, steps: [
        (.owner(sends: a), false),
    ]),
    Case(name: "the owner uses a view that has the host size: nothing", fitted: a, steps: [
        (.host(a, take: false), false),
        (.owner(sends: nil), false),
    ]),
    Case(name: "a stream that becomes current while yielded sends nothing", fitted: a, steps: [
        (.host(b, take: true), true),
        (.current(sends: nil), true),
    ]),
    Case(name: "a stream that becomes current with the host size sends nothing", fitted: a, steps: [
        (.host(a, take: false), false),
        (.current(sends: nil), false),
    ]),
    Case(name: "a stream that becomes current empties sent, then sends the fitted size", fitted: a, steps: [
        (.host(a, take: false), false),
        (.frame(b, sends: b), false),
        (.frame(c, sends: c), false),
        (.current(sends: c), false),
        // b left sent with the new connection: from the host it is another device's size.
        (.host(b, take: true), true),
    ]),
]

private func run(_ step: Step, on rule: inout TerminalSizeRule) -> (Bool, String) {
    switch step {
    case .frame(let size, let sends):
        let got = rule.frameChanged(fitted: size)
        return (got == sends, "frameChanged(\(size)) gave \(String(describing: got)), not \(String(describing: sends))")
    case .owner(let sends):
        let got = rule.ownerUsed()
        return (got == sends, "ownerUsed() gave \(String(describing: got)), not \(String(describing: sends))")
    case .current(let sends):
        let got = rule.becameCurrent()
        return (got == sends, "becameCurrent() gave \(String(describing: got)), not \(String(describing: sends))")
    case .host(let size, let take):
        let got = rule.hostSize(size)
        return (got == take, "hostSize(\(size)) gave \(got), not \(take)")
    }
}

@Test func a711_sizeRule() {
    for row in table {
        var rule = TerminalSizeRule(fitted: row.fitted)
        #expect(!rule.yielded, "\(row.name): a new view is not yielded")
        for (number, (step, yielded)) in row.steps.enumerated() {
            let (ok, text) = run(step, on: &rule)
            #expect(ok, "\(row.name), step \(number + 1): \(text)")
            #expect(rule.yielded == yielded, "\(row.name), step \(number + 1): yielded is \(rule.yielded)")
        }
    }
}

@Test func a711_burstDoesNotYield() {
    var rule = TerminalSizeRule(fitted: a)
    let tookFirst = rule.hostSize(a)
    #expect(!tookFirst)
    // A live resize of the window: three sizes, then their three upserts in order.
    #expect(rule.frameChanged(fitted: b) == b)
    #expect(rule.frameChanged(fitted: c) == c)
    #expect(rule.frameChanged(fitted: d) == d)
    for size in [b, c, d] {
        let took = rule.hostSize(size)
        #expect(!took, "the upsert of \(size) was sent by this Mac")
        #expect(!rule.yielded)
    }
    #expect(rule.ownerUsed() == nil, "the host has the fitted size")
}

@Test func a711_aSizeEqualToTheHostIsNeverSent() {
    var rule = TerminalSizeRule(fitted: a)
    let tookFirst = rule.hostSize(a)
    #expect(!tookFirst)
    #expect(rule.frameChanged(fitted: a) == nil)
    #expect(rule.becameCurrent() == nil)
    #expect(rule.ownerUsed() == nil)
}

/// The Mac sent its size, another device's size came first, then the Mac's
/// own upsert: the size in effect is the Mac's again, so the yield ends
/// (11.4, the row "`s` is in `sent`").
@Test func a711_ownUpsertAfterAnother() {
    var rule = TerminalSizeRule(fitted: a)
    #expect(rule.frameChanged(fitted: b) == b)
    let tookOther = rule.hostSize(c)
    #expect(tookOther, "another device's size is taken")
    #expect(rule.yielded)
    let tookOwn = rule.hostSize(b)
    #expect(!tookOwn, "the Mac's own size, back from the host")
    #expect(!rule.yielded, "b is the fitted size: the yield ends")
    #expect(rule.ownerUsed() == nil, "the host has the fitted size")

    // An own size that is no longer the fitted one leaves the yield as it is,
    // so the view takes it (11.4, the paragraph after the review, point 2).
    var older = TerminalSizeRule(fitted: a)
    #expect(older.frameChanged(fitted: b) == b)
    #expect(older.frameChanged(fitted: c) == c)
    let tookD = older.hostSize(d)
    #expect(tookD)
    let tookB = older.hostSize(b)
    #expect(tookB, "yielded stays true, so the view takes its own older size")
    #expect(older.yielded, "b is not the fitted size c")
}
