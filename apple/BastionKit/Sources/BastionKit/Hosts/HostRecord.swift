import Foundation
import Security

// Card A7. The record of one host, and where its token lives.
// ARCHITECTURE.md section 12: "The client holds one record for each host".

/// One host that the app knows. The token is not here. It is in the Keychain.
public struct HostRecord: Codable, Equatable, Sendable, Identifiable {
    /// Made by the app (`BastionID.make`).
    public var id: String
    /// For people, for example "Home Mac".
    public var name: String
    /// Short name, for example "Home".
    public var shortName: String
    /// The color of this machine everywhere in the app, as "#rrggbb".
    public var colorHex: String
    public var endpoint: Endpoint
    /// The device ID of this app at this host.
    public var deviceID: String
    /// Part 4 (CONTRACTS-4.md 14.2 rule 6): the `Welcome.host_id` that this
    /// record saw at its first connection, kept from then on. `nil` until
    /// then. The app (card A408) writes it at the first `welcome`, and passes
    /// it to `Connection.setDeviceTool` as `expectedHostID` ("" while `nil`).
    public var firstHostID: String?
    /// Part 4 (14.2 rules 1, 2 and 7): the two switches of the device tool for
    /// this host. `nil`: both off. The app (card A408) writes them from the
    /// host menu.
    public var deviceTool: DeviceToolSwitches?
    /// Part 7 (CONTRACTS-7.md 9.2): the host key that a keyed device pinned
    /// at pairing, as 130 lower-case hex characters (65 bytes, SEC1
    /// uncompressed). `nil` for a token device, as every record of the Mac.
    /// Optional, so that a records file written before part 7 still decodes.
    public var hostKey: String?

    public enum Endpoint: Codable, Equatable, Sendable {
        /// The Local engine: the path of its socket.
        case local(socketPath: String)
        /// A host on the tailnet: "ws://<name>:<port>/v1/socket".
        case webSocket(url: URL)
    }

    public init(id: String, name: String, shortName: String, colorHex: String, endpoint: Endpoint, deviceID: String) {
        self.id = id
        self.name = name
        self.shortName = shortName
        self.colorHex = colorHex
        self.endpoint = endpoint
        self.deviceID = deviceID
    }
}

/// The file with the host records: JSON, written to a new file and renamed.
public struct HostRecordFile: Sendable {
    private let url: URL

    public init(url: URL) {
        self.url = url
    }

    /// The records. A missing file is an empty list. A file that does not
    /// parse is an error, never an empty list.
    public func load() throws -> [HostRecord] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode([HostRecord].self, from: data)
    }

    public func save(_ records: [HostRecord]) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        let data = try encoder.encode(records)
        // A new file and a rename: no reader ever sees a half-written file.
        try data.write(to: url, options: .atomic)
    }
}

/// Where device tokens live. A call may wait for the person (a Keychain
/// prompt): the app reads and writes through `readToken` and `writeToken`,
/// off its main thread, on the store's `tokenQueue` (cards A976, A976b).
public protocol TokenStore: Sendable {
    /// The token of the host, or `nil` when there is none.
    func token(forHost hostID: String) throws -> String?
    /// Stores the token, or removes it with `nil`.
    func setToken(_ token: String?, forHost hostID: String) throws
    /// Card A976b. The serial queue of this store's reads and writes, made
    /// with the store, so its copies share it: the app has one store, and
    /// two Keychain prompts never show at once. Another store has its own,
    /// and never waits for this one.
    var tokenQueue: TokenQueue { get }
}

/// Card A976. A serial queue of token reads and writes. The Keychain holds a
/// call until the person answers its prompt ("Bastion wants to use…"): the
/// call waits here, never on the main thread nor on a thread of Swift's pool.
public final class TokenQueue: Sendable {
    private let queue = DispatchQueue(label: "com.marclamy.bastion.tokens")

    public init() {}

    /// Runs `work` on the queue and waits for it there: the caller's thread
    /// is free in that time. Its error comes back as it was thrown.
    ///
    /// Card A976c. On the caller's actor (`isolation`) up to `queue.async`:
    /// the work begins with no thread of Swift's pool, which other work can
    /// hold for long. The answer comes back to that actor; Swift's runtime
    /// passes it through its pool on the way, as for every continuation.
    public func run<T: Sendable>(
        isolation: isolated (any Actor)? = #isolation, _ work: @escaping @Sendable () throws -> T
    ) async throws -> T {
        try await withCheckedThrowingContinuation(isolation: isolation) { continuation in
            queue.async { continuation.resume(with: Result { try work() }) }
        }
    }
}

extension TokenStore {
    /// A store that keeps no queue (a test's store in memory, with its own
    /// lock) gets a new one for each call: nothing it does waits for another
    /// store.
    public var tokenQueue: TokenQueue { TokenQueue() }

    /// `token(forHost:)` on the `tokenQueue`: the app calls this one. On
    /// the caller's actor up to the queue (card A976c).
    public func readToken(forHost hostID: String, isolation: isolated (any Actor)? = #isolation) async throws -> String? {
        try await tokenQueue.run(isolation: isolation) { try self.token(forHost: hostID) }
    }

    /// `setToken(_:forHost:)` on the `tokenQueue`: the app calls this one.
    /// On the caller's actor up to the queue (card A976c).
    public func writeToken(_ token: String?, forHost hostID: String, isolation: isolated (any Actor)? = #isolation) async throws {
        try await tokenQueue.run(isolation: isolation) { try self.setToken(token, forHost: hostID) }
    }
}

/// A status of the `Security` framework that is not a plain success or a
/// missing item. The number is kept, so the cause is never lost.
struct KeychainError: Error, CustomStringConvertible {
    let status: OSStatus

    var description: String { "the Keychain answered with status \(status)" }
}

/// Tokens in the Keychain of the user: generic passwords with the given
/// service name and the host ID as account. A token is never in a file, a
/// log or the defaults.
public struct KeychainTokenStore: TokenStore {
    private let service: String
    /// Card A976b. One queue for this store and its copies: one prompt at a time.
    public let tokenQueue = TokenQueue()

    public init(service: String) {
        self.service = service
    }

    private func query(forHost hostID: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: hostID,
        ]
    }

    public func token(forHost hostID: String) throws -> String? {
        var query = query(forHost: hostID)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
        guard let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public func setToken(_ token: String?, forHost hostID: String) throws {
        guard let token else {
            let status = SecItemDelete(query(forHost: hostID) as CFDictionary)
            if status == errSecSuccess || status == errSecItemNotFound { return }
            throw KeychainError(status: status)
        }
        let data = Data(token.utf8)
        let attributes = [kSecValueData as String: data]
        let updated = SecItemUpdate(query(forHost: hostID) as CFDictionary, attributes as CFDictionary)
        if updated == errSecSuccess { return }
        if updated != errSecItemNotFound { throw KeychainError(status: updated) }
        var add = query(forHost: hostID)
        add[kSecValueData as String] = data
        let added = SecItemAdd(add as CFDictionary, nil)
        guard added == errSecSuccess else { throw KeychainError(status: added) }
    }
}
