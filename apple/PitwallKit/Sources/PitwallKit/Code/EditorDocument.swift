import Foundation

// Card A26c. A file as the editor holds it: the text that the code view
// shows, why it is read-only, and the bytes that a save writes. Pure.
// CONTRACTS-6.md 3.3, 3.4 and 3.6.

public struct EditorDocument: Equatable, Sendable {
    /// The line ends of the file as it was read.
    public enum LineEnds: String, Equatable, Sendable {
        /// Only "\n", or no line end at all.
        case lf
        /// Every line end is "\r\n".
        case crlf
        /// Both kinds, or a "\r" with no "\n" after it. The text is kept
        /// as it is.
        case mixed
    }

    /// Why the owner cannot edit the file.
    public enum ReadOnly: String, Equatable, Sendable {
        case binary, tooLarge, notUTF8

        /// The line above the code: "Read-only: a binary file.",
        /// "Read-only: the file is larger than 512 KB. This is its first
        /// part.", "Read-only: the file is not UTF-8 text."
        public var text: String {
            switch self {
            case .binary: "Read-only: a binary file."
            case .tooLarge: "Read-only: the file is larger than 512 KB. This is its first part."
            case .notUTF8: "Read-only: the file is not UTF-8 text."
            }
        }
    }

    public var path: String
    /// The revision that was read. A save sends it as `base_revision`.
    /// Empty for a file that is too large.
    public var revision: String
    /// What the code view shows.
    public var text: String
    public var lineEnds: LineEnds
    /// The file starts with the byte order mark of UTF-8 (EF BB BF). It is
    /// not in `text`.
    public var hasBOM: Bool
    /// `nil`: the owner can edit and save.
    public var readOnly: ReadOnly?

    public init(path: String, revision: String, text: String, lineEnds: LineEnds, hasBOM: Bool, readOnly: ReadOnly?) {
        self.path = path
        self.revision = revision
        self.text = text
        self.lineEnds = lineEnds
        self.hasBOM = hasBOM
        self.readOnly = readOnly
    }

    /// The document of an answer of `read_file` (the fields of
    /// `FileContent`, read from offset 0).
    ///
    /// The first of these that holds:
    /// 1. `binary` is true: `.binary`, with an empty text.
    /// 2. `revision` is empty, or `bytes` is above
    ///    `Limits.fileReadMaxBytes`: `.tooLarge`. The text is `data` read
    ///    as UTF-8 with U+FFFD for each invalid part
    ///    (`String(decoding:as:)`).
    /// 3. `isText` is false: `.notUTF8`, with the text made the same way.
    /// 4. Else the owner can edit it (`readOnly` is `nil`):
    ///    - A byte order mark at the start is not part of the text, and
    ///      `hasBOM` is true.
    ///    - `lineEnds`: `.crlf` when the text has at least one "\r\n", no
    ///      "\n" without a "\r" before it and no "\r" without a "\n" after
    ///      it; `.lf` when it has no "\r" at all; else `.mixed`.
    ///    - With `.crlf`, every "\r\n" of the text becomes "\n": the code
    ///      view holds "\n" only.
    ///
    /// In the cases 1 to 3, `lineEnds` is `.lf` and `hasBOM` is false. In
    /// Swift "\r\n" is one `Character`: work on `unicodeScalars` or `utf8`.
    public static func open(path: String, data: Data, revision: String, bytes: UInt64, binary: Bool, isText: Bool) -> EditorDocument {
        let raw = [UInt8](data)
        let decoded = String(decoding: raw, as: UTF8.self)
        if binary {
            return EditorDocument(path: path, revision: revision, text: "", lineEnds: .lf, hasBOM: false, readOnly: .binary)
        }
        if revision.isEmpty || bytes > UInt64(Limits.fileReadMaxBytes) {
            return EditorDocument(path: path, revision: "", text: decoded, lineEnds: .lf, hasBOM: false, readOnly: .tooLarge)
        }
        if !isText {
            return EditorDocument(path: path, revision: revision, text: decoded, lineEnds: .lf, hasBOM: false, readOnly: .notUTF8)
        }
        let hasBOM = raw.count >= 3 && raw[0] == 0xEF && raw[1] == 0xBB && raw[2] == 0xBF
        let body = hasBOM ? Array(raw[3...]) : raw
        let ends = lineEnds(of: body)
        let text = ends == .crlf ? String(decoding: normalizeCRLF(body), as: UTF8.self) : String(decoding: body, as: UTF8.self)
        return EditorDocument(path: path, revision: revision, text: text, lineEnds: ends, hasBOM: hasBOM, readOnly: nil)
    }

    /// The line ends of `bytes`, on `\r` and `\n` only.
    private static func lineEnds(of bytes: [UInt8]) -> LineEnds {
        var hasCR = false
        var hasCRLF = false
        var loneLF = false
        var loneCR = false
        var i = 0
        while i < bytes.count {
            if bytes[i] == 0x0D {
                hasCR = true
                if i + 1 < bytes.count, bytes[i + 1] == 0x0A {
                    hasCRLF = true
                    i += 2
                    continue
                }
                loneCR = true
            } else if bytes[i] == 0x0A {
                loneLF = true
            }
            i += 1
        }
        if !hasCR { return .lf }
        if hasCRLF, !loneLF, !loneCR { return .crlf }
        return .mixed
    }

    /// Every "\r\n" as one "\n", every other byte as it is.
    private static func normalizeCRLF(_ bytes: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        var i = 0
        while i < bytes.count {
            if bytes[i] == 0x0D, i + 1 < bytes.count, bytes[i + 1] == 0x0A {
                out.append(0x0A)
                i += 2
            } else {
                out.append(bytes[i])
                i += 1
            }
        }
        return out
    }

    /// The bytes that a save of `text` (the text of the code view now)
    /// writes: UTF-8, with the line ends and the byte order mark of the
    /// file as it was read (CONTRACTS-6.md 3.6). Nothing is added at the
    /// end: a file with no last line end keeps none unless the owner
    /// types one.
    ///
    /// - `.crlf`: every "\n" is written as "\r\n". A "\r\n" that is in the
    ///   text already (a paste) is one line end: it is not written as
    ///   "\r\r\n".
    /// - `.lf` and `.mixed`: the text as it is.
    /// - With `hasBOM`: EF BB BF first.
    ///
    /// So for a file that the owner can edit, `open(...)` and then
    /// `data(for: text)` with the text unchanged gives the bytes that
    /// were read.
    public func data(for text: String) -> Data {
        let bytes = Array(text.utf8)
        var out: [UInt8] = []
        if hasBOM { out.append(contentsOf: [0xEF, 0xBB, 0xBF]) }
        if lineEnds == .crlf {
            var previousWasCR = false
            for byte in bytes {
                if byte == 0x0A {
                    if !previousWasCR { out.append(0x0D) }
                    out.append(0x0A)
                    previousWasCR = false
                } else {
                    out.append(byte)
                    previousWasCR = byte == 0x0D
                }
            }
        } else {
            out.append(contentsOf: bytes)
        }
        return Data(out)
    }
}
