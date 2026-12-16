import AppKit
import BastionKit
import Combine
import SwiftUI

/// AppKit selections count UTF-16 units. Postgres counts characters in
/// the submitted SQL, starting at one, even when it came from a selection.
struct DataStatement {
    private let document: String
    private let start: Int
    private let selection: NSRange
    let sql: String
    var range: NSRange { NSRange(location: start, length: sql.utf16.count) }

    // CodeView numbers each LF, including the LF of a CRLF.
    var startLine: Int {
        document.utf16.prefix(start).reduce(1) { $1 == 0x0a ? $0 + 1 : $0 }
    }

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
final class DataSQLEditor: NSView, ObservableObject, NSTextViewDelegate, NSViewToolTipOwner {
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
        didSet {
            code.correctionMarker = nil
            correctionRevision = suggestion == nil ? nil : code.textGeneration
            drawUnderlines()
        }
    }
    @Published private(set) var completion: DataSQLCompletion?
    struct Signature {
        let id = UUID()
        let source: DataSQLSuggestion.Source
        let link: Connection
        let generation: Int
        let value: DataSQLSignature
    }
    @Published private(set) var signature: Signature?
    private var lookup: UUID?
    private var requested: DataSQLSuggestion.Source?
    private var catalog: DataSQLSuggestion.Catalog?
    private var structureDetails: [String: String] = [:]
    @Published private(set) var workbench: UUID?
    private var visibleSchema: DataWorkbenchSchema?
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

    // The dock can hide its AppKit view without dismissing the SwiftUI console.
    fileprivate var profileVisit = UUID()

    fileprivate func retireProfile() {
        profileVisit = UUID()
        Task { @MainActor [weak self] in self?.objectWillChange.send() }
    }

    override func viewDidHide() {
        super.viewDidHide()
        retireProfile()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        retireProfile()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { retireProfile() }
        keyboardWatch = window?.observe(\.firstResponder, options: [.initial, .new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let active = window != nil && window?.firstResponder === textView
                if focused != active { focused = active }
            }
        }
    }

    private func live(_ source: DataSQLSuggestion.Source, requireFocus: Bool = true) -> Connection? {
        guard available, explanation == nil, checking == nil, let model,
              model.gridID == formatPage, model.structureID == formatSource,
              let textView, !requireFocus || window?.firstResponder === textView, textView.isEditable,
              textView.selectedRanges.count == 1, model.sql.utf8.elementsEqual(textView.string.utf8),
              DataSQLSuggestion.Source(model, selection: textView.selectedRange()) == source
        else { return nil }
        return model.explainConnection()
    }

    private func loadedCatalog(_ model: DataModel) -> DataSQLSuggestion.Catalog? {
        if catalog?.id != model.structureID, let schema = model.schema, let kind = model.selected?.kind {
            catalog = DataSQLSuggestion.Catalog(schema, id: model.structureID, kind: kind)
            structureDetails = catalog.map { DataSQLCompletionMenu.structureDetails(model, catalog: $0) } ?? [:]
        }
        return catalog?.id == model.structureID ? catalog : nil
    }

    fileprivate func structureDetail(_ menu: DataSQLCompletion) -> String? {
        guard workbench == nil, catalog?.id == menu.source.schema, live(menu.source) === menu.link,
              let model, model.error == nil, DataWorkbenchSchema.current(model) else { return nil }
        let selected = menu.choices.items[menu.index]
        return structureDetails["\(selected.scope).\(selected.name)"]
    }

    fileprivate func workbenchSchema(_ model: DataModel) -> DataWorkbenchSchema? {
        guard workbench != nil, DataWorkbenchSchema.current(model), let catalog = loadedCatalog(model) else { return nil }
        if visibleSchema?.revision != catalog.id { visibleSchema = DataWorkbenchSchema(model, catalog: catalog) }
        return visibleSchema
    }

    fileprivate func setWorkbench(_ enabled: Bool) {
        guard enabled != (workbench != nil) else { return }
        workbench = enabled ? UUID() : nil
        if enabled, let model { restrictAdvice(model) }
    }

    struct NameTarget {
        let id = UUID()
        let source: DataSQLSuggestion.Source
        let sql: String
        let visit: UUID
        let controls: UUID
        let text: ObjectIdentifier
        let link: Connection
        let generation: Int
    }

    // The filter can have the keyboard while a row is being inspected.
    func nameTarget(_ source: DataSQLSuggestion.Source, table: DataWorkbenchSchema.Table, column: String?) async -> NameTarget? {
        guard let sql = table.insertion(column: column, revision: source.schema),
              let visit = workbench, let textView, history == nil,
              let link = live(source, requireFocus: false) else { return nil }
        let drawn = controls
        guard let generation = await link.chatActionGeneration, !Task.isCancelled, controls == drawn,
              workbench == visit, self.textView === textView, live(source, requireFocus: false) === link else { return nil }
        return NameTarget(source: source, sql: sql, visit: visit, controls: drawn, text: ObjectIdentifier(textView),
                          link: link, generation: generation)
    }

    func insertName(_ target: NameTarget, current: @MainActor () -> Bool) async {
        let source = target.source
        @MainActor func valid() -> Bool {
            guard !Task.isCancelled, current(), target.controls == controls, target.visit == workbench,
                  history == nil, let textView, target.text == ObjectIdentifier(textView),
                  (window?.firstResponder as? NSTextView)?.hasMarkedText() != true,
                  live(source, requireFocus: false) === target.link else { return false }
            return true
        }
        guard valid(), await target.link.chatActionGeneration == target.generation, valid(), let textView,
              let selection = Range(source.selection, in: textView.string),
              textView.string.utf8.count - textView.string[selection].utf8.count + target.sql.utf8.count <= Limits.dataSqlMaxBytes,
              code.takeKeyboard(), valid() else { return }
        dismissAdvice()
        insert(target.sql, replacing: source.selection, selection: source.selection, in: textView, action: "Insert SQL Name")
    }

    // Keep the keyboard and the displayed choices on exactly the same slice.
    private func restrictAdvice(_ model: DataModel) {
        guard workbench != nil else { return }
        guard let schema = workbenchSchema(model) else { dismissAdvice(); return }
        if let suggestion, !schema.allows(suggestion.edit) { self.suggestion = nil }
        guard let menu = completion else { return }
        let items = menu.choices.items
        let filtered = items.filter { schema.allows($0.scope, $0.name) }
        guard filtered.count != items.count else { return }
        guard !filtered.isEmpty else { completion = nil; return }
        let selected = filtered.firstIndex { $0.name == items[menu.index].name && $0.scope == items[menu.index].scope }
        completion = DataSQLCompletion(source: menu.source, link: menu.link, generation: menu.generation,
                                       choices: .init(range: menu.choices.range, items: filtered[...]),
                                       index: selected ?? filtered.startIndex)
    }

    private func advice(_ source: DataSQLSuggestion.Source, model: DataModel, explicit: Bool = false) -> DataSQLFormatter.Advice? {
        guard let catalog = loadedCatalog(model), catalog.id == source.schema else { return nil }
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
        } else if let value = advice.signature, source.error == nil {
            signature = Signature(source: source, link: link, generation: generation, value: value)
        }
        restrictAdvice(model)
    }

    fileprivate func currentSignature(_ source: DataSQLSuggestion.Source?) -> Signature? {
        guard let signature, signature.source == source, live(signature.source) === signature.link else { return nil }
        return signature
    }

    func useExample(_ value: String, from menu: Signature) async {
        let source = menu.source
        guard currentSignature(source)?.id == menu.id, menu.value.examples.contains(value),
              await menu.link.chatActionGeneration == menu.generation, !Task.isCancelled,
              currentSignature(source)?.id == menu.id, let model, let textView,
              advice(source, model: model)?.signature == menu.value,
              textView.string.utf8.count + value.utf8.count <= Limits.dataSqlMaxBytes else { return }
        dismissAdvice()
        insert(value, replacing: source.selection, selection: source.selection, in: textView, action: "Insert SQL Argument")
    }

    private func dismissAdvice() {
        lookup = nil
        requested = nil
        if suggestion != nil { suggestion = nil }
        if completion != nil { completion = nil }
        if signature != nil { signature = nil }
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
        recallCell(list, at: index)
    }

    /// Notebook cells use the same snapshot checks without blocking edits while the list is visible.
    func recallCell(_ list: History, at index: Int) {
        guard history == nil, preview == nil, let model, ObjectIdentifier(model) == list.owner,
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
        textView.breakUndoCoalescing()
        textView.insertText(gap + statement, replacementRange: NSRange(location: end, length: 0))
        textView.breakUndoCoalescing()
        textView.undoManager?.setActionName("Recall SQL")
        let inserted = NSRange(location: end + gap.utf16.count, length: statement.utf16.count)
        textView.setSelectedRange(inserted)
        textView.scrollRangeToVisible(inserted)
        _ = code.takeKeyboard()
    }

    fileprivate var available: Bool {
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
        if completion != nil || suggestion != nil || signature != nil, available, window?.firstResponder === textView {
            dismissAdvice()
            return
        }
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
        if PairOverlayKeys.isEscape(event), !event.isARepeat,
           completion != nil || suggestion != nil || signature != nil || lookup != nil || requested != nil {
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

    private final class CorrectionButton: NSButton {
        override var acceptsFirstResponder: Bool { false }

        override func accessibilityLabel() -> String? {
            guard let suggestion = (target as? DataSQLEditor)?.currentCorrection(self) else { return nil }
            return "Show misspelling. \(suggestion.edit.explanation)"
        }

        override func layout() {
            super.layout()
            removeAllToolTips()
            if let editor = target as? DataSQLEditor, !bounds.isEmpty {
                _ = addToolTip(bounds, owner: editor, userData: nil)
            }
        }
    }

    private func currentCorrection(_ button: NSButton) -> DataSQLSuggestion? {
        guard code.correctionMarker?.view === button, !button.isHiddenOrHasHiddenAncestor,
              !correctionTips.isEmpty, let suggestion, live(suggestion.source) === suggestion.link else { return nil }
        return suggestion
    }

    @objc private func revealCorrection(_ button: NSButton) {
        guard let shown = currentCorrection(button) else { return }
        Task { [weak self, weak button] in
            let generation = await shown.link.chatActionGeneration
            guard let self, let button, generation == shown.generation,
                  currentCorrection(button)?.id == shown.id else { return }
            textView?.scrollRangeToVisible(shown.edit.range)
        }
    }

    private(set) var correctionTips: [NSView.ToolTipTag: NSRect] = [:]
    private var tipWidth: CGFloat?
    private var correctionRevision: Int?

    override func layout() {
        super.layout()
        if suggestion != nil, let textView, textView.bounds.width != tipWidth {
            updateCorrectionTips(textView)
        }
    }

    private func updateCorrectionTips(_ text: NSTextView) {
        defer {
            if correctionTips.isEmpty { code.correctionMarker = nil }
        }
        for tag in correctionTips.keys { text.removeToolTip(tag) }
        correctionTips.removeAll()
        tipWidth = text.bounds.width
        guard let suggestion, marked == nil || marked == suggestion.edit.range,
              let container = text.textContainer, let layout = text.layoutManager,
              NSMaxRange(suggestion.edit.range) <= text.string.utf16.count else { return }

        // Register each line separately. A single rectangle for a wrapped name
        // would also show advice over unrelated parts of the statement.
        let origin = text.textContainerOrigin
        let glyphs = layout.glyphRange(forCharacterRange: suggestion.edit.range, actualCharacterRange: nil)
        layout.enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                                       in: container) { bounds, _ in
            let rect = bounds.offsetBy(dx: origin.x, dy: origin.y)
            guard !rect.isEmpty else { return }
            let tag = text.addToolTip(rect, owner: self, userData: nil)
            self.correctionTips[tag] = rect
        }

        guard !correctionTips.isEmpty, code.correctionMarker == nil, correctionRevision == code.textGeneration else { return }
        let button = CorrectionButton(frame: .zero)
        button.identifier = NSUserInterfaceItemIdentifier("data.console.correctionBulb")
        button.isBordered = false
        button.controlSize = .small
        button.bezelStyle = .inline
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleProportionallyDown
        button.image = NSImage(systemSymbolName: "lightbulb", accessibilityDescription: nil)
        button.contentTintColor = Theme.Color.amber
        button.target = self
        button.action = #selector(revealCorrection(_:))
        code.correctionMarker = (button, suggestion.edit.range.location)
    }

    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint,
              userData: UnsafeMutableRawPointer?) -> String {
        if let button = view as? CorrectionButton, button.bounds.contains(point) {
            return currentCorrection(button)?.edit.explanation ?? ""
        }
        guard view === textView, correctionTips[tag]?.contains(point) == true,
              let suggestion, live(suggestion.source) === suggestion.link else { return "" }
        return suggestion.edit.explanation
    }

    private func drawUnderlines() {
        guard let textView, let layout = textView.layoutManager else { return }
        updateCorrectionTips(textView)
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
    @State var sizes = DataConsoleSplit()
    @StateObject private var editor = DataSQLEditor()
    @State private var sideBySide = false
    @State private var notebook = false
    @State private var cells: UUID?
    @State private var focus = false
    @State private var folded = false

    @State private var submitted: DataHistory.Run?
    @State private var showingPlan = false
    @State private var profile: DataResultProfile.Request?
    @State private var selection: NSRange?

    private var visibleHistory: DataSQLEditor.History? {
        guard let list = editor.history, list.owner == ObjectIdentifier(model), model.page == .console,
              !model.busy, model.currentNavigation(grid: list.grid, revision: list.revision) else { return nil }
        return list
    }

    private var showingHistory: Bool { visibleHistory != nil }

    private var canFold: Bool {
        !model.busy && model.consoleRun == nil && editor.checking == nil
            && editor.explanation == nil && editor.completion == nil
    }

    private var showingCells: Bool {
        notebook && cells != nil && !model.busy && !showingHistory && model.page == .console
            && model.currentNavigation(grid: model.gridID, revision: model.structureID)
    }

    private var hasPlanTab: Bool { model.consolePlan != nil || DataExplainRequest.target(model) != nil }

    private var showingEmptyPlan: Bool {
        showingPlan && !showingHistory && !model.busy && model.consolePlan == nil && hasPlanTab
    }

    private var suggestionSource: DataSQLSuggestion.Source? {
        guard editor.preview == nil, !showingHistory, editor.focused, editor.checking == nil, editor.explanation == nil,
              editor.workbench == nil || DataWorkbenchSchema.current(model) else { return nil }
        return DataSQLSuggestion.Source(model, selection: selection)
    }

    private func correction(_ suggestion: DataSQLSuggestion) -> some View {
        let edit = suggestion.edit
        let explanation = edit.explanation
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
        GeometryReader { box in
            let inspector = DataLook.inspector(box.size.width)
            let center = DataLook.sidebar + inspector
            let rail = editor.workbench != nil && box.size.width >= center + DataLook.sidebar
            let docked = rail && box.size.width >= center + DataLook.sidebar + inspector
            let schema = editor.workbenchSchema(model)
            let menu = completionMenu(schema, docked: docked)
            VStack(spacing: 0) {
                header
                HStack(spacing: 0) {
                    if rail, let visit = editor.workbench {
                        VStack(spacing: 0) {
                            names(schema)
                            if schema != nil {
                                Text("Recent statements").foregroundStyle(DataLook.soft)
                                    .frame(height: DataLook.row)
                                history(snapshot, bench: visit).id(visit)
                                    .disabled(!canFold || showingHistory)
                            }
                        }
                        .frame(width: DataLook.sidebar)
                        .background(DataLook.wash)
                    }
                    VStack(spacing: 0) {
                        if !rail, editor.workbench != nil {
                            DisclosureGroup("Schema") {
                                names(schema).frame(maxHeight: box.size.height / 2)
                            }
                            .accessibilityIdentifier("data.console.workbench.compact")
                            .padding(.horizontal, 12)
                        }
                        panes(menu, docked: docked)
                    }
                    if docked {
                        inspectorContent(menu, available: schema != nil)
                            .frame(width: inspector)
                            .background(DataLook.wash)
                    }
                }
            }
        }
        .onAppear { editor.restoreSelection() }
    }

    private func completionMenu(_ schema: DataWorkbenchSchema?, docked: Bool) -> DataSQLCompletionMenu? {
        guard let menu = editor.completion, menu.source == suggestionSource,
              editor.workbench == nil || schema != nil else { return nil }
        return DataSQLCompletionMenu(menu: menu, editor: editor, workbench: schema, docked: docked,
                                     structureDetail: editor.structureDetail(menu))
    }

    @ViewBuilder private func names(_ schema: DataWorkbenchSchema?) -> some View {
        if let schema, let visit = editor.workbench {
            let source = showingHistory ? nil : DataSQLSuggestion.Source(model, selection: selection)
            DataConsoleWorkbench(schema: schema, editor: editor, source: source) { [grid = model.gridID] in
                editor.model === model && editor.workbench == visit && model.gridID == grid
                    && model.structureID == schema.revision && DataWorkbenchSchema.current(model)
            }
            .id([visit, model.gridID, schema.revision])
        } else {
            Text(model.cut || model.schema?.cut == true ? "The schema is incomplete." : "No verified schema is available.")
                .foregroundStyle(DataLook.mute).padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .accessibilityIdentifier("data.console.workbench.unavailable")
        }
    }

    private func inspectorContent(_ completion: DataSQLCompletionMenu?, available: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("SQL suggestions").foregroundStyle(DataLook.soft).padding(12)
            if let completion {
                completion.detail.id(completion.menu.index).id(completion.menu.id)
            } else if let suggestion = editor.suggestion, suggestion.source == suggestionSource {
                ScrollView { correction(suggestion).padding(12) }
            } else if available, let signature = editor.currentSignature(suggestionSource) {
                ScrollView { argumentHelp(signature).padding(12) }
            } else if available {
                Text("Type a table name after FROM or JOIN, or use a table alias followed by a dot to see its columns.")
                    .foregroundStyle(DataLook.mute).padding(.horizontal, 12)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("data.console.workbench.inspector")
    }

    private func argumentHelp(_ menu: DataSQLEditor.Signature) -> some View {
        DataSQLSignatureView(signature: menu.value) { value in
            Task { await editor.useExample(value, from: menu) }
        }
    }

    private func panes(_ completion: DataSQLCompletionMenu?, docked: Bool) -> some View {
        VStack(spacing: 0) {
            if !docked, let suggestion = editor.suggestion, suggestion.source == suggestionSource, suggestion.source.error == nil {
                correction(suggestion).padding(.horizontal, 16).padding(.bottom, 8)
            } else if !docked, let signature = editor.currentSignature(suggestionSource) {
                argumentHelp(signature).padding(.horizontal, 16).padding(.bottom, 8)
            }
            if let message = editor.formatMessage {
                Text(message).foregroundStyle(DataLook.soft)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20).padding(.bottom, 8)
                    .accessibilityIdentifier("data.console.format.message")
            }
            DataConsoleLayout(sideBySide: sideBySide && !focus && editor.workbench == nil, notebook: notebook,
                              folded: focus && folded && canFold, sizes: $sizes) {
                DataCode(editor: editor, model: model)
                    .overlay {
                        if let run = model.consoleRun {
                            if let statement = run.statement, statement.matchesDocument(model.sql) {
                                DataConsoleStatementMark(editor: editor, line: statement.startLine, running: true).id(run.id)
                            }
                        } else if !model.busy, model.page == .console, editor.explanation == nil, editor.checking == nil,
                                  let selection, !model.sql.isEmpty {
                            DataConsoleIdleMark(editor: editor, document: model.sql, selection: selection)
                                .offset(x: editor.suggestion == nil ? 0 : -Theme.Code.gutterPaddingRight / 4)
                                .id(selection).id(model.exportID)
                        }
                    }
            } answer: {
                if let review = editor.explanation {
                    DataExplainConfirmation(request: review, editor: editor)
                } else if let completion {
                    completion.id(completion.menu.id)
                } else {
                    output(docked: docked)
                }
            }
            if focus { focusBar }
        }
    }

    private var content: some View {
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
        .onChange(of: ObjectIdentifier(model)) { submitted = nil; cells = nil; folded = false; editor.closeHistory() }
        .onChange(of: DataDialectSource(model)) { editor.clearDialects() }
        .task(id: suggestionSource) { await editor.lookUpTable(suggestionSource) }
        .onAppear { selection = editor.textView?.selectedRange() }
        .onReceive(NotificationCenter.default.publisher(for: NSTextView.didChangeSelectionNotification, object: editor.textView)) { _ in
            selection = editor.textView?.selectedRanges.count == 1 ? editor.textView?.selectedRange() : nil
            if selection != editor.history?.selection { editor.closeHistory() }
        }
    }

    var body: some View {
        content
        .onChange(of: model.structureID) { cells = nil; folded = false; showingPlan = false; editor.closeHistory(); editor.formatMessage = nil; editor.cancelExplanation() }
        .onChange(of: model.gridID) { cells = nil; folded = false; showingPlan = false; editor.closeHistory(); editor.cancelExplanation() }
        .onChange(of: editor.explanation?.id) { _, id in if id != nil { editor.closeHistory() } }
        .onChange(of: model.busy) { _, busy in
            editor.closeHistory()
            editor.formatMessage = nil
            // A new review can start as soon as the model goes idle, before this view catches up.
            if busy && model.busy {
                cells = nil
                if editor.preview != nil { editor.clearDialects() }
                editor.cancelExplanation()
            }
        }
        .onChange(of: profileSource) { _, source in
            profile = nil
            if source == nil { editor.retireProfile() }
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
            if id != nil { cells = nil; folded = false; editor.closeHistory() }
        }
        // A fast reply can finish between renders. Only this editor's run
        // controls the selected tab, even though connections share history.
        .onReceive(model.$consoleRun) { run in
            if let run {
                submitted = run.history
                cells = nil
                folded = false
                showingPlan = false
            } else if let receipt = submitted {
                submitted = nil
                guard notebook, !receipt.explain, case .completed = receipt.outcome,
                      model.consolePlan == nil, model.historyEntries.contains(where: { $0.run === receipt })
                else { return }
                cells = UUID()
            }
        }
        .onDisappear {
            profile = nil
            submitted = nil
            cells = nil
            editor.clearDialects()
            editor.closeHistory()
            editor.cancelExplanation()
        }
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

    private var focusBar: some View {
        let hidden = folded && canFold
        let title = hidden ? "Show answer" : "Hide answer"
        return HStack {
            Button {
                if canFold { folded.toggle() }
            } label: {
                Label(title, systemImage: hidden ? "chevron.up" : "chevron.down")
            }
            .fixedSize()
            .disabled(!canFold)
            .accessibilityLabel(Text(title))
            .accessibilityIdentifier("data.console.focus.answer")
            Spacer(minLength: 0)
            if hidden, !showingHistory, !showingEmptyPlan, let result = model.console {
                Text(verbatim: result.hasError ? "Query error" : Self.summary(result))
                    .monospacedDigit().foregroundStyle(result.hasError ? DataLook.red : DataLook.mute)
                    .accessibilityIdentifier("data.console.focus.summary")
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 16)
        .frame(height: DataLook.row)
        .background(DataLook.wash)
        .onReceive(NotificationCenter.default.publisher(for: NSText.didChangeNotification, object: editor.textView)) { note in
            guard let text = note.object as? NSTextView, text === editor.textView,
                  text.window?.firstResponder === text, !model.busy,
                  editor.explanation == nil, editor.checking == nil else { return }
            folded = true
        }
        .onReceive(model.$console.dropFirst()) { if $0 != nil { folded = false } }
        .onReceive(model.$error.dropFirst()) { if $0 != nil { folded = false } }
    }

    private var layoutButtons: some View {
        HStack(spacing: 0) {
            Button {
                editor.setWorkbench(editor.workbench == nil)
                notebook = false
                focus = false
                cells = nil
            } label: {
                Image(systemName: "rectangle.split.3x1")
                    .foregroundStyle(editor.workbench != nil ? DataLook.green : DataLook.text)
                    .frame(width: DataLook.row, height: DataLook.row).contentShape(Rectangle())
            }
            .help(editor.workbench == nil ? "Workbench: browse names and recent statements" : "Leave Workbench")
            .accessibilityLabel("Workbench")
            .accessibilityAddTraits(editor.workbench != nil ? .isSelected : [])
            .accessibilityIdentifier("data.console.workbench")
            Button {
                editor.setWorkbench(false)
                focus.toggle()
                notebook = false
                cells = nil
                folded = focus && model.console == nil && model.error == nil && model.stoppedQuery == nil
                    && !showingPlan && !showingHistory && canFold
            } label: {
                Image(systemName: "viewfinder")
                    .foregroundStyle(focus ? DataLook.green : DataLook.text)
                    .frame(width: DataLook.row, height: DataLook.row).contentShape(Rectangle())
            }
            .help(focus ? "Leave Focus" : "Focus: fold the answer while typing")
            .accessibilityLabel("Focus")
            .accessibilityAddTraits(focus ? .isSelected : [])
            .accessibilityIdentifier("data.console.focus")
            Button {
                editor.setWorkbench(false)
                focus = false
                notebook.toggle()
                editor.closeHistory()
                cells = notebook ? UUID() : nil
                showingPlan = false
            } label: {
                Image(systemName: "book.closed")
                    .foregroundStyle(notebook ? DataLook.green : DataLook.text)
                    .frame(width: DataLook.row, height: DataLook.row).contentShape(Rectangle())
            }
            .help(notebook ? "Leave Notebook" : "Notebook: show earlier queries above the editor")
            .accessibilityLabel("Notebook")
            .accessibilityAddTraits(notebook ? .isSelected : [])
            .accessibilityIdentifier("data.console.notebook")
            .disabled(model.busy || editor.checking != nil || editor.explanation != nil)
            Button {
                editor.setWorkbench(false)
                focus = false
                notebook = false
                cells = nil
                sideBySide.toggle()
            } label: {
                Image(systemName: sideBySide ? "rectangle.split.1x2" : "rectangle.split.2x1")
                    .frame(width: DataLook.row, height: DataLook.row).contentShape(Rectangle())
            }
            .help(sideBySide ? "Stack query above answer" : "Show query and answer side by side when space allows")
            .accessibilityLabel(sideBySide ? "Stacked" : "Side by side")
            .accessibilityIdentifier("data.console.layout")
        }
    }

    @ViewBuilder private var connectionTitle: some View {
        if let connection = model.selected {
            Text(verbatim: connection.name).font(DataLook.ui(14, .semibold)).layoutPriority(1)
            DataTagMark(tag: connection.tag).fixedSize()
            DataSourceLabel(connection: connection)
        }
    }

    private var header: some View {
        let actions = queryActions
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                connectionTitle
                Spacer(minLength: 0)
                layoutButtons
                actions
            }
            VStack(spacing: 0) {
                HStack(spacing: 10) { connectionTitle; Spacer(minLength: 0); layoutButtons }
                HStack(spacing: 10) { Spacer(minLength: 0); actions }
            }
            .padding(.vertical, 8)
        }
        .lineLimit(1).padding(.leading, 20).padding(.trailing, 12).frame(minHeight: 52)
    }

    private var queryActions: some View {
        HStack(spacing: 10) {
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
                .fixedSize()
                .disabled(model.busy || editor.explanation != nil || editor.checking != nil || model.sql.allSatisfy(\.isWhitespace))
                .help("Run the selection or the statement under the cursor (⌘↩)")
                .accessibilityIdentifier("data.console.run")
            }
        }
    }

    private var outputTabs: some View {
        HStack(spacing: 2) {
            DataSegment(title: "Results", selected: !showingHistory && !showingCells && !(showingPlan && hasPlanTab)) {
                cells = nil
                editor.closeHistory()
                showingPlan = false
            }
            if hasPlanTab {
                DataSegment(title: "Plan", selected: showingPlan) {
                    cells = nil
                    editor.closeHistory()
                    showingPlan = true
                }
                .disabled(model.busy || editor.checking != nil)
                .accessibilityIdentifier("data.console.plan")
            }
            DataSegment(title: notebook ? "Cells" : "History", selected: showingHistory || showingCells) {
                [grid = model.gridID, revision = model.structureID] in
                if notebook {
                    guard model.currentNavigation(grid: grid, revision: revision), !model.busy else { return }
                    showingPlan = false
                    cells = UUID()
                } else {
                    editor.openHistory(model, grid: grid, revision: revision)
                    if showingHistory { showingPlan = false }
                }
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
        } else if showingCells {
            Text("Only the latest result is kept")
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

    private var snapshot: DataSQLEditor.History {
        DataSQLEditor.History(owner: ObjectIdentifier(model), grid: model.gridID, revision: model.structureID,
                             draft: model.sql, selection: selection ?? NSRange(location: NSNotFound, length: 0),
                             entries: model.historyEntries)
    }

    private var profileSource: DataResultProfile.Source? {
        guard !showingCells, !showingHistory, !showingEmptyPlan, !(focus && folded && canFold),
              editor.preview == nil, editor.explanation == nil, editor.completion == nil, editor.checking == nil else { return nil }
        return DataResultProfile.Source(model, visit: editor.profileVisit)
    }

    private func inspect(_ source: DataResultProfile.Source) -> (Int?) -> Void {
        { index in
            guard source == profileSource, editor.model === model, editor.available else { return }
            profile = index.map { DataResultProfile.Request(source: source, column: $0) }
        }
    }

    private func output(docked: Bool) -> some View {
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
            if let cells, showingCells {
                history(snapshot, visit: cells).id(cells)
            } else if let list = visibleHistory {
                history(list).id(list.id)
            } else if showingEmptyPlan {
                emptyPlan
            } else if let stopped = model.stoppedQuery {
                DataConsoleStopped(stopped: stopped, editor: editor, sql: model.sql,
                                   hasPrevious: model.console != nil)
            }
            if !showingCells, !showingHistory, !showingEmptyPlan, let result = model.console, !model.isRunning {
                if !result.notice.isEmpty {
                    Text(verbatim: result.notice).foregroundStyle(DataLook.mute)
                        .accessibilityIdentifier("data.console.notice")
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.bottom, 8)
                }
                if result.hasError {
                    error(result.error, docked: docked)
                } else if showingPlan, let plan = model.consolePlan {
                    DataExplainView(plan: plan, result: result).id(plan.id)
                } else if !result.columns.isEmpty {
                    let source = profileSource
                    if let profile, profile.source == source {
                        DataResultProfileBar(model: model, request: profile) {
                            self.profile?.id == profile.id && profile.source == profileSource && editor.model === model && editor.available
                        } close: {
                            if self.profile?.id == profile.id { self.profile = nil }
                        }
                        .id(profile.id)
                    }
                    DataResultGrid(result: result, imageRevision: model.consolePlan == nil ? model.exportID : nil,
                                   inspect: source.map(inspect))
                        .id(model.structureID)
                    if model.consolePlan == nil { DataAgentBar(model: model, result: result) }
                    else { DataExportBar(model: model, result: result) }
                }
            } else if !showingCells, !showingHistory, !showingEmptyPlan, !model.isRunning, model.stoppedQuery == nil, model.error == nil {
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

    @ViewBuilder private func history(_ list: DataSQLEditor.History, visit: UUID? = nil, bench: UUID? = nil) -> some View {
        let items = list.entries
        if items.isEmpty {
            Text("No history for this connection").foregroundStyle(DataLook.mute)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(items.indices, id: \.self) { offset in
                        let i = visit == nil ? offset : items.count - 1 - offset
                        let entry = items[i]
                        let sql = bench == nil ? entry.sql : ToolCallText.safe(entry.sql)
                        let details = entry.run.map { historyDetails($0) }
                        Button {
                            if let bench {
                                guard editor.workbench == bench, editor.model === model, DataWorkbenchSchema.current(model),
                                      sql == entry.sql else { return }
                                editor.recallCell(list, at: i)
                            } else if let visit {
                                guard visit == cells, showingCells, editor.model === model else { return }
                                editor.recallCell(list, at: i)
                            } else {
                                editor.recall(list, at: i)
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(verbatim: sql).font(DataLook.mono()).lineLimit(visit == nil ? 2 : nil)
                                    .multilineTextAlignment(.leading)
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
                        .disabled(bench != nil && sql != entry.sql)
                        .accessibilityLabel(Text(verbatim: sql + (details.map { ", " + String($0.characters) } ?? "")))
                        .accessibilityIdentifier(bench != nil ? "data.console.workbench.history.\(i)"
                            : visit == nil ? "data.console.history.\(i)" : "data.console.cell.\(i)")
                    }
                }
                .padding(.horizontal, 8)
            }
            .defaultScrollAnchor(visit == nil ? .top : .bottom)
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

    private func error(_ error: BNDataQueryError, docked: Bool) -> some View {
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
                    if !docked, let suggestion = editor.suggestion, suggestion.source == suggestionSource, suggestion.source.error != nil {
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
