import Foundation

// P4.0. The value of `SetMcpSecret` is a secret (CONTRACTS-4.md section 3):
// its debug text names the length of the value, never the value. This
// replaces the text form of SwiftProtobuf for this one message.

extension BNSetMcpSecret {
    /// `SetMcpSecret(serverID: <server_id>, slot: <slot>, value: <n> bytes)`,
    /// with `n` the UTF-8 length of `value`.
    public var debugDescription: String {
        "SetMcpSecret(serverID: \(serverID), slot: \(slot), value: \(value.utf8.count) bytes)"
    }
}
