#if DEBUG || targetEnvironment(simulator)
import BastionKit
import CryptoKit
import Foundation

enum FixtureToolComparison: Sendable {
    case home, work

    static let enabled = ProcessInfo.processInfo.arguments.contains("--fixture-tool-comparison")
    static let workID = BastionID.make()
    static let key = P256.Signing.PrivateKey()
    static let record: HostRecord = {
        var record = FixtureHost.awayRecord
        record.firstHostID = workID
        record.deviceID = BastionID.make()
        record.hostKey = KeyProofs.hex(key.publicKey.x963Representation)
        return record
    }()
}
#endif
