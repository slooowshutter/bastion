import Foundation
import PitwallKit

// Card A7. The Local engine as a child process of the app
// (ARCHITECTURE.md section 2: "Local engine: child process of the app").

/// Where the Local engine lives.
public struct LocalEngineConfig: Sendable {
    /// The program `pitwalld`.
    public var enginePath: URL
    /// The program `pitwall`.
    public var toolPath: URL
    /// The root folder of the Local engine (CONTRACTS.md section 9.1).
    public var root: URL

    public init(enginePath: URL, toolPath: URL, root: URL) {
        self.enginePath = enginePath
        self.toolPath = toolPath
        self.root = root
    }

    /// The socket of this engine: `<root>/state/pitwalld.sock`.
    public var socketPath: String {
        root.appendingPathComponent("state/pitwalld.sock").path
    }
}

public enum LocalEngineError: Error, Equatable {
    /// The program is missing or cannot run. The text is the path.
    case notRunnable(String)
    /// The engine ended at once, or the socket did not answer in 10
    /// seconds. The text holds what the engine wrote.
    case didNotStart(String)
    /// `pitwall token new` failed. The text holds what it wrote.
    case noToken(String)
}

/// Starts and stops the Local engine, and makes its host record.
public actor LocalEngine {
    public init(config: LocalEngineConfig, tokens: any TokenStore) {
        notBuilt("A7")
    }

    /// Starts `pitwalld --role local --root <root>` as a child process and
    /// waits until its socket takes a connection.
    ///
    /// `record` is the host record of Local from the last run, or `nil` at
    /// the first run. With `nil`, or when `tokens` holds no token for the
    /// record, it runs `pitwall --root <root> token new <name> --device
    /// <deviceID>`, reads the token from the output, and stores it in
    /// `tokens`. The token is never logged and never passed as an argument.
    ///
    /// Returns the record: name "This Mac", short name "This", color
    /// "#60a5fa", the local endpoint.
    public func start(record: HostRecord?) async throws -> HostRecord {
        notBuilt("A7")
    }

    /// The build string of the engine: what `pitwalld --build` prints. `nil`
    /// before the first `start`. The app sends it in `hello`.
    public var build: String? {
        notBuilt("A7")
    }

    /// True while the child process runs.
    public var isRunning: Bool {
        notBuilt("A7")
    }

    /// Stops the engine: SIGTERM, and SIGKILL after 5 seconds. Returns when
    /// the process is gone.
    public func stop() async {
        notBuilt("A7")
    }
}
