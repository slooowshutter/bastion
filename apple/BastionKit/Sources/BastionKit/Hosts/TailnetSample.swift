import Foundation

// Part 20. charlot's tailnet as on 27 Nov 2026, for the pictures of the Mac's
// Settings → Network and of the iPhone's Network sheet: `tested` (after
// "Test all"), `testing` (the phone's test runs, the Mac mini's waits) and
// `fresh` (the list before any test).

public enum TailnetSample {
    public enum Case: String, CaseIterable, Sendable {
        case tested, testing, fresh
    }

    /// The tailnet of `kind`, its tests ended before `now`.
    public static func speed(_ kind: Case, now: Date) -> TailnetSpeed {
        let ms = UInt64(now.timeIntervalSince1970 * 1000)
        var phone = device("iphone181", "iOS", "100.75.197.11", online: true, path: .relay, relay: "par", apps: ["Marc\u{2019}s iPhone"])
        var laptop = device("marcs-macbook-pro-1", "macOS", "100.113.143.21", online: true, path: .direct, apps: ["MacBook Pro"])
        var mini = device("squires-mac-mini-1", "macOS", "100.103.209.24", online: true)
        let old = device("marcs-macbook-pro", "macOS", "100.64.33.36", online: false)
        let box = device("squires-mac-mini", "macOS", "100.77.224.122", online: false)
        var speed = TailnetSpeed()
        if kind != .fresh {
            laptop.last = test(laptop.address, at: ms - 40_000, ping: 8, path: .direct, down: 412_600_000, up: 96_300_000, rtt: 11)
            mini.last = test(mini.address, at: ms - 25_000, ping: 96, path: .relay, relay: "nyc")
        }
        if kind == .tested {
            phone.last = test(phone.address, at: ms - 55_000, ping: 21, path: .relay, relay: "par", down: 48_300_000, up: 12_100_000, rtt: 34)
        }
        if kind == .testing {
            speed.testing = phone.address
            speed.queue = [mini.address]
        }
        var tailnet = BNTailnet()
        tailnet.host = "charlot"
        tailnet.devices = [phone, laptop, mini, old, box]
        speed.tailnet = tailnet
        return speed
    }

    private static func device(
        _ name: String, _ os: String, _ address: String, online: Bool, path: BNLinkPath = .unspecified, relay: String = "", apps: [String] = []
    ) -> BNTailnetDevice {
        var device = BNTailnetDevice()
        device.name = name
        device.os = os
        device.address = address
        device.online = online
        device.path = path
        device.relay = relay
        device.apps = apps
        device.testable = !apps.isEmpty
        return device
    }

    private static func test(
        _ address: String, at ms: UInt64, ping: UInt32, path: BNLinkPath, relay: String = "", down: UInt64 = 0, up: UInt64 = 0, rtt: UInt32 = 0
    ) -> BNLinkTest {
        var test = BNLinkTest()
        test.address = address
        test.testedMs = ms
        test.pingMs = ping
        test.path = path
        test.relay = relay
        test.downBps = down
        test.upBps = up
        test.appRttMs = rtt
        return test
    }
}
