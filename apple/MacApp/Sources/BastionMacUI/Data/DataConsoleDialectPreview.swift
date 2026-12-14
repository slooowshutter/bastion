import AppKit
import SwiftUI

struct DataDialectMenu: View {
    let source: DataDialectSource
    let selected: DataDialect
    let choose: (DataDialect) -> Void

    var body: some View {
        let title = selected == source.active ? source.label : selected.info.name
        Menu {
            Section("The menu speaks") {
                ForEach(source.choices, id: \.self) { dialect in
                    let info = dialect.info
                    let name = dialect == source.active ? source.label + " (connection)" : info.name
                    Button { choose(dialect) } label: {
                        let label = Text(verbatim: name + "    " + info.quote)
                        if selected == dialect { Label { label } icon: { Image(systemName: "checkmark") } }
                        else { label }
                    }
                }
            }
            Divider()
            let active = source.active.info
            Menu("\(active.name) reference") {
                ForEach(active.additions.indices, id: \.self) { index in
                    let item = active.additions[index]
                    Text(verbatim: item.syntax + "    " + item.note)
                }
                Divider()
                Text(verbatim: active.types.joined(separator: " · "))
            }
        } label: {
            ViewThatFits(in: .horizontal) {
                Text(verbatim: title).fixedSize()
                Image(systemName: "text.book.closed")
            }
        }
        .menuStyle(.borderlessButton)
        .frame(minWidth: 34)
        .help("SQL dialects · \(title)")
        .accessibilityLabel("SQL dialects")
        .accessibilityValue(Text(verbatim: title))
        .accessibilityIdentifier("data.console.dialect")
    }
}

struct DataDialectPreview: View {
    let editor: DataSQLEditor
    let visit: DataDialectVisit

    var body: some View {
        let source = visit.source
        let info = visit.dialect.info
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                DataDialectMenu(source: source, selected: visit.dialect) { [controls = editor.controls] dialect in
                    editor.choose(dialect, on: source, controls: controls)
                }
                .fixedSize()
                Spacer(minLength: 0)
                Button("Run") {}.disabled(true).buttonStyle(.bordered)
                    .help(visit.reason).accessibilityIdentifier("data.dialect.run")
                Button("Back to SQL") { [controls = editor.controls] in
                    editor.choose(source.active, on: source, controls: controls)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("data.dialect.back")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Local preview").font(DataLook.ui(14, .semibold))
                    Text(verbatim: visit.reason)
                        .accessibilityIdentifier("data.dialect.reason")
                    Text(verbatim: "Back to \(source.label)" + (source.production ? " · Production" : ""))
                        .foregroundStyle(source.production ? DataLook.red : DataLook.mute)
                    DataDialectDraft(editor: editor, visit: visit)
                        .frame(height: 180)
                        .background(DataLook.wash, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(DataLook.line))
                    Text("Each preview keeps a separate draft until you leave this console. Copy and Cut are off.")
                        .font(DataLook.ui(12)).foregroundStyle(DataLook.mute)
                    Divider()
                    Text("What \(info.name) adds").font(DataLook.ui(14, .semibold))
                    example(info.quote, "Quoted identifier")
                    ForEach(info.additions.indices, id: \.self) { index in
                        let item = info.additions[index]
                        example(item.syntax, item.note)
                    }
                    Text("Types").font(DataLook.ui(13, .semibold))
                    Text(verbatim: info.types.joined(separator: " · ")).font(DataLook.mono())
                        .accessibilityIdentifier("data.dialect.types")
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, 8)
            }
        }
        .padding(14)
    }

    private func example(_ syntax: String, _ note: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: syntax).font(DataLook.mono()).foregroundStyle(DataLook.text)
            Text(verbatim: note).foregroundStyle(DataLook.soft)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A preview has its own text storage and undo stack. It never uses the SQL
/// editor, a live schema, a shared undo manager or an outbound pasteboard.
final class DataDialectText: NSTextView {
    var edited: ((String) -> Void)?
    var done: (() -> Void)?
    private let localUndo = UndoManager()
    override var undoManager: UndoManager? { localUndo }

    override func didChangeText() {
        super.didChangeText()
        edited?(string)
    }

    override func cancelOperation(_ sender: Any?) {
        if hasMarkedText() { super.cancelOperation(sender) } else { done?() }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self else { return super.performKeyEquivalent(with: event) }
        let flags = event.modifierFlags.intersection([.command, .shift, .control, .option])
        let key = event.charactersIgnoringModifiers?.lowercased()
        if flags.contains(.command), event.keyCode == 36 || event.keyCode == 76 || key == "e" || key == "c" || key == "x" {
            return true
        }
        if flags == .control && key == " " || flags == [.shift, .option] && key == "f" { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func copy(_ sender: Any?) {}
    override func cut(_ sender: Any?) {}
    override func writeSelection(to pboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool { false }
    override func writeSelection(to pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool { false }
    override func menu(for event: NSEvent) -> NSMenu? { nil }
}

private struct DataDialectDraft: NSViewRepresentable {
    let editor: DataSQLEditor
    let visit: DataDialectVisit

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        let text = DataDialectText(frame: .zero)
        text.isRichText = false
        text.isHorizontallyResizable = false
        text.isVerticallyResizable = true
        text.autoresizingMask = [.width]
        text.textContainer?.widthTracksTextView = true
        text.textContainerInset = NSSize(width: 8, height: 10)
        text.drawsBackground = false
        text.allowsUndo = true
        text.isAutomaticDataDetectionEnabled = false
        text.isAutomaticLinkDetectionEnabled = false
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        text.isAutomaticTextReplacementEnabled = false
        text.isAutomaticTextCompletionEnabled = false
        text.isAutomaticSpellingCorrectionEnabled = false
        text.isContinuousSpellCheckingEnabled = false
        text.isGrammarCheckingEnabled = false
        if #available(macOS 15, *) { text.writingToolsBehavior = .none }
        text.identifier = NSUserInterfaceItemIdentifier("data.dialect.draft")
        text.setAccessibilityIdentifier("data.dialect.draft")
        text.setAccessibilityLabel("\(visit.dialect.info.name) local SQL preview")
        text.string = editor.draft(visit)
        text.setSelectedRange(NSRange(location: text.string.utf16.count, length: 0))
        text.edited = { [weak editor] in editor?.edit($0, during: visit) }
        text.done = { [weak editor, controls = editor.controls] in
            editor?.choose(visit.source.active, on: visit.source, controls: controls)
        }
        scroll.documentView = text
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let text = scroll.documentView as? DataDialectText else { return }
        text.font = Theme.Code.font
        text.textColor = Theme.Code.fg
        text.insertionPointColor = Theme.Code.fg
    }

    static func dismantleNSView(_ view: NSScrollView, coordinator: ()) {
        guard let text = view.documentView as? DataDialectText else { return }
        text.edited = nil
        text.done = nil
        text.undoManager?.removeAllActions()
        text.string = ""
    }
}
