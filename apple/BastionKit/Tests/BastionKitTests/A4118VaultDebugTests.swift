import Foundation
import SwiftProtobuf
import Testing
@testable import BastionKit

@Test func a4118_vaultAndVoiceChangesKeepKeysAndEndpointsOutOfDiagnostics() throws {
    let value = UUID().uuidString
    let path = UUID().uuidString
    let endpoint = "https://example.test/\(path)"

    func check<T>(_ item: T) {
        for text in [String(reflecting: item), String(describing: item)] {
            if text.contains(value) || text.contains(path) {
                Issue.record("A private field was disclosed by \(String(reflecting: T.self))")
            }
        }
    }

    let key = BNSetVaultKey.with { $0.value = value }
    let voice = BNSetVoiceKey.with { $0.apiKey = value }
    let provider = BNSetVoiceProvider.with {
        $0.key = value
        $0.endpoint = endpoint
    }
    let edit = BNCheckedVaultEdit.with { $0.save = key }
    let original = BNReplaceVaultOriginal.with { $0.replacement = key }
    let eleven = BNConfigureElevenLabs.with { $0.settings = voice }
    let custom = BNConfigureVoiceProvider.with { $0.settings = provider }
    check(key)
    check(voice)
    check(provider)
    check(edit.action)
    check(edit)
    check(original)
    check(eleven)
    check(custom)

    var bodies: [BNCommand.OneOf_Body] = [
        .setVaultKey(key), .setVoiceKey(voice), .setVoiceProvider(provider)
    ]
    let actions: [BNChangeVaultPool.OneOf_Action] = [
        .save(key), .checked(edit), .replaceOriginal(original),
        .configureElevenlabs(eleven), .configureProvider(custom)
    ]
    for action in actions {
        let change = BNChangeVaultPool.with {
            $0.endpoint = endpoint
            $0.action = action
        }
        check(action)
        check(change)
        bodies.append(.changeVaultPool(change))
    }
    for body in bodies {
        let command = BNCommand.with { $0.body = body }
        let packet = BNClientMessage.with { $0.command = command }
        check(body)
        check(command)
        check(packet.body)
        check(packet)
        let decoded = try BNClientMessage(serializedBytes: packet.serializedData())
        if decoded != packet { Issue.record("Formatting altered a client command") }
    }
}
