import Foundation

// Card A7. The record of one host, and where its token lives.
// ARCHITECTURE.md section 12: "The client holds one record for each host".

/// One host that the app knows. The token is not here. It is in the Keychain.
public struct HostRecord: Codable, Equatable, Sendable, Identifiable {
    /// Made by the app (`PitwallID.make`).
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
    public init(url: URL) {
        notBuilt("A7")
    }

    /// The records. A missing file is an empty list. A file that does not
    /// parse is an error, never an empty list.
    public func load() throws -> [HostRecord] {
        notBuilt("A7")
    }

    public func save(_ records: [HostRecord]) throws {
        notBuilt("A7")
    }
}

/// Where device tokens live.
public protocol TokenStore: Sendable {
    /// The token of the host, or `nil` when there is none.
    func token(forHost hostID: String) throws -> String?
    /// Stores the token, or removes it with `nil`.
    func setToken(_ token: String?, forHost hostID: String) throws
}

/// Tokens in the Keychain of the user: generic passwords with the given
/// service name and the host ID as account. A token is never in a file, a
/// log or the defaults.
public struct KeychainTokenStore: TokenStore {
    public init(service: String) {
        notBuilt("A7")
    }

    public func token(forHost hostID: String) throws -> String? {
        notBuilt("A7")
    }

    public func setToken(_ token: String?, forHost hostID: String) throws {
        notBuilt("A7")
    }
}
