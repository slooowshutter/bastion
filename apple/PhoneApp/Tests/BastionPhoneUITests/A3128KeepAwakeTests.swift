import BastionKit
import Foundation
import SwiftUI
import Testing

@testable import BastionPhoneUI

@MainActor
private final class A3128Machines {
    let mac = PhoneSample.charlot
    var other = PhoneSample.charlot
    var health = BNMachineHealth.with { $0.os = "macos" }
    var reply: BNCommandResult.OneOf_Result?
    var failure: IdeasError?
    var wait: AsyncStream<Void>?
    var reads = 0
    var settings: [(String, BNKeepAwake)] = []
    var finished = 0

    init() {
        other.recordID = "other"
    }

    func run(_ recordID: String, _ body: BNCommand.OneOf_Body) async throws -> BNCommandResult {
        switch body {
        case .readMachineHealth: reads += 1
        case .setKeepAwake(let ask): settings.append((recordID, ask.keepAwake))
        default: Issue.record("Unexpected machine command")
        }
        let response = reply ?? .machineHealth(health)
        if let wait { for await _ in wait {} }
        finished += 1
        if let failure { throw failure }
        return .with { $0.result = response }
    }

    func loaded() async -> PhoneMachineHealth {
        let store = PhoneMachineHealth(run: run)
        store.readAll([mac, other])
        await phoneEventually("read both machines") { self.finished == 2 }
        return store
    }
}

@MainActor
@Test func a3128_onlyChangeTheSelectedMacOnceAndShowItsActualAnswer() async {
    let hosts = A3128Machines()
    let store = await hosts.loaded()
    let id = hosts.mac.id
    let current = store.entry(id)
    #expect(current.keepAwake == .whileWorkRuns)
    for choice in [BNKeepAwake.unspecified, .whileWorkRuns, .UNRECOGNIZED(9)] {
        store.setKeepAwake(choice, recordID: id, from: current)
    }
    store.setKeepAwake(.always, recordID: hosts.other.id, from: current)
    #expect(!store.entry(id).busy && !store.entry(hosts.other.id).busy)
    let pending = AsyncStream<Void>.makeStream()
    hosts.wait = pending.stream
    hosts.health.keepAwake = .always
    hosts.health.awakeHeld = false
    store.setKeepAwake(.always, recordID: id, from: current)
    await phoneEventually("saving") { !hosts.settings.isEmpty }
    #expect(store.entry(id).busy && store.entry(id).settingAwake)
    #expect(store.entry(id).keepAwake == .whileWorkRuns)
    store.setKeepAwake(.off, recordID: id, from: store.entry(id))
    store.setKeepAwake(.always, recordID: id, from: current)
    store.read(id)
    pending.continuation.finish()
    await phoneEventually("saved") { !store.entry(id).busy }
    #expect(hosts.reads == 2 && hosts.settings.count == 1)
    #expect(hosts.settings.first?.0 == id && hosts.settings.first?.1 == .always)
    #expect(store.entry(id).keepAwake == .always && store.entry(id).health?.awakeHeld == false)
    #expect(store.entry(hosts.other.id).keepAwake == .whileWorkRuns)
}

@MainActor
@Test func a3128_onlyCurrentConnectedMacHealthCanChangeSleep() async {
    let hosts = A3128Machines()
    let store = await hosts.loaded()
    let id = hosts.mac.id
    let old = store.entry(id)
    store.read(id)
    store.setKeepAwake(.always, recordID: id, from: store.entry(id))
    await phoneEventually("same health, fresh read") { !store.entry(id).reading }
    store.setKeepAwake(.off, recordID: id, from: old)
    for (os, choice) in [("linux", BNKeepAwake.off), ("macos", .UNRECOGNIZED(9))] {
        hosts.health.os = os
        hosts.health.keepAwake = choice
        store.read(id)
        await phoneEventually("unsupported") { !store.entry(id).reading }
        #expect(store.entry(id).keepAwake == nil)
        store.setKeepAwake(.always, recordID: id, from: store.entry(id))
    }
    hosts.health = .with { $0.os = "macos"; $0.restart.state = .failed; $0.restart.text = "Cancelled" }
    store.read(id)
    await phoneEventually("restart report") { !store.entry(id).reading }
    let before = store.entry(id)
    store.setKeepAwake(.off, recordID: id, from: before)
    var offline = hosts.mac
    offline.link = .problem(.unreachable)
    store.follow([offline])
    store.setKeepAwake(.off, recordID: id, from: before)
    store.read(id)
    await Task.yield()
    #expect(hosts.settings.isEmpty && store.entry(id).health == nil)
}

@MainActor
@Test func a3128_lateReadsAndSettingsCannotOverwriteAReconnectionOrRestoreARemovedMac() async {
    for setting in [false, true] {
        let hosts = A3128Machines()
        let store = await hosts.loaded()
        let id = hosts.mac.id
        let pending = AsyncStream<Void>.makeStream()
        hosts.wait = pending.stream
        hosts.health.keepAwake = .off
        if setting {
            store.setKeepAwake(.off, recordID: id, from: store.entry(id))
        } else {
            store.read(id)
        }
        await phoneEventually("first request") { hosts.settings.count + hosts.reads == 3 }
        var offline = hosts.mac
        offline.link = .connecting
        store.follow([offline])
        hosts.health.keepAwake = .always
        hosts.health.awakeHeld = true
        hosts.wait = nil
        store.follow([hosts.mac])
        await phoneEventually("reconnected") { store.entry(id).keepAwake == .always }
        if setting { store.follow([]) }
        pending.continuation.finish()
        await phoneEventually("delayed answer") { hosts.finished == 4 }
        if setting {
            #expect(store.entries.isEmpty)
        } else {
            #expect(store.entry(id).keepAwake == .always && store.entry(id).health?.awakeHeld == true)
        }
    }
}

@MainActor
@Test func a3128_refusalsAndFailedReadsDoNotClaimSuccess() async {
    let hosts = A3128Machines()
    let store = await hosts.loaded()
    let id = hosts.mac.id
    hosts.reply = .error(.with { $0.code = .failedPrecondition; $0.message = "Setting not saved" })
    store.setKeepAwake(.always, recordID: id, from: store.entry(id))
    await phoneEventually("refused") { !store.entry(id).busy }
    #expect(store.entry(id).actionError == "Setting not saved" && store.entry(id).keepAwake == .whileWorkRuns)
    hosts.reply = .done(BNDone())
    store.setKeepAwake(.always, recordID: id, from: store.entry(id))
    await phoneEventually("wrong response") { !store.entry(id).busy }
    #expect(store.entry(id).keepAwake == nil && store.entry(id).error == IdeasError.unexpected.description)
    hosts.failure = .refused("Read failed")
    store.read(id)
    await phoneEventually("failed read") { !store.entry(id).reading }
    store.setKeepAwake(.always, recordID: id, from: store.entry(id))
    #expect(store.entry(id).error == "Read failed" && hosts.settings.count == 2)
    hosts.reply = nil
    hosts.failure = nil
    hosts.health.keepAwake = .off
    store.read(id)
    await phoneEventually("recovered") { store.entry(id).keepAwake == .off }
    #expect(store.entry(id).error == nil && !store.entry(id).settingAwake)
}

#if os(macOS)
@MainActor
@Test func a3128_keepAwakeAndRestartAtBothTextSizes() throws {
    let mac = PhoneSample.charlot
    let actions = PhoneSample.healthActions(.healthy)
    for size in [DynamicTypeSize.large, PhoneTheme.largestTextSize] {
        let sheet = VStack(spacing: 0) {
            MachinesSheetHead {}
            ScrollView { MachinesSheetList(machines: [mac], actions: actions) }
        }
        .background(PhoneTheme.Color.surface)
        let (window, view) = PhoneSnapshot.laidOutView(of: sheet, dynamicTypeSize: size)
        defer { withExtendedLifetime(window) {} }
        let ids = a3012Nodes(view).compactMap(\.id)
        for id in ["keepAwake", "keepAwake.hold", "restart"] {
            #expect(ids.contains("machines.health.\(mac.id).\(id)"))
        }
        if let folder = ProcessInfo.processInfo.environment["A3128_SHOTS"], !folder.isEmpty {
            let png = try PhoneSnapshot.png(drawing: sheet, dynamicTypeSize: size)
            let path = URL(fileURLWithPath: folder, isDirectory: true)
            try png.write(to: path.appendingPathComponent(size == .large ? "normal.png" : "large.png"))
        }
    }
}
#endif
