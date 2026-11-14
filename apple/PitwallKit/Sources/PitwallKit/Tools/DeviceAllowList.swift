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

    /// Reads the list from `file`. A file that does not exist is an empty
    /// list (it is made at the first `add`). A file that does not parse, or
    /// whose `version` is not 1, throws: the app then shows the error and
    /// uses no list, and never writes over the file.
    public init(file: URL) throws {
        notBuilt("A406")
    }

    /// Whether the list holds exactly this host record, command and folder.
    public func contains(hostRecord: String, command: String, cwd: String) -> Bool {
        notBuilt("A406")
    }

    /// Adds an entry with `added_ms` from `now`, and writes the whole file:
    /// to a new file of mode 0600 in the same folder (made with that mode,
    /// never a `chmod` after), then renamed over the file. The folder is
    /// made when it is missing. An entry that is there already changes
    /// nothing. A host whose list is full (`isFull`) is not changed, and
    /// that throws.
    public mutating func add(hostRecord: String, command: String, cwd: String, now: Date) throws {
        notBuilt("A406")
    }

    /// Removes the entry, and writes the file as `add` does. An entry that
    /// is not there changes nothing and writes nothing.
    public mutating func remove(hostRecord: String, command: String, cwd: String) throws {
        notBuilt("A406")
    }

    /// The entries of one host record, in the order they were added. The
    /// device settings show them with "Remove".
    public func entries(hostRecord: String) -> [Entry] {
        notBuilt("A406")
    }

    /// True when the host record has `Limits.deviceAllowMax` entries: the
    /// card then offers no "Always" and says "The list is full.".
    public func isFull(hostRecord: String) -> Bool {
        notBuilt("A406")
    }
}
