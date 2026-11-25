import Foundation
import PitwallKit
import os

// Card A1001 (CONTRACTS-10.md 5.1, 5.2). One idea as the phone keeps it, and
// the file that makes saving never fail: an idea is written to
// `ideas-pending.json` first, then sent with `save_idea`, and it leaves the
// file only when the host answers it with `idea`. Card A1501 (CONTRACTS-15.md
// 4.2, 4.3): an idea also has a link, the time of its last edit and photos,
// whose bytes stay in `idea-photos/`.

let ideasLog = Logger(subsystem: "dev.pitwall.phone", category: "ideas")

/// One idea: in the pending file until a host answers it, then in the list
/// that the host sends. The fields of `SaveIdea` and `Idea`.
struct PhoneIdea: Codable, Equatable, Sendable, Identifiable {
    /// A UUID in lower case, made by the phone: a retry of the same save is
    /// harmless.
    var ideaID: String
    var title: String
    var body: String
    var summary: String
    /// One "Owner: …" or "Agent: …" line for each turn. Empty in the list of
    /// the host (`list_ideas`): `read_idea` gives it.
    var transcript: String
    /// `voice` or `typed`.
    var source: String
    /// When the phone saved it, in milliseconds since 1970.
    var createdMs: Int64
    /// Card A1101 (CONTRACTS-11.md 2.2): the talk it was said in, or empty.
    /// Only the host sets it, so the pending file never holds it.
    var talkID = ""
    /// Card A1501 (CONTRACTS-15.md 4.2): the link the idea is about, or empty.
    var url = ""
    /// When the owner last changed it on a device, in milliseconds since
    /// 1970; 0 for an idea never changed.
    var editedMs: Int64 = 0
    /// The photos, the first one first. Their bytes are in `idea-photos/`.
    var photos: [PhoneIdeaPhoto] = []

    var id: String { ideaID }

    /// The values of `source`.
    enum Source {
        static let voice = "voice"
        static let typed = "typed"
        /// Card A1501: from the share sheet (CONTRACTS-15.md 5.2).
        static let shared = "shared"
    }

    enum CodingKeys: String, CodingKey {
        case ideaID = "idea_id"
        case title, body, summary, transcript, source
        case createdMs = "created_ms"
        case url
        case editedMs = "edited_ms"
        case photos
    }

    init(
        ideaID: String, title: String, body: String, summary: String, transcript: String, source: String, createdMs: Int64,
        talkID: String = "", url: String = "", editedMs: Int64 = 0, photos: [PhoneIdeaPhoto] = []
    ) {
        self.ideaID = ideaID
        self.title = title
        self.body = body
        self.summary = summary
        self.transcript = transcript
        self.source = source
        self.createdMs = createdMs
        self.talkID = talkID
        self.url = url
        self.editedMs = editedMs
        self.photos = photos
    }

    /// A file of an older build has no link, no edit and no photo.
    init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            ideaID: try fields.decode(String.self, forKey: .ideaID), title: try fields.decode(String.self, forKey: .title),
            body: try fields.decode(String.self, forKey: .body), summary: try fields.decode(String.self, forKey: .summary),
            transcript: try fields.decode(String.self, forKey: .transcript), source: try fields.decode(String.self, forKey: .source),
            createdMs: try fields.decode(Int64.self, forKey: .createdMs),
            url: try fields.decodeIfPresent(String.self, forKey: .url) ?? "",
            editedMs: try fields.decodeIfPresent(Int64.self, forKey: .editedMs) ?? 0,
            photos: Self.valid(try fields.decodeIfPresent([PhoneIdeaPhoto].self, forKey: .photos) ?? [], of: "the pending file"))
    }

    /// The photos whose ID is a lower-case UUID of any version, as the host
    /// takes them (`PitwallID.isLowerUUID`): a photo ID becomes the name of
    /// a file, so any other is dropped, and the drop logged with where it
    /// came from. A stricter rule would drop a photo the host keeps, and the
    /// next save of the idea would delete it there.
    static func valid(_ photos: [PhoneIdeaPhoto], of origin: String) -> [PhoneIdeaPhoto] {
        let kept = photos.filter { PitwallID.isLowerUUID($0.photoID) }
        if kept.count < photos.count {
            ideasLog.error("\(photos.count - kept.count, privacy: .public) photo(s) from \(origin, privacy: .public) dropped: not a lower-case UUID")
        }
        return kept
    }

    /// The fields of part 15 only when they hold something: a file with
    /// none reads the same as before, in this build and in an older one.
    func encode(to encoder: any Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(ideaID, forKey: .ideaID)
        try fields.encode(title, forKey: .title)
        try fields.encode(body, forKey: .body)
        try fields.encode(summary, forKey: .summary)
        try fields.encode(transcript, forKey: .transcript)
        try fields.encode(source, forKey: .source)
        try fields.encode(createdMs, forKey: .createdMs)
        if !url.isEmpty { try fields.encode(url, forKey: .url) }
        if editedMs > 0 { try fields.encode(editedMs, forKey: .editedMs) }
        if !photos.isEmpty { try fields.encode(photos, forKey: .photos) }
    }

    /// The idea that a host answered.
    init(_ idea: PWIdea) {
        self.init(
            ideaID: idea.ideaID, title: idea.title, body: idea.body, summary: idea.summary, transcript: idea.transcript,
            source: idea.source, createdMs: idea.createdMs, talkID: idea.talkID, url: idea.url, editedMs: idea.editedMs,
            photos: Self.valid(idea.photos.map(PhoneIdeaPhoto.init), of: "the host"))
    }

    /// Card A1501 (CONTRACTS-15.md 4.7): an idea that the share extension
    /// left in the shared inbox.
    init(shared item: SharedItem) {
        self.init(
            ideaID: item.ideaID, title: item.title, body: item.body, summary: "", transcript: "", source: Source.shared,
            createdMs: item.createdMs, url: item.url,
            photos: Self.valid(
                item.photos.map { PhoneIdeaPhoto(photoID: $0.photoID, width: $0.width, height: $0.height, bytes: $0.bytes) },
                of: "the share extension"))
    }

    /// The command that saves it.
    var command: PWSaveIdea {
        var save = PWSaveIdea()
        save.ideaID = ideaID
        save.title = title
        save.body = body
        save.summary = summary
        save.transcript = transcript
        save.source = source
        save.createdMs = createdMs
        save.editedMs = editedMs
        save.url = url
        save.photoIds = photos.map(\.photoID)
        return save
    }

    /// The line under the title: the first line of the summary that is not
    /// empty, else of the body; empty when both are.
    var firstLine: String {
        Self.firstLine(of: summary) ?? Self.firstLine(of: body) ?? ""
    }

    var created: Date { Date(timeIntervalSince1970: TimeInterval(createdMs) / 1000) }

    /// The first line of `text` that holds more than spaces, trimmed.
    static func firstLine(of text: String) -> String? {
        text.split(whereSeparator: \.isNewline).lazy
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty }
    }

    /// An idea typed in the field (5.1): the title is its first line, the
    /// body the lines after it. Nil when the text holds nothing.
    static func typed(_ text: String, id: String, now: Date) -> PhoneIdea? {
        let lines = text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\n", omittingEmptySubsequences: false)
        guard let first = lines.first?.trimmingCharacters(in: .whitespaces), !first.isEmpty else { return nil }
        let rest = lines.dropFirst().joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return PhoneIdea(ideaID: id, title: first, body: rest, summary: "", transcript: "", source: Source.typed, createdMs: milliseconds(now))
    }

    static func milliseconds(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1000).rounded())
    }

    /// The idea cut to the limits of a host (CONTRACTS-10.md 1), so that no
    /// host refuses it for its size and it never stays "Not sent yet": the
    /// title, trimmed, to `Limits.ideaTitleMaxBytes`; the body and the
    /// summary to `Limits.ideaTextMaxBytes`, each keeping its start; the
    /// transcript to `Limits.ideaTranscriptMaxBytes`, keeping its end, the
    /// newest of the talk, from its first whole line. Every cut falls
    /// between two characters.
    var cutToLimits: PhoneIdea {
        var idea = self
        idea.title = Self.start(of: title.trimmingCharacters(in: .whitespacesAndNewlines), maxBytes: Limits.ideaTitleMaxBytes)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        idea.body = Self.start(of: body, maxBytes: Limits.ideaTextMaxBytes)
        idea.summary = Self.start(of: summary, maxBytes: Limits.ideaTextMaxBytes)
        idea.transcript = Self.end(of: transcript, maxBytes: Limits.ideaTranscriptMaxBytes)
        // A link cannot be cut: one above the limit is dropped, so that the
        // idea itself is saved. The editor never makes one.
        if idea.url.utf8.count > Limits.ideaURLMaxBytes {
            ideasLog.error("the link of idea \(idea.ideaID, privacy: .public) is above the limit and is dropped")
            idea.url = ""
        }
        idea.photos = Array(idea.photos.prefix(Limits.ideaPhotosMax))
        return idea
    }

    /// The longest start of `text` that holds at most `maxBytes` bytes of
    /// UTF-8, cut between two characters. A first character that is alone
    /// larger than the limit (a long cluster of combining marks) is cut
    /// between two of its scalars, so that a title never ends up empty.
    static func start(of text: String, maxBytes: Int) -> String {
        guard text.utf8.count > maxBytes else { return text }
        var bytes = 0
        var end = text.startIndex
        for index in text.indices {
            let size = text[index].utf8.count
            guard bytes + size <= maxBytes else { break }
            bytes += size
            end = text.index(after: index)
        }
        if end == text.startIndex {
            var scalars = String.UnicodeScalarView()
            for scalar in text.unicodeScalars {
                guard bytes + scalar.utf8.count <= maxBytes else { break }
                bytes += scalar.utf8.count
                scalars.append(scalar)
            }
            return String(scalars)
        }
        return String(text[..<end])
    }

    /// The longest end of `text` that holds at most `maxBytes` bytes of
    /// UTF-8, cut between two characters, then from its first whole line
    /// when one follows: a transcript keeps its newest turns, each whole.
    static func end(of text: String, maxBytes: Int) -> String {
        guard text.utf8.count > maxBytes else { return text }
        var bytes = 0
        var start = text.endIndex
        while start > text.startIndex {
            let before = text.index(before: start)
            let size = text[before].utf8.count
            guard bytes + size <= maxBytes else { break }
            bytes += size
            start = before
        }
        let kept = text[start...]
        if let newline = kept.firstIndex(where: \.isNewline), kept.index(after: newline) < kept.endIndex {
            return String(kept[kept.index(after: newline)...])
        }
        return String(kept)
    }
}

/// One photo of an idea, with no bytes: they are in
/// `idea-photos/<photo_id>.jpg` (CONTRACTS-15.md 4.2).
struct PhoneIdeaPhoto: Codable, Equatable, Hashable, Sendable, Identifiable {
    /// A UUID in lower case.
    var photoID: String
    var width: Int
    var height: Int
    /// The size of the JPEG.
    var bytes: Int

    var id: String { photoID }

    enum CodingKeys: String, CodingKey {
        case photoID = "photo_id"
        case width, height, bytes
    }

    init(photoID: String, width: Int, height: Int, bytes: Int) {
        self.photoID = photoID
        self.width = width
        self.height = height
        self.bytes = bytes
    }

    /// A photo as a host lists it.
    init(_ photo: PWIdeaPhoto) {
        self.init(photoID: photo.photoID, width: Int(photo.width), height: Int(photo.height), bytes: Int(photo.bytes))
    }
}

/// `ideas-pending.json` in the folder of the phone (`PhoneFolder`, in
/// Application Support): the ideas that no host answered yet, oldest first.
struct PendingIdeasFile: Sendable {
    let url: URL

    /// `<folder>/ideas-pending.json`.
    init(folder: PhoneFolder) {
        url = folder.url.appendingPathComponent("ideas-pending.json")
    }

    init(url: URL) {
        self.url = url
    }

    private struct Stored: Codable {
        var ideas: [PhoneIdea]
    }

    /// The ideas of the file; none when there is no file. A file that does
    /// not parse is moved aside (`.broken-<time>`), so that it is never
    /// written over and can be read by hand, and the error is thrown.
    func load() throws -> [PhoneIdea] {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch CocoaError.fileReadNoSuchFile {
            return []
        }
        do {
            return try JSONDecoder().decode(Stored.self, from: data).ideas
        } catch {
            moveAside()
            throw error
        }
    }

    /// Writes `ideas` in place of the file, atomically; no ideas removes it.
    /// The file stays writable while the phone is locked (after its first
    /// unlock): a talk with the screen off saves into it.
    func write(_ ideas: [PhoneIdea]) throws {
        guard !ideas.isEmpty else {
            do {
                try FileManager.default.removeItem(at: url)
            } catch CocoaError.fileNoSuchFile {
                // Nothing was waiting.
            }
            return
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        let data = try encoder.encode(Stored(ideas: ideas))
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: url, options: .atomic)
        #endif
    }

    private func moveAside() {
        let aside = url.appendingPathExtension("broken-\(Int(Date().timeIntervalSince1970))")
        do {
            try FileManager.default.moveItem(at: url, to: aside)
        } catch {
            ideasLog.error("ideas-pending.json could not be moved aside: \(String(describing: error), privacy: .public)")
        }
    }
}
