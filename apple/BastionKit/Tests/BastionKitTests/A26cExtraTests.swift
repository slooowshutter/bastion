import Foundation
import Testing

@testable import BastionKit

// Extra tests of card A26c, for what the acceptance tests do not reach: a
// file of only "\r\n", a file of only a byte order mark, and a `.mixed`
// document that the writer leaves alone.

private let revision = String(repeating: "ab", count: 32)

private func open(_ bytes: [UInt8]) -> EditorDocument {
    EditorDocument.open(path: "a.txt", data: Data(bytes), revision: revision, bytes: UInt64(bytes.count), binary: false, isText: true)
}

@Test func a26c_aFileOfOnlyOneWindowsLineEnd() {
    let doc = open([0x0D, 0x0A])
    #expect(doc.lineEnds == .crlf && doc.text == "\n" && !doc.hasBOM && doc.readOnly == nil)
    #expect(doc.data(for: "\n") == Data([0x0D, 0x0A]))
    // A line with no line end gets none.
    #expect(doc.data(for: "x") == Data([0x78]))
}

@Test func a26c_aFileOfOnlyAByteOrderMark() {
    let doc = open([0xEF, 0xBB, 0xBF])
    #expect(doc.hasBOM && doc.text.isEmpty && doc.lineEnds == .lf && doc.readOnly == nil)
    #expect(doc.data(for: "") == Data([0xEF, 0xBB, 0xBF]))
    #expect(doc.data(for: "a") == Data([0xEF, 0xBB, 0xBF, 0x61]))
}

@Test func a26c_aMixedTextIsWrittenAsItIs() {
    let text = "a\r\nb\rc\n"
    let doc = open(Array(text.utf8))
    #expect(doc.lineEnds == .mixed && doc.text.unicodeScalars.elementsEqual(text.unicodeScalars))
    #expect(doc.data(for: text) == Data(text.utf8))
    // The writer never touches the line ends of a `.mixed` document.
    #expect(doc.data(for: "x\ny") == Data("x\ny".utf8))
}
