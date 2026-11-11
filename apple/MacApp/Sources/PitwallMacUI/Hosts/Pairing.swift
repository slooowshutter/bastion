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
