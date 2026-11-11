import Foundation
import XCTest

@testable import PitwallKit

/// Step I2: the connection of the app over the WebSocket carrier, to a host
/// on another machine. It runs only with `PITWALL_I2_URL`, `PITWALL_I2_BUILD`
/// and `PITWALL_I2_PAIR` (a file with the two lines of `pitwall token new`),
/// the same three as the Rust test `i2_host_role.rs`.
final class I2RemoteHostTests: XCTestCase {
    func test_i2_theConnectionOfTheAppReachesAHostOnAnotherMachine() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let text = env["PITWALL_I2_URL"], let url = URL(string: text), let build = env["PITWALL_I2_BUILD"], let pairFile = env["PITWALL_I2_PAIR"] else {
            throw XCTSkip("no PITWALL_I2_URL, PITWALL_I2_BUILD and PITWALL_I2_PAIR")
        }
        let lines = try String(contentsOfFile: pairFile, encoding: .utf8).split(whereSeparator: \.isNewline).map(String.init)
        let device = String(try XCTUnwrap(lines.first).dropFirst("device ".count))
        let token = String(try XCTUnwrap(lines.last).dropFirst("token ".count))

        let connection = Connection(dialer: WebSocketDialer(url: url), credentials: Credentials(deviceID: device, token: token, build: build))
        let ready = expectation(description: "the connection is ready")
        ready.assertForOverFulfill = false
        let listener = Task {
            for await event in connection.events {
                if case .state(let state) = event {
                    print("i2: state \(state)")
                    if state == .ready { ready.fulfill() }
                }
            }
        }
        await connection.start()
        await fulfillment(of: [ready], timeout: 15)
        let result = try await connection.run(.listTerminals(PWListTerminals()))
        guard case .terminals = result.result else { return XCTFail("list_terminals answered \(result)") }
        await connection.stop()
        listener.cancel()
    }
}
