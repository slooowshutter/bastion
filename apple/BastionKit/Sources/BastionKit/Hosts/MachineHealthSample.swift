import Foundation

// Card A1903. The health of the pictures and the tests, as an engine of part
// 19 answers it (CONTRACTS-8.md 19.2 to 19.5, with the engine's own words):
// charlot on 22 Nov (up 130 days, fseventsd stuck, no automatic login), the
// same Mac once fixed, and a Mac that restarts and comes back.

public enum MachineHealthSample {
    /// A state of the pictures: `--machines-health <name>` of the Mac app's fixture.
    public enum Case: String, CaseIterable, Sendable {
        case healthy, sick, loginOff = "login-off", restarting, back
    }

    static let day: UInt64 = 86_400_000

    static func ms(_ date: Date) -> UInt64 { UInt64(max(0, date.timeIntervalSince1970 * 1000)) }

    static func line(_ kind: String, _ level: BNHealthLevel, _ text: String, _ fix: String) -> BNHealthLine {
        var line = BNHealthLine()
        line.kind = kind
        line.level = level
        line.text = text
        line.fix = fix
        return line
    }

    static func start(_ account: String, _ totalMs: UInt64, at startedMs: UInt64, _ outcome: String = "ok") -> BNAccountStart {
        var start = BNAccountStart()
        start.agent = "claude"
        start.account = account
        start.outcome = outcome
        start.totalMs = totalMs
        start.startedMs = startedMs
        return start
    }

    static func setting(
        _ id: String, _ state: BNComeBackState, _ title: String, _ value: String, why: String, cost: String = "", where place: String = "",
        url: String = "", good: Bool
    ) -> BNComeBackSetting {
        var row = BNComeBackSetting()
        row.id = id
        row.state = state
        row.title = title
        row.value = value
        row.why = why
        row.cost = cost
        row.`where` = place
        row.settingsURL = url
        row.good = good
        return row
    }

    static let usersPage = "x-apple.systempreferences:com.apple.Users-Groups-Settings.extension"
    static let fileVaultPage = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?FileVault"

    /// The four rows of 79.3 for a MacBook with FileVault off, kept awake by Bastion.
    static func comeBack(login: Bool, held: Bool) -> [BNComeBackSetting] {
        let loginRow =
            login
            ? setting(
                "auto_login", .on, "Log in by itself", "On, as marc",
                why: "After a restart or a power cut, the session starts and Bastion runs with it.",
                cost: "A person in front of this Mac gets in without its password. Lock the screen right after the login to keep it closed.",
                where: "System Settings → Users & Groups → Automatically log in as", url: usersPage, good: true)
            : setting(
                "auto_login", .off, "Log in by itself", "Off",
                why: "After a restart, this Mac waits at the login window: nothing of Bastion runs until someone types the password.",
                cost: "A person in front of this Mac gets in without its password, and a stolen Mac's files are less protected.",
                where: "System Settings → Users & Groups → Automatically log in as", url: usersPage, good: false)
        return [
            loginRow,
            setting(
                "filevault", .off, "FileVault", "Off", why: "This Mac can log in by itself after a restart.",
                cost: "The files of a Mac that someone takes away are less protected.", where: "System Settings → Privacy & Security → FileVault",
                url: fileVaultPage, good: true),
            setting(
                "power_restart", .notOffered, "Start after a power failure", "Not offered on a MacBook", why: "The battery covers a short cut.",
                good: true),
            setting(
                "sleep", .on, "Never sleep while work runs", "Kept awake by Bastion while work runs\(held ? ", holding now" : "")",
                why: "Your phone cannot wake a Mac that sleeps.",
                cost: "None: the screen still turns off and locks as usual. A MacBook still sleeps when its lid closes.",
                where: "Keep awake, on this page", good: true),
        ]
    }

    /// The health of `kind` at `now`.
    public static func health(_ kind: Case, now: Date = Date()) -> BNMachineHealth {
        let nowMs = ms(now)
        var health = BNMachineHealth()
        health.os = "macos"
        health.nowMs = nowMs
        health.diskTotalBytes = 994_662_584_320
        health.keepAwake = .whileWorkRuns
        switch kind {
        case .healthy, .back:
            health.bootMs = kind == .back ? nowMs - 3 * 60_000 : nowMs - 6 * day
            health.diskFreeBytes = 212_400_000_000
            health.memoryFreePercent = 61
            health.accounts =
                kind == .back ? [] : [start("a", 2_100, at: nowMs - 40 * 60_000), start("b", 3_800, at: nowMs - 12 * 60_000)]
            health.comeBack = comeBack(login: true, held: kind == .healthy)
            health.awakeHeld = kind == .healthy
        case .sick, .loginOff, .restarting:
            health.bootMs = nowMs - 130 * day
            health.diskFreeBytes = 212_400_000_000
            health.memoryFreePercent = 58
            health.lines = [
                line("hot_process", .problem, "fseventsd has used all of one CPU for 18 weeks.", "Restart this Mac."),
                line(
                    "agent_start", .warning, "Claude starts in 41 s on account b, near the 60 s limit.",
                    "Restart this Mac: every start waits for fseventsd."),
            ]
            health.accounts = [start("a", 26_000, at: nowMs - 50 * 60_000), start("b", 41_000, at: nowMs - 9 * 60_000)]
            health.comeBack = comeBack(login: kind != .loginOff, held: true)
            health.awakeHeld = true
            if kind == .loginOff {
                health.restartRefused =
                    "This Mac does not log in by itself: after a restart, Bastion would wait at the login window until someone types the password."
                health.restartFix = "Turn on System Settings → Users & Groups → Automatically log in as, then restart."
            }
        }
        return health
    }

    /// The restart of `kind` at `now`: none, gone for 1 min 24 s, or back after 2 min 40 s.
    public static func track(_ kind: Case, now: Date = Date()) -> MachineRestartTrack {
        var track = MachineRestartTrack()
        guard kind == .restarting || kind == .back else { return track }
        let asked = now.addingTimeInterval(kind == .back ? -200 : -90)
        var restart = BNMachineRestart()
        restart.state = .waiting
        restart.askedMs = ms(asked)
        track.took(restart)
        restart.state = .sent
        restart.sentMs = ms(asked.addingTimeInterval(2))
        track.took(restart)
        track.connection(ready: false, at: asked.addingTimeInterval(6))
        if kind == .back {
            track.took(health: health(.back, now: now), at: asked.addingTimeInterval(166))
        }
        return track
    }
}
