import Foundation
import Testing

@testable import BastionKit

// Acceptance tests of card A26c, the pure part: `EditorDocument`. The
// rules are in the doc comments of `Code/EditorDocument.swift`.

private let revision = String(repeating: "ab", count: 32)

private func open(_ bytes: [UInt8], revision: String = revision, size: UInt64? = nil, binary: Bool = false, isText: Bool = true) -> EditorDocument {
    EditorDocument.open(path: "web/a.ts", data: Data(bytes), revision: revision, bytes: size ?? UInt64(bytes.count), binary: binary, isText: isText)
}

private func open(_ text: String) -> EditorDocument {
    open(Array(text.utf8))
}

@Test func a26c_aPlainFile() {
    let doc = open("let a = 1\nlet b = 2\n")
    #expect(doc == EditorDocument(path: "web/a.ts", revision: revision, text: "let a = 1\nlet b = 2\n", lineEnds: .lf, hasBOM: false, readOnly: nil))
    #expect(open("").lineEnds == .lf && open("").readOnly == nil && open("one line").lineEnds == .lf)
}

@Test func a26c_windowsLineEndsShowAsPlainOnesAndAreWrittenBack() {
    let doc = open("a\r\nb\r\n\r\nc")
    #expect(doc.lineEnds == .crlf && doc.text == "a\nb\n\nc")
    #expect(doc.data(for: doc.text) == Data("a\r\nb\r\n\r\nc".utf8))
    // The owner adds a line; a pasted "\r\n" is one line end.
    #expect(doc.data(for: "a\nb\nnew\r\nc\n") == Data("a\r\nb\r\nnew\r\nc\r\n".utf8))
}

@Test func a26c_mixedLineEndsAreKeptAsTheyAre() {
    for text in ["a\r\nb\nc", "a\rb", "a\r\nb\r", "a\r\r\nb"] {
        let doc = open(text)
        #expect(doc.lineEnds == .mixed && doc.text.unicodeScalars.elementsEqual(text.unicodeScalars), "\(Array(text.utf8))")
        #expect(doc.data(for: doc.text) == Data(text.utf8))
    }
}

@Test func a26c_theByteOrderMarkIsKeptAndNotShown() {
    let doc = open([0xEF, 0xBB, 0xBF] + Array("a\r\nb".utf8))
    #expect(doc.hasBOM && doc.text == "a\nb" && doc.lineEnds == .crlf && doc.readOnly == nil)
    #expect(doc.data(for: "a\nB") == Data([0xEF, 0xBB, 0xBF] + Array("a\r\nB".utf8)))
    #expect(!open("a").hasBOM)
}

@Test func a26c_aSaveWritesTheBytesThatWereReadWhenNothingChanged() {
    let samples = ["", "\n", "no end", "end\n", "a\r\nb\r\n", "tab\tand é and 🇫🇷\n", "\r\n", "a\n\nb\n\n", "\u{FEFF}x\n"]
    for sample in samples {
        let doc = open(sample)
        #expect(doc.readOnly == nil)
        #expect(doc.data(for: doc.text) == Data(sample.utf8), "\(Array(sample.utf8))")
    }
    // Nothing is added at the end.
    #expect(open("no end").data(for: "no end!") == Data("no end!".utf8))
}

@Test func a26c_theReasonsOfReadOnlyInTheirOrder() {
    let binary = open([0x89, 0x50, 0x00, 0x47], binary: true, isText: false)
    #expect(binary.readOnly == .binary && binary.text.isEmpty && binary.lineEnds == .lf && !binary.hasBOM)
    // Binary counts first, also for a file that is too large.
    #expect(open([0x00], revision: "", size: 9_000_000, binary: true, isText: false).readOnly == .binary)

    let large = open(Array("first part\r\n".utf8), revision: "", size: 600_000, isText: false)
    #expect(large.readOnly == .tooLarge && large.text == "first part\r\n" && large.revision.isEmpty && large.lineEnds == .lf)
    #expect(open(Array("x".utf8), size: UInt64(Limits.fileReadMaxBytes) + 1).readOnly == .tooLarge)
    #expect(open(Array("x".utf8), size: UInt64(Limits.fileReadMaxBytes)).readOnly == nil)

    let latin = open([0x63, 0x61, 0x66, 0xE9, 0x0A], isText: false)
    #expect(latin.readOnly == .notUTF8 && latin.text == "caf\u{FFFD}\n")

    #expect(EditorDocument.ReadOnly.binary.text == "Read-only: a binary file.")
    #expect(EditorDocument.ReadOnly.tooLarge.text == "Read-only: the file is larger than 512 KB. This is its first part.")
    #expect(EditorDocument.ReadOnly.notUTF8.text == "Read-only: the file is not UTF-8 text.")
    #expect(Limits.fileReadMaxBytes == 524_288)
}
