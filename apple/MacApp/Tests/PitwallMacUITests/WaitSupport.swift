import Foundation
import Testing

// Card A946, from A943's finding: in the whole suite about 800 tests share
// the main thread, and a wait that sleeps a few milliseconds comes back 30
// to 70 seconds later. A wait on the clock alone then runs out after one or
// two looks, while the code it waits for (in the same queue) never had a
// turn. Each look is a turn of the main thread, so after 200 of them that
// code has had its turns too; alone, the seconds run out first.

/// The looks a wait makes before it may give up.
let waitLooks = 200

/// Waits until `condition` holds, looking every `every`. Gives up only when
/// `seconds` have passed and it has looked `waitLooks` times: it records an
/// issue that says both and throws `CancellationError`. The condition runs
/// in the caller's isolation (the main actor for most tests).
func waitUntil(
    _ what: @autoclosure () -> String, seconds: Int, every: Duration = .milliseconds(5),
    isolation: isolated (any Actor)? = #isolation, _ condition: () async -> Bool
) async throws {
    let start = ContinuousClock.now
    var looks = 0
    while !(await condition()) {
        looks += 1
        let waited = ContinuousClock.now - start
        guard waited < .seconds(seconds) || looks < waitLooks else {
            Issue.record("not in \(seconds) seconds and \(waitLooks) looks: \(what()) (\(looks) looks in \(waited))")
            throw CancellationError()
        }
        try await Task.sleep(for: every)
    }
}
