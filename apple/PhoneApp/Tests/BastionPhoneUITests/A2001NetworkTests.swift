import Foundation
import BastionKit
import Testing

@testable import BastionPhoneUI

// Part 20 (CONTRACTS-8.md 20.4): the Network sheet's store, on the connection
// of each record, through a host in memory that answers from a script and
// keeps what it was sent. Nothing reaches a real Mac.

@MainActor
private final class A2001Host {
    var sent: [BNCommand.OneOf_Body] = []
    /// Each `test_link` waits here until the test lets it go.
    var held: [CheckedContinuation<Void, Never>] = []

    func run(_ recordID: String, _ body: BNCommand.OneOf_Body) async throws -> BNCommandResult {
        sent.append(body)
        var result = BNCommandResult()
        switch body {
        case .readTailnet:
            result.result = .tailnet(TailnetSample.speed(.fresh, now: Date()).tailnet ?? BNTailnet())
        case .testLink(let ask):
            await withCheckedContinuation { held.append($0) }
            var test = BNLinkTest()
            test.address = ask.address
            test.downBps = 48_300_000
            test.upBps = 12_100_000
            result.result = .linkTest(test)
        default:
            result.result = .done(BNDone())
        }
        return result
    }

    var tested: [String] {
        sent.compactMap { if case .testLink(let ask) = $0 { ask.address } else { nil } }
    }

    func letOneGo() {
        held.removeFirst().resume()
    }
}

@MainActor
@Test func a2001_the_sheet_reads_each_connected_mac_and_tests_one_device_at_a_time() async {
    let host = A2001Host()
    let store = PhoneNetwork(run: host.run)
    store.readAll([PhoneSample.charlot, PhoneSample.machines[1]])
    await phoneEventually("charlot's tailnet is read") { store.entry("charlot").tailnet != nil }
    #expect(host.sent.count == 1, "the Mac that does not answer is not asked")
    #expect(store.entry("charlot").tailnet?.devices.count == 5)

    store.testAll("charlot")
    await phoneEventually("the first test is sent") { host.held.count == 1 }
    #expect(host.tested == ["100.75.197.11"], "one test at a time")
    #expect(store.entry("charlot").queue == ["100.113.143.21", "100.103.209.24"], "the offline devices are left out")

    host.letOneGo()
    await phoneEventually("the second test is sent") { host.held.count == 1 && host.tested.count == 2 }
    #expect(store.entry("charlot").device("100.75.197.11")?.last.downBps == 48_300_000)

    store.stop("charlot")
    #expect(store.entry("charlot").queue.isEmpty)
    host.letOneGo()
    await phoneEventually("the run is over and the list read again") { !store.entry("charlot").isTesting && host.sent.count == 4 }
    #expect(host.tested == ["100.75.197.11", "100.113.143.21"], "the stopped test was never sent")
}

@MainActor
@Test func a2001_a_mac_that_connects_while_the_sheet_shows_is_read() async {
    let host = A2001Host()
    let store = PhoneNetwork(run: host.run)
    var charlot = PhoneSample.charlot
    charlot.link = .connecting
    store.follow([charlot])
    charlot.link = .connected
    store.follow([charlot])
    #expect(host.sent.isEmpty, "no sheet: nothing is asked")
    charlot.link = .connecting
    store.follow([charlot])
    store.shows = true
    charlot.link = .connected
    store.follow([charlot])
    await phoneEventually("read") { store.entry("charlot").tailnet != nil }
    #expect(host.sent.count == 1)
    // A Mac that left the phone leaves the sheet.
    store.follow([])
    #expect(store.entries.isEmpty)
}

@MainActor
@Test func a2001_the_machines_sheet_offers_network_speed_only_with_a_store() throws {
    var actions = WorkspacesActions.none
    #expect(actions.network == nil, "the pictures of the Machines sheet have no row")
    actions.network = PhoneSample.network(.tested, now: Date())
    #expect(actions.network?.entry("charlot").tailnet?.host == "charlot")
}

#if os(macOS)
import AppKit
import SwiftUI

/// The Machines sheet with "Network speed" under the Macs, kept in /tmp/a2001-shots/phone-machines-network.png.
@MainActor @Test func a2001_the_machines_sheet_draws_its_network_row() throws {
    var actions = WorkspacesActions.none
    actions.network = PhoneSample.network(.tested, now: Date())
    let sheet = PhoneSheetPicture {
        WorkspacesScreen(machines: [PhoneSample.charlot]).phoneTabBar(.workspaces)
    } sheet: {
        VStack(spacing: 0) {
            MachinesSheetHead {}
            ScrollView { MachinesSheetList(machines: [PhoneSample.charlot], actions: actions) }
        }
        .background(PhoneTheme.Color.surface)
    }
    let png = try PhoneSnapshot.png(drawing: sheet)
    let folder = URL(fileURLWithPath: "/tmp/a2001-shots")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try png.write(to: folder.appendingPathComponent("phone-machines-network.png"))
    #expect(png.count > 50_000)
}
#endif
