import Foundation
import Testing

@testable import PitwallKit

// Tests of card F1A for the device requests (review p4-code-check-1,
// finding 6): a request ID that shows or runs for one host is refused for
// another host, so a host can never reach the card or the run of another.

private let fixNow = Date(timeIntervalSince1970: 1_800_000_000)
private let fixHome = HostRecord(id: "rec-home", name: "Home Mac", shortName: "Home", colorHex: "#4f8cff", endpoint: .local(socketPath: "/tmp/h"), deviceID: "d1")
private let fixWork = HostRecord(id: "rec-work", name: "Work Mac", shortName: "Work", colorHex: "#ff8c4f", endpoint: .local(socketPath: "/tmp/w"), deviceID: "d2")

private func fixRequest(_ id: String, command: String) -> PWDeviceRunRequest {
    var request = PWDeviceRunRequest()
    request.requestID = id
    request.command = command
    request.timeoutS = 30
    request.expiresMs = UInt64((fixNow.timeIntervalSince1970 + 1_000) * 1000)
    return request
}

private func fixEvent(_ request: PWDeviceRunRequest) -> PWDeviceEvent {
    var event = PWDeviceEvent()
    event.request = request
    return event
}

private func inUse(_ id: String) -> DeviceAction {
    var result = PWDeviceRunResult()
    result.error = "The request ID is in use."
    return .answer(requestID: id, decision: .failed, result: result)
}

@MainActor
private func fixRequests() throws -> DeviceRequests {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("a406fix-\(UUID().uuidString)/device-allow.json")
    let requests = DeviceRequests(wait: 300, allowList: try DeviceAllowList(file: file), clock: { fixNow })
    for record in [fixHome, fixWork] {
        _ = requests.setSwitches(DeviceToolSwitches(enabled: true), hostRecord: record.id)
        _ = requests.reset(hostRecord: record, pending: [], hostOffset: 0)
    }
    return requests
}

@MainActor @Test func a406_sameRequestIDOfAnotherHostIsRefused() throws {
    let requests = try fixRequests()
    let mine = fixRequest("r1", command: "ls")
    #expect(requests.receive(hostRecord: fixHome, event: fixEvent(mine)).count == 1)
    // The other host reuses the ID: no second card, a FAILED to that host.
    let other = fixRequest("r1", command: "rm -rf ~")
    #expect(requests.receive(hostRecord: fixWork, event: fixEvent(other)) == [inUse("r1")])
    #expect(requests.cards(hostRecord: fixWork.id).isEmpty)
    // "Run once" on the card runs the command of the host whose card it is.
    #expect(requests.answer(requestID: "r1", decision: .runOnce) == [.remove("r1"), .run(mine, .runOnce)])
}

@MainActor @Test func a406_sameRequestIDOfAnotherHostIsRefusedWhileItRuns() throws {
    let requests = try fixRequests()
    let mine = fixRequest("r1", command: "ls")
    _ = requests.receive(hostRecord: fixHome, event: fixEvent(mine))
    _ = requests.answer(requestID: "r1", decision: .runOnce)
    #expect(requests.reset(hostRecord: fixWork, pending: [fixRequest("r1", command: "id")], hostOffset: 0) == [inUse("r1")])
    // The run ends: its answer is the one of its own host's request.
    var result = PWDeviceRunResult()
    result.exitCode = 0
    #expect(requests.ran(requestID: "r1", decision: .runOnce, result: result) == [.answer(requestID: "r1", decision: .runOnce, result: result)])
    // The other host's refusal is kept like any answer (14.4 rule 2).
    #expect(requests.receive(hostRecord: fixWork, event: fixEvent(fixRequest("r1", command: "id"))) == [inUse("r1")])
}
