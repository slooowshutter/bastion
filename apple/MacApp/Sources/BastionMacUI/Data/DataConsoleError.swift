import AppKit
import SwiftUI

struct DataConsoleErrorLine: View {
    let line: Int
    let column: Int
    let text: String
    let mark: NSRange
    @Environment(\.colorSchemeContrast) private var contrast

    init?(_ statement: DataStatement, position: UInt32, in document: String) {
        guard let range = statement.errorRange(position, in: document),
              NSIntersectionRange(range, statement.range) == range else { return nil }
        // A selection may begin and end in the middle of a line. Only the
        // text the server received belongs in the error panel.
        let sql = statement.sql as NSString
        let offset = range.location - statement.range.location
        var start = 0, end = 0
        sql.getLineStart(&start, end: nil, contentsEnd: &end, for: NSRange(location: offset, length: 0))
        guard offset + range.length <= end else { return nil }
        let excerpt = sql.substring(with: NSRange(location: start, length: end - start))
        guard !excerpt.unicodeScalars.contains(where: { $0.properties.isBidiControl }) else { return nil }
        line = sql.substring(to: start).filter(\.isNewline).count + 1
        column = sql.substring(with: NSRange(location: start, length: offset - start)).unicodeScalars.count + 1
        text = excerpt
        mark = NSRange(location: offset - start, length: range.length)
    }

    var highlighted: AttributedString {
        var result = DataDefinition.highlighted(text)
        if let range = Range(mark, in: result) {
            let color: Color = contrast == .increased ? .primary : DataLook.red
            result[range].underlineStyle = Text.LineStyle(pattern: .solid, color: color)
            result[range].foregroundColor = color
        }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Statement line \(line), column \(column)").font(DataLook.ui(12, .medium))
            Text(highlighted).font(DataLook.mono()).fixedSize(horizontal: false, vertical: true)
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(DataLook.wash, in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Error on statement line \(line), column \(column)")
        .accessibilityIdentifier("data.console.error.line")
        .privacySensitive()
    }
}

struct DataConsoleRunningMark: View {
    let editor: DataSQLEditor
    let line: Int
    @State private var top: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    init?(_ editor: DataSQLEditor, statement: DataStatement?, document: String) {
        guard let statement, statement.matchesDocument(document) else { return nil }
        self.editor = editor
        // CodeView numbers each LF, including the LF of a CRLF.
        line = document.utf16.prefix(statement.range.location).reduce(1) { $1 == 0x0a ? $0 + 1 : $0 }
    }

    private func place() {
        top = line <= editor.code.lineCount ? editor.code.gutterLineTop(line) : nil
    }

    var body: some View {
        if let clip = editor.textView?.enclosingScrollView?.contentView {
            Color.clear.overlay(alignment: .topLeading) {
                if let top {
                    Image(systemName: "play.fill")
                        .foregroundStyle(contrast == .increased ? DataLook.text : DataLook.green)
                        .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion && contrast != .increased)
                        .frame(width: Theme.Code.gutterPaddingRight, height: editor.code.lineHeight)
                        .offset(x: Theme.Code.gutterWidth - Theme.Code.gutterPaddingRight, y: top)
                        .accessibilityLabel("Running statement starting on editor line \(line)")
                        .accessibilityIdentifier("data.console.runningMarker")
                }
            }
            .clipped().allowsHitTesting(false)
            .onAppear { place() }
            .onReceive(NotificationCenter.default.publisher(for: NSView.boundsDidChangeNotification, object: clip)) { _ in place() }
        }
    }
}
