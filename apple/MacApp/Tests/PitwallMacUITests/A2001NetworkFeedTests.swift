import AppKit
import Foundation
import PitwallKit
import Testing

@testable import PitwallMacUI

// Part 20 (CONTRACTS-8.md 20.4): the Network page's feed, through a host that
// holds each answer until the test gives it; the words of the page; and its
// pictures, kept in /tmp/a2001-shots/. Nothing reaches a real host.

/// A host that keeps each command with its `done`, to answer later.
@MainActor
private final class A2001Host {
    var sent: [(hostID: String, command: PWCommand.OneOf_Body, done: @MainActor (DashboardCommands.Answer) -> Void)] = []

    var send: NetworkFeed.Send {
        { [self] hostID, command, done in sent.append((hostID, command, done)) }
    }

    /// The addresses of the `test_link`s sent, in order.
    var tested: [String] {
        sent.compactMap { if case .testLink(let ask) = $0.command { ask.address } else { nil } }
    }

    /// Answers the oldest command that waits with `answer`.
    func answer(_ answer: DashboardCommands.Answer) {
        let first = sent.removeFirst()
        first.done(answer)
    }
}

private func facts(_ id: String, _ connection: ConnectionState, local: Bool = false) -> AppModel.MachineFacts {
    AppModel.MachineFacts(
        id: id, name: id, isLocal: local, connection: connection, reason: "", failed: false, build: "b", os: "macos", workspaces: 1, canApprove: false)
}

private func device(_ name: String, _ address: String, online: Bool = true) -> PWTailnetDevice {
    var device = PWTailnetDevice()
    device.name = name
    device.address = address
    device.online = online
    device.os = "macOS"
    return device
}

private func tailnet() -> PWTailnet {
    var tailnet = PWTailnet()
    tailnet.host = "charlot"
    tailnet.devices = [device("iphone181", "100.75.197.11"), device("macbook", "100.113.143.21"), device("old", "100.64.33.36", online: false)]
    return tailnet
}

private func linkTest(_ address: String, down: UInt64) -> PWLinkTest {
    var test = PWLinkTest()
    test.address = address
    test.downBps = down
    test.upBps = down / 4
    test.pingMs = 9
    test.testedMs = 1_795_600_000_000
    return test
}

@MainActor
@Test func a2001_only_server_macs_are_read_and_test_all_runs_one_at_a_time() {
    let host = A2001Host()
    let feed = NetworkFeed(send: host.send)
    feed.watch(true)
    feed.follow([facts("this-mac", .ready, local: true), facts("charlot", .ready)])
    #expect(host.sent.map(\.hostID) == ["charlot"], "this Mac's Local engine is no server")
    guard case .readTailnet = host.sent.first?.command else {
        Issue.record("not read_tailnet")
        return
    }
    host.answer(.success(.tailnet(tailnet())))
    #expect(feed.state("charlot").tailnet?.devices.count == 3)

    feed.testAll("charlot")
    #expect(host.tested == ["100.75.197.11"], "one test at a time, the offline device left out")
    #expect(feed.state("charlot").testing == "100.75.197.11")
    #expect(feed.state("charlot").queue == ["100.113.143.21"])
    // A second ask for a device that waits or runs adds nothing.
    feed.test("charlot", address: "100.113.143.21")
    #expect(feed.state("charlot").queue == ["100.113.143.21"])

    host.answer(.success(.linkTest(linkTest("100.75.197.11", down: 48_300_000))))
    #expect(feed.state("charlot").device("100.75.197.11")?.last.downBps == 48_300_000)
    #expect(host.tested == ["100.113.143.21"], "the next one starts when the first ends")

    host.answer(.failure(DashboardCommandFailure("no connection to this host")))
    #expect(feed.state("charlot").failures["100.113.143.21"] == "no connection to this host")
    #expect(!feed.state("charlot").isTesting)
    // After the last test the list is read again: its apps and paths may have changed.
    guard case .readTailnet = host.sent.last?.command else {
        Issue.record("the list is not read again")
        return
    }
}

@MainActor
@Test func a2001_stop_drops_the_tests_that_wait_and_a_late_answer_of_a_gone_host_is_dropped() {
    let host = A2001Host()
    let feed = NetworkFeed(send: host.send)
    feed.watch(true)
    feed.follow([facts("charlot", .ready)])
    host.answer(.success(.tailnet(tailnet())))
    feed.testAll("charlot")
    feed.stop("charlot")
    #expect(feed.state("charlot").queue.isEmpty)
    #expect(feed.state("charlot").testing == "100.75.197.11", "the test that runs on the host still shows")

    // The host leaves the app while its test runs: its answer changes nothing.
    feed.follow([])
    host.answer(.success(.linkTest(linkTest("100.75.197.11", down: 1))))
    #expect(feed.states.isEmpty)
}

@MainActor
@Test func a2001_a_host_that_comes_back_is_read_again() {
    let host = A2001Host()
    let feed = NetworkFeed(send: host.send)
    feed.follow([facts("charlot", .connecting)])
    #expect(host.sent.isEmpty, "no page and not ready: nothing is asked")
    feed.watch(true)
    feed.follow([facts("charlot", .ready)])
    #expect(host.sent.count == 1)
    host.answer(.failure(DashboardCommandFailure("This command needs protocol 2.")))
    #expect(feed.state("charlot").error == "This command needs protocol 2.")
    feed.follow([facts("charlot", .connecting)])
    feed.follow([facts("charlot", .ready)])
    #expect(host.sent.count == 1, "it connected again: read again")
}

@Test func a2001_the_words_of_the_page() {
    #expect(NetworkWords.speed(0) == nil)
    #expect(NetworkWords.speed(850_000) == "850 kbit/s")
    #expect(NetworkWords.speed(38_240_000) == "38.2 Mbit/s")
    #expect(NetworkWords.speed(412_600_000) == "413 Mbit/s")
    #expect(NetworkWords.speed(1_240_000_000) == "1.2 Gbit/s")
    #expect(NetworkWords.ping(0) == nil)
    #expect(NetworkWords.ping(8) == "8 ms")
    #expect(NetworkWords.path(.direct, relay: "") == "Direct")
    #expect(NetworkWords.path(.relay, relay: "par") == "Relay · par")
    #expect(NetworkWords.path(.unspecified, relay: "") == nil)
    let now = Date(timeIntervalSince1970: 1_795_600_000)
    let ms = UInt64(now.timeIntervalSince1970 * 1000)
    #expect(NetworkWords.tested(ms - 20_000, now: now) == "Tested just now")
    #expect(NetworkWords.tested(ms - 4 * 60_000, now: now) == "Tested 4 min ago")
    #expect(NetworkWords.tested(ms - 2 * 3_600_000, now: now) == "Tested 2 h ago")
    #expect(NetworkWords.tested(ms - 86_400_000, now: now) == "Tested 1 day ago")
    #expect(NetworkWords.glyph(os: "iOS") == .phone)
    #expect(NetworkWords.glyph(os: "macOS") == .computer)
    #expect(NetworkWords.glyph(os: "linux") == .server)
}

@MainActor
@Test func a2001_the_pictures_of_the_page() throws {
    _ = NSApplication.shared
    let folder = URL(fileURLWithPath: "/tmp/a2001-shots")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let suite = "pitwall.test.a2001.\(UUID().uuidString)"
    let style = StyleModel(defaults: try #require(UserDefaults(suiteName: suite)))
    defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
    for kind in NetworkPictures.Case.allCases {
        let png = try #require(try SettingsWindowController.networkPicture(style: style, sample: kind.rawValue))
        #expect(png.count > 10_000, "the \(kind.rawValue) picture is drawn")
        try png.write(to: folder.appendingPathComponent("network-\(kind.rawValue).png"))
    }
    #expect(try SettingsWindowController.networkPicture(style: style, sample: "nothing") == nil)
}
