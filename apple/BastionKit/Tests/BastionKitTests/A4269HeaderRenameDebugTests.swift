import Foundation
import SwiftProtobuf
import Testing
@testable import BastionKit

@Test func a4269_renameAndReplyRowsStayPrivateOutsideTheWire() throws {
    let row = BNMcpHeaderKey.with {
        $0.keyID = UUID().uuidString
        $0.name = UUID().uuidString
    }
    func check<T>(_ value: T) {
        for text in [String(describing: value), String(reflecting: value)] {
            if !text.contains("<redacted>") || text.contains(row.keyID) || text.contains(row.name) {
                Issue.record("Header label redaction failed for \(String(reflecting: T.self))")
            }
        }
    }

    let action = BNMcpHeaderKeys.OneOf_Action.rename(row)
    let command = BNCommand.with { $0.mcpHeaderKeys.action = action }
    let list = BNMcpHeaderList.with { $0.keys = [row] }
    let reply = BNCommandResult.with { $0.mcpHeaderList = list }
    check(row)
    check(action)
    check(command.mcpHeaderKeys)
    check(command)
    check(list)
    check(reply)
    let decoded = try BNCommand(serializedBytes: command.serializedData())
    let received = try BNCommandResult(serializedBytes: reply.serializedData())
    if decoded.mcpHeaderKeys.rename != row || received.mcpHeaderList.keys != [row] {
        Issue.record("An MCP header row changed in transit")
    }
}
