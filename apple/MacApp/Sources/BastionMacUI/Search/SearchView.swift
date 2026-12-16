import AppKit
import BastionKit

// Card A923. The Search tab as the web draws it (`SearchPanel`,
// testing-ui/app/variants/v11-graphite-dock.tsx 1098 to 1162): the field,
// the line of the counts, then each file with its lines, the matches on a
// light wash. Every value is in `Theme.Search`.

/// What the Search tab shows (`SearchController.render`).
struct SearchViewModel: Equatable {
    /// In place of the field and the list, as the web's `Quiet`: why there
    /// is nothing to search. `nil`: the field.
    var quiet: String?
    /// Under the field: the counts, "Nothing found.", "Type two letters or more.", the error of the last
    /// search, or nothing.
    var status = ""
    var resultTicket = 0
    var files: [BNSearchFile] = []
    /// The lines that match beyond those shown: the note under the list.
    var more = 0
}

/// The identifiers of the views of the tab.
public enum SearchID {
    public static let field = "search.field"
    public static let clear = "search.clear"
    public static let status = "search.status"
    public static let list = "search.list"
    public static let quiet = "search.quiet"
}

/// The field of the tab: it says when it takes the keyboard and when it
/// gives it back, for the ring.
@MainActor
final class SearchField: NSTextField {
    var onFocus: (@MainActor () -> Void)?

    override func becomeFirstResponder() -> Bool {
        let took = super.becomeFirstResponder()
        if took {
            onFocus?()
            // The field editor may take its place only once this returns: look again then.
            Task { @MainActor [weak self] in self?.onFocus?() }
        }
        return took
    }

    override func textDidEndEditing(_ notification: Notification) {
        super.textDidEndEditing(notification)
        // Return ends the editing and the field takes the keyboard again: look once that is done.
        Task { @MainActor [weak self] in self?.onFocus?() }
    }

    /// True while the keyboard types into this field.
    var hasKeyboard: Bool {
        guard let editor = window?.firstResponder as? NSTextView, editor.isFieldEditor else { return false }
        return editor.delegate === self
    }
}

/// The tab: the field and the line under it, and the list in a scroll view.
/// It draws nothing behind itself: it sits on the ground of its group.
@MainActor
final class SearchView: NSView, NSTextFieldDelegate {
    /// The owner typed: the whole new text, once for each change.
    var onQuery: (@MainActor (String) -> Void)?
    /// A click on a line: its file and its number.
    var onOpen: (@MainActor (_ path: String, _ line: Int) -> Void)? {
        get { list.onOpen }
        set { list.onOpen = newValue }
    }

    let field = SearchField()
    let list = SearchListView()
    private let box = FlippedView()
    private let ring = FlippedView()
    private let glyph = ReviewGlyphView()
    private let clear = NSButton()
    private let status = shellLabel("", font: Theme.Font.ui(Theme.Search.statusSize), color: Theme.Review.mute)
    private let quiet = shellLabel("", font: Theme.Font.ui(Theme.Review.quietTitleSize), color: Theme.Color.soft)
    private let scroll = NSScrollView()
    private(set) var model = SearchViewModel()

    init() {
        super.init(frame: .zero)
        ring.wantsLayer = true
        ring.layer?.borderWidth = Theme.Search.ringWidth
        ring.isHidden = true
        addSubview(ring)
        box.wantsLayer = true
        addSubview(box)
        glyph.glyph = .search
        glyph.size = Theme.Review.filterIcon
        glyph.stroke = Theme.Review.iconStroke
        box.addSubview(glyph)

        field.identifier = NSUserInterfaceItemIdentifier(SearchID.field)
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.isEditable = true
        field.isSelectable = true
        field.focusRingType = .none
        field.cell?.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.lineBreakMode = .byClipping
        field.setAccessibilityLabel("Search in all files")
        field.delegate = self
        field.onFocus = { [weak self] in self?.showRing() }
        box.addSubview(field)

        clear.identifier = NSUserInterfaceItemIdentifier(SearchID.clear)
        clear.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: nil)
        clear.symbolConfiguration = .init(pointSize: Theme.Review.filterIcon, weight: .regular)
        clear.isBordered = false
        clear.imagePosition = .imageOnly
        clear.toolTip = "Clear search (Esc)"
        clear.setAccessibilityLabel("Clear search")
        clear.target = self
        clear.action = #selector(clearSearch)
        clear.isHidden = true
        box.addSubview(clear)

        status.identifier = NSUserInterfaceItemIdentifier(SearchID.status)
        addSubview(status)

        scroll.identifier = NSUserInterfaceItemIdentifier(SearchID.list)
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.automaticallyAdjustsContentInsets = false
        scroll.documentView = list
        addSubview(scroll)

        quiet.identifier = NSUserInterfaceItemIdentifier(SearchID.quiet)
        quietLabel(quiet, detail: false)
        quiet.isHidden = true
        addSubview(quiet)
        NotificationCenter.default.addObserver(self, selector: #selector(applyColors), name: AppearanceSettings.layoutDidChange, object: nil)
        applyColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    /// The text of the field.
    var query: String { field.stringValue }

    /// Puts `text` in the field, as another workspace's query. Sends nothing.
    func setQuery(_ text: String) {
        guard text != field.stringValue else { return }
        if let editor = field.currentEditor() {
            editor.string = text
        } else {
            field.stringValue = text
        }
        updateClearButton()
    }

    private func updateClearButton() {
        clear.isHidden = query.isEmpty
        needsLayout = true
    }

    @objc private func clearSearch() {
        guard model.quiet == nil, !query.isEmpty else { return }
        setQuery("")
        onQuery?("")
        takeKeyboard()
    }

    /// Shows `model`. A new list starts at its top.
    func apply(_ next: SearchViewModel) {
        guard next != model else { return }
        let newList = next.resultTicket != model.resultTicket || next.files != model.files
        model = next
        status.stringValue = next.status
        quiet.stringValue = next.quiet ?? ""
        let searching = next.quiet == nil
        for view in [box, status, scroll] as [NSView] { view.isHidden = !searching }
        quiet.isHidden = searching
        if !searching, field.hasKeyboard { window?.makeFirstResponder(nil) }
        list.show(files: next.files, more: next.more, reset: newList)
        if newList {
            scroll.contentView.scroll(to: .zero)
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        showRing()
        needsLayout = true
    }

    /// Gives the keyboard to the field, its text selected (as a field that
    /// takes the keyboard selects it). False when the tab shows no field or
    /// is not in a window.
    @discardableResult
    func takeKeyboard() -> Bool {
        guard let window, model.quiet == nil, window.makeFirstResponder(field) else { return false }
        field.currentEditor()?.selectAll(nil)
        showRing()
        return true
    }

    /// Repaint the current results in place so changing layout keeps the editor, folds and selection.
    @objc func applyColors() {
        let notion = AppearanceSettings.current.layout == .notion
        let secondary = notion ? Theme.Color.soft : Theme.Review.mute
        let font = Theme.Font.ui(notion ? NotionMetrics.rowFont : Theme.Search.fieldTextSize)
        box.layer?.cornerRadius = notion ? CGFloat(ShapeSpec.of(.notion).buttonRadius) : Theme.Review.filterRadius
        box.layer?.backgroundColor = (notion ? Theme.Color.hoverWash : Theme.Color.raised).cgColor
        ring.layer?.borderColor = (notion ? Theme.Color.blue : Theme.Search.ring).cgColor
        glyph.color = secondary
        clear.contentTintColor = secondary
        field.font = font
        field.textColor = Theme.Color.text
        field.placeholderAttributedString = NSAttributedString(
            string: "Search in all files", attributes: [.font: font, .foregroundColor: notion ? Theme.Color.mute : Theme.Review.mute])
        status.font = Theme.Font.ui(notion ? NotionMetrics.smallFont : Theme.Search.statusSize)
        status.textColor = secondary
        quiet.textColor = Theme.Color.soft
        list.notion = notion
        list.needsDisplay = true
        // Another theme can stand the field elsewhere under the tab bar.
        needsLayout = true
    }

    private func showRing() {
        ring.isHidden = !field.hasKeyboard
    }

    // MARK: Layout

    /// The field stands as far under the tab bar as the filter of Files.
    private var top: CGFloat {
        min(max(Theme.style.tabBlock, Theme.Review.filterBottom), bounds.height)
    }

    override func layout() {
        super.layout()
        let review = Theme.Review.self
        let look = Theme.Search.self
        let width = bounds.width
        box.frame = NSRect(x: review.filterInset, y: top, width: max(0, width - 2 * review.filterInset), height: review.filterHeight)
        ring.frame = box.frame.insetBy(dx: -look.ringWidth, dy: -look.ringWidth)
        ring.layer?.cornerRadius = (box.layer?.cornerRadius ?? review.filterRadius) + look.ringWidth
        glyph.frame = NSRect(x: review.filterPaddingX, y: (review.filterHeight - review.filterIcon) / 2, width: review.filterIcon, height: review.filterIcon)
        let fieldX = review.filterPaddingX + review.filterIcon + review.filterGap
        let fieldHeight = fittedSize(field).height
        clear.frame = NSRect(x: max(0, box.bounds.width - review.filterHeight), y: 0, width: review.filterHeight, height: review.filterHeight)
        let fieldRight = clear.isHidden ? box.bounds.width - review.filterPaddingX : clear.frame.minX
        field.frame = NSRect(
            x: fieldX, y: ((review.filterHeight - fieldHeight) / 2).rounded(), width: max(0, fieldRight - fieldX),
            height: fieldHeight)
        let statusX = review.filterInset + look.statusInset
        let statusHeight = fittedSize(status).height
        status.frame = NSRect(
            x: statusX, y: box.frame.maxY + look.statusTop + ((look.statusLineHeight - statusHeight) / 2).rounded(),
            width: max(0, width - 2 * statusX), height: statusHeight)
        let listTop = box.frame.maxY + look.statusTop + look.statusLineHeight + review.filterBottom
        scroll.frame = NSRect(x: look.listInset, y: listTop, width: max(0, width - 2 * look.listInset), height: max(0, bounds.height - listTop))
        list.fit(width: scroll.contentSize.width)
        placeQuiet(title: quiet, in: NSRect(x: 0, y: top, width: width, height: max(0, bounds.height - top)))
    }

    // MARK: NSTextFieldDelegate

    func controlTextDidChange(_ obj: Notification) {
        updateClearButton()
        onQuery?(field.stringValue)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard control === field, field.hasKeyboard, selector == #selector(NSResponder.cancelOperation(_:)),
            !textView.hasMarkedText(), !query.isEmpty
        else { return false }
        clearSearch()
        return true
    }
}

/// The lines of a search: each file's head, then its lines, and the note of
/// the lines beyond them. One view draws the rows on the screen; a click on
/// a line opens it.
@MainActor
final class SearchListView: NSView {
    /// One row of the list, from the top.
    enum Row: Equatable {
        case file(Int)
        case line(file: Int, line: Int)
        case note
    }

    /// A line as it is drawn: its number, its text without its leading
    /// spaces, and its matches in UTF-16 units of that text.
    struct Shown: Equatable {
        var number: String
        var text: String
        var marks: [NSRange]
    }

    var onOpen: (@MainActor (_ path: String, _ line: Int) -> Void)?
    private(set) var files: [BNSearchFile] = []
    private(set) var shown: [[Shown]] = []
    private(set) var more = 0
    /// Each row and its place: its top and its height.
    private(set) var rows: [(row: Row, y: CGFloat, height: CGFloat)] = []
    private(set) var folded = Set<Int>()
    private(set) var opened: Row?
    fileprivate var notion = false
    private var accessibleRows: [SearchRowElement]?
    private var layoutNumber = 0
    private var hovered: Int?
    private var pressed: Int?
    private var width: CGFloat = 0

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.list)
        setAccessibilityLabel("Search results")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func show(files: [BNSearchFile], more: Int, reset: Bool = false) {
        guard reset || files != self.files || more != self.more else { return }
        opened = nil
        folded.removeAll()
        self.files = files
        self.more = more
        shown = files.map { $0.lines.map(Self.shown) }
        hovered = nil
        pressed = nil
        place()
    }

    /// The width of the scroll view's room: the rows are as wide.
    func fit(width: CGFloat) {
        guard width != self.width else { return }
        self.width = width
        place()
    }

    /// The rows from the top: the first file `firstFileTop` down, the next
    /// ones `fileTop` under the one before, the note `noteTop` under the
    /// last line, and `listBottom` under all.
    private func place() {
        let look = Theme.Search.self
        accessibleRows = nil
        layoutNumber += 1
        rows = []
        var y: CGFloat = 0
        for (index, file) in files.enumerated() {
            y += index == 0 ? look.firstFileTop : look.fileTop
            rows.append((.file(index), y, look.fileHeight))
            y += look.fileHeight
            if folded.contains(index) { continue }
            for line in file.lines.indices {
                rows.append((.line(file: index, line: line), y, look.lineHeight))
                y += look.lineHeight
            }
        }
        if more > 0 {
            let height = ceil(noteText.boundingRect(with: NSSize(width: max(1, width - 2 * look.notePaddingX), height: 10_000), options: .usesLineFragmentOrigin).height)
            rows.append((.note, y + look.noteTop, height))
            y += look.noteTop + height
        }
        if !rows.isEmpty { y += look.listBottom }
        setFrameSize(NSSize(width: width, height: y))
        updateTrackingAreas()
        needsDisplay = true
        NSAccessibility.post(element: self, notification: .layoutChanged)
    }

    // The list paints its own rows. Give VoiceOver an equivalent button
    // for every file and visible line, only when it asks for the children.
    override func accessibilityChildren() -> [Any]? {
        if let accessibleRows { return accessibleRows }
        let children = rows.enumerated().map { index, item in
            let element = SearchRowElement { [weak self, layoutNumber] in
                guard let self, self.layoutNumber == layoutNumber, self.rows[index].row != .note else { return false }
                self.open(row: index)
                return true
            }
            element.setAccessibilityParent(self)
            element.setAccessibilityFrameInParentSpace(NSRect(x: 0, y: item.y, width: width, height: item.height))
            if item.row == .note {
                element.setAccessibilityRole(.staticText)
                element.setAccessibilityLabel(noteText.string)
                return element
            }
            element.setAccessibilityRole(.button)
            if case .file(let file) = item.row {
                let count = files[file].lines.count
                let verb = folded.contains(file) ? "Expand" : "Collapse"
                element.setAccessibilityLabel("\(verb) \(files[file].path), \(SearchController.count(count)) \(count == 1 ? "line" : "lines")")
                element.setAccessibilityExpanded(!folded.contains(file))
            } else if case .line(let file, let line) = item.row {
                let value = shown[file][line]
                element.setAccessibilityLabel("Line \(value.number), \(value.text)")
                element.setAccessibilitySelected(opened == item.row)
            }
            return element
        }
        accessibleRows = children
        return children
    }

    /// "<n> more lines match. Type more to narrow the search."
    private var noteText: NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = Theme.Search.statusLineHeight
        paragraph.maximumLineHeight = Theme.Search.statusLineHeight
        return NSAttributedString(
            string: "\(SearchController.count(more)) more lines match. Type more to narrow the search.",
            attributes: [.font: Theme.Font.ui(Theme.Search.noteSize), .foregroundColor: notion ? Theme.Color.soft : Theme.Review.mute, .paragraphStyle: paragraph])
    }

    /// The text that a line shows and its matches (the web's `MatchText`):
    /// the leading spaces left out, a match that starts in them cut there.
    /// The ranges are bytes of the UTF-8 text (CONTRACTS-9.md 1.1.3): each
    /// goes through the text's `utf8` view to its UTF-16 place, and one that
    /// does not fall on a character boundary is left out.
    nonisolated static func shown(_ line: BNSearchLine) -> Shown {
        let text = line.text
        let utf8 = text.utf8
        func place(_ byte: UInt32) -> Int? {
            guard Int(byte) <= utf8.count else { return nil }
            let index = utf8.index(utf8.startIndex, offsetBy: Int(byte))
            guard index.samePosition(in: text.unicodeScalars) != nil else { return nil }
            return text.utf16.distance(from: text.utf16.startIndex, to: index)
        }
        let start = text.firstIndex { !$0.isWhitespace } ?? text.endIndex
        let indent = text.utf16.distance(from: text.utf16.startIndex, to: start)
        // A tab of the code is drawn as one space, as the web's line does.
        let rest = String(text[start...]).replacingOccurrences(of: "\t", with: " ")
        let marks = line.ranges.compactMap { range -> NSRange? in
            guard let from = place(range.start), let to = place(range.end) else { return nil }
            let lower = max(from, indent) - indent
            let upper = to - indent
            return upper > lower ? NSRange(location: lower, length: upper - lower) : nil
        }
        return Shown(number: String(line.line), text: rest, marks: marks)
    }

    /// The width of the numbers of a file: as many widths of "0" as its
    /// last number has figures, never under `numberMinWidth`.
    private func numberWidth(_ file: Int) -> CGFloat {
        let figures = files[file].lines.last.map { String($0.line).count } ?? 1
        let zero = ("0" as NSString).size(withAttributes: [.font: Theme.Font.mono(Theme.Search.numberSize)]).width
        return max(Theme.Search.numberMinWidth, ceil(CGFloat(figures) * zero))
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        for (index, item) in rows.enumerated() {
            let rect = CGRect(x: 0, y: item.y, width: bounds.width, height: item.height)
            guard rect.intersects(dirtyRect) else { continue }
            if opened == item.row || index == hovered {
                (opened == item.row ? Theme.Color.hover : Theme.Color.hoverWash).setFill()
                let radius = notion ? CGFloat(ShapeSpec.of(.notion).buttonRadius) : Theme.Search.lineRadius
                NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            }
            switch item.row {
            case .file(let file): drawFile(file, in: rect)
            case .line(let file, let line): drawLine(file, line, in: rect)
            case .note:
                noteText.draw(
                    with: rect.insetBy(dx: Theme.Search.notePaddingX, dy: 0), options: .usesLineFragmentOrigin)
            }
        }
    }

    private func drawFile(_ file: Int, in rect: CGRect) {
        let look = Theme.Search.self
        let path = files[file].path
        let name = (path as NSString).lastPathComponent
        let folder = (path as NSString).deletingLastPathComponent
        let arrowSize = Theme.Review.chevron
        let arrow = CGRect(x: look.filePaddingX, y: rect.midY - arrowSize / 2, width: arrowSize, height: arrowSize)
        let chevron: ReviewGlyph = folded.contains(file) ? .chevronRight : .chevronDown
        let faint = notion ? Theme.Color.mute : Theme.Review.mute
        let folderFont = Theme.Font.ui(notion ? NotionMetrics.smallFont : look.folderSize)
        let countFont = notion ? NSFont.monospacedDigitSystemFont(ofSize: NotionMetrics.smallFont, weight: .regular) : folderFont
        chevron.draw(in: arrow, size: arrowSize, stroke: Theme.Review.iconStroke, color: faint)
        var x = arrow.maxX + look.fileGap
        let count = NSAttributedString(
            string: SearchController.count(files[file].lines.count),
            attributes: [.font: countFont, .foregroundColor: faint])
        let countWidth = ceil(count.size().width)
        let countX = rect.maxX - look.filePaddingX - countWidth
        guard countX >= x else { return }
        Self.drawText(count, at: countX, middle: rect.midY, width: countWidth)
        let right = countX - look.fileGap
        let glyphSize = Theme.Review.glyph
        if right - x >= glyphSize + look.fileGap + look.numberMinWidth {
            let box = CGRect(x: x, y: rect.midY - glyphSize / 2, width: glyphSize, height: glyphSize)
            ReviewGlyph.file(name).draw(in: box, size: glyphSize, stroke: Theme.Review.glyphStroke, color: notion ? Theme.Color.soft : Theme.Review.mute)
            x = box.maxX + look.fileGap
        }
        let nameFont = notion ? Theme.Font.ui(NotionMetrics.rowFont, .medium) : Theme.Font.ui(look.nameSize)
        let nameWidth = Self.drawText(
            NSAttributedString(string: name, attributes: [.font: nameFont, .foregroundColor: Theme.Color.text]),
            at: x, middle: rect.midY, width: right - x)
        x += nameWidth + look.fileGap
        guard !folder.isEmpty, right - x > 0 else { return }
        Self.drawText(
            NSAttributedString(string: folder, attributes: [.font: folderFont, .foregroundColor: faint]),
            at: x, middle: rect.midY, width: right - x)
    }

    private func drawLine(_ file: Int, _ line: Int, in rect: CGRect) {
        let look = Theme.Search.self
        let item = shown[file][line]
        let numbers = numberWidth(file)
        let number = NSAttributedString(
            string: item.number, attributes: [.font: Theme.Font.mono(look.numberSize), .foregroundColor: notion ? Theme.Color.mute : Theme.Review.faint])
        let numberLine = CTLineCreateWithAttributedString(number)
        let numberRight = look.linePaddingX + numbers
        Self.drawText(number, at: numberRight - CGFloat(CTLineGetTypographicBounds(numberLine, nil, nil, nil)), middle: rect.midY, width: numbers)

        let x = numberRight + look.lineGap
        let width = rect.maxX - look.linePaddingX - x
        guard width > 0 else { return }
        let font = Theme.Font.mono(notion ? NotionMetrics.codeFont : look.codeSize)
        let text = NSMutableAttributedString(string: item.text, attributes: [.font: font, .foregroundColor: Theme.Color.soft])
        for mark in item.marks where NSMaxRange(mark) <= text.length {
            text.addAttribute(.foregroundColor, value: Theme.Color.text, range: mark)
        }
        let whole = CTLineCreateWithAttributedString(text)
        let (drawn, visible) = Self.fitted(whole, attributes: [.font: font, .foregroundColor: Theme.Color.soft], width: width)
        // The washes first, under the letters, as far as the text shows.
        let ascent = font.ascender
        let descent = -font.descender
        let top = (rect.midY - (ascent + descent) / 2).rounded()
        let markWash = notion ? Theme.style.accent.color(Theme.Search.markAlpha) : Theme.Search.markWash
        markWash.setFill()
        for mark in item.marks where NSMaxRange(mark) <= text.length {
            let from = CTLineGetOffsetForStringIndex(whole, mark.location, nil)
            let to = min(CTLineGetOffsetForStringIndex(whole, NSMaxRange(mark), nil), visible)
            guard to > from else { continue }
            let wash = CGRect(x: x + from, y: top, width: to - from, height: ascent + descent)
            NSBezierPath(roundedRect: wash, xRadius: look.markRadius, yRadius: look.markRadius).fill()
        }
        Self.draw(drawn, at: x, middle: rect.midY, ascent: ascent, descent: descent)
    }

    /// `line` cut with "…" to `width`, and how much of the text shows.
    private static func fitted(_ line: CTLine, attributes: [NSAttributedString.Key: Any], width: CGFloat) -> (CTLine, CGFloat) {
        let full = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        guard full > width else { return (line, full) }
        let ellipsis = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attributes))
        guard let cut = CTLineCreateTruncatedLine(line, Double(width), .end, ellipsis) else {
            return (CTLineCreateWithAttributedString(NSAttributedString(string: "")), 0)
        }
        let cutWidth = CGFloat(CTLineGetTypographicBounds(cut, nil, nil, nil))
        return (cut, cutWidth - CGFloat(CTLineGetTypographicBounds(ellipsis, nil, nil, nil)))
    }

    /// Draws `text` on one line from `x`, cut with "…" to `width`, its
    /// letters in the middle of the height at `middle`. Returns its width.
    @discardableResult
    static func drawText(_ text: NSAttributedString, at x: CGFloat, middle: CGFloat, width: CGFloat) -> CGFloat {
        guard width > 0, text.length > 0, let font = text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont else { return 0 }
        let attributes = text.attributes(at: 0, effectiveRange: nil)
        let (line, _) = fitted(CTLineCreateWithAttributedString(text), attributes: attributes, width: width)
        draw(line, at: x, middle: middle, ascent: font.ascender, descent: -font.descender)
        return CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    }

    /// A line of Core Text in this flipped view, its ascent and descent
    /// centred on `middle`, as CSS centres a line's letters.
    private static func draw(_ line: CTLine, at x: CGFloat, middle: CGFloat, ascent: CGFloat, descent: CGFloat) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        context.textPosition = CGPoint(x: x, y: (middle - (ascent + descent) / 2).rounded() + ascent)
        CTLineDraw(line, context)
        context.restoreGState()
    }

    // MARK: The pointer

    /// The row at `point` of this view, if any.
    func row(at point: CGPoint) -> Int? {
        rows.firstIndex { point.y >= $0.y && point.y < $0.y + $0.height }
    }

    /// The middle of the line `line` of the file `path`, in this view.
    func point(of path: String, line: Int) -> CGPoint? {
        guard let file = files.firstIndex(where: { $0.path == path }), let index = files[file].lines.firstIndex(where: { $0.line == line }),
            let item = rows.first(where: { $0.row == .line(file: file, line: index) })
        else { return nil }
        return CGPoint(x: bounds.midX, y: item.y + item.height / 2)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseMoved(with event: NSEvent) {
        setHover(actionRow(at: convert(event.locationInWindow, from: nil)))
    }

    override func mouseExited(with event: NSEvent) {
        setHover(nil)
    }

    override func mouseDown(with event: NSEvent) {
        pressed = actionRow(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseUp(with event: NSEvent) {
        defer { pressed = nil }
        guard let pressed, pressed == actionRow(at: convert(event.locationInWindow, from: nil)) else { return }
        open(row: pressed)
    }

    /// File headers toggle their own lines. The selection follows the line,
    /// even if folding another file moves it to a new row.
    func open(row: Int) {
        guard rows.indices.contains(row) else { return }
        switch rows[row].row {
        case .file(let file):
            if !folded.insert(file).inserted { folded.remove(file) }
            hovered = nil
            pressed = nil
            place()
        case .line(let file, let line):
            if let opened, let old = rows.firstIndex(where: { $0.row == opened }) {
                accessibleRows?[old].setAccessibilitySelected(false)
            }
            opened = rows[row].row
            accessibleRows?[row].setAccessibilitySelected(true)
            needsDisplay = true
            onOpen?(files[file].path, Int(files[file].lines[line].line))
        case .note: break
        }
    }

    private func actionRow(at point: CGPoint) -> Int? {
        guard bounds.contains(point), let index = row(at: point), rows[index].row != .note else { return nil }
        return index
    }

    private func setHover(_ index: Int?) {
        guard index != hovered else { return }
        for old in [hovered, index].compactMap({ $0 }) where rows.indices.contains(old) {
            setNeedsDisplay(CGRect(x: 0, y: rows[old].y, width: bounds.width, height: rows[old].height))
        }
        hovered = index
    }

    /// The row under the pointer, for tests.
    var hoveredRow: Int? { hovered }
}

private final class SearchRowElement: NSAccessibilityElement {
    private let press: @MainActor @Sendable () -> Bool

    init(press: @escaping @MainActor @Sendable () -> Bool) {
        self.press = press
        super.init()
    }

    override func accessibilityPerformPress() -> Bool {
        guard Thread.isMainThread else { return false }
        return MainActor.assumeIsolated(press)
    }
}
