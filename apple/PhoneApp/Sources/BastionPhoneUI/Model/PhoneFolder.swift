import Foundation
import BastionKit

// Card A721. Where the phone keeps its data (CONTRACTS-7.md 9.2): one folder,
// `<Application Support>/Bastion/` in the container of the app, with the host
// records and the request that waits. The keys are in the Keychain
// (`KeychainDeviceKeys(service: PhoneFolder.keychainService)`), never here.

/// The folder of the phone's files.
public struct PhoneFolder: Sendable {
    /// The service of the device keys of the phone (3.5, 9.2).
    public static let keychainService = "com.marclamy.bastion.keys"

    /// The folder itself.
    public let url: URL

    /// A folder at `url`: the app gives `standard()`, tests a temp folder.
    public init(url: URL) {
        self.url = url
    }

    /// `<Application Support>/Bastion/` of this app (9.2). Throws when the
    /// system gives no Application Support folder.
    public static func standard() throws -> PhoneFolder {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            throw PhoneFolderError.noApplicationSupport
        }
        return PhoneFolder(url: support.appendingPathComponent("Bastion", isDirectory: true))
    }

    /// The host records: `HostRecordFile` at `<folder>/hosts.json`. Written
    /// by S7e (the fixture of card A715 needs it before card A721).
    public var records: HostRecordFile {
        HostRecordFile(url: url.appendingPathComponent("hosts.json"))
    }

    /// Never replace a deliberate empty list, an unreadable file or an interrupted pairing.
    /// The extension has a second copy of the public record. The signing key stays on this device.
    func recoverHosts(from shared: SharedHosts, keys: any DeviceKeys) throws {
        let saved = try FileManager.default.contentsOfDirectory(atPath: url.path)
        guard !saved.contains("hosts.json"), !saved.contains("pairing.json") else { return }
        let copy = try shared.read()
        guard !copy.isEmpty, Set(copy.map(\.id)).count == copy.count else { return }
        for item in copy {
            guard KeyProofs.isValidID(item.id), KeyProofs.isValidID(item.deviceID),
                  let host = item.firstHostID, KeyProofs.isValidID(host),
                  let hex = item.hostKey, let pin = KeyProofs.bytes(hex: hex), KeyProofs.isValidKey(pin),
                  case .webSocket(let url) = item.endpoint, url.scheme == "ws", url.path == "/v1/socket",
                  url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
                  let address = url.host, let ip = TailnetCheck.address(address),
                  TailnetCheck.isTailnet(ip),
                  try keys.publicKey(account: item.id) != nil else { return }
        }
        try records.save(copy)
    }

    /// The request that waits: `PairingFile` at `<folder>/pairing.json`.
    /// Written by S7e, as `records`.
    public var pairing: PairingFile {
        PairingFile(url: url.appendingPathComponent("pairing.json"))
    }

    /// At each start of the app, before anything reads or writes the folder:
    /// makes the folder when it is missing, and marks it
    /// `isExcludedFromBackup` (a file written with `.atomic` loses a mark of
    /// its own, so the folder carries it). An error is thrown with its cause;
    /// `PhoneRoot` logs it and shows the start screen with "Try again"; nothing reads or writes the folder then.
    public func prepare() throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var folder = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
    }
}

/// Why `PhoneFolder.standard()` has no folder.
enum PhoneFolderError: Error, Equatable, Sendable {
    case noApplicationSupport
}
