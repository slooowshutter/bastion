import Foundation
import PitwallKit
import XCTest

@testable import PitwallMacUI

/// Found in step I2: a host on the tailnet that the app could not reach
/// showed nothing at all.
final class A09UnreachableHostTests: XCTestCase {
    @MainActor
    func test_a09_aHostThatDoesNotAnswerGetsANotice() async throws {
        let bin = repoRoot.appendingPathComponent("engine/target/debug")
        let root = URL(fileURLWithPath: "/tmp/pw-\(UUID().uuidString.prefix(8))")
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        setenv("SHELL", "/bin/sh", 1)
        let config = AppConfig(
            enginePath: bin.appendingPathComponent("pitwalld"), toolPath: bin.appendingPathComponent("pitwall"),
            hostsFile: root.appendingPathComponent("hosts.json"), localRoot: root)
        let tokens = FileTokenStore(url: root.appendingPathComponent("tokens.json"))
        // Nothing listens on port 9 of this Mac.
        let url = try XCTUnwrap(URL(string: "ws://127.0.0.1:9/v1/socket"))
        try Pairing.addHost(name: "14", url: url, pair: "device \(PitwallID.make())\ntoken abc", hostsFile: config.hostsFile, tokens: tokens)

        let app = AppModel(config: config, tokens: tokens, dock: dockHost())
        app.unreachableNoticeAfter = 0.5
        try await app.start()
        let deadline = ContinuousClock.now + .seconds(10)
        while app.lastNotice == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        await app.stop()
        let notice = try XCTUnwrap(app.lastNotice, "no notice for a host that does not answer")
        XCTAssertTrue(notice.hasPrefix("14 does not answer"), notice)
        // 12 Nov: the cause was App Transport Security, not Local Network;
        // the notice names what a person can check, and the socket error.
        XCTAssertTrue(notice.contains("Tailscale"), notice)
        XCTAssertFalse(notice.contains("Local Network"), notice)
    }
}
