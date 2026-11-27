import Foundation
import Testing

@testable import PitwallKit

// Tests of card A1903 (CONTRACTS-8.md 19.6): the words of the health of a
// machine, the refusal of a restart, and the phases of a restart from the ask
// to the checks after the Mac came back.

private let now = Date(timeIntervalSince1970: 1_795_600_000)

private func restart(_ state: PWRestartState, turns: UInt32 = 0, askedMs: UInt64 = 1_795_599_000_000, text: String = "") -> PWMachineRestart {
    var restart = PWMachineRestart()
    restart.state = state
    restart.turns = turns
    restart.askedMs = askedMs
    restart.text = text
    return restart
}

@Test func a1903_uptime_says_days_hours_and_minutes() {
    #expect(MachineHealthWords.uptime(seconds: 130 * 86_400 + 5_000) == "Up 130 days")
    #expect(MachineHealthWords.uptime(seconds: 86_400) == "Up 1 day")
    #expect(MachineHealthWords.uptime(seconds: 5 * 3_600 + 59 * 60) == "Up 5 hours")
    #expect(MachineHealthWords.uptime(seconds: 12 * 60 + 30) == "Up 12 minutes")
    #expect(MachineHealthWords.uptime(seconds: 10) == "Up 1 minute")
    var unknown = PWMachineHealth()
    unknown.nowMs = 1_000
    #expect(MachineHealthWords.uptime(unknown) == nil, "no boot time: no uptime")
    #expect(MachineHealthWords.elapsed(45) == "45 s")
    #expect(MachineHealthWords.elapsed(80) == "1 min 20 s")
    #expect(MachineHealthWords.elapsed(720) == "12 min")
    #expect(MachineHealthWords.elapsed(3_900) == "1 h 5 min")
}

@Test func a1903_the_row_texts_of_charlot_and_of_a_healthy_mac() {
    let sick = MachineHealthSample.health(.sick, now: now)
    #expect(MachineHealthWords.facts(sick) == "Up 130 days · 212 GB free · Memory 58% free")
    #expect(MachineHealthWords.shortFacts(sick) == "Up 130 days · 212 GB free")
    let line = MachineHealthWords.line(sick)
    #expect(line.level == .problem)
    #expect(line.text == "fseventsd has used all of one CPU for 18 weeks.")
    #expect(line.fix == "Restart this Mac.")
    let healthy = MachineHealthSample.health(.healthy, now: now)
    #expect(MachineHealthWords.line(healthy).text == "No problem found")
    #expect(MachineHealthWords.line(healthy).level == .ok)
    #expect(MachineHealthWords.keepAwake(PWMachineHealth()) == .whileWorkRuns, "unspecified is the default")
    #expect(MachineHealthWords.keepAwakeChoices.map(\.label) == ["Off", "While work runs", "Always"])
    #expect(MachineHealthWords.whenIdleAbout == "Running turns end first, for up to 10 minutes.")
}

@Test func a1903_the_refusal_says_the_reason_then_the_fix() {
    let off = MachineHealthSample.health(.loginOff, now: now)
    #expect(
        MachineHealthWords.refusal(off)
            == "This Mac does not log in by itself: after a restart, Bastion would wait at the login window until someone types the password. "
            + "Turn on System Settings → Users & Groups → Automatically log in as, then restart.")
    #expect(MachineHealthWords.refusal(MachineHealthSample.health(.sick, now: now)) == nil, "with the automatic login it is offered")
}

@Test func a1903_a_restart_waits_is_asked_goes_away_and_comes_back_all_good() {
    var track = MachineRestartTrack()
    #expect(track.phase(name: "charlot", at: now) == .none)
    track.took(restart(.waiting, turns: 2))
    #expect(track.phase(name: "charlot", at: now) == .waiting(turns: 2))
    #expect(track.phase(name: "charlot", at: now).title("charlot") == "Restarting charlot")
    #expect(track.phase(name: "charlot", at: now).detail(at: now) == "Waiting for 2 turns that run to end.")
    track.took(restart(.sent))
    #expect(track.phase(name: "charlot", at: now) == .asked)
    let left = now.addingTimeInterval(5)
    track.connection(ready: false, at: left)
    let away = track.phase(name: "charlot", at: left.addingTimeInterval(80))
    #expect(away == .away(since: left))
    #expect(away.detail(at: left.addingTimeInterval(80)) == "Gone for 1 min 20 s. The checks run when it answers again.")
    // A second drop keeps the first time.
    track.connection(ready: false, at: left.addingTimeInterval(30))
    #expect(track.leftAt == left)
    // Back: the health of a Mac that started 3 minutes ago, no chat since.
    let backAt = left.addingTimeInterval(160)
    var back = MachineHealthSample.health(.back, now: backAt)
    back.restart = PWMachineRestart()
    track.took(health: back, at: backAt)
    guard case .back(let headline, let allGood, let checks) = track.phase(name: "charlot", at: backAt) else {
        Issue.record("not back")
        return
    }
    #expect(headline == "charlot is back, all good")
    #expect(allGood)
    #expect(checks.map(\.id) == ["engine", "restarted", "accounts", "start", "health"])
    #expect(checks[0].detail == "It answered 2 min 40 s after it went away, so this Mac logged in by itself.")
    #expect(checks[1].detail == "Up 3 minutes")
    #expect(checks[2].mark == .neutral, "no chat started since the restart")
    #expect(checks[4].detail == "No problem found.")
    track.dismiss()
    #expect(track.phase(name: "charlot", at: backAt) == .none)
}

@Test func a1903_back_with_problems_says_what_is_not_and_not_back_after_the_wait() {
    var track = MachineRestartTrack()
    track.took(restart(.sent))
    track.connection(ready: false, at: now)
    #expect(track.phase(name: "charlot", at: now.addingTimeInterval(Limits.restartBackWait)) == .notBack(since: now))
    #expect(track.phase(name: "charlot", at: now.addingTimeInterval(Limits.restartBackWait)).title("charlot") == "charlot has not come back")
    // It came back, but it did not restart, and fseventsd is still stuck.
    var sick = MachineHealthSample.health(.sick, now: now.addingTimeInterval(60))
    sick.accounts = [MachineHealthSample.start("b", 2_000, at: sick.nowMs - 1_000, "failed")]
    track.took(health: sick, at: now.addingTimeInterval(60))
    guard case .back(let headline, let allGood, let checks) = track.phase(name: "charlot", at: now.addingTimeInterval(60)) else {
        Issue.record("not back")
        return
    }
    #expect(!allGood)
    #expect(headline == "charlot is back: 4 things to look at")
    #expect(checks[1].detail == "It did not restart: only the connection was lost. Try again.")
    #expect(checks[2].detail == "Claude b: the start failed.")
    #expect(checks[3].detail == "Claude starts in 41 s on account b, near the 60 s limit. Restart this Mac: every start waits for fseventsd.")
    #expect(checks[4].detail == "fseventsd has used all of one CPU for 18 weeks. Restart this Mac.")
}

@Test func a1903_a_failed_or_cancelled_restart_and_a_drop_with_no_restart() {
    var track = MachineRestartTrack()
    track.connection(ready: false, at: now)
    #expect(track.leftAt == nil, "a drop with no restart under way is no restart")
    track.took(restart(.failed, text: "This Mac did not restart."))
    #expect(track.phase(name: "charlot", at: now) == .failed("This Mac did not restart."))
    #expect(track.phase(name: "charlot", at: now).title("charlot") == "charlot did not restart")
    track.took(restart(.cancelled))
    #expect(track.phase(name: "charlot", at: now) == .none)
    let accounts = [MachineHealthSample.start("a", 1, at: 1), MachineHealthSample.start("b", 1, at: 2)]
    #expect(MachineRestartTrack.names(accounts) == "Claude a and b")
}

@Test func a1903_the_samples_of_the_pictures() {
    #expect(MachineHealthSample.track(.restarting, now: now).phase(name: "charlot", at: now) == .away(since: now.addingTimeInterval(-84)))
    guard case .back(let headline, _, _) = MachineHealthSample.track(.back, now: now).phase(name: "charlot", at: now) else {
        Issue.record("the sample is not back")
        return
    }
    #expect(headline == "charlot is back, all good")
}
