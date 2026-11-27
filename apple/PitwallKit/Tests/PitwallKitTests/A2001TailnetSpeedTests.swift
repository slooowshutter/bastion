import Foundation
import Testing

@testable import PitwallKit

// Part 20 (CONTRACTS-8.md 20.4): the order of a page's tests and the words of
// its numbers, shared by the Mac and the iPhone.

private func device(_ name: String, _ address: String, online: Bool = true, apps: [String] = []) -> PWTailnetDevice {
    var device = PWTailnetDevice()
    device.name = name
    device.address = address
    device.online = online
    device.apps = apps
    return device
}

private func speed() -> TailnetSpeed {
    var tailnet = PWTailnet()
    tailnet.devices = [device("iphone181", "a"), device("macbook", "b"), device("old", "c", online: false)]
    var speed = TailnetSpeed()
    speed.tailnet = tailnet
    return speed
}

@Test func a2001_tests_run_one_at_a_time_in_the_order_asked() {
    var speed = speed()
    speed.askAll()
    #expect(speed.queue == ["a", "b"], "the offline device is left out")
    let first = speed.next()
    let second = speed.next()
    #expect(first == "a")
    #expect(second == nil, "one at a time")
    speed.ask("b")
    speed.ask("a")
    #expect(speed.queue == ["b"], "a device that runs or waits is not asked twice")
    var test = PWLinkTest()
    test.address = "a"
    test.downBps = 48_300_000
    let firstOver = speed.ended("a", test: test, failure: nil)
    #expect(!firstOver, "one still waits")
    #expect(speed.device("a")?.last.downBps == 48_300_000)
    let third = speed.next()
    #expect(third == "b")
    let over = speed.ended("b", test: nil, failure: "no connection to this host")
    #expect(over, "the run is over")
    #expect(speed.failures["b"] == "no connection to this host")
    #expect(!speed.isTesting)
    speed.ask("b")
    #expect(speed.failures["b"] == nil, "a new ask clears the old failure")
    speed.stop()
    #expect(speed.queue.isEmpty)
}

@Test func a2001_the_words_of_a_device_and_its_numbers() {
    #expect(TailnetWords.speed(0) == nil)
    #expect(TailnetWords.speed(850_000) == "850 kbit/s")
    #expect(TailnetWords.speed(38_240_000) == "38.2 Mbit/s")
    #expect(TailnetWords.speed(412_600_000) == "413 Mbit/s")
    #expect(TailnetWords.speed(1_240_000_000) == "1.2 Gbit/s")
    #expect(TailnetWords.ping(0) == nil)
    #expect(TailnetWords.ping(8) == "8 ms")
    #expect(TailnetWords.path(.direct, relay: "") == "Direct")
    #expect(TailnetWords.path(.relay, relay: "par") == "Relay · par")
    #expect(TailnetWords.path(.unspecified, relay: "") == nil)
    #expect(TailnetWords.app(device("p", "a", apps: ["Marc’s iPhone"])) == "Open")
    #expect(TailnetWords.app(device("p", "a")) == "Closed")
    #expect(TailnetWords.app(device("p", "a", online: false, apps: ["x"])) == "Offline")
    let now = Date(timeIntervalSince1970: 1_795_600_000)
    let ms = UInt64(now.timeIntervalSince1970 * 1000)
    #expect(TailnetWords.tested(ms - 20_000, now: now) == "Tested just now")
    #expect(TailnetWords.tested(ms - 4 * 60_000, now: now) == "Tested 4 min ago")
    #expect(TailnetWords.tested(ms - 2 * 3_600_000, now: now) == "Tested 2 h ago")
    #expect(TailnetWords.tested(ms - 86_400_000, now: now) == "Tested 1 day ago")
    #expect(TailnetWords.kind(os: "iOS") == .phone)

    // The path of the last test wins over the list's, unless the test found none.
    var mac = device("macbook", "b")
    mac.path = .unspecified
    #expect(TailnetWords.shownPath(mac).path == .unspecified)
    mac.last.path = .relay
    mac.last.relay = "par"
    #expect(TailnetWords.shownPath(mac) == (.relay, "par"))
    // A note shows for an online device only: an offline row says so already.
    mac.last.note = "The app's connection closed during the test."
    #expect(TailnetWords.note(mac) == "The app's connection closed during the test.")
    mac.online = false
    #expect(TailnetWords.note(mac) == nil)
}
