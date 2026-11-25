import AppKit
import Foundation
import PitwallKit
import SwiftUI
import Testing

@testable import PitwallPhoneUI

// Card A1903 (CONTRACTS-8.md 19.6): the health of each Mac in the Machines
// sheet, read on the connection of its record, its restart from the phone,
// and the restart followed through the record that goes away and comes
// back. A scripted host answers; nothing reaches a real Mac. The pictures of
// the sheet go to /tmp/a1903-shots/phone-*.png.

private let now = Date(timeIntervalSince1970: 1_795_600_000)

/// A host in memory that answers each command from a script, and keeps what it was sent.
@MainActor
private final class A1903Host {
    var sent: [PWCommand.OneOf_Body] = []
    var answer: (PWCommand.OneOf_Body) -> PWCommandResult.OneOf_Result = { _ in .done(PWDone()) }

    func run(_ recordID: String, _ body: PWCommand.OneOf_Body) async throws -> PWCommandResult {
        sent.append(body)
        var result = PWCommandResult()
        result.result = answer(body)
        return result
    }
}

private func refused(_ text: String) -> PWCommandResult.OneOf_Result {
    var error = PWError()
    error.code = .failedPrecondition
    error.message = text
    return .error(error)
}

@MainActor
@Test func a1903_the_sheet_reads_each_connected_mac_and_shows_its_line() async {
    let host = A1903Host()
    host.answer = { _ in .machineHealth(MachineHealthSample.health(.sick, now: now)) }
    let store = PhoneMachineHealth(run: host.run)
    store.readAll([PhoneSample.charlot, PhoneSample.machines[1]])
    await phoneEventually("charlot's health is read") { store.entry("charlot").health != nil }
    #expect(host.sent.count == 1, "the Mac that does not answer is not asked")
    let health = store.entry("charlot").health ?? PWMachineHealth()
    #expect(MachineHealthWords.facts(health) == "Up 130 days · 212 GB free · Memory 58% free")
    #expect(MachineHealthWords.line(health).text == "fseventsd has used all of one CPU for 18 weeks.")
}

@MainActor
@Test func a1903_a_restart_without_automatic_login_shows_the_refusal() async {
    let host = A1903Host()
    let reason = "This Mac does not log in by itself: after a restart, Bastion would wait at the login window until someone types the password. Turn on System Settings → Users & Groups → Automatically log in as, then restart."
    host.answer = { body in
        if case .restartMachine = body { return refused(reason) }
        return .machineHealth(MachineHealthSample.health(.loginOff, now: now))
    }
    let store = PhoneMachineHealth(run: host.run)
    store.read("charlot")
    await phoneEventually("read") { store.entry("charlot").health != nil }
    #expect(MachineHealthWords.refusal(store.entry("charlot").health ?? PWMachineHealth()) == reason, "the sheet says it before the tap")
    store.restart("charlot", now: true)
    await phoneEventually("refused") { store.entry("charlot").actionError != nil }
    #expect(store.entry("charlot").actionError == reason)
    #expect(store.entry("charlot").track.phase(name: "charlot", at: now) == .none)
}

@MainActor
@Test func a1903_a_restart_from_the_phone_goes_away_and_comes_back_with_its_checks() async {
    let host = A1903Host()
    var clock = now
    var booted = false
    host.answer = { body in
        switch body {
        case .restartMachine(let ask):
            var restart = PWMachineRestart()
            restart.state = .waiting
            restart.now = ask.now
            restart.askedMs = UInt64(now.timeIntervalSince1970 * 1000)
            return .machineRestart(restart)
        default:
            var health = MachineHealthSample.health(booted ? .back : .healthy, now: clock)
            if !booted {
                health.restart.state = .sent
                health.restart.askedMs = UInt64(now.timeIntervalSince1970 * 1000)
            }
            return .machineHealth(health)
        }
    }
    let store = PhoneMachineHealth(run: host.run)
    store.clock = { clock }
    store.follow([PhoneSample.charlot])
    store.restart("charlot", now: false)
    await phoneEventually("waiting") { store.entry("charlot").track.restart.state == .waiting }
    #expect(store.entry("charlot").track.phase(name: "charlot", at: clock) == .waiting(turns: 0))
    if case .restartMachine(let ask)? = host.sent.last { #expect(!ask.now, "when idle") } else { Issue.record("no restart was sent") }
    store.read("charlot")
    await phoneEventually("asked") { store.entry("charlot").track.restart.state == .sent }
    // The Mac goes away: "Restarting charlot", then the time since.
    clock = now.addingTimeInterval(10)
    var away = PhoneSample.charlot
    away.link = .problem(.unreachable)
    store.follow([away])
    #expect(store.entry("charlot").track.phase(name: "charlot", at: now.addingTimeInterval(90)).detail(at: now.addingTimeInterval(90)) == "Gone for 1 min 20 s. The checks run when it answers again.")
    // It answers again: its health is read, and the checks show.
    booted = true
    clock = now.addingTimeInterval(200)
    store.follow([PhoneSample.charlot])
    await phoneEventually("back") { store.entry("charlot").track.backHealth != nil }
    guard case .back(let headline, let allGood, _) = store.entry("charlot").track.phase(name: "charlot", at: clock) else {
        Issue.record("not back")
        return
    }
    #expect(headline == "charlot is back, all good")
    #expect(allGood)
    store.dismiss("charlot")
    #expect(store.entry("charlot").track.phase(name: "charlot", at: clock) == .none)
}

@MainActor
@Test func a1903_pictures_of_the_machines_sheet() throws {
    let folder = URL(fileURLWithPath: "/tmp/a1903-shots")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for kind in [MachineHealthSample.Case.sick, .loginOff, .restarting, .back] {
        // The sheet's parts, with no scroll view: a picture of a scroll view is empty.
        let sheet = VStack(spacing: 0) {
            MachinesSheetHead {}
            MachinesSheetList(machines: [PhoneSample.charlotRow(kind)], actions: PhoneSample.healthActions(kind))
            Spacer(minLength: 0)
        }
        .frame(width: 393, height: 852, alignment: .top)
        .background(PhoneTheme.Color.surface)
        .environment(\.phoneStillPicture, true)
        .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: sheet)
        renderer.scale = 3
        let image = try #require(renderer.nsImage)
        let tiff = try #require(image.tiffRepresentation)
        let png = try #require(NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]))
        try png.write(to: folder.appendingPathComponent("phone-\(kind.rawValue).png"))
        #expect(png.count > 10_000)
    }
}
