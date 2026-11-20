import AppKit

// Card A932. Where the status bar takes its items. The fixture gives a
// `StatusBarSample`; the app's model feeds the bar through the same protocol.

/// What the status bar shows now, and a call when that changes.
@MainActor
protocol StatusBarSource: AnyObject {
    /// The items now, in any order: the bar draws them in the order of
    /// `StatusBarItem.ID.allCases`. An id that is missing, or whose text is
    /// empty, is not drawn; an id given twice is drawn once, the first.
    var items: [StatusBarItem] { get }
    /// Set by the bar when it shows this source. The source calls it after
    /// each change of `items`.
    var changed: (@MainActor () -> Void)? { get set }
}

/// A source whose items are set from outside: the fixture's sample, and
/// tests. Each change of `items` calls `changed`.
@MainActor
final class StatusBarSample: StatusBarSource {
    var items: [StatusBarItem] {
        didSet { changed?() }
    }
    var changed: (@MainActor () -> Void)?

    init(items: [StatusBarItem]) {
        self.items = items
    }
}
