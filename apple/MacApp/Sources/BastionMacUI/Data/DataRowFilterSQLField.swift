import AppKit
import SwiftUI

/// A multiline filter has its own undo stack. Neither Return nor a shortcut
/// sent to a different first responder may dispatch a rows request.
final class DataRowFilterText: NSTextView {
    var edited: ((String) -> Void)?
    var apply: ((String) -> Void)?
    var cancel: (() -> Void)?
    private let localUndo = UndoManager()
    override var undoManager: UndoManager? { localUndo }

    override func didChangeText() {
        super.didChangeText()
        edited?(string)
    }

    override func cancelOperation(_ sender: Any?) {
        if hasMarkedText() { super.cancelOperation(sender) } else { cancel?() }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown, event.window == nil || event.window === window,
              window?.firstResponder === self, event.keyCode == 36 || event.keyCode == 76,
              event.modifierFlags.intersection([.command, .shift, .control, .option]) == .command else {
            return super.performKeyEquivalent(with: event)
        }
        if !event.isARepeat, isEditable, !hasMarkedText() { apply?(string) }
        return true
    }
}

struct DataRowFilterSQLField: NSViewRepresentable {
    let value: String
    let edited: (String) -> Void
    let apply: (String) -> Void
    let cancel: () -> Void

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        let text = DataRowFilterText(frame: .zero)
        text.isRichText = false
        text.isHorizontallyResizable = false
        text.isVerticallyResizable = true
        text.autoresizingMask = [.width]
        text.textContainer?.widthTracksTextView = true
        text.textContainerInset = NSSize(width: 8, height: 8)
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
        text.setAccessibilityIdentifier("data.filter.where")
        text.setAccessibilityLabel("SQL WHERE conditions")
        text.string = value
        text.setSelectedRange(NSRange(location: value.utf16.count, length: 0))
        scroll.documentView = text
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let text = scroll.documentView as? DataRowFilterText else { return }
        text.isEditable = context.environment.isEnabled
        text.font = Theme.Code.font
        text.textColor = Theme.Code.fg
        text.insertionPointColor = Theme.Code.fg
        text.edited = edited
        text.apply = apply
        text.cancel = cancel
    }

    static func dismantleNSView(_ view: NSScrollView, coordinator: ()) {
        guard let text = view.documentView as? DataRowFilterText else { return }
        text.edited = nil
        text.apply = nil
        text.cancel = nil
        text.undoManager?.removeAllActions()
        text.string = ""
    }
}
