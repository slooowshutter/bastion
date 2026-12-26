import Foundation
import BastionKit
import Testing

/// Pause between a verified welcome and the first host snapshot. A terminal
/// requested in that interval can be answered separately, after the list.
actor WaitingForSnapshotHost: TransportDialer, Transport {
    private let host: FixHost
    private var subscription: Data?
    private var opening: Data?
    private(set) var requestedAudio = false

    init(snapshot: BNHostSnapshot = BNHostSnapshot(), terminal: BNTerminalInfo? = nil) {
        host = FixHost(snapshot: snapshot) { command in
            if case .openTerminal = command.body, let terminal { return .terminal(terminal) }
            return nil
        }
    }

    func dial() async throws -> any Transport { self }
    func receive() async throws -> Data? { await host.next() }
    func close() async { await host.cut() }

    func send(_ frame: Data) async throws {
        if case .message(let message) = try FrameCodec.decodeFromClient(frame) {
            switch message.body {
            case .subscribe(let request):
                if request.stream == "host" {
                    subscription = frame
                    return
                }
                if request.stream.hasPrefix("talk:") { requestedAudio = true }
            case .command(let command):
                if case .openTerminal = command.body {
                    opening = frame
                    return
                }
            default: break
            }
        }
        await host.received(frame)
    }

    var waiting: Bool { subscription != nil }
    var openingTerminal: Bool { opening != nil }

    func deliverSnapshot() async throws {
        let frame = try #require(subscription)
        subscription = nil
        await host.received(frame)
    }

    func deliverTerminal() async throws {
        let frame = try #require(opening)
        opening = nil
        await host.received(frame)
    }
}
