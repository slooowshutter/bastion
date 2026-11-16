import Foundation
import PitwallKit

// Card A721. Where the phone keeps its data (CONTRACTS-7.md 9.2): one folder,
// `<Application Support>/Pitwall/` in the container of the app, with the host
// records and the request that waits. The keys are in the Keychain
// (`KeychainDeviceKeys(service: PhoneFolder.keychainService)`), never here.

/// The folder of the phone's files.
public struct PhoneFolder: Sendable {
    /// The service of the device keys of the phone (3.5, 9.2).
    public static let keychainService = "dev.pitwall.phone.keys"

    /// The folder itself.
    public let url: URL

    /// A folder at `url`: the app gives `standard()`, tests a temp folder.
    public init(url: URL) {
        self.url = url
    }

    /// `<Application Support>/Pitwall/` of this app (9.2). Throws when the
    /// system gives no Application Support folder.
    public static func standard() throws -> PhoneFolder {
        notBuilt("A721")
    }

    /// The host records: `HostRecordFile` at `<folder>/hosts.json`. Written
    /// by S7e (the fixture of card A715 needs it before card A721).
    public var records: HostRecordFile {
        HostRecordFile(url: url.appendingPathComponent("hosts.json"))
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
    /// `PhoneRoot` logs it and goes on (the files still work).
    public func prepare() throws {
        notBuilt("A721")
    }
}
