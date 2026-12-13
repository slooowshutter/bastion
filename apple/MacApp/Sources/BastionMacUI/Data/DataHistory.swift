import BastionKit
import Foundation

/// A window shares history across its workspaces. A nil URL keeps it in memory.
@MainActor
final class DataHistory {
    private typealias Statements = [String: [String: [String]]]
    private var entries: Statements = [:]
    private let url: URL?
    private let log: (String) -> Void

    init(
        url: URL?,
        log: @escaping (String) -> Void = { NSLog("Bastion: %@", $0) }
    ) {
        self.url = url
        self.log = log
        guard let url else { return }
        do {
            let decoded = try JSONDecoder().decode(Statements.self, from: Data(contentsOf: url))
            entries = decoded.mapValues { connections in
                connections.mapValues { Array($0.prefix(Limits.dataHistoryMax)) }
            }
        } catch CocoaError.fileReadNoSuchFile {
            // First launch.
        } catch {
            report("read", error)
        }
    }

    func statements(host: String, connection: String) -> [String] {
        entries[host]?[connection] ?? []
    }

    func record(_ statement: String, host: String, connection: String) {
        var recent = statements(host: host, connection: connection)
        recent.insert(statement, at: 0)
        entries[host, default: [:]][connection] = Array(recent.prefix(Limits.dataHistoryMax))
        guard let url else { return }
        do {
            try PrivateFile.write(JSONEncoder().encode(entries), to: url)
        } catch {
            report("write", error)
        }
    }

    private func report(_ operation: String, _ error: Error) {
        // JSON errors can quote the owner's SQL. Keep only the reason code.
        let cause = error as NSError
        log("Could not \(operation) SQL history (\(cause.domain) \(cause.code)).")
    }
}
