import Foundation
import Testing
@testable import BastionKit

private let now4174 = Date(timeIntervalSince1970: 72)
private func check4174(_ state: BNCheckState = .passed, start: String = "1970-01-01T00:00:00Z",
                       end: String = "1970-01-01T00:00:41Z") -> BNGitState {
    var git = BNGitState()
    git.pullRequest.number = 1
    git.pullRequest.checks = [.with { $0.state = state }]
    git.checkTimings = [.with { $0.startedAt = start; $0.completedAt = end }]
    return git
}

@Test func a4174_elapsedOnlyForExactCurrentRuns() {
    var git = check4174()
    #expect(git.checkDuration(at: 0, now: now4174) == "41s")
    #expect(git.checkDuration(at: -1, now: now4174) == nil)
    #expect(git.checkDuration(at: 1, now: now4174) == nil)
    git.prError = "gh failed"
    #expect(git.checkDuration(at: 0, now: now4174) == nil)
    git.prError = ""
    git.pullRequest.number = 0
    #expect(git.checkDuration(at: 0, now: now4174) == nil)
    git.pullRequest.number = 1
    git.pullRequest.checks.append(.with { $0.state = .pending })
    #expect(git.checkDuration(at: 0, now: now4174) == nil)
    git.checkTimings = []
    #expect(git.checkDuration(at: 0, now: now4174) == nil)
    #expect(BNGitState().checkDuration(at: 0, now: now4174) == nil)
}

@Test func a4174_finishedAndRunningTimesHaveDifferentEvidence() {
    let running = check4174(.pending, end: "")
    #expect(running.checkDuration(at: 0, now: now4174) == "1m 12s")
    let failed = check4174(.failed, start: "1970-01-01T00:00:00.500Z", end: "1970-01-01T00:01:00.100Z")
    #expect(failed.checkDuration(at: 0, now: now4174) == "59s")
    #expect(check4174(.failed, end: "").checkDuration(at: 0, now: now4174) == nil)
    #expect(check4174(.pending, start: "", end: "").checkDuration(at: 0, now: now4174) == nil)
    for state: BNCheckState in [.pending, .skipped, .cancelled, .unspecified, .UNRECOGNIZED(9)] {
        #expect(check4174(state).checkDuration(at: 0, now: now4174) == nil)
    }
}

@Test func a4174_rejectsImpossibleOrUnorderedDates() {
    for invalid in ["", "0001-01-01T00:00:00Z", "1969-02-29T00:00:00Z", "1969-01-01T24:00:00Z",
                    "1969-01-01T00:00:00.Z", "1969-01-01T00:00:00+01:00", "1970-01-01T00:00:42Z"] {
        #expect(check4174(start: invalid).checkDuration(at: 0, now: now4174) == nil)
    }
    #expect(check4174(end: "1970-01-01T00:01:12.100Z").checkDuration(at: 0, now: now4174) == nil)
    let future = check4174(.pending, start: "1970-01-01T00:01:13Z", end: "")
    #expect(future.checkDuration(at: 0, now: now4174) == nil)
}
