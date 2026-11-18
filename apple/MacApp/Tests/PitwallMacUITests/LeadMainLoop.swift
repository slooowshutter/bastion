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
/// process with its status when the tests are done.
///
/// Only under Swift Testing's runner: XCTest's runs no main loop of its own,
/// and its waits would never get their test back.
@MainActor
func keepTheMainLoop() {
    guard Test.current != nil, !keeping else { return }
    keeping = true
    // The tests run inside each other's runs of the loop (a wait for a
    // process, a spin), so the runner's own loop may come back only much
    // later: the keeper opens at its first pass there, before a stop can.
    let watcher = CFRunLoopObserverCreateWithHandler(
        nil, CFRunLoopActivity.beforeTimers.rawValue | CFRunLoopActivity.beforeWaiting.rawValue, true, Int.min
    ) { watcher, _ in
        guard atTheRunnersLevel() else { return }
        CFRunLoopObserverInvalidate(watcher)
        // One line in the run's output: a run that still ends early shows
        // whether the keeper was there.
        FileHandle.standardError.write(Data("LeadMainLoop: the main loop is kept from here on\n".utf8))
        // ponytail: never returns; the runner's `exit` ends the process from inside it.
        while true {
            if CFRunLoopRunInMode(.defaultMode, 1e10, false) == .finished { usleep(1_000) }
        }
    }
    CFRunLoopAddObserver(CFRunLoopGetMain(), watcher, .defaultMode)
}

@MainActor
private var keeping = false

/// True when the run of the main loop under this call is the runner's own,
/// with no run of a test's between them. (Inside a test, the frames under
/// its job are not on the stack: the walk follows the test's async calls.)
private func atTheRunnersLevel() -> Bool {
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
    return drain && runs == 1
}
