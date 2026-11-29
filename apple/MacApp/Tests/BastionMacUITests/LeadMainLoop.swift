import Foundation
import Testing

// The lead, after card A920. The whole suite stopped after about 85 seconds
// with status 0, a quarter of its tests never run, and `swift test` passed.
// Seen with lldb: once a test has run AppKit's event loop (a click that
// tracks the mouse, for one), AppKit's event thread queues a stop of the
// main run loop with each event that the window server sends. The test
// runner runs the main loop with `CFRunLoopRun()` and ends the process with
// status 0 when that loop returns, so a stop taken there ended the run.

/// Keeps a stray stop away from the test runner's own main loop: a run of
/// the main loop, opened at the runner's level, that opens again whenever a
/// stop ends it. The tests' jobs run inside it; the runner still ends the
/// process with its status when the tests are done (from inside the kept
/// run: it never needs the runner's loop to return).
///
/// Only under Swift Testing's runner: XCTest's runs no main loop of its own,
/// and its waits would never get their test back.
@MainActor
func keepTheMainLoop() {
    guard Test.current != nil, observers.isEmpty else { return }
    watchTheScreen()
    // The tests run inside each other's runs of the loop (a wait for a
    // process, a spin), so the runner's own loop may come back only much
    // later. Two ways in: at its first pass (before timers, before it
    // sleeps), and, if a stop reaches it first, as that stop ends it
    // (E901's and A924's gates: a run went 106 seconds with no pass at the
    // runner's level, then ended).
    let pass = CFRunLoopActivity.beforeTimers.rawValue | CFRunLoopActivity.beforeWaiting.rawValue
    observers = [(pass, 1), (CFRunLoopActivity.exit.rawValue, 0)].map { activities, runs in
        CFRunLoopObserverCreateWithHandler(nil, activities, true, Int.min) { _, _ in
            MainActor.assumeIsolated {
                guard !observers.isEmpty, atTheRunnersLevel(runsAbove: runs) else { return }
                keep()
            }
        }
    }
    for observer in observers { CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .defaultMode) }
}

@MainActor
private var observers: [CFRunLoopObserver] = []

/// The kept run. Never returns: the runner's `exit` ends the process from
/// inside it.
@MainActor
private func keep() {
    for observer in observers { CFRunLoopObserverInvalidate(observer) }
    // One line in the run's output: a run that still ends early shows
    // whether the keeper was there.
    FileHandle.standardError.write(Data("LeadMainLoop: the main loop is kept from here on\n".utf8))
    while true {
        if CFRunLoopRunInMode(.defaultMode, 1e10, false) == .finished { usleep(1_000) }
    }
}

/// True when this call comes from the runner's own run of the main loop,
/// with no run of a test's between them: `runsAbove` runs of the loop are
/// on the stack (1 while the runner's run goes on, 0 as it ends). Inside a
/// test, the frames under its job are not on the stack (the walk follows
/// the test's async calls), so the runner's frame is not found there.
private func atTheRunnersLevel(runsAbove: Int) -> Bool {
    var drain = false
    var runs = 0
    for address in Thread.callStackReturnAddresses {
        var info = Dl_info()
        guard dladdr(UnsafeRawPointer(bitPattern: address.uintValue), &info) != 0, let name = info.dli_sname else { continue }
        switch String(cString: name) {
        case "swift_task_asyncMainDrainQueue": drain = true
        case "__CFRunLoopRun": runs += 1
        default: break
        }
    }
    return drain && runs == runsAbove
}
