import Foundation
import SwiftProtobuf

// Card A725. CONTRACTS-7.md 2.6: a host that is newer than this app.
// Protocol 2 keeps growing until the freeze E713, so an older app and a newer
// host both say 2 and connect with no word. What the app receives and does not
// know is then the only sign. Both apps show one soft banner for each host.

/// The banners "Bastion on <host> is newer than this app": one for each
/// host, shown until the owner closes it, and shown once for each build of
/// this app and host.
public struct NewerHosts {
    /// The key in `UserDefaults`: the hosts whose banner was closed, under
    /// the build of the app. Only the build of now is kept.
    static let closedKey = "newerHosts.closed"

    /// The hosts whose banner shows now, by the ID that the app gives them
    /// (the host record).
    public private(set) var shown: Set<String> = []
    /// The build of this app. The Mac learns it from its engine
    /// (`LocalEngine.build`) and sets it before its first connection.
    public var build: String
    private let defaults: UserDefaults

    public init(build: String, defaults: UserDefaults = .standard) {
        self.build = build
        self.defaults = defaults
    }

    /// Shows the banner of `hostID` when `message` holds something that this
    /// build does not know (`holdsUnknown`), unless it was closed for this
    /// build and host. True when the banner starts to show.
    @discardableResult
    public mutating func received(_ message: some SwiftProtobuf.Message, from hostID: String) -> Bool {
        guard !shown.contains(hostID), !closed.contains(hostID), Self.holdsUnknown(message) else { return false }
        shown.insert(hostID)
        return true
    }

    /// The same for an event of a `session:` stream: its reset or its event.
    @discardableResult
    public mutating func received(_ event: ChatEvent, from hostID: String) -> Bool {
        switch event {
        case .reset(_, let reset): received(reset, from: hostID)
        case .event(_, let event): received(event, from: hostID)
        default: false
        }
    }

    /// The owner closed the banner of `hostID`: it does not show again
    /// until the build of the app changes.
    public mutating func close(_ hostID: String) {
        shown.remove(hostID)
        defaults.set([build: closed.union([hostID]).sorted()], forKey: Self.closedKey)
    }

    /// `<host>` of the banner: the name of the record by the name rule of
    /// 2.5 (the forbidden scalars out, cut to `Limits.deviceNameMax`), and
    /// `host` when nothing is left (4.7).
    public static func shownName(_ name: String) -> String {
        let kept = PairLink.cleanName(name)
        return kept.isEmpty ? "host" : kept
    }

    private var closed: Set<String> {
        Set(defaults.dictionary(forKey: Self.closedKey)?[build] as? [String] ?? [])
    }

    /// True when `message`, at any depth, holds a field (a `oneof` arm too)
    /// or an enum value that this build does not know: a `HostEvent` or an
    /// `AgentEvent` with a new arm, an approval with a new option. A host
    /// never drops a field or a value (6.4), so only a newer host sends one.
    public static func holdsUnknown(_ message: some SwiftProtobuf.Message) -> Bool {
        var scan = UnknownScan()
        do {
            try message.traverse(visitor: &scan)
            return false
        } catch {
            return true
        }
    }
}

/// Walks a message and throws `Found` at the first unknown field or enum value.
private struct UnknownScan: Visitor {
    struct Found: Error {}

    mutating func visitUnknown(bytes: Data) throws { throw Found() }

    mutating func visitSingularEnumField<E: SwiftProtobuf.Enum>(value: E, fieldNumber: Int) throws {
        // Every generated enum lists its known cases; `.UNRECOGNIZED(n)` is not one.
        if let type = E.self as? any CaseIterable.Type, !Self.lists(type, value) { throw Found() }
    }

    mutating func visitSingularMessageField<M: Message>(value: M, fieldNumber: Int) throws {
        try value.traverse(visitor: &self)
    }

    private static func lists<C: CaseIterable, E: Equatable>(_: C.Type, _ value: E) -> Bool {
        C.allCases.contains { $0 as? E == value }
    }

    // Plain values are always known.
    mutating func visitSingularDoubleField(value: Double, fieldNumber: Int) throws {}
    mutating func visitSingularInt64Field(value: Int64, fieldNumber: Int) throws {}
    mutating func visitSingularUInt64Field(value: UInt64, fieldNumber: Int) throws {}
    mutating func visitSingularBoolField(value: Bool, fieldNumber: Int) throws {}
    mutating func visitSingularStringField(value: String, fieldNumber: Int) throws {}
    mutating func visitSingularBytesField(value: Data, fieldNumber: Int) throws {}

    // ponytail: the schema has no map; a map would be walked here.
    mutating func visitMapField<K, V: MapValueType>(fieldType: _ProtobufMap<K, V>.Type, value: _ProtobufMap<K, V>.BaseType, fieldNumber: Int) throws {}
    mutating func visitMapField<K, V>(fieldType: _ProtobufEnumMap<K, V>.Type, value: _ProtobufEnumMap<K, V>.BaseType, fieldNumber: Int) throws
    where V.RawValue == Int {}
    mutating func visitMapField<K, V>(fieldType: _ProtobufMessageMap<K, V>.Type, value: _ProtobufMessageMap<K, V>.BaseType, fieldNumber: Int) throws {}
}
