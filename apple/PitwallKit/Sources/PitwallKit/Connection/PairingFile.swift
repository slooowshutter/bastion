import Foundation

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

    public init(_ frame: PWPairPending) {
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
    public var kind: PWDeviceKind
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
        notBuilt("A723")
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
        recordID: String, pairAgain: Bool, deviceID: String, kind: PWDeviceKind, phoneName: String, account: String, publicKey: Data,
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
    /// parse is an error, never `nil`.
    public func load() throws -> PairingRequest? {
        notBuilt("A723")
    }

    /// Writes the request in place of any other, with `.atomic`. Byte
    /// values are hex; the code is never in it.
    public func save(_ request: PairingRequest) throws {
        notBuilt("A723")
    }

    /// The first proven `pair_pending` of a request (4.6): when `request`
    /// has none yet, sets `pending` and `endsAt` (`endsAt(receivedAt:...)`),
    /// saves, and returns the new request. When it has one already, returns
    /// `request` as it is, and writes nothing: `ends_at` is written once.
    public func storePending(_ pending: PairingPending, in request: PairingRequest, receivedAt: Date, offerTTL: TimeInterval = Limits.pairOfferTTL)
        throws -> PairingRequest
    {
        notBuilt("A723")
    }

    /// `ends_at` of 4.6: `receivedAt` + min(`expiresMs` − `hostTimeMs`,
    /// `offerTTL`), and `receivedAt` itself when `expiresMs` is not above
    /// `hostTimeMs`.
    public static func endsAt(receivedAt: Date, hostTimeMs: UInt64, expiresMs: UInt64, offerTTL: TimeInterval = Limits.pairOfferTTL) -> Date {
        notBuilt("A723")
    }

    /// Sets the flag `canceling`, saves, and returns the new request.
    public func markCanceling(_ request: PairingRequest) throws -> PairingRequest {
        notBuilt("A723")
    }

    /// Forgets the request (4.6): removes the file and the key of
    /// `request.account`. Nothing else changes: no host record, and no key
    /// of another account. A missing file or key is no error.
    public func forget(_ request: PairingRequest, keys: any DeviceKeys) throws {
        notBuilt("A723")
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
        notBuilt("A723")
    }
}
