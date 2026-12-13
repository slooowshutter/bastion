import Foundation
import Testing
@testable import BastionKit

@Test func a3635_aSleepSettingDoesNotPromiseAHold() throws {
    var health = BNMachineHealth()
    health.os = "macos"
    func line(_ active: Int?) throws -> MachineSleepStatus {
        try #require(MachineSleepStatus(health, running: active))
    }
    #expect(try line(0).mode == .whileWorkRuns)
    #expect(try !line(nil).warning)
    #expect(try line(1).warning)
    #expect(try line(1).text == "No sleep hold at last check")
    health.awakeHeld = true
    #expect(try !line(2).warning)
    #expect(try line(2).text == "Kept awake while work runs")
    health.keepAwake = .always
    #expect(try line(1).text == "Kept awake all the time")
    health.awakeHeld = false
    #expect(try line(0).warning)

    health.keepAwake = .off
    #expect(try line(1).text.contains("unknown"))
    let sleeps = BNComeBackSetting.with { $0.id = "sleep"; $0.state = .off }
    let never = BNComeBackSetting.with { $0.id = "sleep"; $0.state = .on; $0.good = true }
    health.comeBack = [sleeps]
    #expect(try line(nil).text == "Can sleep when idle")
    #expect(try !line(0).warning)
    #expect(try line(1).text == "Can sleep while 1 agent works")
    #expect(try line(2).text == "Can sleep while 2 agents work")
    #expect(try line(2).warning)
    health.comeBack = [never]
    #expect(try line(2).text == "Idle sleep disabled by macOS")
    #expect(try !line(2).warning)
    health.comeBack.append(sleeps)
    #expect(try line(2).text.contains("unknown"))
    health.comeBack = [never]
    health.comeBack[0].good = false
    #expect(try line(2).text.contains("unknown"))
    health.keepAwake = .UNRECOGNIZED(123)
    #expect(MachineSleepStatus(health, running: 1) == nil)
    health.keepAwake = .always
    health.os = "linux"
    #expect(MachineSleepStatus(health, running: 0) == nil)
}

private actor HealthHost35: TransportDialer {
    let version: UInt32
    private(set) var changes: [BNKeepAwake] = []
    init(_ version: UInt32) { self.version = version }
    func dial() -> any Transport { Wire(host: self) }
    private func receive(_ value: BNKeepAwake) -> Int {
        changes.append(value)
        return changes.count
    }

    private struct Wire: Transport {
        let host: HealthHost35
        let inbound = AsyncStream<Data>.makeStream()
        func receive() async throws -> Data? {
            var stream = inbound.stream.makeAsyncIterator()
            return await stream.next()
        }
        func close() async { inbound.continuation.finish() }

        func send(_ frame: Data) async throws {
            guard case .message(let packet) = try FrameCodec.decodeFromClient(frame) else { return }
            var answer = BNHostMessage()
            switch packet.body {
            case .hello: answer.welcome.protocol = host.version
            case .ping(let ping): answer.pong.nonce = ping.nonce
            case .command(let command):
                answer.commandResult.commandID = command.commandID
                switch command.body {
                case .readMachineHealth:
                    answer.commandResult.machineHealth.os = "macos"
                    answer.commandResult.machineHealth.keepAwake = .off
                case .setKeepAwake(let request):
                    switch await host.receive(request.keepAwake) {
                    case 1: inbound.continuation.finish(); return
                    case 2: answer.commandResult.error.code = .failedPrecondition
                    case 3: answer.commandResult.done = BNDone()
                    case 4: answer.commandResult.machineHealth.os = "macos"
                    case 5: answer.commandResult.machineHealth.os = "linux"
                    default:
                        answer.commandResult.machineHealth.os = "macos"
                        answer.commandResult.machineHealth.keepAwake = request.keepAwake
                    }
                default: Issue.record("Unexpected command"); inbound.continuation.finish(); return
                }
            default: return
            }
            inbound.continuation.yield(try FrameCodec.encode(answer))
        }
    }
}

@Test(arguments: [UInt32(1), Limits.protocolVersion])
func a3635_sleepChangesCannotFollowAReconnect(_ version: UInt32) async throws {
    let host = HealthHost35(version)
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    let original = try await ready91(client)
    if version == 1 {
        await #expect(throws: CommandError.self) {
            try await client.machineHealth(setting: .always, generation: original)
        }
        #expect(await host.changes.isEmpty)
    } else {
        let read = try await client.machineHealth(setting: nil, generation: original)
        #expect(read.keepAwake == .off)
        await #expect(throws: CommandError.self) {
            try await client.machineHealth(setting: .unspecified, generation: original)
        }
        await #expect(throws: ConnectionError.stopped) {
            try await client.machineHealth(setting: .always, generation: original)
        }
        let fresh = try await ready91(client)
        await #expect(throws: ConnectionError.stopped) {
            try await client.machineHealth(setting: .off, generation: original)
        }
        #expect(await host.changes == [.always])
        for code in [BNErrorCode.failedPrecondition, .internal, .internal, .internal] {
            do {
                _ = try await client.machineHealth(setting: .whileWorkRuns, generation: fresh)
                Issue.record("Accepted an unconfirmed setting")
            } catch let error as CommandError {
                #expect(error.code == code)
            }
        }
        let answer = try await client.machineHealth(setting: .off, generation: fresh)
        #expect(answer.os == "macos" && answer.keepAwake == .off)
        #expect(await host.changes == [.always, .whileWorkRuns, .whileWorkRuns, .whileWorkRuns, .whileWorkRuns, .off])
    }
    await client.stop()
}
