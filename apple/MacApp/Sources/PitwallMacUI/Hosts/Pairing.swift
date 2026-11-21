import Foundation
import PitwallKit

/// Adds a host on the tailnet to the app: its record in the host file and
/// its token in the token store. Step I2: there is no sheet for this yet, so
/// the program takes it as an option (`PitwallApp --add-host`).
public enum Pairing {
    public enum PairingError: Error, Equatable {
        /// The text is not the two lines of `pitwall token new`.
        case badPair
        /// Not "ws://<host>:<port>/v1/socket".
        case badURL(String)
    }

    /// The colors of the hosts that are not this Mac, in the order they are added.
    static let colors = ["#f59e0b", "#34d399", "#f472b6", "#a78bfa"]

    /// `pair` is what `pitwall token new <device name>` printed on the host:
    /// "device <id>" and "token <token>". A host of the same name is
    /// replaced: that is how a host is paired again. Returns the new record.
    @discardableResult
    public static func addHost(name: String, url: URL, pair: String, hostsFile: URL, tokens: any TokenStore) throws -> HostRecord {
        let lines = pair.split(whereSeparator: \.isNewline).map(String.init)
        guard lines.count == 2, lines[0].hasPrefix("device "), lines[1].hasPrefix("token ") else { throw PairingError.badPair }
        let deviceID = String(lines[0].dropFirst("device ".count))
        let token = String(lines[1].dropFirst("token ".count))
        guard PitwallID.isValid(deviceID), !token.isEmpty else { throw PairingError.badPair }
        guard url.scheme == "ws", url.host != nil, url.port != nil, url.path == Limits.socketPath else {
            throw PairingError.badURL(url.absoluteString)
        }

        let file = HostRecordFile(url: hostsFile)
        var records = try file.load()
        let old = records.firstIndex { !$0.isLocal && $0.name == name }
        let remote = records.filter { !$0.isLocal }.count
        let record = HostRecord(
            id: old.map { records[$0].id } ?? PitwallID.make(),
            name: name,
            shortName: name,
            colorHex: old.map { records[$0].colorHex } ?? colors[remote % colors.count],
            endpoint: .webSocket(url: url),
            deviceID: deviceID)
        // The token first: a record with no token only shows "pair it again".
        try tokens.setToken(token, forHost: record.id)
        if let old { records[old] = record } else { records.append(record) }
        try file.save(records)
        return record
    }
}

// Card A802. A machine added by `pitwall machine install` (CONTRACTS-8.md
// 5.5): the record and the token come from the `credential` line of the
// tool (5.2), never from typed text.
extension Pairing {
    /// The record of the app for a machine whose tailnet address is
    /// `address` (`MachineEnd.address`): a record on the tailnet whose
    /// endpoint URL has that host. `nil`: a new machine. The sheet runs an
    /// update for a machine that has one (5.5).
    public static func machineRecord(address: String, in records: [HostRecord]) -> HostRecord? {
        guard !address.isEmpty else { return nil }
        return records.first { record in
            guard !record.isLocal, case .webSocket(let url) = record.endpoint else { return false }
            return url.host == address
        }
    }

    /// The short name of a machine: the first word of `name` (up to the
    /// first space), cut to 8 characters (5.5).
    public static func shortName(of name: String) -> String {
        let word = name.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true).first.map(String.init) ?? name
        return String(word.prefix(8))
    }

    /// Adds the host of an install from its credential (5.5), as `addHost`
    /// does for the two lines of `pitwall token new`:
    ///
    /// - The record: a new ID (`PitwallID.make`), the name
    ///   `credential.name`, `shortName(of:)` of it, the first color of
    ///   `colors` that no other record on the tailnet has (when every color
    ///   is taken, as `addHost` picks), the endpoint `credential.url`, the
    ///   device ID `credential.deviceID`.
    /// - A record whose address is the same (`machineRecord`) is the same
    ///   host: it keeps its ID, its name and its color, and gets the new
    ///   device ID and token.
    /// - `credential.url` must be "ws://<host>:<port>/v1/socket", else
    ///   `PairingError.badURL` and nothing is written.
    /// - With `expectedAddress` (the address of the probe), a URL whose host
    ///   differs is `PairingError.badURL` and nothing is written.
    /// - The token goes into `tokens` first, then the record into the file:
    ///   a record with no token only shows "pair it again", a token with no
    ///   record is never read.
    ///
    /// The token is never logged and never written anywhere else.
    @discardableResult
    public static func addMachine(
        _ credential: MachineCredential, expectedAddress: String? = nil, hostsFile: URL, tokens: any TokenStore
    ) throws -> HostRecord {
        let file = HostRecordFile(url: hostsFile)
        let record = try recordToAdd(credential, expectedAddress: expectedAddress, in: file)
        // The token first: a record with no token only shows "pair it again".
        try tokens.setToken(credential.token, forHost: record.id)
        try put(record, into: file)
        return record
    }

    /// Card A976b. `addMachine` as the app does it, on its main actor: the
    /// token goes to `tokens` on the store's queue (a Keychain prompt may
    /// wait there, never on the main thread), then the host file is read
    /// again and written here, so a record that the app saved while the
    /// token waited is kept. The same rules and errors as `addMachine`.
    @MainActor
    @discardableResult
    public static func addMachineInApp(
        _ credential: MachineCredential, expectedAddress: String? = nil, hostsFile: URL, tokens: any TokenStore
    ) async throws -> HostRecord {
        let file = HostRecordFile(url: hostsFile)
        let record = try recordToAdd(credential, expectedAddress: expectedAddress, in: file)
        // The token first: a record with no token only shows "pair it again".
        try await tokens.writeToken(credential.token, forHost: record.id)
        try put(record, into: file)
        return record
    }

    /// The record of `credential` under the rules of `addMachine`, with the
    /// records of `file`. Nothing is written.
    private static func recordToAdd(_ credential: MachineCredential, expectedAddress: String?, in file: HostRecordFile) throws -> HostRecord {
        let url = credential.url
        guard url.scheme == "ws", let address = url.host, url.port != nil, url.path == Limits.socketPath else {
            throw PairingError.badURL(url.absoluteString)
        }
        // The credential comes from the machine: it names the address that the probe saw, or nothing changes.
        if let expectedAddress, address != expectedAddress { throw PairingError.badURL(url.absoluteString) }
        guard PitwallID.isValid(credential.deviceID), !credential.token.isEmpty else { throw PairingError.badPair }

        let records = try file.load()
        if var same = machineRecord(address: address, in: records) {
            same.endpoint = .webSocket(url: url)
            same.deviceID = credential.deviceID
            return same
        }
        let taken = Set(records.filter { !$0.isLocal }.map(\.colorHex))
        let remote = records.filter { !$0.isLocal }.count
        return HostRecord(
            id: PitwallID.make(),
            name: credential.name,
            shortName: shortName(of: credential.name),
            colorHex: colors.first { !taken.contains($0) } ?? colors[remote % colors.count],
            endpoint: .webSocket(url: url),
            deviceID: credential.deviceID)
    }

    /// Puts `record` into `file` as it is now: in place of the record with
    /// its ID, else at the end.
    private static func put(_ record: HostRecord, into file: HostRecordFile) throws {
        var records = try file.load()
        if let index = records.firstIndex(where: { $0.id == record.id }) {
            records[index] = record
        } else {
            records.append(record)
        }
        try file.save(records)
    }
}
