import CryptoKit
import Foundation
import os

// Card A723 (lead). The request that waits, in `pairing.json`
// (CONTRACTS-7.md 9.2), the time `ends_at` written once (4.6), the steps of
// "paired" in the order of 4.7, and the forgetting of a request (4.6). The
// file never holds the code: only the pair key made from it.

/// The first `pair_pending` of a request that passed its checks (4.6), as
/// the phone keeps it: every field, so that a redial can be checked byte for
/// byte and the record can be written (4.7).
public struct PairingPending: Equatable, Sendable {
    public var hostID: String
    public var hostName: String
    /// 65 bytes. The phone pins it when the pairing is allowed.
    public var hostKey: Data
    public var hostNonce: Data
    /// 4 or 16 bytes each, in the order of the frame.
    public var addresses: [Data]
    public var hostTimeMs: UInt64
    public var expiresMs: UInt64
    public var proof: Data

    public init(_ frame: BNPairPending) {
        hostID = frame.hostID
        hostName = frame.hostName
        hostKey = frame.hostKey
        hostNonce = frame.hostNonce
        addresses = frame.addresses
        hostTimeMs = frame.hostTimeMs
        expiresMs = frame.expiresMs
        proof = frame.proof
    }
}

/// Everything of `pairing.json` (9.2): one request of this phone to one
/// host, from before its `pair_request` until it is paired or forgotten.
public struct PairingRequest: Equatable, Sendable {
    /// The ID of the host record that the pairing makes, or replaces for
    /// "Pair again".
    public var recordID: String
    /// "Pair again" of the record `recordID`.
    public var pairAgain: Bool
    /// A lower-case UUID v4, made for this request.
    public var deviceID: String
    public var kind: BNDeviceKind
    /// The name of this phone in the request (5.2 step 1).
    public var phoneName: String
    /// The account of the device key: `recordID`, or "<recordID>.new" for
    /// "Pair again" (3.1).
    public var account: String
    /// The public key of the request (65 bytes): the `public_key` of every
    /// `pair_request`, and what `promoteKey` expects after a crash (4.7).
    public var publicKey: Data
    /// `<name>` before a proof: the `name` of the link or the typed address (2.5).
    public var shownName: String
    /// The IP literal to dial, canonical, IPv6 with no brackets (5.2 step 3).
    public var host: String
    public var port: Int

    /// The one URL of the request: `ws://<host>:<port>/v1/socket`, an IPv6
    /// host in brackets. `PairingSession` dials it, and `PairingFile.paired`
    /// writes it as the endpoint of the record (4.7: "the dialed address and
    /// port"). `nil` only when the system cannot make a URL of the text.
    public var endpoint: URL? {
        // An IPv6 literal holds colons, so it goes in brackets (RFC 3986).
        let literal = host.contains(":") ? "[\(host)]" : host
        return URL(string: "ws://\(literal):\(port)/v1/socket")
    }
    public var clientNonce: Data
    /// The request proof (3.3).
    public var proof: Data
    /// The pair key (3.3), 32 bytes, written as 64 hex characters.
    public var pairKey: Data
    /// When the file was first written, on the clock of the phone.
    public var writtenAt: Date
    /// The first proven `pair_pending`, once one came.
    public var pending: PairingPending?
    /// The end of the wait, on the clock of the phone (4.6): `writtenAt` +
    /// `Limits.pairOfferTTL` until a `pair_pending` is proven, then the time
    /// of `PairingFile.endsAt`, written once.
    public var endsAt: Date
    /// The owner pressed "Cancel": a start of the app goes to `canceling`.
    public var canceling: Bool

    public init(
        recordID: String, pairAgain: Bool, deviceID: String, kind: BNDeviceKind, phoneName: String, account: String, publicKey: Data,
        shownName: String, host: String, port: Int, clientNonce: Data, proof: Data, pairKey: Data, writtenAt: Date,
        pending: PairingPending? = nil, endsAt: Date, canceling: Bool = false
    ) {
        self.recordID = recordID
        self.pairAgain = pairAgain
        self.deviceID = deviceID
        self.kind = kind
        self.phoneName = phoneName
        self.account = account
        self.publicKey = publicKey
        self.shownName = shownName
        self.host = host
        self.port = port
        self.clientNonce = clientNonce
        self.proof = proof
        self.pairKey = pairKey
        self.writtenAt = writtenAt
        self.pending = pending
        self.endsAt = endsAt
        self.canceling = canceling
    }
}

public enum PairingFileError: Error, Equatable, Sendable {
    /// `paired` for a request with no proven `pair_pending`: nothing to pin.
    case notProven
}

/// `pairing.json`: at most one request, JSON, written with `.atomic`.
public struct PairingFile: Sendable {
    private let url: URL

    public init(url: URL) {
        self.url = url
    }

    /// The request, or `nil` when there is no file. A file that does not
    /// parse, or a field that does not hold what 9.2 says, is an error,
    /// never `nil`, and the error names the field only. That file is first
    /// moved aside to `pairing.json.broken` (one copy, kept for a look), so
    /// the next load gives `nil` and the app can pair again. The next
    /// `forget` or `paired` removes the key that the copy names, when no
    /// record uses it.
    public func load() throws -> PairingRequest? {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
        do {
            return try Self.decode(data)
        } catch {
            moveAside()
            throw error
        }
    }

    /// Writes the request in place of any other: a new file, with the
    /// protection class and the mark "not in a backup" set before it gets
    /// its name, then a rename. Byte values are hex; the code is never in
    /// it. A request that `load` would refuse is not written.
    public func save(_ request: PairingRequest) throws {
        let stored = StoredRequest(request)
        _ = try stored.request()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        try Self.write(try encoder.encode(stored), to: url)
    }

    /// The first proven `pair_pending` of a request (4.6). Reads the file
    /// first, and writes only for the request that it holds (the same
    /// device ID and client nonce): when that request has no `pending`
    /// yet, sets `pending` and `endsAt` (`endsAt(receivedAt:...)`), saves,
    /// and returns the new request. When it has one already, returns the
    /// stored request as it is and writes nothing: `ends_at` is written
    /// once, whatever `request` holds. With no file, or another request in
    /// it, writes nothing and throws `PairingFileNotThisRequest`.
    public func storePending(_ pending: PairingPending, in request: PairingRequest, receivedAt: Date, offerTTL: TimeInterval = Limits.pairOfferTTL)
        throws -> PairingRequest
    {
        // The file wins over `request`: a stale copy must never write
        // `ends_at` again (4.6, decision D39).
        var next = try stored(request)
        if next.pending != nil { return next }
        next.pending = pending
        next.endsAt = Self.endsAt(receivedAt: receivedAt, hostTimeMs: pending.hostTimeMs, expiresMs: pending.expiresMs, offerTTL: offerTTL)
        try save(next)
        return next
    }

    /// `ends_at` of 4.6: `receivedAt` + min(`expiresMs` − `hostTimeMs`,
    /// `offerTTL`), and `receivedAt` itself when `expiresMs` is not above
    /// `hostTimeMs`.
    public static func endsAt(receivedAt: Date, hostTimeMs: UInt64, expiresMs: UInt64, offerTTL: TimeInterval = Limits.pairOfferTTL) -> Date {
        // A wall-clock time of the phone, as decision D39 asks: it must hold
        // across an end of the app, which a monotonic clock does not.
        guard expiresMs > hostTimeMs else { return receivedAt }
        let left = TimeInterval(expiresMs - hostTimeMs) / 1000
        return receivedAt.addingTimeInterval(min(left, offerTTL))
    }

    /// Sets the flag `canceling` on the request that the file holds (the
    /// same device ID and client nonce as `request`), saves, and returns
    /// it; the stored `pending` and `ends_at` stay. With no file, or
    /// another request in it, writes nothing and throws
    /// `PairingFileNotThisRequest`.
    public func markCanceling(_ request: PairingRequest) throws -> PairingRequest {
        var next = try stored(request)
        if next.canceling { return next }
        next.canceling = true
        try save(next)
        return next
    }

    /// Forgets the request (4.6). It first reads the host records, from
    /// `hosts.json` in the folder of this file (9.2). When they already
    /// hold the record of this request (its record ID, its device ID and
    /// the host key of its stored `pending`), step 1 of 4.7 ran before a
    /// crash: it finishes 4.7 instead (for "Pair again" the key is
    /// promoted, then the file is removed) and takes no key away.
    /// Else it removes the key of `request.account`, then the file: a crash
    /// between the two leaves a request with no key, which the next start
    /// forgets (it finds no key). Nothing else changes: no host record, and
    /// no key of another account. A missing file or key is no error.
    ///
    /// A newer request may hold the file already (card A707: a session that
    /// ends while the owner starts another pairing). The file is removed
    /// only while it holds this request, and the key of `request.account`
    /// is left alone while a newer request uses that account (two "Pair
    /// again" of one record share "<record id>.new").
    public func forget(_ request: PairingRequest, keys: any DeviceKeys) throws {
        try Self.checkAccount(request)
        let records = try HostRecordFile(url: url.deletingLastPathComponent().appendingPathComponent("hosts.json")).load()
        var pending = request.pending
        var own = false
        var newer: PairingRequest?
        do {
            if let stored = try load() {
                if Self.same(stored, request) {
                    own = true
                    pending = stored.pending ?? pending
                } else {
                    newer = stored
                }
            }
        } catch let error as PairingFileFormatError {
            // `load` moved the file aside already; the request in hand is enough.
            Self.logger.error("forget: \(error.description, privacy: .public)")
        }
        let accountInUse = newer?.account == request.account
        if let pending, Self.stepOneRan(request, pending: pending, in: records) {
            if request.pairAgain, !accountInUse {
                try keys.promoteKey(from: request.account, to: request.recordID, expecting: request.publicKey)
            }
        } else if !accountInUse {
            try keys.removeKey(account: request.account)
        }
        if own { try removeFile() }
        removeKeyOfBrokenCopy(keys: keys, records: records, except: request.account)
    }

    /// Paired (4.7), in this order:
    /// 1. Writes the host record to `records`: for a first pairing a new
    ///    record with the ID `recordID`, the name `PairLink.cleanName` of
    ///    `host_name`, the short name (the first word of that name, at most
    ///    8 characters), the color `colorFor(records that exist)`; for "Pair
    ///    again" the record of `recordID` keeps its name, short name and
    ///    color. When `records` holds a record of `recordID` already, it is
    ///    replaced in place and keeps its name, short name and color, also
    ///    for a first pairing that runs again after a crash: there is never
    ///    a second record of one ID, and `colorFor` is not called then. Both
    ///    get the endpoint `request.endpoint`, the device ID of the request,
    ///    `firstHostID` = `host_id` and `hostKey` = the hex of the stored
    ///    `host_key`. It saves the records.
    /// 2. For "Pair again": `keys.promoteKey(from: account, to: recordID,
    ///    expecting: publicKey)`.
    /// 3. Removes the file.
    ///
    /// Returns the record. A step that throws stops there: the next start
    /// runs the same steps again, and each is safe to repeat. With no
    /// stored `pending`: throws `PairingFileError.notProven`.
    public func paired(_ request: PairingRequest, records: HostRecordFile, keys: any DeviceKeys, colorFor: @Sendable ([HostRecord]) -> String) throws
        -> HostRecord
    {
        guard let pending = request.pending else { throw PairingFileError.notProven }
        try Self.checkAccount(request)
        guard let endpoint = request.endpoint else { throw PairingFileFormatError(field: "host") }
        // Never a record whose key is gone: the key of the request is still
        // under its account, or (after a crash past step 2) under the record ID.
        let key = try keys.publicKey(account: request.account)
        let moved = request.pairAgain && key == nil ? try keys.publicKey(account: request.recordID) : nil
        guard key == request.publicKey || moved == request.publicKey else { throw DeviceKeysError.noKey(account: request.account) }

        // Step 1. A record of this ID that exists (a "Pair again", or a first
        // pairing that runs again after a crash) is replaced in place.
        var list = try records.load()
        var record: HostRecord
        let index = list.firstIndex { $0.id == request.recordID }
        if let index {
            record = list[index]
        } else {
            var name = PairLink.cleanName(pending.hostName)
            // Section 1 writes `host` for a host name with nothing left.
            if name.isEmpty { name = "host" }
            record = HostRecord(
                id: request.recordID, name: name, shortName: Self.shortName(name), colorHex: colorFor(list), endpoint: .webSocket(url: endpoint),
                deviceID: request.deviceID)
        }
        record.endpoint = .webSocket(url: endpoint)
        record.deviceID = request.deviceID
        record.firstHostID = pending.hostID
        record.hostKey = KeyProofs.hex(pending.hostKey)
        if let index {
            list[index] = record
        } else {
            list.append(record)
        }
        try Self.save(list, to: records)

        // Step 2. Safe to repeat: a key that moved already is a success (3.5).
        if request.pairAgain {
            try keys.promoteKey(from: request.account, to: request.recordID, expecting: request.publicKey)
        }

        // Step 3.
        try removeFile()
        removeKeyOfBrokenCopy(keys: keys, records: list, except: request.account)
        return record
    }

    private static let logger = Logger(subsystem: "bastion", category: "pairing-file")

    /// Where `load` puts a file that does not parse.
    private var brokenURL: URL { url.appendingPathExtension("broken") }

    /// The short name of ARCHITECTURE.md section 20: the first word of the
    /// name, at most 8 characters (scalars, section 1).
    private static func shortName(_ name: String) -> String {
        let word = name.unicodeScalars.split(whereSeparator: { $0.properties.isWhitespace }).first ?? Substring.UnicodeScalarView()
        var kept = String.UnicodeScalarView()
        kept.append(contentsOf: word.prefix(8))
        return String(kept)
    }

    /// The request of the file, when it is the request `request` (the same
    /// device ID and client nonce); else throws.
    private func stored(_ request: PairingRequest) throws -> PairingRequest {
        guard let stored = try load(), Self.same(stored, request) else { throw PairingFileNotThisRequest() }
        return stored
    }

    private static func same(_ one: PairingRequest, _ other: PairingRequest) -> Bool {
        one.deviceID == other.deviceID && one.clientNonce == other.clientNonce
    }

    /// The key account of 3.1: the record ID, or "<record id>.new" for
    /// "Pair again". Any other account could name the key of another record.
    private static func checkAccount(_ request: PairingRequest) throws {
        guard request.account == (request.pairAgain ? "\(request.recordID).new" : request.recordID) else {
            throw PairingFileFormatError(field: "account")
        }
    }

    /// True when `records` hold the record that step 1 of 4.7 writes for
    /// this request: its ID, its device ID and the pinned host key.
    private static func stepOneRan(_ request: PairingRequest, pending: PairingPending, in records: [HostRecord]) -> Bool {
        let hostKey = KeyProofs.hex(pending.hostKey)
        return records.contains { $0.id == request.recordID && $0.deviceID == request.deviceID && $0.hostKey == hostKey }
    }

    /// Removes `pairing.json`. A missing file is no error.
    private func removeFile() throws {
        do {
            try FileManager.default.removeItem(at: url)
        } catch CocoaError.fileNoSuchFile {
            return
        }
    }

    /// Moves a file that does not parse to `pairing.json.broken`, in place
    /// of an older copy.
    private func moveAside() {
        do {
            try Self.move(url, over: brokenURL)
            Self.logger.error("pairing.json does not parse; it is moved to pairing.json.broken")
        } catch {
            Self.logger.error("pairing.json does not parse, and it cannot be moved aside: \(String(describing: error), privacy: .public)")
        }
    }

    /// Removes the key that `pairing.json.broken` names, when its account
    /// can still be read, is not `except` (the request in hand), and no
    /// record has that ID (or the ID before ".new"): such a key belongs to
    /// a request that nothing can run any more. A failure is logged: the
    /// request in hand is done, and the next call tries again.
    private func removeKeyOfBrokenCopy(keys: any DeviceKeys, records: [HostRecord], except: String) {
        let data: Data
        do {
            data = try Data(contentsOf: brokenURL)
        } catch CocoaError.fileReadNoSuchFile {
            return
        } catch {
            Self.logger.error("pairing.json.broken cannot be read: \(String(describing: error), privacy: .public)")
            return
        }
        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: data)
        } catch {
            // Nothing names an account: no key can be taken away safely.
            Self.logger.notice("pairing.json.broken names no account")
            return
        }
        guard let account = (object as? [String: Any])?["account"] as? String, account != except else { return }
        let recordID = account.hasSuffix(".new") ? String(account.dropLast(4)) : account
        guard KeyProofs.isValidID(recordID), !records.contains(where: { $0.id == recordID }) else { return }
        do {
            try keys.removeKey(account: account)
        } catch {
            Self.logger.error("the key of pairing.json.broken cannot be removed: \(String(describing: error), privacy: .public)")
        }
    }

    /// The request of the bytes of a file, every field checked.
    private static func decode(_ data: Data) throws -> PairingRequest {
        let stored: StoredRequest
        do {
            stored = try JSONDecoder().decode(StoredRequest.self, from: data)
        } catch let error as DecodingError {
            // The text of a `DecodingError` can quote the bytes of a value.
            throw PairingFileFormatError(field: field(of: error))
        }
        return try stored.request()
    }

    /// The path of the field of a decode error, never a part of a value.
    private static func field(of error: DecodingError) -> String {
        let path: [any CodingKey]
        switch error {
        case .keyNotFound(let key, let context): path = context.codingPath + [key]
        case .typeMismatch(_, let context), .valueNotFound(_, let context), .dataCorrupted(let context): path = context.codingPath
        @unknown default: path = []
        }
        guard !path.isEmpty else { return "(the JSON itself)" }
        return path.map { $0.intValue.map(String.init) ?? $0.stringValue }.joined(separator: ".")
    }

    /// Writes the records as `HostRecordFile.save` does, with the marks of
    /// 9.2. That type sets no mark and keeps its location private, so the
    /// location is read from it here.
    private static func save(_ list: [HostRecord], to records: HostRecordFile) throws {
        guard let location = Mirror(reflecting: records).children.first(where: { $0.label == "url" })?.value as? URL else {
            logger.notice("the location of the records is not known: they are saved with no mark of 9.2")
            try records.save(list)
            return
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        try write(try encoder.encode(list), to: location)
    }

    /// A new file in the folder of `url`, with the protection class
    /// `completeUntilFirstUserAuthentication` and the mark "not in a
    /// backup" set before it gets its name, then a rename over the old file.
    /// No reader sees half a file, the rename keeps both marks, and a mark
    /// that fails leaves the old file in place.
    private static func write(_ data: Data, to url: URL) throws {
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var temp = folder.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString)")
        do {
            try data.write(to: temp, options: [.withoutOverwriting, .completeFileProtectionUntilFirstUserAuthentication])
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try temp.setResourceValues(values)
            try move(temp, over: url)
        } catch {
            do {
                try FileManager.default.removeItem(at: temp)
            } catch CocoaError.fileNoSuchFile {
            } catch let left {
                logger.error("a temporary file stays: \(String(describing: left), privacy: .public)")
            }
            throw error
        }
    }

    /// `rename(2)`: one step, in place of any file at `target`, and the
    /// file keeps its marks.
    private static func move(_ source: URL, over target: URL) throws {
        guard rename(source.path, target.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }
}

/// A field of `pairing.json` that does not hold what 9.2 says. Only the
/// name of the field: its value may be a secret.
struct PairingFileFormatError: Error, CustomStringConvertible {
    let field: String

    var description: String { "pairing.json: the field \(field) is not valid" }
}

/// `storePending` or `markCanceling` for a request that the file does not
/// hold (no file, or another request): nothing is written.
struct PairingFileNotThisRequest: Error, CustomStringConvertible {
    var description: String { "pairing.json does not hold this request" }
}

/// The JSON form of `PairingRequest` (9.2): bytes as lower-case hex, dates
/// as the seconds of `Date` itself, so that a date reads back exactly.
private struct StoredRequest: Codable {
    var recordID: String
    var pairAgain: Bool
    var deviceID: String
    var kind: Int
    var phoneName: String
    var account: String
    var publicKey: String
    var shownName: String
    var host: String
    var port: Int
    var clientNonce: String
    var proof: String
    var pairKey: String
    var writtenAt: TimeInterval
    var pending: StoredPending?
    var endsAt: TimeInterval
    var canceling: Bool

    init(_ request: PairingRequest) {
        recordID = request.recordID
        pairAgain = request.pairAgain
        deviceID = request.deviceID
        kind = request.kind.rawValue
        phoneName = request.phoneName
        account = request.account
        publicKey = KeyProofs.hex(request.publicKey)
        shownName = request.shownName
        host = request.host
        port = request.port
        clientNonce = KeyProofs.hex(request.clientNonce)
        proof = KeyProofs.hex(request.proof)
        pairKey = KeyProofs.hex(request.pairKey)
        writtenAt = request.writtenAt.timeIntervalSinceReferenceDate
        pending = request.pending.map(StoredPending.init)
        endsAt = request.endsAt.timeIntervalSinceReferenceDate
        canceling = request.canceling
    }

    /// The request, every field checked as 9.2, 4.3 and 4.6 say; else
    /// `PairingFileFormatError` with the name of the first field that fails.
    func request() throws -> PairingRequest {
        try check(KeyProofs.isValidID(recordID), "recordID")
        try check(KeyProofs.isValidID(deviceID), "deviceID")
        let kind = BNDeviceKind(rawValue: self.kind)
        try check(kind == .phone || kind == .mac, "kind")
        try check(PairLink.nameProblem(phoneName) == nil, "phoneName")
        try check(account == (pairAgain ? "\(recordID).new" : recordID), "account")
        // A typed address can be longer than a name: only the scalars of the rule count.
        let shown = PairLink.nameProblem(shownName)
        try check(shown == nil || shown == .tooLong, "shownName")
        let address = TailnetCheck.address(host)
        try check(
            address.map { TailnetCheck.isTailnet($0) || TailnetCheck.isLoopback(host: host) } == true && address.flatMap(TailnetCheck.canonical) == host, "host")
        try check((1...65535).contains(port), "port")
        try check(writtenAt.isFinite, "writtenAt")
        try check(endsAt.isFinite, "endsAt")
        let publicKey = try bytes(publicKey, "publicKey", count: Limits.p256PublicKeyBytes)
        try check(KeyProofs.isValidKey(publicKey), "publicKey")
        return PairingRequest(
            recordID: recordID, pairAgain: pairAgain, deviceID: deviceID, kind: kind ?? .phone, phoneName: phoneName, account: account,
            publicKey: publicKey, shownName: shownName, host: host, port: port,
            clientNonce: try bytes(clientNonce, "clientNonce", count: Limits.authNonceBytes),
            proof: try bytes(proof, "proof", count: Limits.pairProofBytes), pairKey: try bytes(pairKey, "pairKey", count: SHA256.byteCount),
            writtenAt: Date(timeIntervalSinceReferenceDate: writtenAt), pending: try pending?.pending(),
            endsAt: Date(timeIntervalSinceReferenceDate: endsAt), canceling: canceling)
    }
}

private struct StoredPending: Codable {
    var hostID: String
    var hostName: String
    var hostKey: String
    var hostNonce: String
    var addresses: [String]
    var hostTimeMs: UInt64
    var expiresMs: UInt64
    var proof: String

    init(_ pending: PairingPending) {
        hostID = pending.hostID
        hostName = pending.hostName
        hostKey = KeyProofs.hex(pending.hostKey)
        hostNonce = KeyProofs.hex(pending.hostNonce)
        addresses = pending.addresses.map(KeyProofs.hex)
        hostTimeMs = pending.hostTimeMs
        expiresMs = pending.expiresMs
        proof = KeyProofs.hex(pending.proof)
    }

    /// The checks of a `pair_pending` of 4.6 that need no key: the stored
    /// one passed them all once.
    func pending() throws -> PairingPending {
        try check(KeyProofs.isValidID(hostID), "pending.hostID")
        // 4.6 checks only the length; the name rule cleans it when it is shown.
        try check((1...Limits.deviceNameMax).contains(hostName.unicodeScalars.count), "pending.hostName")
        try check((1...Limits.pairAddressesMax).contains(addresses.count), "pending.addresses")
        var frame = BNPairPending()
        frame.hostID = hostID
        frame.hostName = hostName
        frame.hostKey = try bytes(hostKey, "pending.hostKey", count: Limits.p256PublicKeyBytes)
        try check(KeyProofs.isValidKey(frame.hostKey), "pending.hostKey")
        frame.hostNonce = try bytes(hostNonce, "pending.hostNonce", count: Limits.authNonceBytes)
        frame.addresses = try addresses.map { try bytes($0, "pending.addresses") }
        try check(frame.addresses.allSatisfy { $0.count == 4 || $0.count == 16 }, "pending.addresses")
        frame.hostTimeMs = hostTimeMs
        frame.expiresMs = expiresMs
        frame.proof = try bytes(proof, "pending.proof", count: Limits.pairProofBytes)
        return PairingPending(frame)
    }
}

private func check(_ holds: Bool, _ field: String) throws {
    guard holds else { throw PairingFileFormatError(field: field) }
}

/// The bytes of a hex field, of `count` bytes when one is given.
private func bytes(_ hex: String, _ field: String, count: Int? = nil) throws -> Data {
    guard let data = KeyProofs.bytes(hex: hex), count.map({ data.count == $0 }) ?? true else { throw PairingFileFormatError(field: field) }
    return data
}
