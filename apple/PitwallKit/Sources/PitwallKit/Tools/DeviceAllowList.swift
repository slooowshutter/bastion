import Foundation

// Card A406. The allow list of the device tool on this Mac
// (CONTRACTS-4.md 14.6): the exact commands that the owner allowed with
// "Always" on a card, for each host. The host never sees it and no command
// of a host changes it.

/// `~/Library/Application Support/Pitwall/device-allow.json`, mode 0600:
/// `{"version":1,"entries":[{"host_record":…,"command":…,"cwd":…,"added_ms":…}]}`.
///
/// `host_record` is the app's own ID of the host record (`HostRecord.id`),
/// never `Welcome.host_id` (14.2 rule 6). Every compare is exact, byte for
/// byte: no trim, no Unicode normalization, no case folding.
public struct DeviceAllowList: Sendable {
    /// One allowed command of one host.
    public struct Entry: Equatable, Sendable {
        public var hostRecord: String
        public var command: String
        public var cwd: String
        /// When "Always" added it, in milliseconds since 1970.
        public var addedMs: UInt64

        public init(hostRecord: String, command: String, cwd: String, addedMs: UInt64) {
            self.hostRecord = hostRecord
            self.command = command
            self.cwd = cwd
            self.addedMs = addedMs
        }
    }

    private let file: URL
    private var all: [Entry]

    /// Reads the list from `file`. A file that does not exist is an empty
    /// list (it is made at the first `add`). A file that does not parse, or
    /// whose `version` is not 1, throws: the app then shows the error and
    /// uses no list, and never writes over the file.
    public init(file: URL) throws {
        self.file = file
        guard FileManager.default.fileExists(atPath: file.path) else {
            all = []
            return
        }
        let stored = try JSONDecoder().decode(Stored.self, from: Data(contentsOf: file))
        guard stored.version == 1 else { throw DeviceAllowListError(text: "The allow list has version \(stored.version), not 1.") }
        all = stored.entries.map { Entry(hostRecord: $0.hostRecord, command: $0.command, cwd: $0.cwd, addedMs: $0.addedMs) }
    }

    /// Whether the list holds exactly this host record, command and folder.
    public func contains(hostRecord: String, command: String, cwd: String) -> Bool {
        index(hostRecord, command, cwd) != nil
    }

    /// Adds an entry with `added_ms` from `now`, and writes the whole file:
    /// to a new file of mode 0600 in the same folder (made with that mode,
    /// never a `chmod` after), then renamed over the file. The folder is
    /// made when it is missing. An entry that is there already changes
    /// nothing. A host whose list is full (`isFull`) is not changed, and
    /// that throws.
    public mutating func add(hostRecord: String, command: String, cwd: String, now: Date) throws {
        guard !contains(hostRecord: hostRecord, command: command, cwd: cwd) else { return }
        guard !isFull(hostRecord: hostRecord) else { throw DeviceAllowListError(text: "The list is full.") }
        let entry = Entry(hostRecord: hostRecord, command: command, cwd: cwd, addedMs: UInt64(max(0, now.timeIntervalSince1970 * 1000)))
        try write(all + [entry])
        all.append(entry)
    }

    /// Removes the entry, and writes the file as `add` does. An entry that
    /// is not there changes nothing and writes nothing.
    public mutating func remove(hostRecord: String, command: String, cwd: String) throws {
        guard let found = index(hostRecord, command, cwd) else { return }
        var kept = all
        kept.remove(at: found)
        try write(kept)
        all = kept
    }

    /// The entries of one host record, in the order they were added. The
    /// device settings show them with "Remove".
    public func entries(hostRecord: String) -> [Entry] {
        all.filter { Self.same($0.hostRecord, hostRecord) }
    }

    /// True when the host record has `Limits.deviceAllowMax` entries: the
    /// card then offers no "Always" and says "The list is full.".
    public func isFull(hostRecord: String) -> Bool {
        all.lazy.filter { Self.same($0.hostRecord, hostRecord) }.count >= Limits.deviceAllowMax
    }

    // MARK: - Private

    /// The file form (CONTRACTS-4.md 14.6).
    private struct Stored: Codable {
        struct Item: Codable {
            var hostRecord: String
            var command: String
            var cwd: String
            var addedMs: UInt64

            enum CodingKeys: String, CodingKey {
                case hostRecord = "host_record"
                case command
                case cwd
                case addedMs = "added_ms"
            }
        }
        var version: Int
        var entries: [Item]
    }

    /// Byte for byte: Swift's `==` on `String` folds canonically equal
    /// forms (é and e + U+0301), so the compare is on the UTF-8 bytes.
    private static func same(_ a: String, _ b: String) -> Bool {
        a.utf8.elementsEqual(b.utf8)
    }

    private func index(_ hostRecord: String, _ command: String, _ cwd: String) -> Int? {
        all.firstIndex { Self.same($0.hostRecord, hostRecord) && Self.same($0.command, command) && Self.same($0.cwd, cwd) }
    }

    private func write(_ entries: [Entry]) throws {
        let stored = Stored(
            version: 1,
            entries: entries.map { Stored.Item(hostRecord: $0.hostRecord, command: $0.command, cwd: $0.cwd, addedMs: $0.addedMs) })
        let data = try JSONEncoder().encode(stored)
        let folder = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fresh = folder.appendingPathComponent(file.lastPathComponent + ".new")
        // A file left by a write that stopped half way goes first, so the
        // new one is made with its mode by `open`.
        unlink(fresh.path)
        let descriptor = open(fresh.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw DeviceAllowListError(text: "The allow list could not be written: \(String(cString: strerror(errno))).") }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        do {
            try handle.write(contentsOf: data)
            try handle.close()
        } catch {
            unlink(fresh.path)
            throw error
        }
        guard rename(fresh.path, file.path) == 0 else {
            let cause = String(cString: strerror(errno))
            unlink(fresh.path)
            throw DeviceAllowListError(text: "The allow list could not be written: \(cause).")
        }
    }
}

/// Why the allow list was not read or not changed. `text` is for people.
struct DeviceAllowListError: Error, LocalizedError, Equatable {
    var text: String
    var errorDescription: String? { text }
}
