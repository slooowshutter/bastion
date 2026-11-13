import Foundation

// Card A30a. What the owner chooses in the archive sheet: one choice for
// each lost entry of `preview_archive`. Pure. CONTRACTS-6.md 7.3 and 7.4.

/// Why an archive would not keep an entry by itself (`LostWhy` of the schema).
public enum LostReason: String, Equatable, Sendable {
    case tooLarge, ignored, changedCopy, nestedRepo
    /// A checkout would change the bytes of the file (line ends, a clean
    /// filter): CONTRACTS-6.md decision 37.
    case changedBytes

    /// The words of the sheet: "Too large for a checkpoint", "Ignored by
    /// git", "A changed copy of a project file", "A git repository of its
    /// own", "Git would change its bytes".
    public var text: String {
        switch self {
        case .tooLarge: "Too large for a checkpoint"
        case .ignored: "Ignored by git"
        case .changedCopy: "A changed copy of a project file"
        case .nestedRepo: "A git repository of its own"
        case .changedBytes: "Git would change its bytes"
        }
    }
}

/// What happens to a lost entry (`LostChoice` of the schema).
public enum LostChoice: String, Equatable, Sendable, CaseIterable {
    case moveToShared, keep, delete

    /// The words of the menu of a row: "Move to a shared folder", "Keep
    /// with the archive", "Delete".
    public var title: String {
        switch self {
        case .moveToShared: "Move to a shared folder"
        case .keep: "Keep with the archive"
        case .delete: "Delete"
        }
    }
}

/// One entry of `ArchivePreview.lost`.
public struct LostEntry: Equatable, Sendable, Identifiable {
    /// The path, with "/" at the end of a folder as git writes it. "…" for
    /// the entry that stands for the rest.
    public var path: String
    public var bytes: UInt64
    public var reason: LostReason
    /// For the entry "…": how many entries it stands for. Else 0.
    public var count: Int

    public var id: String { path }

    public init(path: String, bytes: UInt64, reason: LostReason, count: Int = 0) {
        self.path = path
        self.bytes = bytes
        self.reason = reason
        self.count = count
    }
}

/// One line of `ArchiveWorkspace.choices`.
public struct ChosenEntry: Equatable, Sendable {
    public var path: String
    public var choice: LostChoice

    public init(path: String, choice: LostChoice) {
        self.path = path
        self.choice = choice
    }
}

/// The lost entries of one archive, with the choice of each.
public struct ArchivePlan: Equatable, Sendable {
    /// The path of the entry that stands for the rest (U+2026).
    public static let restPath = "…"

    /// In the order of the preview. Of two entries with the same path the
    /// first counts.
    public private(set) var entries: [LostEntry]
    /// One value for each entry, by its path, from the start: two plans
    /// with the same entries and the same choices are equal.
    private var chosen: [String: LostChoice]

    /// Every entry starts with `.keep` (CONTRACTS-6.md decision 8).
    public init(entries: [LostEntry]) {
        var seen: Set<String> = []
        var unique: [LostEntry] = []
        var choices: [String: LostChoice] = [:]
        for entry in entries where !seen.contains(entry.path) {
            seen.insert(entry.path)
            unique.append(entry)
            choices[entry.path] = .keep
        }
        self.entries = unique
        self.chosen = choices
    }

    /// The first part of a path: "data" for "data/", "data/cache/" and
    /// "data/big.bin"; ".env" for ".env".
    public static func top(of path: String) -> String {
        String(path.prefix { $0 != "/" })
    }

    /// The choice of an entry. `.keep` for a path that is no entry.
    public func choice(for path: String) -> LostChoice {
        chosen[path] ?? .keep
    }

    /// The choices that the menu of an entry offers, in the order of
    /// `LostChoice.allCases`:
    /// - the entry "…": only `.keep` (nothing that the owner did not see
    ///   is moved or deleted);
    /// - a `changedCopy` entry: `.keep` and `.delete`;
    /// - any other entry: all three, but no `.moveToShared` when an entry
    ///   with the same `top` is a `changedCopy` (the host moves a whole
    ///   top folder or nothing).
    ///
    /// A path that is no entry: empty.
    public func allowed(for path: String) -> [LostChoice] {
        guard let entry = entries.first(where: { $0.path == path }) else { return [] }
        if path == ArchivePlan.restPath { return [.keep] }
        if entry.reason == .changedCopy { return [.keep, .delete] }
        let top = ArchivePlan.top(of: path)
        let blocked = entries.contains { ArchivePlan.top(of: $0.path) == top && $0.reason == .changedCopy }
        return blocked ? [.keep, .delete] : [.moveToShared, .keep, .delete]
    }

    /// Sets the choice of an entry. A choice that `allowed` does not hold
    /// changes nothing. The host wants one choice for all entries under
    /// one top folder that moves (7.4), so:
    /// - `.moveToShared` is set for every entry with the same `top`;
    /// - `.keep` or `.delete` is set for this entry, and every other entry
    ///   with the same `top` that had `.moveToShared` goes back to `.keep`.
    public mutating func choose(_ choice: LostChoice, for path: String) {
        guard allowed(for: path).contains(choice) else { return }
        let top = ArchivePlan.top(of: path)
        switch choice {
        case .moveToShared:
            for entry in entries where ArchivePlan.top(of: entry.path) == top {
                chosen[entry.path] = .moveToShared
            }
        case .keep, .delete:
            chosen[path] = choice
            for entry in entries where entry.path != path && ArchivePlan.top(of: entry.path) == top {
                if chosen[entry.path] == .moveToShared {
                    chosen[entry.path] = .keep
                }
            }
        }
    }

    /// The choices for `archive_workspace`, one for each entry, in the
    /// order of `entries`.
    public var choices: [ChosenEntry] {
        entries.map { ChosenEntry(path: $0.path, choice: choice(for: $0.path)) }
    }

    /// The count of entries with `.delete`, and the sum of their bytes.
    public var deleted: (count: Int, bytes: UInt64) {
        var count = 0
        var bytes: UInt64 = 0
        for entry in entries where choice(for: entry.path) == .delete {
            count += 1
            bytes += entry.bytes
        }
        return (count, bytes)
    }

    /// The name of an entry in its row: its path; for "…":
    /// "1 more entry" or "<count> more entries".
    public static func name(of entry: LostEntry) -> String {
        guard entry.path == ArchivePlan.restPath else { return entry.path }
        return entry.count == 1 ? "1 more entry" : "\(entry.count) more entries"
    }

    /// A size for people: `ByteCountFormatter.string(fromByteCount:
    /// countStyle:)` with `.file` ("1.07 GB").
    public static func bytesText(_ bytes: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    /// The line above the buttons of the sheet. The parts that count 0 are
    /// left out, the others are joined with " · ", in this order:
    /// "<n> kept with the archive", "<n> moved to a shared folder",
    /// "<n> deleted for good (<bytesText of their sum>)". The entry "…"
    /// counts as its `count` entries. With no entry: "Nothing is lost:
    /// the checkpoint keeps every file."
    public var summary: String {
        guard !entries.isEmpty else { return "Nothing is lost: the checkpoint keeps every file." }
        var kept = 0
        var moved = 0
        var deletedCount = 0
        var deletedBytes: UInt64 = 0
        for entry in entries {
            switch choice(for: entry.path) {
            case .keep:
                kept += entry.path == ArchivePlan.restPath ? entry.count : 1
            case .moveToShared:
                moved += 1
            case .delete:
                deletedCount += 1
                deletedBytes += entry.bytes
            }
        }
        var parts: [String] = []
        if kept > 0 { parts.append("\(kept) kept with the archive") }
        if moved > 0 { parts.append("\(moved) moved to a shared folder") }
        if deletedCount > 0 { parts.append("\(deletedCount) deleted for good (\(ArchivePlan.bytesText(deletedBytes)))") }
        return parts.joined(separator: " · ")
    }
}
