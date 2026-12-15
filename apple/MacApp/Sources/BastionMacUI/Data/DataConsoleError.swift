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

struct DataConsoleIdleMark: View {
    let editor: DataSQLEditor
    let document: String
    let selection: NSRange
    @State private var line: Int?

    // Finding the blank lines around a caret can span the whole draft.
    private nonisolated static func start(in document: String, displayed: String, selection: NSRange) async -> Int? {
        guard !Task.isCancelled, document.utf8.elementsEqual(displayed.utf8) else { return nil }
        return DataStatement(document, selection: selection)?.startLine
    }

    var body: some View {
        Color.clear.overlay {
            if let line { DataConsoleStatementMark(editor: editor, line: line, running: false) }
        }
        .allowsHitTesting(false)
        .task {
            let generation = editor.code.textGeneration
            let start = await Self.start(in: document, displayed: editor.code.text, selection: selection)
            guard !Task.isCancelled, generation == editor.code.textGeneration, editor.preview == nil,
                  let text = editor.textView, text.selectedRange() == selection, !text.hasMarkedText() else { return }
            line = start
        }
    }
}

struct DataConsoleStatementMark: View {
    let editor: DataSQLEditor
    let line: Int
    let running: Bool
    @State private var top: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    private func place() {
        top = line <= editor.code.lineCount ? editor.code.gutterLineTop(line) : nil
    }

    var body: some View {
        if let clip = editor.textView?.enclosingScrollView?.contentView {
            Color.clear.overlay(alignment: .topLeading) {
                if let top {
                    Image(systemName: running ? "play.fill" : "play")
                        .foregroundStyle(contrast == .increased ? DataLook.text : (running ? DataLook.green : DataLook.mute))
                        .symbolEffect(.pulse, options: .repeating, isActive: running && !reduceMotion && contrast != .increased)
                        .frame(width: Theme.Code.gutterPaddingRight, height: editor.code.lineHeight)
                        .offset(x: Theme.Code.gutterWidth - Theme.Code.gutterPaddingRight, y: top)
                        .accessibilityLabel(running ? "Running statement starting on editor line \(line)" : "Run statement starting on editor line \(line)")
                        .accessibilityIdentifier(running ? "data.console.runningMarker" : "data.console.idleMarker")
                }
            }
            .clipped().allowsHitTesting(false)
            .onAppear { place() }
            .onReceive(NotificationCenter.default.publisher(for: NSView.boundsDidChangeNotification, object: clip)) { _ in place() }
        }
    }
}
