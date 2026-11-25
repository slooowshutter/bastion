import AppKit
import Foundation
import PitwallKit
import Testing

@testable import PitwallMacUI

// Card A1903 (CONTRACTS-8.md 19.6): the health of each machine under its row
// of the Machines page, read and acted on through a scripted host; the
// restart followed through the connection of its host; the settings' buttons
// of this Mac; and the pictures of the page in each state, kept in
// /tmp/a1903-shots/mac-*.png. Nothing reaches a real host.

private let now = Date(timeIntervalSince1970: 1_795_600_000)

/// A host that answers each command from a script, and keeps what it was sent.
@MainActor
private final class A1903Host {
    var sent: [PWCommand.OneOf_Body] = []
    var answer: (PWCommand.OneOf_Body) -> DashboardCommands.Answer = { _ in .success(.done(PWDone())) }

    var send: MachinesHealthFeed.Send {
        { [self] _, command, done in
            sent.append(command)
            done(answer(command))
        }
    }
}

private func facts(_ id: String, _ connection: ConnectionState, local: Bool = false) -> AppModel.MachineFacts {
    AppModel.MachineFacts(
        id: id, name: id, isLocal: local, connection: connection, reason: "", failed: false, build: "0a0e1d32ab12", os: "macos", workspaces: 6,
        canApprove: false)
}

@MainActor
@Test func a1903_a_ready_host_is_read_and_its_row_texts_say_its_health() {
    let host = A1903Host()
    host.answer = { _ in .success(.machineHealth(MachineHealthSample.health(.sick, now: now))) }
    let feed = MachinesHealthFeed(send: host.send)
    feed.follow([facts("charlot", .connecting)])
    #expect(host.sent.isEmpty, "a host that is not ready is not asked, and no page shows")
    feed.follow([facts("charlot", .ready)])
    #expect(host.sent.count == 1, "it connected: it is read")
    let health = feed.state("charlot").health ?? PWMachineHealth()
    #expect(MachineHealthWords.facts(health) == "Up 130 days · 212 GB free · Memory 58% free")
    #expect(health.lines.map(\.text) == [
        "fseventsd has used all of one CPU for 18 weeks.", "Claude starts in 41 s on account b, near the 60 s limit.",
    ])
    #expect(health.comeBack.map(\.title) == ["Log in by itself", "FileVault", "Start after a power failure", "Never sleep while work runs"])
    // A host that left the app leaves the page.
    feed.follow([])
    #expect(feed.states.isEmpty)
}

@MainActor
@Test func a1903_the_refuse_text_and_the_button_of_this_mac() {
    let host = A1903Host()
    let reason = "This Mac does not log in by itself: after a restart, Bastion would wait at the login window until someone types the password. Turn on System Settings → Users & Groups → Automatically log in as, then restart."
    host.answer = { body in
        if case .restartMachine = body { return .failure(DashboardCommandFailure(reason)) }
        return .success(.machineHealth(MachineHealthSample.health(.loginOff, now: now)))
    }
    let feed = MachinesHealthFeed(send: host.send)
    var opened: [URL] = []
    feed.openSettings = { opened.append($0) }
    feed.read("charlot")
    let health = feed.state("charlot").health ?? PWMachineHealth()
    #expect(MachineHealthWords.refusal(health) == reason)
    let login = try? #require(health.comeBack.first { $0.id == "auto_login" })
    #expect(login?.good == false)
    if let login { feed.open(login) }
    #expect(opened.map(\.absoluteString) == ["x-apple.systempreferences:com.apple.Users-Groups-Settings.extension"])
    // The engine refuses too, in the same words.
    feed.ask("charlot", true)
    #expect(feed.state("charlot").asking)
    feed.restart("charlot", now: true)
    #expect(!feed.state("charlot").asking)
    #expect(feed.state("charlot").actionError == reason)
    #expect(feed.state("charlot").track.phase(name: "charlot", at: now) == .none)
}

@MainActor
@Test func a1903_the_restart_states_from_the_ask_to_back() {
    let host = A1903Host()
    var clock = now
    var booted = false
    let askedMs = UInt64(now.timeIntervalSince1970 * 1000)
    host.answer = { body in
        switch body {
        case .restartMachine:
            var restart = PWMachineRestart()
            restart.state = .sent
            restart.askedMs = askedMs
            return .success(.machineRestart(restart))
        case .setKeepAwake(let set):
            var health = MachineHealthSample.health(.healthy, now: clock)
            health.keepAwake = set.keepAwake
            return .success(.machineHealth(health))
        default:
            return .success(.machineHealth(MachineHealthSample.health(booted ? .back : .healthy, now: clock)))
        }
    }
    let feed = MachinesHealthFeed(send: host.send)
    feed.clock = { clock }
    feed.follow([facts("charlot", .ready)])
    feed.setKeepAwake(.always, hostID: "charlot")
    if case .setKeepAwake(let set)? = host.sent.last { #expect(set.keepAwake == .always) } else { Issue.record("no set_keep_awake") }
    #expect(feed.state("charlot").health?.keepAwake == .always)
    feed.restart("charlot", now: false)
    if case .restartMachine(let ask)? = host.sent.last { #expect(!ask.now, "when idle") } else { Issue.record("no restart_machine") }
    #expect(feed.state("charlot").track.phase(name: "charlot", at: clock) == .asked)
    #expect(feed.followsRestart, "the hosts are followed with no page while it restarts")
    clock = now.addingTimeInterval(4)
    feed.follow([facts("charlot", .connecting)])
    let away = feed.state("charlot").track.phase(name: "charlot", at: now.addingTimeInterval(64))
    #expect(away.title("charlot") == "Restarting charlot")
    #expect(away.detail(at: now.addingTimeInterval(64)) == "Gone for 1 min. The checks run when it answers again.")
    #expect(feed.state("charlot").track.phase(name: "charlot", at: now.addingTimeInterval(4 + Limits.restartBackWait)).title("charlot") == "charlot has not come back")
    booted = true
    clock = now.addingTimeInterval(180)
    feed.follow([facts("charlot", .ready)])
    guard case .back(let headline, let allGood, let checks) = feed.state("charlot").track.phase(name: "charlot", at: clock) else {
        Issue.record("not back")
        return
    }
    #expect(headline == "charlot is back, all good")
    #expect(allGood)
    #expect(checks.map(\.title) == ["Engine runs", "Restarted", "Agent accounts", "Agent start", "Health"])
    feed.dismiss("charlot")
    #expect(feed.state("charlot").track.phase(name: "charlot", at: clock) == .none)
    #expect(!feed.followsRestart)
}

@MainActor
@Test func a1903_pictures_of_the_machines_page() throws {
    _ = NSApplication.shared
    let folder = URL(fileURLWithPath: "/tmp/a1903-shots")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let suite = "pitwall.test.a1903.\(UUID().uuidString)"
    let style = StyleModel(defaults: try #require(UserDefaults(suiteName: suite)))
    defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
    for kind in MachineHealthSample.Case.allCases {
        let png = try #require(try SettingsWindowController.machinesHealthPicture(style: style, sample: kind.rawValue, size: NSSize(width: 1000, height: 1000)))
        try png.write(to: folder.appendingPathComponent("mac-\(kind.rawValue).png"))
        #expect(png.count > 20_000)
    }
    #expect(try SettingsWindowController.machinesHealthPicture(style: style, sample: "nothing") == nil)
}
