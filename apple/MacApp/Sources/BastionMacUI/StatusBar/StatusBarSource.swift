import AppKit

// Card A932. Where the status bar takes its items. The fixture gives a
// `StatusBarSample`; the app's model feeds the bar through the same protocol
// (card A933: `AppStatusSource`).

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
    /// Card A933. What the owner chose to show: the bar draws only the
    /// items turned on there. The app's settings unless the source has its own.
    var settings: StatusBarSettings { get }
}

extension StatusBarSource {
    var settings: StatusBarSettings { .shared }
}

/// A source whose items are set from outside: the fixture's sample, and
/// tests. Each change of `items` calls `changed`.
@MainActor
final class StatusBarSample: StatusBarSource {
    var items: [StatusBarItem] {
        didSet { changed?() }
    }
    var changed: (@MainActor () -> Void)?
    /// Card A933. A test gives settings in defaults of its own.
    var settings: StatusBarSettings

    init(items: [StatusBarItem], settings: StatusBarSettings = .shared) {
        self.items = items
        self.settings = settings
    }
}

/// Card A933. The items of the bar on the screen, for the bar of the Settings
/// page: the source that `StatusBarPresenter` shows last, else the web's
/// sample (the fixture's). Its items only show: no click, no menu.
@MainActor
final class StatusBarMirror: StatusBarSource {
    private(set) var items: [StatusBarItem] = []
    var changed: (@MainActor () -> Void)?
    let settings: StatusBarSettings

    init(settings: StatusBarSettings) {
        self.settings = settings
        items = Self.read()
    }

    /// Takes the items of the bar on the screen again.
    func refresh() {
        items = Self.read()
        changed?()
    }

    private static func read() -> [StatusBarItem] {
        let items = StatusBarPresenter.shownSource?.items ?? Fixture.statusBarItems { _ in }
        return items.map { item in
            var item = item
            item.click = nil
            item.menu = nil
            return item
        }
    }
}
