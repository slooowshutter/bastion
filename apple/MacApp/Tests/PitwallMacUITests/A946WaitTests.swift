import Foundation
import Testing

// Card A946: the shared wait of the tests (`waitUntil`) gives up only after
// its seconds and 200 looks. Off the main actor, so they take no turns of it.

@Test func a946_aConditionThatHoldsReturnsAtTheFirstLook() async throws {
    var looks = 0
    try await waitUntil("it holds", seconds: 30) {
        looks += 1
        return true
    }
    #expect(looks == 1)
}

@Test func a946_pastItsSecondsItStillLooks200TimesThenGivesUpAndSaysBoth() async throws {
    var looks = 0
    var threw = false
    try await withKnownIssue {
        do {
            try await waitUntil("never", seconds: 0, every: .milliseconds(1)) {
                looks += 1
                return false
            }
        } catch is CancellationError {
            threw = true
        }
    } matching: { issue in
        issue.comments.contains { $0.rawValue.hasPrefix("not in 0 seconds and 200 looks: never (200 looks in ") }
    }
    #expect(looks == 200, "not one look before the 200th")
    #expect(threw)
}

@Test func a946_after200LooksItStillWaitsForItsSeconds() async throws {
    var looks = 0
    let start = ContinuousClock.now
    try await withKnownIssue {
        try await waitUntil("never", seconds: 1, every: .milliseconds(1)) {
            looks += 1
            return false
        }
    } matching: { issue in
        issue.error is CancellationError || issue.comments.contains { $0.rawValue.hasPrefix("not in 1 seconds and 200 looks: never") }
    }
    #expect(ContinuousClock.now - start >= .seconds(1))
    #expect(looks >= 200)
}
