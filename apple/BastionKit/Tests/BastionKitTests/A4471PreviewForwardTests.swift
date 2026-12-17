import BastionKit
import Foundation
import Testing

@Test func a4471_previewCanReuseOnlyTheExactPairingWithoutClosingAnExistingForward() async throws {
    let forwarder = PortForwarder()
    let target = ForwardTarget(
        socketURL: try #require(URL(string: "ws://127.0.0.1:9/v1/socket")),
        deviceID: BastionID.make(), token: UUID().uuidString, workspaceID: BastionID.make(), port: 5173
    )
    let opened = try await forwarder.open(target)
    do {
        let same = try await forwarder.openVerified(target)
        #expect(same == opened)
        var other = target
        other.deviceID = BastionID.make()
        let changedDevice = try await forwarder.openVerified(other)
        #expect(changedDevice == nil)
        other = target
        other.token = UUID().uuidString
        let changedLogin = try await forwarder.openVerified(other)
        #expect(changedLogin == nil)
        other = target
        other.socketURL = try #require(URL(string: "ws://localhost:9/v1/socket"))
        let changedServer = try await forwarder.openVerified(other)
        #expect(changedServer == nil)
        #expect(await forwarder.forwards == [opened])
        await forwarder.close(workspaceID: target.workspaceID, port: target.port)
        let replacement = try await forwarder.openVerified(other)
        #expect(replacement != nil)
        let old = try await forwarder.openVerified(target)
        #expect(old == nil)
    } catch {
        await forwarder.closeAll()
        throw error
    }
    await forwarder.closeAll()
}
