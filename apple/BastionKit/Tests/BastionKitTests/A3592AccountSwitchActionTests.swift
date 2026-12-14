import Foundation
import Testing
@testable import BastionKit

@MainActor @Test func a3592_accountSwitchOnlyActsOnTheConfirmedOrganizationAndConnection() async throws {
    let owner = organization91()
    let policy = try #require(AccountSwitch(owner, in: [owner]))
    let host = SwitchHost91(Limits.protocolVersion)
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    _ = try await ready91(client)
    let target = AccountSwitchAction.Target(hostID: "one", machine: "Studio Mac", connection: client, policy: policy)
    let other = AccountSwitchAction.Target(hostID: "two", machine: "Other Mac", connection: client, policy: policy)
    let action = AccountSwitchAction()
    #expect(await action.prepare(target) { target })
    #expect(action.prepared)
    action.cancel()
    await action.confirm { target }
    #expect(!action.prepared)
    #expect(await action.prepare(target) { target })
    await action.confirm { other }
    #expect(!action.prepared)
    #expect(await action.prepare(target) { target })
    var changed = owner
    changed.accounts.swapAt(0, 2)
    let updated = try #require(AccountSwitch(changed, in: [changed]))
    let reordered = AccountSwitchAction.Target(hostID: "one", machine: "Studio Mac", connection: client, policy: updated)
    action.updated(reordered)
    #expect(!action.prepared)
    await action.confirm { reordered }
    #expect(await host.changes.isEmpty)
    #expect(await action.prepare(target) { target })
    await action.confirm { target }
    _ = try await ready91(client)
    #expect(action.message != nil && !action.busy)
    // Refused, mismatched then accepted. Every retry requires a new confirmation.
    for count in 2...4 {
        #expect(await action.prepare(target) { target })
        await action.confirm { target }
        #expect(action.message != nil)
        #expect(action.busy == (count == 4))
        await action.confirm { target }
        #expect(await host.changes.count == count)
    }
    #expect(await action.prepare(target) { target } == false)
    action.updated(nil)
    #expect(action.message == nil && !action.busy)
    await client.stop()
}
