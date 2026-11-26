import Foundation
import Testing

@testable import PitwallKit

// Card A1903, fixes of the review of 26 Nov 2026 (CONTRACTS-8.md 19.6): a
// failed restart that the owner closed stays closed, a connection that drops
// while the restart waits is not the restart, and the words of the first
// answer and of "Restart now".

private let now = Date(timeIntervalSince1970: 1_795_600_000)
private let askedMs: UInt64 = 1_795_599_000_000

private func restart(_ state: PWRestartState, turns: UInt32 = 0, now: Bool = false, text: String = "") -> PWMachineRestart {
    var restart = PWMachineRestart()
    restart.state = state
    restart.turns = turns
    restart.now = now
    restart.askedMs = askedMs
    restart.text = text
    return restart
}

private func health(_ kind: MachineHealthSample.Case, at time: Date, restart: PWMachineRestart = PWMachineRestart()) -> PWMachineHealth {
    var health = MachineHealthSample.health(kind, now: time)
    health.restart = restart
    return health
}

@Test func a1903_a_closed_failed_restart_stays_closed_until_the_next_ask() {
    var track = MachineRestartTrack()
    let failed = restart(.failed, text: "This Mac did not restart.")
    track.took(failed)
    track.dismiss()
    // The engine says the same failed ask at each read, until a new one.
    track.took(health: health(.healthy, at: now, restart: failed), at: now)
    #expect(track.phase(name: "charlot", at: now) == .none, "the health and the restart button show again")
    var next = restart(.waiting)
    next.askedMs = askedMs + 60_000
    track.took(next)
    #expect(track.phase(name: "charlot", at: now) == .waiting(turns: 0))
    next.state = .failed
    next.text = "macOS did not take the restart: no text"
    track.took(next)
    #expect(track.phase(name: "charlot", at: now) == .failed("macOS did not take the restart: no text"), "a new ask that fails shows")
}

@Test func a1903_a_drop_while_the_restart_waits_is_not_the_restart() {
    var track = MachineRestartTrack()
    track.took(restart(.waiting, turns: 2))
    // The phone sleeps while the turns end: its connection goes.
    track.connection(ready: false, at: now)
    #expect(track.phase(name: "charlot", at: now) == .away(since: now))
    // It connects again, and the same engine still holds the ask: followed again.
    let again = now.addingTimeInterval(60)
    track.took(health: health(.healthy, at: again, restart: restart(.waiting, turns: 1)), at: again)
    #expect(track.leftAt == nil)
    #expect(track.phase(name: "charlot", at: again) == .waiting(turns: 1))
    // The turn ends, macOS is asked, and the Mac restarts: a new engine holds no ask.
    track.took(health: health(.healthy, at: again, restart: restart(.sent)), at: again)
    let left = now.addingTimeInterval(120)
    track.connection(ready: false, at: left)
    let backAt = left.addingTimeInterval(150)
    track.took(health: health(.back, at: backAt), at: backAt)
    guard case .back(let headline, _, let checks) = track.phase(name: "charlot", at: backAt) else {
        Issue.record("not back")
        return
    }
    #expect(headline == "charlot is back, all good")
    #expect(checks[1].mark == .ok, "it restarted")
}

@Test func a1903_a_drop_after_the_ask_with_no_restart_says_the_engine_failure() {
    var track = MachineRestartTrack()
    track.took(restart(.sent))
    track.connection(ready: false, at: now)
    // An app stopped the restart: the same engine answers again, and says so.
    let text = "This Mac did not restart. An app may have stopped it."
    track.took(health: health(.healthy, at: now.addingTimeInterval(30), restart: restart(.failed, text: text)), at: now.addingTimeInterval(30))
    #expect(track.phase(name: "charlot", at: now.addingTimeInterval(30)) == .failed(text))
}

@Test func a1903_the_first_answer_before_the_count_and_a_restart_now() {
    var track = MachineRestartTrack()
    track.took(restart(.waiting))
    #expect(track.phase(name: "charlot", at: now).detail(at: now) == "Waiting for the turns that run to end.")
    track.took(restart(.waiting, turns: 1))
    #expect(track.phase(name: "charlot", at: now).detail(at: now) == "Waiting for the turn that runs to end.")
    // "Restart now" waits for no turn: macOS is asked at once.
    track.took(restart(.waiting, turns: 1, now: true))
    #expect(track.phase(name: "charlot", at: now) == .asked)
}
