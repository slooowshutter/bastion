import Foundation
import Testing
import os

@testable import BastionKit

// Card I701. The loopback host of card E711 (`p7_host`) as a child of a test,
// the `bastion` tool on its root, and a tap on the wire of the phone. The
// example is built once for the whole test run, with a time limit, and its
// output shows when the build fails. Every child has a time limit, and a
// host is stopped when its test ends, also when it fails: `stop` in a
// `defer`, and `--with-parent` for a test process that dies (the host stops
// when its standard input closes).

/// Why a helper of I701 gave up. The text names what did not come.
struct P7Failure: Error, CustomStringConvertible {
    var description: String
    init(_ description: String) { self.description = description }
}

/// The engine programs of this repository.
enum P7Build {
    static let engineDir = repoRoot.appendingPathComponent("engine")
    static let tool = engineDir.appendingPathComponent("target/debug/bastion")
    static let example = engineDir.appendingPathComponent("target/debug/examples/p7_host")

    /// The first build takes minutes; a build that is current takes seconds.
    static let buildLimit: Duration = .seconds(900)

    private static let once = OSAllocatedUnfairLock<Task<Result<Void, P7Failure>, Never>?>(initialState: nil)

    /// `cargo build -p bastion-cli --example p7_host --bin bastion`, once for
    /// all the tests of this process. Cargo does nothing when both are
    /// current, and builds what is missing or old.
    static func ready() async throws {
        let task = once.withLock { task in
            if let task { return task }
            let made = Task { await build() }
            task = made
            return made
        }
        try await task.value.get()
    }

    private static func build() async -> Result<Void, P7Failure> {
        do {
            let run = try await P7Process.run(
                URL(fileURLWithPath: "/usr/bin/env"), ["cargo", "build", "-p", "bastion-cli", "--example", "p7_host", "--bin", "bastion"],
                in: engineDir, limit: buildLimit, what: "cargo build of p7_host and bastion")
            guard run.status == 0 else {
                return .failure(P7Failure("building p7_host failed (status \(run.status)):\n\(run.out)\n\(run.err)"))
            }
            for program in [tool, example] where !FileManager.default.isExecutableFile(atPath: program.path) {
                return .failure(P7Failure("cargo built, but \(program.path) is not there"))
            }
            return .success(())
        } catch let failure as P7Failure {
            return .failure(failure)
        } catch {
            return .failure(P7Failure("cargo build did not run: \(error)"))
        }
    }
}

/// A child process with a time limit, its output kept in files (no pipe
/// that fills up and holds the child).
enum P7Process {
    struct Run {
        var status: Int32
        var out: String
        var err: String
    }

    static func run(_ program: URL, _ arguments: [String], in folder: URL? = nil, limit: Duration, what: String) async throws -> Run {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("pw701-run-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let outURL = scratch.appendingPathComponent("out")
        let errURL = scratch.appendingPathComponent("err")
        FileManager.default.createFile(atPath: outURL.path, contents: nil)
        FileManager.default.createFile(atPath: errURL.path, contents: nil)
        let out = try FileHandle(forWritingTo: outURL)
        let err = try FileHandle(forWritingTo: errURL)
        defer {
            try? out.close()
            try? err.close()
        }
        let process = Process()
        process.executableURL = program
        process.arguments = arguments
        if let folder { process.currentDirectoryURL = folder }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = out
        process.standardError = err
        let exit = ExitWatch(process)
        try process.run()
        guard let status = await exit.status(within: limit) else {
            process.terminate()
            _ = await exit.status(within: .seconds(5))
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            let text = (try? String(contentsOf: errURL, encoding: .utf8)) ?? ""
            throw P7Failure("\(what) did not end within \(limit)\n\(text)")
        }
        return Run(
            status: status, out: (try? String(contentsOf: outURL, encoding: .utf8)) ?? "",
            err: (try? String(contentsOf: errURL, encoding: .utf8)) ?? "")
    }
}

/// The end of a child, as an async wait with a limit.
final class ExitWatch: Sendable {
    private let ended: AsyncStream<Int32>
    private let latest = OSAllocatedUnfairLock<Int32?>(initialState: nil)

    /// Set before `run`, so that no end is missed.
    init(_ process: Process) {
        let (ended, emit) = AsyncStream.makeStream(of: Int32.self, bufferingPolicy: .bufferingNewest(1))
        self.ended = ended
        let latest = latest
        process.terminationHandler = { done in
            latest.withLock { $0 = done.terminationStatus }
            emit.yield(done.terminationStatus)
            emit.finish()
        }
    }

    var hasEnded: Bool { latest.withLock { $0 != nil } }

    /// The status, or `nil` when the child still runs after `limit`.
    func status(within limit: Duration) async -> Int32? {
        if let done = latest.withLock({ $0 }) { return done }
        let ended = ended
        return await withTaskGroup(of: Int32?.self) { group in
            group.addTask {
                for await status in ended { return status }
                return nil
            }
            group.addTask {
                try? await Task.sleep(for: limit)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first ?? latest.withLock { $0 }
        }
    }
}

/// A temp folder for one test: the roots of its hosts and the files of its phone.
struct P7Folder {
    /// Short, under /tmp: the path of a Unix socket is at most 103 bytes.
    let url = URL(fileURLWithPath: "/tmp/pw701-\(UUID().uuidString.prefix(8).lowercased())")

    func make() throws -> P7Folder {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return self
    }

    /// A root of a host. `p7_host` keeps its home folder beside it (`<root>.home`).
    func root(_ name: String) -> URL { url.appendingPathComponent(name) }

    func remove() { try? FileManager.default.removeItem(at: url) }
}

/// One run of `p7_host` on a root, a child of this test. An actor, because
/// `Process` is not `Sendable`: only the actor touches it.
actor P7Host {
    let root: URL
    /// The text of the address that it printed, for example "127.0.0.1:53122".
    let address: String
    let port: Int

    private let process: Process
    private let exit: ExitWatch
    /// The write end of its standard input: open while this test holds it.
    private let parent: FileHandle
    private let errURL: URL
    private let outURL: URL

    static let startLimit: Duration = .seconds(90)
    static let stopLimit: Duration = .seconds(20)
    static let toolLimit: Duration = .seconds(30)

    /// Starts `p7_host --root <root> --port <port> --with-parent` (`0`: the
    /// system picks) and waits for its address and its chat line.
    static func start(root: URL, port: Int = 0) async throws -> P7Host {
        try await P7Build.ready()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let outURL = root.appendingPathComponent("host.\(UUID().uuidString.prefix(6)).out")
        let errURL = outURL.deletingPathExtension().appendingPathExtension("err")
        FileManager.default.createFile(atPath: outURL.path, contents: nil)
        FileManager.default.createFile(atPath: errURL.path, contents: nil)
        let out = try FileHandle(forWritingTo: outURL)
        let err = try FileHandle(forWritingTo: errURL)
        defer {
            try? out.close()
            try? err.close()
        }
        let input = Pipe()
        let process = Process()
        process.executableURL = P7Build.example
        process.arguments = ["--root", root.path, "--port", String(port), "--approval-delay-ms", "200", "--with-parent"]
        process.standardInput = input
        process.standardOutput = out
        process.standardError = err
        let exit = ExitWatch(process)
        try process.run()
        // Only the child holds the read end now.
        try? input.fileHandleForReading.close()
        let parent = input.fileHandleForWriting

        let deadline = ContinuousClock.now + startLimit
        var address: String?
        while ContinuousClock.now < deadline {
            let text = (try? String(contentsOf: outURL, encoding: .utf8)) ?? ""
            let lines = text.split(separator: "\n").map(String.init)
            if lines.contains(where: { $0.hasPrefix("chat ") }) {
                address = lines.first { $0.hasPrefix("listening on ") }.map { String($0.dropFirst("listening on ".count)) }
                break
            }
            if exit.hasEnded {
                let errText = (try? String(contentsOf: errURL, encoding: .utf8)) ?? ""
                throw P7Failure("p7_host on \(root.path) ended before its chat line:\n\(errText)")
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        func giveUp(_ text: String) async -> P7Failure {
            process.terminate()
            if await exit.status(within: stopLimit) == nil { kill(process.processIdentifier, SIGKILL) }
            let errText = (try? String(contentsOf: errURL, encoding: .utf8)) ?? ""
            return P7Failure("\(text)\n--- p7_host stderr ---\n\(errText)")
        }
        guard let address else { throw await giveUp("p7_host on \(root.path) printed no address and chat within \(startLimit)") }
        guard address.hasPrefix("127.0.0.1:"), let portText = address.split(separator: ":").last, let got = Int(portText) else {
            throw await giveUp("p7_host printed an address that is not 127.0.0.1:<port>: \(address)")
        }
        guard port == 0 || got == port else {
            throw await giveUp("p7_host listens on \(got), not on the asked port \(port) (it was taken)")
        }
        return P7Host(root: root, address: address, port: got, process: process, exit: exit, parent: parent, errURL: errURL, outURL: outURL)
    }

    private init(root: URL, address: String, port: Int, process: Process, exit: ExitWatch, parent: FileHandle, errURL: URL, outURL: URL) {
        self.root = root
        self.address = address
        self.port = port
        self.process = process
        self.exit = exit
        self.parent = parent
        self.errURL = errURL
        self.outURL = outURL
    }

    /// The URL that the phone dials: exactly the printed address.
    nonisolated var socketURL: URL? { URL(string: "ws://\(address)/v1/socket") }

    nonisolated var stderrText: String { (try? String(contentsOf: errURL, encoding: .utf8)) ?? "" }

    /// The planned stop (SIGTERM); SIGKILL when it does not end in time.
    /// Returns once the child is gone. A second call does nothing.
    func stop() async {
        try? parent.close()
        if exit.hasEnded { return }
        process.terminate()
        if await exit.status(within: Self.stopLimit) == nil {
            kill(process.processIdentifier, SIGKILL)
            _ = await exit.status(within: Self.stopLimit)
        }
    }

    deinit {
        // A host that a test forgot to stop: nothing of it lives on.
        if !exit.hasEnded { kill(process.processIdentifier, SIGKILL) }
    }

    /// `bastion --root <root> <arguments>`, with a time limit.
    func tool(_ arguments: [String]) async throws -> P7Process.Run {
        try await P7Process.run(P7Build.tool, ["--root", root.path] + arguments, limit: Self.toolLimit, what: "bastion \(arguments.first ?? "")")
    }

    /// The tool, which must succeed. `secret`: its output holds a code or a
    /// link, so a failure text shows only its standard error.
    @discardableResult
    func toolOK(_ arguments: [String], secret: Bool = false) async throws -> String {
        let run = try await tool(arguments)
        guard run.status == 0 else {
            throw P7Failure("bastion \(arguments.joined(separator: " ")) ended with \(run.status): \(secret ? "" : run.out)\(run.err)")
        }
        return run.out
    }

    /// The fingerprint of the host key in the detail of `bastion doctor`.
    func doctorFingerprint() async throws -> String {
        // Other checks of `doctor` may fail on a test root; only its line of the host key counts.
        let run = try await tool(["doctor"])
        let line = (run.out + run.err).split(separator: "\n").first { $0.contains("fingerprint ") }
        guard let line, let last = line.split(separator: " ").last else {
            throw P7Failure("bastion doctor printed no fingerprint:\n\(run.out)\(run.err)")
        }
        return String(last)
    }
}

// MARK: - The tap on the wire of the phone

/// Every frame that the phone sends and gets, in order. It can change one
/// byte of the signature of the first `pair_result`, to show that the
/// session checks it.
final class WireTap: Sendable {
    enum Way: String, Sendable {
        case sent = "phone -> host"
        case got = "host -> phone"
    }

    struct Seen: Sendable {
        var way: Way
        var frame: Data
        /// The frame as it was before the tap changed it.
        var before: Data?
    }

    private let state = OSAllocatedUnfairLock<(seen: [Seen], spoilResults: Int)>(initialState: ([], 0))

    /// The next `count` `pair_result`s reach the phone with one bit of their signature changed.
    func spoilPairResults(_ count: Int) { state.withLock { $0.spoilResults = count } }

    var seen: [Seen] { state.withLock { $0.seen } }

    func record(_ way: Way, _ frame: Data) { state.withLock { $0.seen.append(Seen(way: way, frame: frame)) } }

    /// The frame that the phone gets: as sent, or with the signature of a
    /// `pair_result` changed.
    func pass(_ frame: Data) -> Data {
        state.withLock { state in
            guard state.spoilResults > 0, case .message(var message)? = try? FrameCodec.decodeFromHost(frame),
                case .pairResult(var result)? = message.body, !result.signature.isEmpty
            else {
                state.seen.append(Seen(way: .got, frame: frame))
                return frame
            }
            result.signature[result.signature.startIndex] ^= 0x01
            message.body = .pairResult(result)
            guard let changed = try? FrameCodec.encode(message) else {
                state.seen.append(Seen(way: .got, frame: frame))
                return frame
            }
            state.spoilResults -= 1
            state.seen.append(Seen(way: .got, frame: changed, before: frame))
            return changed
        }
    }

    /// The messages of the host, in order.
    var hostMessages: [BNHostMessage.OneOf_Body] {
        seen.filter { $0.way == .got }.compactMap { if case .message(let m)? = try? FrameCodec.decodeFromHost($0.frame) { m.body } else { nil } }
    }

    /// The messages of the phone, in order.
    var phoneMessages: [BNClientMessage.OneOf_Body] {
        seen.filter { $0.way == .sent }.compactMap { if case .message(let m)? = try? FrameCodec.decodeFromClient($0.frame) { m.body } else { nil } }
    }

    /// Every frame as its kind and its hex, for the report of a disagreement.
    func dump() -> String {
        seen.map { one in
            let kind: String
            switch one.way {
            case .sent: kind = (try? FrameCodec.decodeFromClient(one.frame)).flatMap { if case .message(let m) = $0 { m.body.map(Self.name) } else { "terminal" } } ?? "?"
            case .got: kind = (try? FrameCodec.decodeFromHost(one.frame)).flatMap { if case .message(let m) = $0 { m.body.map(Self.name) } else { "terminal" } } ?? "?"
            }
            let before = one.before.map { "\n  (before the tap: \(KeyProofs.hex($0)))" } ?? ""
            return "\(one.way.rawValue) \(kind): \(KeyProofs.hex(one.frame))\(before)"
        }.joined(separator: "\n")
    }

    private static func name(_ body: Any) -> String {
        let text = String(describing: body)
        return String(text.prefix { $0 != "(" })
    }
}

/// A WebSocket dialer whose transports go through a tap.
struct TapDialer: TransportDialer {
    let url: URL
    let tap: WireTap

    var endpoint: URL? { url }

    func dial() async throws -> any Transport {
        TapTransport(inner: try await WebSocketDialer(url: url).dial(), tap: tap)
    }
}

struct TapTransport: Transport {
    let inner: any Transport
    let tap: WireTap

    func send(_ frame: Data) async throws {
        tap.record(.sent, frame)
        try await inner.send(frame)
    }

    func receive() async throws -> Data? {
        guard let frame = try await inner.receive() else { return nil }
        return tap.pass(frame)
    }

    func close() async { await inner.close() }
}
