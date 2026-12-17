import Foundation
import SwiftProtobuf
import Testing
@testable import BastionKit

@Test func a4666_eachHostSnapshotSetsItsOwnEditPolicy() {
    var state = WorkState()
    var frame = BNHostMessage()
    frame.resumeReset.host.snapshot.supportsReviewedVaultEdits = true
    #expect(!state.supportsReviewedVaultEdits)
    #expect(WorkStore.reduce(&state, frame))
    #expect(state.supportsReviewedVaultEdits)
    #expect(!WorkStore.reduce(&state, frame))
    frame.resumeReset.host.snapshot = BNHostSnapshot()
    #expect(WorkStore.reduce(&state, frame))
    #expect(!state.supportsReviewedVaultEdits)
}

@Test func a4666_reviewedEditRedactsEveryEnvelopeAndPreservesTheWireMessage() throws {
    let value = UUID().uuidString
    let owner = UUID().uuidString
    var edit = BNReviewedVaultEdit()
    edit.expected.name = owner
    edit.save.value = value
    var packet = BNClientMessage()
    packet.command.changeVaultPool.reviewedEdit = edit

    func privateFields<T>(_ item: T) {
        for output in [String(describing: item), String(reflecting: item)] {
            if output.contains(value) || output.contains(owner) {
                Issue.record("A reviewed Vault edit exposed a private field")
            }
        }
    }
    privateFields(edit.action)
    privateFields(edit)
    privateFields(packet.command.changeVaultPool.action)
    privateFields(packet.command.changeVaultPool)
    privateFields(packet.command.body)
    privateFields(packet)
    let decoded = try BNClientMessage(serializedBytes: packet.serializedData())
    if decoded != packet { Issue.record("The reviewed edit did not survive encoding") }
}
