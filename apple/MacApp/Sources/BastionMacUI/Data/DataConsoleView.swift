import AppKit
import BastionKit
import SwiftUI

/// AppKit selections count UTF-16 units. Postgres counts characters in
/// the submitted SQL, starting at one, even when it came from a selection.
struct DataStatement {
    private let document: String
    private let start: Int
    private let selection: NSRange
    let sql: String
    var range: NSRange { NSRange(location: start, length: sql.utf16.count) }

    init?(_ document: String, selection: NSRange) {
        let text = document as NSString
        guard selection.location >= 0, selection.location <= text.length,
              selection.length >= 0, selection.length <= text.length - selection.location else { return nil }

        func line(at offset: Int) -> (start: Int, end: Int, contentsEnd: Int)? {
            var start = 0, end = 0, contentsEnd = 0
            text.getLineStart(&start, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: offset, length: 0))
            let contents = text.substring(with: NSRange(location: start, length: contentsEnd - start))
            guard !contents.allSatisfy(\.isWhitespace) else { return nil }
            return (start, end, contentsEnd)
        }

        var range = selection
        if range.length == 0 {
            guard let here = line(at: range.location) else { return nil }
            var top = here.start
            while top > 0, let previous = line(at: top - 1) { top = previous.start }
            var bottom = here
            while bottom.end < text.length, let next = line(at: bottom.end) { bottom = next }
            range = NSRange(location: top, length: bottom.contentsEnd - top)
        }
        guard Range(range, in: document) != nil else { return nil }
        let sql = text.substring(with: range)
        guard !sql.allSatisfy(\.isWhitespace) else { return nil }
        self.sql = sql
        self.start = range.location
        self.document = document
        self.selection = selection
    }

    func matches(_ text: String, selection: NSRange) -> Bool {
        self.selection == selection && matchesDocument(text)
    }

    func matchesDocument(_ text: String) -> Bool { document.utf8.elementsEqual(text.utf8) }

    func errorRange(_ position: UInt32, in current: String) -> NSRange? {
        guard position > 0, document.utf8.elementsEqual(current.utf8) else { return nil }
        let scalars = sql.unicodeScalars
        guard let index = scalars.index(scalars.startIndex, offsetBy: Int(position) - 1, limitedBy: scalars.endIndex) else {
            return nil
        }
        // Extend across the offending name. At end of input underline
        // the last character of the statement.
        let identifier = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_$"))
        let end = scalars[index...].firstIndex { !identifier.contains($0) } ?? scalars.endIndex
        let length = max(1, sql.utf16.distance(from: index, to: end))
        let offset = min(sql.utf16.distance(from: sql.startIndex, to: index), sql.utf16.count - 1)
        return (document as NSString).rangeOfComposedCharacterSequences(for: NSRange(location: start + offset, length: length))
    }
}

/// Keep selection, find and undo in the app's editor. Both Run and ⌘↩
/// read the selection at the time of the action, never on a text change.
@MainActor
final class DataSQLEditor: NSView, ObservableObject, NSTextViewDelegate {
    let code = CodeView()
    var onRun: ((DataStatement) -> Void)?
    weak var model: DataModel?
    private var marked: NSRange?
    @Published fileprivate var formatMessage: String?
    fileprivate var formatSource: UUID?
    fileprivate var formatPage: UUID?
    @Published private(set) var explanation: DataExplainRequest?
    @Published private(set) var checking: UUID?
    @Published private(set) var focused = false
    @Published private(set) var history: History?
    @Published private(set) var preview: DataDialectVisit?
    private(set) var controls = UUID()
    private var draftSource: DataDialectSource?
    private var drafts: [DataDialect: String] = [:]
    private var returning: DataDialectVisit?
    @Published private(set) var suggestion: DataSQLSuggestion? {
        didSet { drawUnderlines() }
    }
    @Published private(set) var completion: DataSQLCompletion?
    private var lookup: UUID?
    private var requested: DataSQLSuggestion.Source?
    private var catalog: DataSQLSuggestion.Catalog?
    private var keyboardWatch: NSKeyValueObservation?

    var textView: NSTextView? {
        code.subviews.compactMap { ($0 as? NSScrollView)?.documentView as? NSTextView }.first
    }

    init() {
        super.init(frame: .zero)
        code.language = .sql
        code.autoresizingMask = [.width, .height]
        addSubview(code)
        if textView?.delegate == nil { textView?.delegate = self }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        keyboardWatch = window?.observe(\.firstResponder, options: [.initial, .new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let active = window != nil && window?.firstResponder === textView
                if focused != active { focused = active }
            }
        }
    }

    private func live(_ source: DataSQLSuggestion.Source) -> Connection? {
        guard available, explanation == nil, checking == nil, let model,
              model.gridID == formatPage, model.structureID == formatSource,
              let textView, window?.firstResponder === textView, textView.isEditable,
              textView.selectedRanges.count == 1, model.sql.utf8.elementsEqual(textView.string.utf8),
              DataSQLSuggestion.Source(model, selection: textView.selectedRange()) == source
        else { return nil }
        return model.explainConnection()
    }

    private func advice(_ source: DataSQLSuggestion.Source, model: DataModel, explicit: Bool = false) -> DataSQLFormatter.Advice? {
        if catalog?.id != source.schema, let schema = model.schema {
            catalog = DataSQLSuggestion.Catalog(schema, id: source.schema, kind: source.database.kind)
        }
        guard let catalog, catalog.id == source.schema else { return nil }
        do {
            return try DataSQLFormatter.advice(
                model.sql, selection: source.selection, kind: source.database.kind, catalog: catalog,
                complete: source.error == nil, explicit: explicit)
        } catch is DataSQLFormatter.Failure {
            // Partial and unsupported statements are expected while typing.
            return nil
        } catch {
            NSLog("Bastion: checking a table name failed (%@)", String(describing: type(of: error)))
            return nil
        }
    }

    func lookUpTable(_ source: DataSQLSuggestion.Source?, explicit: Bool = false) async {
        guard !Task.isCancelled else { return }
        if explicit, requested != source { return }
        let manually = requested != nil && requested == source
        dismissAdvice()
        if manually { requested = source }
        let ticket = UUID()
        lookup = ticket
        defer { if lookup == ticket { lookup = nil } }
        guard let source, let link = live(source), let generation = await link.chatActionGeneration,
              !Task.isCancelled, lookup == ticket, let model, live(source) === link,
              let advice = advice(source, model: model, explicit: manually) else { return }
        if let choices = advice.choices {
            completion = DataSQLCompletion(source: source, link: link, generation: generation,
                                           choices: choices, index: choices.items.startIndex)
        } else if let edit = advice.correction, edit.matches(error: source.error) {
            suggestion = DataSQLSuggestion(source: source, edit: edit, link: link, generation: generation)
        }
    }

    private func dismissAdvice() {
        lookup = nil
        requested = nil
        if suggestion != nil { suggestion = nil }
        if completion != nil { completion = nil }
    }

    func complete(_ menu: DataSQLCompletion, at index: Int) {
        guard completion?.id == menu.id, menu.choices.items.indices.contains(index),
              live(menu.source) === menu.link else { return }
        Task { [weak self] in
            let generation = await menu.link.chatActionGeneration
            guard let self, completion?.id == menu.id else { return }
            completion = nil
            let name = menu.choices.items[index].name
            let range = menu.choices.range
            guard generation == menu.generation, live(menu.source) === menu.link, let textView,
                  textView.string.utf8.count - range.length + name.utf8.count <= Limits.dataSqlMaxBytes else { return }
            insert(name, replacing: range, selection: menu.source.selection, in: textView, action: "Complete SQL Name")
        }
    }

    func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard textView === self.textView, let menu = completion, live(menu.source) === menu.link else { return false }
        let items = menu.choices.items
        switch commandSelector {
        case #selector(NSResponder.moveDown(_:)):
            completion?.index = menu.index + 1 == items.endIndex ? items.startIndex : menu.index + 1
        case #selector(NSResponder.moveUp(_:)):
            completion?.index = menu.index == items.startIndex ? items.endIndex - 1 : menu.index - 1
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)):
            complete(menu, at: menu.index)
        case #selector(NSResponder.cancelOperation(_:)):
            dismissAdvice()
        default: return false
        }
        return true
    }

    func use(_ proposed: DataSQLSuggestion) {
        guard suggestion?.id == proposed.id, live(proposed.source) === proposed.link else { return }
        Task { [weak self] in
            let generation = await proposed.link.chatActionGeneration
            guard let self, suggestion?.id == proposed.id else { return }
            suggestion = nil
            let source = proposed.source
            guard generation == proposed.generation, live(source) === proposed.link, let model,
                  let change = advice(source, model: model)?.correction, change == proposed.edit, let textView,
                  textView.string.utf8.count - change.range.length + change.name.utf8.count <= Limits.dataSqlMaxBytes else { return }
            insert(change.name, replacing: change.range, selection: source.selection, in: textView,
                   action: "Correct \(change.kind.rawValue) Name")
        }
    }

    private func insert(_ name: String, replacing range: NSRange, selection old: NSRange, in textView: NSTextView, action: String) {
        let length = name.utf16.count
        let delta = length - range.length
        let next: NSRange
        if old.length > 0 {
            next = NSRange(location: old.location, length: old.length + delta)
        } else if old.location > NSMaxRange(range) {
            next = NSRange(location: old.location + delta, length: 0)
        } else if old.location >= range.location {
            next = NSRange(location: range.location + length, length: 0)
        } else {
            next = old
        }
        textView.breakUndoCoalescing()
        textView.insertText(name, replacementRange: range)
        textView.breakUndoCoalescing()
        textView.undoManager?.setActionName(action)
        textView.setSelectedRange(next)
        textView.scrollRangeToVisible(next)
    }

    func choose(_ dialect: DataDialect, on source: DataDialectSource, controls: UUID) {
        guard self.controls == controls, let model, !model.busy, DataDialectSource(model) == source,
              checking == nil, explanation == nil else { return }
        let selection: NSRange
        if let preview {
            guard preview.source == source, preview.document == model.exportID,
                  preview.dialect != dialect else { return }
            if dialect == source.active {
                returning = preview
                self.controls = UUID()
                self.preview = nil
                return
            }
            selection = preview.selection
        } else {
            guard dialect != source.active, available, let textView, textView.selectedRanges.count == 1,
                  textView.string.utf8.elementsEqual(model.sql.utf8),
                  formatPage == source.grid, formatSource == source.revision else { return }
            selection = textView.selectedRange()
            dismissAdvice()
            closeHistory()
        }
        if draftSource != source { drafts.removeAll() }
        draftSource = source
        self.controls = UUID()
        preview = DataDialectVisit(source: source, dialect: dialect, selection: selection, document: model.exportID)
    }

    func current(_ visit: DataDialectVisit) -> Bool {
        guard preview?.id == visit.id, let model, !model.busy, model.exportID == visit.document,
              DataDialectSource(model) == visit.source else { return false }
        return true
    }

    func draft(_ visit: DataDialectVisit) -> String {
        guard current(visit) else { return "" }
        return drafts[visit.dialect] ?? visit.dialect.info.sample
    }

    func edit(_ text: String, during visit: DataDialectVisit) {
        guard current(visit) else { return }
        drafts[visit.dialect] = text
    }

    func clearDialects() {
        returning = nil
        drafts.removeAll()
        draftSource = nil
        if preview != nil {
            controls = UUID()
            preview = nil
        }
    }

    func restoreSelection() {
        guard let visit = returning else { return }
        returning = nil
        guard available, let model, let textView, DataDialectSource(model) == visit.source,
              visit.document == model.exportID, textView.string.utf8.elementsEqual(model.sql.utf8),
              NSMaxRange(visit.selection) <= textView.string.utf16.count else { return }
        textView.setSelectedRange(visit.selection)
        _ = code.takeKeyboard()
    }

    func submit() {
        guard preview == nil, explanation == nil, checking == nil, let selection = textView?.selectedRange(),
              let statement = DataStatement(code.text, selection: selection) else { return }
        onRun?(statement)
    }

    func cancelExplanation() {
        checking = nil
        explanation = nil
    }

    private func current(_ request: DataExplainRequest, in model: DataModel) -> Bool {
        guard available, !model.busy, self.model === model, let textView,
              request.revision == model.exportID, request.matches(model),
              textView.selectedRanges.count == 1, textView.isEditable else { return false }
        return request.statement.matches(textView.string, selection: textView.selectedRange())
    }

    func explain() {
        guard checking == nil, explanation == nil, available, let model, !model.busy, let textView,
              model.gridID == formatPage, model.structureID == formatSource, textView.selectedRanges.count == 1,
              textView.isEditable, model.sql.utf8.elementsEqual(textView.string.utf8),
              DataExplainRequest.target(model) != nil else { return }
        let statement: DataStatement
        do {
            statement = try DataSQLFormatter.explain(model.sql, selection: textView.selectedRange())
        } catch {
            notice("Select one complete PostgreSQL read statement to explain.")
            return
        }
        let token = UUID()
        checking = token
        let revision = model.exportID, source = model.structureID, page = model.gridID
        Task { [weak self, weak model] in
            guard let model, self?.checking == token else { return }
            let request = await DataExplainRequest(model, statement: statement)
            guard let self, checking == token else { return }
            checking = nil
            guard model.exportID == revision, model.structureID == source, model.gridID == page,
                  let request, current(request, in: model) else {
                notice(DataExplainRequest.changed.message)
                return
            }
            formatMessage = nil
            explanation = request
        }
    }

    func confirm(_ request: DataExplainRequest) {
        guard checking == nil, explanation?.id == request.id, let model else { return }
        checking = request.id
        Task { [weak self, weak model] in
            let generation = await request.link.chatActionGeneration
            guard let self, checking == request.id, explanation?.id == request.id else { return }
            cancelExplanation()
            guard let model, generation == request.generation, current(request, in: model) else {
                notice(DataExplainRequest.changed.message)
                return
            }
            model.explain(request)
        }
    }

    func format() {
        guard explanation == nil, checking == nil else { return }
        guard available, let model, model.browsing, model.page == .console, !model.busy,
              model.gridID == formatPage, model.structureID == formatSource, let source = model.selected,
              let textView, textView.isEditable, textView.selectedRanges.count == 1,
              model.sql.utf8.elementsEqual(textView.string.utf8) else { return }
        let selection = textView.selectedRange()
        do {
            let edit = try DataSQLFormatter.format(model.sql, selection: selection, kind: source.kind)
            let old = (model.sql as NSString).substring(with: edit.range)
            guard !edit.sql.utf8.elementsEqual(old.utf8) else {
                notice("This statement is already formatted.")
                return
            }
            let previous = history
            textView.breakUndoCoalescing()
            textView.insertText(edit.sql, replacementRange: edit.range)
            textView.breakUndoCoalescing()
            textView.undoManager?.setActionName("Format SQL")
            let inserted = NSRange(location: edit.range.location, length: edit.sql.utf16.count)
            let next = selection.length == 0 ? NSRange(location: NSMaxRange(inserted), length: 0) : inserted
            textView.setSelectedRange(next)
            textView.scrollRangeToVisible(next)
            _ = code.takeKeyboard()
            // Format preserves the panel. Its old buttons cannot act on the replacement text.
            if let previous, previous.owner == ObjectIdentifier(model), previous.selection == selection,
               history == nil || history?.id == previous.id {
                openHistory(model, grid: previous.grid, revision: previous.revision)
            }
        } catch {
            notice((error as? DataSQLFormatter.Failure)?.rawValue ?? "Couldn’t format this statement.")
        }
    }

    private func notice(_ message: String) {
        formatMessage = message
        AccessibilityNotification.Announcement(message).post()
    }

    struct History {
        let id = UUID()
        let owner: ObjectIdentifier
        let grid: UUID
        let revision: UUID
        let draft: String
        let selection: NSRange
        let entries: [DataHistory.Entry]
        var items: [String] { entries.map(\.sql) }
    }

    private func historyEditor(_ source: DataModel, grid: UUID, revision: UUID) -> NSTextView? {
        guard available, model === source, source.page == .console, !source.busy,
              explanation == nil, checking == nil, completion == nil,
              source.currentNavigation(grid: grid, revision: revision), formatPage == grid, formatSource == revision,
              let textView, textView.isEditable, textView.selectedRanges.count == 1,
              source.sql.utf8.elementsEqual(textView.string.utf8) else { return nil }
        return textView
    }

    func openHistory(_ source: DataModel, grid: UUID, revision: UUID) {
        guard let editor = historyEditor(source, grid: grid, revision: revision) else { return }
        dismissAdvice()
        history = History(owner: ObjectIdentifier(source), grid: grid, revision: revision, draft: source.sql,
                          selection: editor.selectedRange(), entries: source.historyEntries)
    }

    func closeHistory() {
        if history != nil { history = nil }
    }

    func recall(_ list: History, at index: Int) {
        // A retained action must not dismiss a newer list or move SQL between editors.
        guard history?.id == list.id else { return }
        closeHistory()
        guard let model, ObjectIdentifier(model) == list.owner,
              let editor = historyEditor(model, grid: list.grid, revision: list.revision),
              editor.selectedRange() == list.selection, model.sql.utf8.elementsEqual(list.draft.utf8) else { return }
        let current = model.historyEntries
        guard current.count == list.entries.count, current.indices.contains(index),
              current[index].run === list.entries[index].run,
              current[index].sql.utf8.elementsEqual(list.entries[index].sql.utf8) else { return }
        recall(current[index].sql)
    }

    /// Keep a draft intact. Selecting the recalled SQL also lets Run send
    /// a past selection containing blank lines exactly as it was.
    func recall(_ statement: String) {
        guard preview == nil, let textView else { return }
        let draft = code.text
        let gap = draft.isEmpty || draft.hasSuffix("\n\n") ? "" : draft.hasSuffix("\n") ? "\n" : "\n\n"
        let end = draft.utf16.count
        textView.insertText(gap + statement, replacementRange: NSRange(location: end, length: 0))
        let inserted = NSRange(location: end + gap.utf16.count, length: statement.utf16.count)
        textView.setSelectedRange(inserted)
        textView.scrollRangeToVisible(inserted)
        _ = code.takeKeyboard()
    }

    private var available: Bool {
        guard preview == nil, let window, !isHiddenOrHasHiddenAncestor, window.attachedSheet == nil,
              (window.contentView as? DockRootView)?.hasSheet != true,
              (window.windowController as? DockWindowController)?.palette.isOpen != true,
              let textView, !textView.hasMarkedText() else { return false }
        return true
    }

    private func stopFocusedQuery() -> Bool {
        guard available, let textView, window?.firstResponder === textView, let model,
              let run = model.consoleRun else { return false }
        model.stopConsole(run.id)
        return true
    }

    // Plain Escape reaches the responder chain after the editor's Find and Go to Line bars.
    override func cancelOperation(_ sender: Any?) {
        if explanation != nil || checking != nil { cancelExplanation(); return }
        if completion != nil || suggestion != nil, available, window?.firstResponder === textView { dismissAdvice(); return }
        if !stopFocusedQuery() {
            _ = nextResponder?.tryToPerform(#selector(NSResponder.cancelOperation(_:)), with: sender)
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown, event.window == nil || event.window === window,
              let textView, window?.firstResponder === textView, available else {
            return super.performKeyEquivalent(with: event)
        }
        if PairOverlayKeys.isEscape(event), !event.isARepeat, explanation != nil || checking != nil {
            cancelExplanation()
            return true
        }
        if PairOverlayKeys.isEscape(event), !event.isARepeat, code.handleKey(event) || stopFocusedQuery() {
            return true
        }
        if PairOverlayKeys.isEscape(event), !event.isARepeat, completion != nil || suggestion != nil || lookup != nil || requested != nil {
            dismissAdvice()
            return true
        }
        let modifiers = event.modifierFlags.intersection([.command, .shift, .control, .option])
        if modifiers == .control, event.charactersIgnoringModifiers == " ", let model,
           let source = DataSQLSuggestion.Source(model, selection: textView.selectedRange()), live(source) != nil {
            if !event.isARepeat {
                requested = source
                Task { [weak self] in await self?.lookUpTable(source, explicit: true) }
            }
            return true
        }
        if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "e",
           model?.selected?.kind == .postgres {
            if !event.isARepeat { explain() }
            return true
        }
        if modifiers == [.shift, .option], event.charactersIgnoringModifiers?.lowercased() == "f" {
            if !event.isARepeat { format() }
            return true
        }
        guard modifiers == .command, event.keyCode == 36 || event.keyCode == 76 else {
            return super.performKeyEquivalent(with: event)
        }
        if !event.isARepeat { submit() }
        return true
    }

    func canRepeat(_ stopped: DataConsoleRun.Stop) -> Bool {
        guard preview == nil, let model, model.page == .console, !model.busy,
              model.stoppedQuery?.run.id == stopped.run.id, model.stoppedQuery?.status == .requested,
              let statement = stopped.run.statement, let textView,
              model.sql.utf8.elementsEqual(textView.string.utf8) else { return false }
        return statement.matches(model.sql, selection: textView.selectedRange())
    }

    func repeatQuery(_ stopped: DataConsoleRun.Stop) {
        guard available, canRepeat(stopped), let statement = stopped.run.statement else { return }
        onRun?(statement)
    }

    func showError(_ error: BNDataQueryError) {
        guard available, let model, model.page == .console, !model.busy,
              model.console?.error == error, let textView,
              model.sql.utf8.elementsEqual(textView.string.utf8),
              let range = model.consoleStatement?.errorRange(error.position, in: textView.string),
              code.takeKeyboard() else { return }
        textView.setSelectedRange(NSRange(location: range.location, length: 0))
        textView.scrollRangeToVisible(range)
    }

    func mark(_ range: NSRange?) {
        guard marked != range else { return }
        marked = range
        drawUnderlines()
        if let range { textView?.scrollRangeToVisible(range) }
    }

    private func drawUnderlines() {
        guard let textView, let layout = textView.layoutManager else { return }
        let all = NSRange(location: 0, length: textView.string.utf16.count)
        layout.removeTemporaryAttribute(.underlineColor, forCharacterRange: all)
        layout.removeTemporaryAttribute(.underlineStyle, forCharacterRange: all)
        if let range = marked ?? suggestion?.edit.range, NSMaxRange(range) <= all.length {
            let style: NSUnderlineStyle = marked == nil ? [.single, .patternDot] : .thick
            layout.addTemporaryAttributes([
                .underlineStyle: style.rawValue,
                .underlineColor: Theme.Color.del
            ], forCharacterRange: range)
        }
    }
}

private struct DataCode: NSViewRepresentable {
    let editor: DataSQLEditor
    @ObservedObject var model: DataModel

    func makeNSView(context: Context) -> DataSQLEditor { editor }

    func updateNSView(_ view: DataSQLEditor, context: Context) {
        view.model = model
        view.formatPage = model.gridID
        view.formatSource = model.structureID
        view.code.applyColors()
        view.code.text = model.sql
        view.code.onAction = { [weak model, weak view] action in
            guard action == .textChanged, let view, view.preview == nil else { return }
            if view.formatMessage != nil { view.formatMessage = nil }
            model?.sql = view.code.text
        }
        view.onRun = { [weak model, weak view, id = model.selectedID, controls = view.controls,
                        grid = model.gridID, revision = model.structureID] statement in
            guard let model, let view, view.controls == controls, view.preview == nil,
                  model.gridID == grid, model.structureID == revision,
                  model.selectedID == id, model.page == .console, !model.busy,
                  let selection = view.textView?.selectedRange(),
                  statement.matches(model.sql, selection: selection) else { return }
            view.closeHistory()
            model.run(statement.sql, source: statement)
        }
        let position = model.console?.error.position ?? 0
        if position > 0, !model.isRunning, model.sql.utf8.elementsEqual(view.code.text.utf8) {
            view.mark(model.consoleStatement?.errorRange(position, in: model.sql))
        } else {
            view.mark(nil)
        }
    }
}

struct DataConsoleView: View {
    @ObservedObject var model: DataModel
    @StateObject private var editor = DataSQLEditor()
    @State private var sideBySide = false
    @State private var showingPlan = false
    @State private var selection: NSRange?

    private var visibleHistory: DataSQLEditor.History? {
        guard let list = editor.history, list.owner == ObjectIdentifier(model), model.page == .console,
              !model.busy, model.currentNavigation(grid: list.grid, revision: list.revision) else { return nil }
        return list
    }

    private var showingHistory: Bool { visibleHistory != nil }

    private var hasPlanTab: Bool { model.consolePlan != nil || DataExplainRequest.target(model) != nil }

    private var showingEmptyPlan: Bool {
        showingPlan && !showingHistory && !model.busy && model.consolePlan == nil && hasPlanTab
    }

    private var suggestionSource: DataSQLSuggestion.Source? {
        guard editor.preview == nil, !showingHistory, editor.focused, editor.checking == nil, editor.explanation == nil else { return nil }
        return DataSQLSuggestion.Source(model, selection: selection)
    }

    private func correction(_ suggestion: DataSQLSuggestion) -> some View {
        let edit = suggestion.edit
        let explanation = switch edit.kind {
        case .alias: "Did you mean \(edit.name), the alias for \(edit.namespace), instead of \(edit.old)?"
        case .column: "Did you mean \(edit.name) instead of \(edit.old) in \(edit.namespace)?"
        case .table: "\(edit.old) isn’t in the loaded schema. Did you mean \(edit.namespace).\(edit.name)?"
        }
        return HStack {
            Text(verbatim: explanation)
                .foregroundStyle(DataLook.soft)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("Use \(edit.name)") { editor.use(suggestion) }
                .buttonStyle(.bordered)
                .help("Replace only this \(edit.kind.rawValue.lowercased()) name. Escape dismisses the suggestion.")
                .accessibilityIdentifier("data.console.correct")
        }
    }

    private var live: some View {
        VStack(spacing: 0) {
            header
            if let suggestion = editor.suggestion, suggestion.source == suggestionSource, suggestion.source.error == nil {
                correction(suggestion).padding(.horizontal, 16).padding(.bottom, 8)
            }
            if let message = editor.formatMessage {
                Text(message).foregroundStyle(DataLook.soft)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20).padding(.bottom, 8)
                    .accessibilityIdentifier("data.console.format.message")
            }
            DataConsoleLayout(sideBySide: sideBySide) {
                DataCode(editor: editor, model: model)
                    .overlay {
                        if let run = model.consoleRun,
                           let marker = DataConsoleRunningMark(editor, statement: run.statement, document: model.sql) {
                            marker.id(run.id)
                        }
                    }
            } answer: {
                if let review = editor.explanation {
                    DataExplainConfirmation(request: review, editor: editor)
                } else if let menu = editor.completion, menu.source == suggestionSource {
                    DataSQLCompletionMenu(menu: menu, editor: editor).id(menu.id)
                } else {
                    output
                }
            }
        }
        .onAppear { editor.restoreSelection() }
    }

    var body: some View {
        VStack(spacing: 0) {
            if let visit = editor.preview {
                if editor.model === model, editor.current(visit) {
                    DataDialectPreview(editor: editor, visit: visit).id(visit.id)
                }
            } else {
                live
            }
        }
        .font(DataLook.ui())
        .foregroundStyle(DataLook.text)
        .buttonStyle(.plain)
        .onChange(of: ObjectIdentifier(model)) { editor.closeHistory() }
        .onChange(of: DataDialectSource(model)) { editor.clearDialects() }
        .task(id: suggestionSource) { await editor.lookUpTable(suggestionSource) }
        .onAppear { selection = editor.textView?.selectedRange() }
        .onReceive(NotificationCenter.default.publisher(for: NSTextView.didChangeSelectionNotification, object: editor.textView)) { _ in
            selection = editor.textView?.selectedRanges.count == 1 ? editor.textView?.selectedRange() : nil
            if selection != editor.history?.selection { editor.closeHistory() }
        }
        .onChange(of: model.structureID) { showingPlan = false; editor.closeHistory(); editor.formatMessage = nil; editor.cancelExplanation() }
        .onChange(of: model.gridID) { showingPlan = false; editor.closeHistory(); editor.cancelExplanation() }
        .onChange(of: editor.explanation?.id) { _, id in if id != nil { editor.closeHistory() } }
        .onChange(of: model.busy) { _, busy in
            editor.closeHistory()
            editor.formatMessage = nil
            // A new review can start as soon as the model goes idle, before this view catches up.
            if busy && model.busy {
                if editor.preview != nil { editor.clearDialects() }
                editor.cancelExplanation()
            }
        }
        .onChange(of: model.exportID) {
            if let visit = editor.preview, !editor.current(visit) { editor.clearDialects() }
        }
        .onChange(of: model.sql) {
            if let list = editor.history, !model.sql.utf8.elementsEqual(list.draft.utf8) { editor.closeHistory() }
            if editor.explanation?.statement.matchesDocument(model.sql) == false { editor.cancelExplanation() }
        }
        .onChange(of: model.consolePlan?.id) { _, id in
            showingPlan = id != nil
            if id != nil { editor.closeHistory() }
        }
        .onChange(of: model.historyEntries.first?.run?.id) {
            // A fast reply can finish between two renders. Show its result
            // or error even if the empty Plan tab was open during Run.
            if model.consolePlan == nil { showingPlan = false }
        }
        .onDisappear { editor.clearDialects(); editor.closeHistory(); editor.cancelExplanation() }
        .onChange(of: model.stoppedQuery?.run.id) { _, id in if id != nil { editor.closeHistory() } }
    }

    private var explainUnavailable: String? {
        guard !model.busy, editor.checking == nil, editor.explanation == nil,
              DataExplainRequest.target(model) != nil, let selection else {
            return "Open a PostgreSQL connection and select one read statement."
        }
        do {
            _ = try DataSQLFormatter.explain(model.sql, selection: selection)
            return nil
        } catch {
            return "Select one complete PostgreSQL read statement to explain."
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            if let connection = model.selected {
                Text(verbatim: connection.name).font(DataLook.ui(14, .semibold)).layoutPriority(1)
                DataTagMark(tag: connection.tag).fixedSize()
                DataSourceLabel(connection: connection)
            }
            Spacer(minLength: 0)
            Button { sideBySide.toggle() } label: {
                Image(systemName: sideBySide ? "rectangle.split.1x2" : "rectangle.split.2x1")
                    .frame(width: DataLook.row, height: DataLook.row).contentShape(Rectangle())
            }
            .help(sideBySide ? "Stack query above answer" : "Show query and answer side by side when space allows")
            .accessibilityLabel(sideBySide ? "Stacked" : "Side by side")
            .accessibilityIdentifier("data.console.layout")
            if let source = DataDialectSource(model) {
                DataDialectMenu(source: source, selected: source.active) { [controls = editor.controls] dialect in
                    editor.choose(dialect, on: source, controls: controls)
                }
                .disabled(model.busy || editor.checking != nil || editor.explanation != nil)
            } else if model.currentDiscovery {
                Text(verbatim: model.schema?.server ?? "").foregroundStyle(DataLook.mute)
            }
            Button("Format") { [grid = model.gridID, source = model.structureID] in
                if model.gridID == grid && model.structureID == source { editor.format() }
            }
            .fixedSize().disabled(model.busy || editor.explanation != nil || model.sql.isEmpty || model.selected == nil)
            .help("Format the selection or current statement (⇧⌥F)")
            .accessibilityIdentifier("data.console.format")
            if model.selected?.kind == .postgres {
                let unavailable = explainUnavailable
                Button("Explain ⌘E") { [grid = model.gridID, source = model.structureID] in
                    if model.gridID == grid && model.structureID == source { editor.explain() }
                }
                .fixedSize().disabled(unavailable != nil)
                .help(unavailable ?? "Review and run EXPLAIN ANALYZE for the current statement (⌘E)")
                .accessibilityIdentifier("data.console.explain")
            }
            if let run = model.consoleRun {
                Button { model.stopConsole(run.id) } label: {
                    Label("Stop", systemImage: "stop.fill")
                        .foregroundStyle(DataLook.red)
                        .padding(.horizontal, 12).frame(height: 28)
                        .background(DataLook.red.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
                }
                .fixedSize().help("Stop the query (⌘. or Escape in the editor)")
                .accessibilityIdentifier("data.console.stop")
            } else {
                Button { [controls = editor.controls, grid = model.gridID, revision = model.structureID] in
                    guard controls == editor.controls, model.gridID == grid, model.structureID == revision else { return }
                    editor.submit()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "play").font(DataLook.ui(11))
                        Text("Run")
                        Text("⌘↩").font(DataLook.ui(11)).opacity(0.70)
                    }
                    .font(DataLook.ui(12.5, .medium))
                    .foregroundStyle(DataLook.work)
                    .padding(.horizontal, 12).frame(height: 28)
                    .background(DataLook.text, in: RoundedRectangle(cornerRadius: 8))
                }
                .disabled(model.busy || editor.explanation != nil || editor.checking != nil || model.sql.allSatisfy(\.isWhitespace))
                .help("Run the selection or the statement under the cursor (⌘↩)")
                .accessibilityIdentifier("data.console.run")
            }
        }
        .lineLimit(1).padding(.leading, 20).padding(.trailing, 12).frame(height: 52)
    }

    private var outputTabs: some View {
        HStack(spacing: 2) {
            DataSegment(title: "Results", selected: !showingHistory && !(showingPlan && hasPlanTab)) {
                editor.closeHistory()
                showingPlan = false
            }
            if hasPlanTab {
                DataSegment(title: "Plan", selected: showingPlan) {
                    editor.closeHistory()
                    showingPlan = true
                }
                .disabled(model.busy || editor.checking != nil)
                .accessibilityIdentifier("data.console.plan")
            }
            DataSegment(title: "History", selected: showingHistory) { [grid = model.gridID, revision = model.structureID] in
                editor.openHistory(model, grid: grid, revision: revision)
                if showingHistory { showingPlan = false }
            }
            .disabled(model.busy || editor.checking != nil)
        }
        .padding(2).background(DataLook.wash, in: RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder private var outputStatus: some View {
        if let run = model.consoleRun {
            HStack {
                ProgressView().controlSize(.small)
                TimelineView(.periodic(from: .now, by: Limits.commandStepsEvery)) { _ in
                    Text(verbatim: run.runningLabel).monospacedDigit()
                        .accessibilityIdentifier("data.console.running")
                }
            }
        } else if let list = visibleHistory {
            Text("\(list.entries.count) queries")
        } else if !showingEmptyPlan, let result = model.console {
            let summary = Self.summary(result)
            if !summary.isEmpty {
                Text(verbatim: summary).monospacedDigit().textSelection(.enabled)
                    .accessibilityIdentifier("data.console.summary")
            }
        }
    }

    private var emptyPlan: some View {
        let unavailable = explainUnavailable
        return VStack(spacing: 8) {
            Text("No plan yet").font(DataLook.ui(14, .medium))
                .accessibilityIdentifier("data.console.plan.empty")
            Text("Explain runs the selected statement with EXPLAIN ANALYZE. Review it before it runs.")
                .foregroundStyle(DataLook.soft).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button("Explain this statement") { [grid = model.gridID, source = model.structureID,
                                                document = model.exportID, controls = editor.controls, selection] in
                guard showingEmptyPlan, editor.model === model, controls == editor.controls,
                      model.gridID == grid, model.structureID == source, model.exportID == document,
                      let selection, editor.textView?.selectedRange() == selection else { return }
                editor.explain()
            }
            .buttonStyle(.bordered)
            .disabled(unavailable != nil)
            .help(unavailable ?? "Review the current statement before running Explain")
            .accessibilityIdentifier("data.console.plan.explain")
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var output: some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { outputTabs; outputStatus }.fixedSize()
                VStack(alignment: .leading, spacing: 6) {
                    outputTabs
                    outputStatus.fixedSize(horizontal: false, vertical: true)
                }
            }
            .foregroundStyle(DataLook.mute).padding(.horizontal, 16).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            if let list = visibleHistory {
                history(list).id(list.id)
            } else if showingEmptyPlan {
                emptyPlan
            } else if let stopped = model.stoppedQuery {
                DataConsoleStopped(stopped: stopped, editor: editor, sql: model.sql,
                                   hasPrevious: model.console != nil)
            }
            if !showingHistory, !showingEmptyPlan, let result = model.console, !model.isRunning {
                if !result.notice.isEmpty {
                    Text(verbatim: result.notice).foregroundStyle(DataLook.mute)
                        .accessibilityIdentifier("data.console.notice")
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.bottom, 8)
                }
                if result.hasError {
                    error(result.error)
                } else if showingPlan, let plan = model.consolePlan {
                    DataExplainView(plan: plan, result: result).id(plan.id)
                } else if !result.columns.isEmpty {
                    DataResultGrid(result: result)
                    if model.consolePlan == nil { DataAgentBar(model: model, result: result) }
                    else { DataExportBar(model: model, result: result) }
                }
            } else if !showingHistory, !showingEmptyPlan, !model.isRunning, model.stoppedQuery == nil, model.error == nil {
                Text("Nothing has run yet")
                    .foregroundStyle(DataLook.mute)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    static func summary(_ result: BNDataResult) -> String {
        var facts = result.consoleFacts
        if !result.tag.isEmpty { facts.append(result.tag) }
        return facts.joined(separator: "  ·  ")
    }

    @ViewBuilder private func history(_ list: DataSQLEditor.History) -> some View {
        let items = list.entries
        if items.isEmpty {
            Text("No history for this connection").foregroundStyle(DataLook.mute)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(items.indices, id: \.self) { i in
                        let entry = items[i]
                        let details = entry.run.map { historyDetails($0) }
                        Button {
                            editor.recall(list, at: i)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(verbatim: entry.sql).font(DataLook.mono()).lineLimit(2)
                                if let details {
                                    Text(details).font(DataLook.ui(12)).monospacedDigit()
                                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .background(DataLook.wash, in: RoundedRectangle(cornerRadius: 9))
                        }
                        .help("Put it in the editor")
                        .accessibilityLabel(Text(verbatim: entry.sql + (details.map { ", " + String($0.characters) } ?? "")))
                        .accessibilityIdentifier("data.console.history.\(i)")
                    }
                }
                .padding(.horizontal, 8)
            }
        }
    }

    private func historyDetails(_ run: DataHistory.Run) -> AttributedString {
        let when = run.submittedAt.formatted(date: .abbreviated, time: .standard)
        let action = run.explain ? "Explain  ·  " : ""
        var line = AttributedString(when + "  ·  " + action)
        line.foregroundColor = DataLook.mute
        var state = AttributedString(run.outcome.label)
        state.foregroundColor = run.outcome.failed ? DataLook.red : DataLook.soft
        line.append(state)
        return line
    }

    private func error(_ error: BNDataQueryError) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text(verbatim: error.message).font(DataLook.ui(13.5)).foregroundStyle(DataLook.red)
                if !model.busy, model.selected?.kind == .postgres, model.errorSchemaID == model.structureID,
                   let statement = model.consoleStatement,
                   let line = DataConsoleErrorLine(statement, position: error.position, in: model.sql) {
                    line
                }
                if !error.detail.isEmpty { Text(verbatim: error.detail) }
                if !error.hint.isEmpty { Text(verbatim: "Hint  \(error.hint)") }
                if !error.code.isEmpty {
                    let label = model.selected?.kind == .sqlite ? "SQLite" : "SQLSTATE"
                    Text(verbatim: "\(label)  \(error.code)").font(DataLook.mono()).foregroundStyle(DataLook.mute)
                }
                if !model.busy, model.consoleStatement?.errorRange(error.position, in: model.sql) != nil {
                    if let suggestion = editor.suggestion, suggestion.source == suggestionSource, suggestion.source.error != nil {
                        correction(suggestion)
                    }
                    Button("Show in editor") { editor.showError(error) }
                        .buttonStyle(.bordered).accessibilityIdentifier("data.console.showError")
                }
            }
            .foregroundStyle(DataLook.soft).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16).background(DataLook.red.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
            .padding(.horizontal, 16)
        }
    }
}
