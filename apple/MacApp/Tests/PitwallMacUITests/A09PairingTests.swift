import Foundation
import PitwallKit
import XCTest

@testable import PitwallMacUI

final class A09PairingTests: XCTestCase {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("pw-pair-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func test_a09_addHostWritesTheRecordAndTheToken() throws {
        let root = try folder()
        let hosts = root.appendingPathComponent("hosts.json")
        let tokens = FileTokenStore(url: root.appendingPathComponent("tokens.json"))
        let url = try XCTUnwrap(URL(string: "ws://home.example.ts.net:7433/v1/socket"))
        let device = PitwallID.make()

        let record = try Pairing.addHost(name: "14", url: url, pair: "device \(device)\ntoken abc123\n", hostsFile: hosts, tokens: tokens)
        XCTAssertEqual(record.deviceID, device)
        XCTAssertEqual(record.endpoint, .webSocket(url: url))
        XCTAssertFalse(record.isLocal)
        XCTAssertEqual(try HostRecordFile(url: hosts).load(), [record])
        XCTAssertEqual(try tokens.token(forHost: record.id), "abc123")
        // The token is in the token store only.
        XCTAssertFalse(try String(contentsOf: hosts, encoding: .utf8).contains("abc123"))

        // The same name again: the same host with the new device and token.
        let device2 = PitwallID.make()
        let again = try Pairing.addHost(name: "14", url: url, pair: "device \(device2)\ntoken def456", hostsFile: hosts, tokens: tokens)
        XCTAssertEqual(again.id, record.id)
        XCTAssertEqual(again.colorHex, record.colorHex)
        XCTAssertEqual(try HostRecordFile(url: hosts).load().map(\.deviceID), [device2])
        XCTAssertEqual(try tokens.token(forHost: record.id), "def456")

        // A second host gets another color.
        let other = try Pairing.addHost(name: "Mini", url: url, pair: "device \(device)\ntoken x", hostsFile: hosts, tokens: tokens)
        XCTAssertNotEqual(other.colorHex, record.colorHex)
        XCTAssertEqual(try HostRecordFile(url: hosts).load().count, 2)
    }

    func test_a09_addHostRefusesABadPairAndABadURL() throws {
        let root = try folder()
        let hosts = root.appendingPathComponent("hosts.json")
        let tokens = FileTokenStore(url: root.appendingPathComponent("tokens.json"))
        let good = try XCTUnwrap(URL(string: "ws://home:7433/v1/socket"))
        let pair = "device \(PitwallID.make())\ntoken abc"
        for bad in ["", "token abc\ndevice x", "device not-an-id\ntoken abc", "device \(PitwallID.make())\ntoken "] {
            XCTAssertThrowsError(try Pairing.addHost(name: "14", url: good, pair: bad, hostsFile: hosts, tokens: tokens), bad) {
                XCTAssertEqual($0 as? Pairing.PairingError, .badPair)
            }
        }
        for bad in ["http://home:7433/v1/socket", "ws://home/v1/socket", "ws://home:7433/other", "wss://home:7433/v1/socket"] {
            let url = try XCTUnwrap(URL(string: bad))
            XCTAssertThrowsError(try Pairing.addHost(name: "14", url: url, pair: pair, hostsFile: hosts, tokens: tokens), bad)
        }
        // Nothing was written.
        XCTAssertEqual(try HostRecordFile(url: hosts).load(), [])
    }
}
