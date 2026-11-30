import AppKit
import Testing

@testable import BastionMacUI

// Tests of card A957: the watcher of the screen (A957ScreenWatcher.swift) on
// stubbed lists of the window server. No window is put on the screen.

private let a957Display = CGRect(x: 0, y: 0, width: 1920, height: 1200)

/// A watch of its own whose findings stay here, on one display.
@MainActor
private func a957Watch(_ found: @escaping @MainActor (A957Finding) -> Void) -> A957Watch {
    A957Watch(report: found, displays: { [a957Display, CGRect(x: 1920, y: 0, width: 1512, height: 982)] }, describe: { "NSWindow “Settings” (window \($0))" })
}

@MainActor @Test func a957_aWindowOfOursOnADisplayIsRecordedWithTheTestThatOrderedItIn() {
    var found: [A957Finding] = []
    let watch = a957Watch { found.append($0) }
    let me = A957Watch.currentTest
    #expect(me?.hasSuffix("a957_aWindowOfOursOnADisplayIsRecordedWithTheTestThatOrderedItIn()") == true, "\(String(describing: me))")
    // This test orders window 4242 in; the window server lists it on the main display, alpha 1.
    watch.ordered(4242, in: true)
    watch.ordered(5151, in: true, test: "A905Tests.a905_another()")
    let shown = A957ListedWindow(number: 4242, pid: watch.pid, alpha: 1, bounds: CGRect(x: 100, y: 80, width: 1000, height: 780), isOnScreen: true)
    let second = A957ListedWindow(number: 5151, pid: watch.pid, alpha: 0.4, bounds: CGRect(x: 2000, y: 10, width: 300, height: 200), isOnScreen: true)
    watch.scan([shown, second])
    #expect(found.count == 2)
    #expect(found.first?.kind == .window(number: 4242) && found.first?.test == me && found.first?.window == "NSWindow “Settings” (window 4242)")
    #expect(found.first?.message.contains("came on the owner's screen by \(me ?? "")") == true)
    // On the second display, half see-through: seen too, with the test that ordered it in.
    #expect(found.last?.kind == .window(number: 5151) && found.last?.test == "A905Tests.a905_another()")
    // Each window once, however long it stays.
    watch.scan([shown, second])
    #expect(found.count == 2 && watch.findings.count == 2)
    // A window no test ordered in: its time, and no test.
    watch.scan([A957ListedWindow(number: 77, pid: watch.pid, alpha: 1, bounds: CGRect(x: 0, y: 0, width: 400, height: 300), isOnScreen: true)])
    #expect(found.last?.test == nil && found.last?.message.contains("by a test that is not known (at ") == true)
}

@MainActor @Test func a957_whatNoOneSeesIsNotRecorded() {
    var found: [A957Finding] = []
    let watch = a957Watch { found.append($0) }
    let frame = CGRect(x: 200, y: 200, width: 900, height: 700)
    let unseen = [
        // Alpha 0: the picture tests' way.
        A957ListedWindow(number: 1, pid: watch.pid, alpha: 0, bounds: frame, isOnScreen: true),
        // Off every display.
        A957ListedWindow(number: 2, pid: watch.pid, alpha: 1, bounds: CGRect(x: -20_000, y: -20_000, width: 900, height: 700), isOnScreen: true),
        // Not ordered in.
        A957ListedWindow(number: 3, pid: watch.pid, alpha: 1, bounds: frame, isOnScreen: false),
        // A helper of a point.
        A957ListedWindow(number: 4, pid: watch.pid, alpha: 1, bounds: CGRect(x: 10, y: 10, width: 1, height: 1), isOnScreen: true),
        // Another process's window (the owner's own apps).
        A957ListedWindow(number: 5, pid: watch.pid + 1, alpha: 1, bounds: frame, isOnScreen: true),
    ]
    watch.scan(unseen)
    #expect(found.isEmpty && watch.findings.isEmpty)
    #expect(A957Watch.seen(unseen, pid: watch.pid, displays: [a957Display]).isEmpty)
    // With no display at all, nothing is on a display.
    #expect(A957Watch.seen([A957ListedWindow(number: 6, pid: 9, alpha: 1, bounds: frame, isOnScreen: true)], pid: 9, displays: []).isEmpty)
}

@MainActor @Test func a957_theAppTakingTheFocusIsRecordedWithTheTestThatAskedForIt() {
    var found: [A957Finding] = []
    let watch = a957Watch { found.append($0) }
    let me = A957Watch.currentTest
    watch.askedForFocus()
    // The app becomes active later, out of any test: the finding names the test that asked.
    watch.becameActive(test: nil)
    #expect(found == [A957Finding(kind: .activation, test: me, window: "", time: found.first?.time ?? Date())])
    #expect(found.first?.message.hasPrefix("A957: the tests' app took the focus (NSApp became active) by ") == true)
}

@Test func a957_anEntryOfTheWindowServersListIsRead() throws {
    let entry: [String: Any] = [
        kCGWindowNumber as String: 812, kCGWindowOwnerPID as String: 4_100, kCGWindowAlpha as String: 0.5, kCGWindowIsOnscreen as String: true,
        kCGWindowBounds as String: CGRect(x: 10, y: 20, width: 300, height: 400).dictionaryRepresentation,
    ]
    let window = try #require(A957ListedWindow(entry))
    #expect(window == A957ListedWindow(number: 812, pid: 4_100, alpha: 0.5, bounds: CGRect(x: 10, y: 20, width: 300, height: 400), isOnScreen: true))
    // A window the list gives with no alpha is opaque; one with no "on screen" is not on it.
    var bare = entry
    bare[kCGWindowAlpha as String] = nil
    bare[kCGWindowIsOnscreen as String] = nil
    #expect(A957ListedWindow(bare)?.alpha == 1 && A957ListedWindow(bare)?.isOnScreen == false)
    #expect(A957ListedWindow([kCGWindowNumber as String: 1]) == nil)
}

@MainActor @Test func a957_theRunsWatcherSeesEachOrderOfAWindowAndLeavesItOff() throws {
    // Installed for the run; the second call changes nothing.
    watchTheScreen()
    let watch = try #require(A957Watcher.watch)
    watchTheScreen()
    #expect(A957Watcher.watch === watch)
    // A window that has its number but was never ordered in; ordered out, it stays off the screen, and the
    // wrap of `orderWindow:relativeTo:` saw the order.
    let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 120, height: 80), styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.alphaValue = 0
    window.orderOut(nil)
    #expect(watch.lastOrder[window.windowNumber] == false)
    #expect(!window.isVisible && window.windowNumber > 0)
    #expect(watch.findings.isEmpty, "\(watch.findings.map(\.message))")
}

@MainActor @Test func a957_appKitsWindowsAreReadTheSameWay() {
    var found: [A957Finding] = []
    let watch = a957Watch { found.append($0) }
    // A window AppKit has but never ordered in: not on the screen, so nothing.
    let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 640, height: 480), styleMask: [.borderless], backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    let listed = A957Watch.appKit([window], pid: watch.pid)
    #expect(listed == [A957ListedWindow(number: window.windowNumber, pid: watch.pid, alpha: 1, bounds: window.frame, isOnScreen: false)])
    watch.scanAppKit([window])
    #expect(found.isEmpty && !window.isVisible)
    // The same rule over AppKit's coordinates: a window ordered in on a screen's visible area is seen.
    let shown = A957ListedWindow(number: 99, pid: watch.pid, alpha: 1, bounds: CGRect(x: 204, y: 189, width: 1512, height: 945), isOnScreen: true)
    #expect(A957Watch.seen([shown], pid: watch.pid, displays: [CGRect(x: 0, y: 0, width: 1920, height: 1175)]) == [shown])
}
