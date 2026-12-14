import Foundation
import SwiftProtobuf
import Testing
@testable import BastionKit

// Keep strings out of assertion diagnostics even if formatting regresses.
private func a4116Private<T>(_ item: T, _ markers: [String]) {
    for text in [String(reflecting: item), String(describing: item)] {
        if markers.contains(where: { text.contains($0) }) {
            Issue.record("An MCP field was disclosed by \(String(reflecting: T.self))")
        }
    }
}

@Test func a4116_directAndNestedHeaderEditsKeepPrivateFieldsOffDebugOutput() throws {
    let path = UUID().uuidString
    let query = UUID().uuidString
    let label = UUID().uuidString
    let payload = UUID().uuidString
    let markers = [path, query, label, payload]
    let target = BNMcpHeaderTarget.with {
        $0.serverID = UUID().uuidString
        $0.url = "https://example.test/\(path)?example=\(query)"
        $0.headerName = "X-Example"
    }
    let add = BNMcpHeaderValue.with {
        $0.name = label
        $0.value = payload
    }
    let replace = BNMcpHeaderValue.with {
        $0.keyID = UUID().uuidString
        $0.value = payload
    }
    let key = BNMcpHeaderKey.with {
        $0.keyID = replace.keyID
        $0.name = label
    }
    a4116Private(target, markers)
    a4116Private(add, markers)
    a4116Private(replace, markers)
    let edits: [BNMcpHeaderKeys.OneOf_Action] = [
        .read(BNDone()), .add(add), .replace(replace), .rename(key), .removeID(key.keyID),
        .order(.with { $0.keyIds = [key.keyID] })
    ]
    for edit in edits {
        let request = BNMcpHeaderKeys.with {
            $0.target = target
            $0.action = edit
        }
        let command = BNCommand.with { $0.mcpHeaderKeys = request }
        let packet = BNClientMessage.with { $0.command = command }
        a4116Private(edit, markers)
        a4116Private(request, markers)
        a4116Private(command.body, markers)
        a4116Private(command, markers)
        a4116Private(packet.body, markers)
        a4116Private(packet, markers)
        let decoded = try BNClientMessage(serializedBytes: packet.serializedData())
        if decoded != packet { Issue.record("Formatting altered a client command") }
    }
    let list = BNMcpHeaderList.with {
        $0.target = target
        $0.keys = [key]
    }
    let result = BNCommandResult.with { $0.mcpHeaderList = list }
    let packet = BNHostMessage.with { $0.commandResult = result }
    a4116Private(list, markers)
    a4116Private(result.result, markers)
    a4116Private(result, markers)
    a4116Private(packet.body, markers)
    a4116Private(packet, markers)
    let decoded = try BNHostMessage(serializedBytes: packet.serializedData())
    if decoded != packet { Issue.record("Formatting altered a host reply") }
}

@Test func a4116_legacyMcpSecretRedactionAlsoHoldsInsideAPacket() {
    let marker = UUID().uuidString
    let secret = BNSetMcpSecret.with {
        $0.slot = "header"
        $0.value = marker
    }
    let packet = BNClientMessage.with { $0.command.setMcpSecret = secret }
    a4116Private(secret, [marker])
    a4116Private(packet.command, [marker])
    a4116Private(packet, [marker])
}

private func a4116Standard<T: SwiftProtobuf.Message>(_ item: T) {
    var expected = String(reflecting: T.self)
    #if DEBUG
    expected += ":\n" + item.textFormatString()
    #endif
    #expect(String(reflecting: item) == expected)
    #expect(String(describing: item) == expected)
}

@Test func a4116_unrelatedPacketsStillUseSwiftProtobufFormatting() {
    let command = BNCommand.with {
        $0.commandID = "visible"
        $0.listTerminals = BNListTerminals()
    }
    let result = BNCommandResult.with {
        $0.commandID = "visible"
        $0.done = BNDone()
    }
    a4116Standard(command)
    a4116Standard(result)
    a4116Standard(BNClientMessage.with { $0.command = command })
    a4116Standard(BNHostMessage.with { $0.commandResult = result })
    a4116Standard(BNClientMessage.with { $0.ping.nonce = 7 })
    a4116Standard(BNHostMessage.with { $0.pong.nonce = 7 })
}
