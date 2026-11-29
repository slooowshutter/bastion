import AppKit
import ObjectiveC
import Testing

// Card A957. The owner's rule: no test takes the screen. No window of the
// test process on his display, no focus taken. The tests draw their windows
// off the screen; this watcher fails the run when one of them comes on it
// anyway. It is installed once for the run, by `keepTheMainLoop()`
// (LeadMainLoop.swift), the first time a test hosts a view.
//
// A window counts when AppKit or the window server says a person can see
// it: ordered in, alpha above 0, more than 2 points each way, on a display.
// The test process runs with the activation policy "prohibited" and the
// window server lists none of its windows today; AppKit's own view is what
// a later policy, or a window of another kind, would show. It is seen in
// four ways:
// - `-[NSWindow orderWindow:relativeTo:]`, which every order goes through,
//   is wrapped. It runs in the test that orders the window, so it knows that
//   test (`Test.current`) and checks the window at once, as AppKit has it
//   and as the window server lists it.
// - Every 0.1 s, the window server's list of on-screen windows of this
//   process (`CGWindowListCopyWindowInfo`) is read on a queue of its own.
// - Every second, AppKit's windows (`NSApp.windows`) are looked at on the
//   main thread. These two catch a window that becomes visible later (its
//   alpha raised, or moved onto a display); its test is the one that last
//   ordered it in.
// - `NSApp.activate` is wrapped (its caller's test), and the app becoming
//   active is observed.
//
// Each finding is an issue at once (`Issue.record`). It is recorded in its
// test when the watcher runs inside that test; otherwise its message names
// the test and the run fails as "«unknown»".

/// A window of the window server's list (`CGWindowListCopyWindowInfo`).
struct A957ListedWindow: Equatable, Sendable {
    var number: Int
    var pid: pid_t
    var alpha: Double
    /// In the window server's coordinates: points, from the top left of the main display.
    var bounds: CGRect
    var isOnScreen: Bool

    init(number: Int, pid: pid_t, alpha: Double, bounds: CGRect, isOnScreen: Bool) {
        self.number = number
        self.pid = pid
        self.alpha = alpha
        self.bounds = bounds
        self.isOnScreen = isOnScreen
    }

    /// One entry of the list; nil when it lacks a number, an owner or bounds.
    init?(_ info: [String: Any]) {
        guard let number = info[kCGWindowNumber as String] as? Int, let pid = info[kCGWindowOwnerPID as String] as? Int,
            let box = info[kCGWindowBounds as String] as? NSDictionary, let bounds = CGRect(dictionaryRepresentation: box as CFDictionary)
        else { return nil }
        self.init(
            number: number, pid: pid_t(pid), alpha: info[kCGWindowAlpha as String] as? Double ?? 1, bounds: bounds,
            isOnScreen: info[kCGWindowIsOnscreen as String] as? Bool ?? false)
    }
}

/// A window of the tests seen on the screen, or the app taking the focus.
struct A957Finding: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case window(number: Int)
        case activation
    }

    var kind: Kind
    /// The test that ordered the window in (or asked for the focus); nil when not known.
    var test: String?
    /// The window's class, title and frame, as AppKit has them; empty for an activation.
    var window: String
    var time: Date

    var message: String {
        let by = test.map { "by \($0)" } ?? "by a test that is not known (at \(time.formatted(.iso8601)))"
        switch kind {
        case .window: return "A957: a window of the tests came on the owner's screen \(by): \(window)"
        case .activation: return "A957: the tests' app took the focus (NSApp became active) \(by)"
        }
    }
}

/// The watcher's rule and its memory, apart from AppKit, so a test gives it a stubbed list of windows.
@MainActor
final class A957Watch {
    /// Who gets each finding: in the run, `Issue.record`.
    var report: @MainActor (A957Finding) -> Void
    /// The displays' bounds, in the window server's coordinates.
    var displays: @MainActor () -> [CGRect]
    /// A window's class, title and frame by its number; nil when AppKit has no such window.
    var describe: @MainActor (Int) -> String?
    let pid: pid_t
    /// The test that last ordered each window in, by window number.
    private(set) var orderedBy: [Int: String] = [:]
    /// The last order of each window seen (true: in), for the test of the wrap.
    private(set) var lastOrder: [Int: Bool] = [:]
    /// The test that last asked for the focus.
    private(set) var activatedBy: String?
    /// The windows reported, each once.
    private var reported: Set<Int> = []
    private(set) var findings: [A957Finding] = []

    init(
        pid: pid_t = getpid(), report: @escaping @MainActor (A957Finding) -> Void, displays: @escaping @MainActor () -> [CGRect] = A957Watch.screens,
        describe: @escaping @MainActor (Int) -> String? = A957Watch.window
    ) {
        self.pid = pid
        self.report = report
        self.displays = displays
        self.describe = describe
    }

    /// The windows of `pid` that a person sees: ordered in, not see-through (alpha above 0), more than a
    /// helper's 2 points each way, and on some display. The list and the displays are in one coordinate space:
    /// the window server's, or AppKit's (`appKit`).
    nonisolated static func seen(_ list: [A957ListedWindow], pid: pid_t, displays: [CGRect]) -> [A957ListedWindow] {
        list.filter { window in
            window.pid == pid && window.isOnScreen && window.alpha > 0 && window.bounds.width > 2 && window.bounds.height > 2
                && displays.contains { !$0.intersection(window.bounds).isEmpty }
        }
    }

    /// A window was ordered (`in`: into the window list) by the test running now, if any.
    func ordered(_ number: Int, in into: Bool, test: String? = A957Watch.currentTest) {
        lastOrder[number] = into
        if into, let test { orderedBy[number] = test }
    }

    /// The window server's list now: each window of ours that a person sees is a finding, once.
    func scan(_ list: [A957ListedWindow], test: String? = nil) {
        for window in Self.seen(list, pid: pid, displays: displays()) where reported.insert(window.number).inserted {
            let finding = A957Finding(
                kind: .window(number: window.number), test: test ?? orderedBy[window.number],
                window: describe(window.number) ?? "window \(window.number) at \(window.bounds), alpha \(window.alpha)", time: Date())
            findings.append(finding)
            report(finding)
        }
    }

    /// A test asked for the focus. Whether the app then takes it is `becameActive`; the ask is kept for the
    /// end of the run's line, as the app of the tests (no bundle) may not be given the focus at all.
    func askedForFocus(test: String? = A957Watch.currentTest) {
        activatedBy = test ?? activatedBy
    }

    /// The app became active: a finding, with the test that last asked for it.
    func becameActive(test: String? = A957Watch.currentTest) {
        let finding = A957Finding(kind: .activation, test: test ?? activatedBy, window: "", time: Date())
        findings.append(finding)
        report(finding)
    }

    /// The test running here: its name, with its suite's when it has one.
    nonisolated static var currentTest: String? {
        guard let test = Test.current else { return nil }
        return test.id.nameComponents.joined(separator: ".")
    }

    /// AppKit's windows as a list of the same form, in AppKit's coordinates (`appKitScreens`): on the screen
    /// when ordered in (`isVisible`).
    static func appKit(_ windows: [NSWindow], pid: pid_t = getpid()) -> [A957ListedWindow] {
        windows.map { A957ListedWindow(number: $0.windowNumber, pid: pid, alpha: $0.alphaValue, bounds: $0.frame, isOnScreen: $0.isVisible) }
    }

    /// The visible area of each screen, in AppKit's coordinates.
    static func appKitScreens() -> [CGRect] {
        NSScreen.screens.map(\.visibleFrame)
    }

    /// AppKit's windows now: each one a person sees is a finding, once (with the window server's list).
    func scanAppKit(_ windows: [NSWindow], test: String? = nil) {
        let displays = self.displays
        self.displays = A957Watch.appKitScreens
        defer { self.displays = displays }
        scan(A957Watch.appKit(windows, pid: pid), test: test)
    }

    /// The bounds of each active display.
    static func screens() -> [CGRect] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return [] }
        return ids.prefix(Int(count)).map { CGDisplayBounds($0) }
    }

    /// "NSWindow “Settings” at (0.0, 0.0, 1000.0, 780.0), alpha 1.0".
    static func window(_ number: Int) -> String? {
        guard let window = NSApp?.window(withWindowNumber: number) else { return nil }
        return "\(type(of: window)) “\(window.title)” at \(window.frame), alpha \(window.alphaValue)"
    }
}

/// The run's watcher, its wraps and its scan.
@MainActor
enum A957Watcher {
    private(set) static var watch: A957Watch?
    private static var timer: DispatchSourceTimer?
    private static var appKitTimer: DispatchSourceTimer?

    /// Every second, on the main queue: AppKit's windows.
    nonisolated private static func appKitScanner() -> DispatchSourceTimer {
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + .seconds(1), repeating: .seconds(1), leeway: .milliseconds(200))
        timer.setEventHandler {
            let start = DispatchTime.now().uptimeNanoseconds
            MainActor.assumeIsolated {
                guard let app = NSApp else { return }
                A957Watcher.watch?.scanAppKit(app.windows)
            }
            A957Cost.addMain(DispatchTime.now().uptimeNanoseconds - start)
        }
        timer.resume()
        return timer
    }

    /// Starts the watcher, once for the run.
    static func start() {
        guard watch == nil else { return }
        let watch = A957Watch(report: { finding in
            A957Cost.count(finding)
            FileHandle.standardError.write(Data("\(finding.message)\n".utf8))
            Issue.record(Comment(rawValue: finding.message))
        })
        self.watch = watch
        wrapOrdering()
        wrapActivation()
        observeActivation()
        timer = scanner(pid: watch.pid)
        appKitTimer = appKitScanner()
        sayAtTheEnd()
    }

    /// One line at the end of the run: what the watcher cost and found. The process ends off the main actor.
    nonisolated private static func sayAtTheEnd() {
        atexit {
            let (scans, seconds) = A957Cost.read()
            let (looks, mainSeconds) = A957Cost.readMain()
            let found = A957Cost.found
            FileHandle.standardError.write(Data(String(
                format: "A957: the screen watcher read the window list %d times in %.2f s of its own queue, and AppKit's windows %d times in %.3f s of the main thread; it found %d windows and %d activations\n",
                scans, seconds, looks, mainSeconds, found.windows, found.activations).utf8))
            FileHandle.standardError.write(Data("A957: windows ordered in, by test (none seen by a person unless found above): \(A957Cost.list(A957Cost.orders))\n".utf8))
            FileHandle.standardError.write(Data("A957: asks for the focus, by test: \(A957Cost.list(A957Cost.asks))\n".utf8))
        }
    }

    /// Runs `body` on the main actor: at once on the main thread (AppKit's calls and notifications come there),
    /// else as the next main job.
    nonisolated private static func onMain(_ body: @escaping @MainActor @Sendable () -> Void) {
        if Thread.isMainThread {
            MainActor.assumeIsolated { body() }
        } else {
            DispatchQueue.main.async { MainActor.assumeIsolated { body() } }
        }
    }

    /// The app becoming active, with the test where AppKit says so (if any).
    nonisolated private static func observeActivation() {
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: nil) { _ in
            let test = A957Watch.currentTest
            onMain { A957Watcher.watch?.becameActive(test: test) }
        }
    }

    /// Every 0.1 s, on a queue of its own: the on-screen windows of `pid` in the window server's list, given to
    /// the watch on the main actor when there is one.
    nonisolated private static func scanner(pid: pid_t) -> DispatchSourceTimer {
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "a957.screen", qos: .utility))
        timer.schedule(deadline: .now(), repeating: .milliseconds(100), leeway: .milliseconds(20))
        timer.setEventHandler {
            let start = DispatchTime.now().uptimeNanoseconds
            let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? [])
                .compactMap(A957ListedWindow.init).filter { $0.pid == pid }
            A957Cost.add(DispatchTime.now().uptimeNanoseconds - start)
            guard !list.isEmpty else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { A957Watcher.watch?.scan(list) } }
        }
        timer.resume()
        return timer
    }

    /// Wraps `-[NSWindow orderWindow:relativeTo:]`: the order goes on as before, then the watcher learns which
    /// test ordered which window, and checks at once whether a person now sees it.
    nonisolated private static func wrapOrdering() {
        let selector = #selector(NSWindow.order(_:relativeTo:))
        guard let method = class_getInstanceMethod(NSWindow.self, selector) else { return }
        typealias Order = @convention(c) (NSWindow, Selector, Int, Int) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: Order.self)
        let wrapped: @convention(block) (NSWindow, Int, Int) -> Void = { window, place, other in
            original(window, selector, place, other)
            let test = A957Watch.currentTest
            // AppKit orders a window on the main thread; one ordered elsewhere is read as before, through KVC (no
            // actor check there), so the watcher never traps in the place of the finding.
            let number = Thread.isMainThread
                ? MainActor.assumeIsolated { window.windowNumber } : (window.value(forKey: "windowNumber") as? Int ?? 0)
            let into = place != NSWindow.OrderingMode.out.rawValue
            // The window server's entry of this window now: whether a person sees it.
            let list = (CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(max(0, number))) as? [[String: Any]] ?? [])
                .compactMap(A957ListedWindow.init)
            if into { A957Cost.orderedIn(test) }
            onMain {
                A957Watcher.watch?.ordered(number, in: into, test: test)
                guard into else { return }
                A957Watcher.watch?.scan(list, test: test)
                A957Watcher.watch?.scanAppKit([window], test: test)
            }
        }
        method_setImplementation(method, imp_implementationWithBlock(wrapped))
    }

    /// Wraps `-[NSApplication activateIgnoringOtherApps:]` and `-[NSApplication activate]`: the test that asks
    /// for the focus is kept for the finding of the app becoming active.
    nonisolated private static func wrapActivation() {
        let ignoring = #selector(NSApplication.activate(ignoringOtherApps:))
        if let method = class_getInstanceMethod(NSApplication.self, ignoring) {
            typealias Activate = @convention(c) (NSApplication, Selector, Bool) -> Void
            let original = unsafeBitCast(method_getImplementation(method), to: Activate.self)
            let wrapped: @convention(block) (NSApplication, Bool) -> Void = { app, flag in
                let test = A957Watch.currentTest
                A957Cost.askedForFocus(test)
                onMain { A957Watcher.watch?.askedForFocus(test: test) }
                original(app, ignoring, flag)
            }
            method_setImplementation(method, imp_implementationWithBlock(wrapped))
        }
        let plain = #selector(NSApplication.activate as (NSApplication) -> () -> Void)
        if let method = class_getInstanceMethod(NSApplication.self, plain) {
            typealias Activate = @convention(c) (NSApplication, Selector) -> Void
            let original = unsafeBitCast(method_getImplementation(method), to: Activate.self)
            let wrapped: @convention(block) (NSApplication) -> Void = { app in
                let test = A957Watch.currentTest
                A957Cost.askedForFocus(test)
                onMain { A957Watcher.watch?.askedForFocus(test: test) }
                original(app, plain)
            }
            method_setImplementation(method, imp_implementationWithBlock(wrapped))
        }
    }
}

/// What the scan costs, and what the run's watcher found: read at the end of the run.
enum A957Cost {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var scans = 0
    nonisolated(unsafe) private static var nanoseconds: UInt64 = 0
    nonisolated(unsafe) private static var mainLooks = 0
    nonisolated(unsafe) private static var mainNanoseconds: UInt64 = 0
    nonisolated(unsafe) private(set) static var found = (windows: 0, activations: 0)
    /// The tests that ordered a window in, and those that asked for the focus, with how many times.
    nonisolated(unsafe) private(set) static var orders: [String: Int] = [:]
    nonisolated(unsafe) private(set) static var asks: [String: Int] = [:]

    static func orderedIn(_ test: String?) {
        lock.withLock { orders[test ?? "no test", default: 0] += 1 }
    }

    static func askedForFocus(_ test: String?) {
        lock.withLock { asks[test ?? "no test", default: 0] += 1 }
    }

    /// "a, b (2)", or "none".
    static func list(_ counts: [String: Int]) -> String {
        counts.isEmpty ? "none" : counts.sorted { $0.key < $1.key }.map { $0.value > 1 ? "\($0.key) (\($0.value))" : $0.key }.joined(separator: ", ")
    }

    static func add(_ spent: UInt64) {
        lock.withLock {
            scans += 1
            nanoseconds += spent
        }
    }

    static func addMain(_ spent: UInt64) {
        lock.withLock {
            mainLooks += 1
            mainNanoseconds += spent
        }
    }

    /// The looks at AppKit's windows on the main thread so far, and their time in seconds.
    static func readMain() -> (Int, Double) {
        lock.withLock { (mainLooks, Double(mainNanoseconds) / 1e9) }
    }

    static func count(_ finding: A957Finding) {
        lock.withLock {
            if case .activation = finding.kind { found.activations += 1 } else { found.windows += 1 }
        }
    }

    /// The scans so far, and their time in seconds.
    static func read() -> (Int, Double) {
        lock.withLock { (scans, Double(nanoseconds) / 1e9) }
    }
}

/// Card A957: the watcher of the screen, for the run (called once by `keepTheMainLoop()`).
@MainActor
func watchTheScreen() {
    A957Watcher.start()
}
