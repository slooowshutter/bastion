import BastionKit
import Foundation

/// A window shares history across its workspaces. A nil URL keeps it in memory.
@MainActor
final class DataHistory {
    private typealias Statements = [String: [String: [String]]]
    struct Entry {
        let sql: String
        let run: Run?
    }

    /// The pending request and its exact history entry share this receipt.
    /// Finishing a run never looks up the current selection or rewrites history on disk.
    @MainActor
    final class Run {
        nonisolated let id: String
        let submittedAt = Date()
        let explain: Bool
        var outcome: Outcome = .pending

        init(id: String, explain: Bool) {
            self.id = id
            self.explain = explain
        }

        enum Outcome: Equatable {
            case pending
            case completed(String)
            case queryError(String)
            case requestFailed
            case stopped

            var failed: Bool {
                switch self {
                case .queryError, .requestFailed: true
                default: false
                }
            }

            var label: String {
                switch self {
                case .pending: "Waiting for result"
                case .completed(let facts): facts.isEmpty ? "Completed" : facts
                case .queryError(let facts): facts.isEmpty ? "Query failed" : "Query failed  ·  \(facts)"
                case .requestFailed: "Request failed"
                case .stopped: "Stopped waiting"
                }
            }
        }
    }

    private var entries: [String: [String: [Entry]]] = [:]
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
                connections.mapValues { statements in
                    statements.prefix(Limits.dataHistoryMax).map { Entry(sql: $0, run: nil) }
                }
            }
        } catch CocoaError.fileReadNoSuchFile {
            // First launch.
        } catch {
            report("read", error)
        }
    }

    func recent(host: String, connection: String) -> [Entry] {
        entries[host]?[connection] ?? []
    }

    func statements(host: String, connection: String) -> [String] {
        recent(host: host, connection: connection).map(\.sql)
    }

    func record(_ statement: String, host: String, connection: String, run: Run? = nil) {
        var recent = self.recent(host: host, connection: connection)
        recent.insert(Entry(sql: statement, run: run), at: 0)
        entries[host, default: [:]][connection] = Array(recent.prefix(Limits.dataHistoryMax))
        guard let url else { return }
        do {
            let sql: Statements = entries.mapValues { $0.mapValues { $0.map(\.sql) } }
            try PrivateFile.write(JSONEncoder().encode(sql), to: url)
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
