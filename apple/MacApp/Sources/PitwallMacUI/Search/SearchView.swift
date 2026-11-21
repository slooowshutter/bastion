import AppKit
import PitwallKit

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
    var files: [PWSearchFile] = []
    /// The lines that match beyond those shown: the note under the list.
    var more = 0
}

/// The identifiers of the views of the tab.
public enum SearchID {
    public static let field = "search.field"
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
        box.layer?.cornerRadius = Theme.Review.filterRadius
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
        field.font = Theme.Font.ui(Theme.Search.fieldTextSize)
        field.cell?.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.lineBreakMode = .byClipping
        field.setAccessibilityLabel("Search in all files")
        field.delegate = self
        field.onFocus = { [weak self] in self?.showRing() }
        box.addSubview(field)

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
    }

    /// Shows `model`. A new list starts at its top.
    func apply(_ next: SearchViewModel) {
        guard next != model else { return }
        let newList = next.files != model.files
        model = next
        status.stringValue = next.status
        quiet.stringValue = next.quiet ?? ""
        let searching = next.quiet == nil
        for view in [box, status, scroll] as [NSView] { view.isHidden = !searching }
        quiet.isHidden = searching
        if !searching, field.hasKeyboard { window?.makeFirstResponder(nil) }
        list.show(files: next.files, more: next.more)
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

    /// The colors of the theme in front, which `Theme.style` holds.
    func applyColors() {
        box.layer?.backgroundColor = Theme.Color.raised.cgColor
        ring.layer?.borderColor = Theme.Search.ring.cgColor
        glyph.color = Theme.Review.mute
        field.textColor = Theme.Color.text
        field.placeholderAttributedString = NSAttributedString(
            string: "Search in all files", attributes: [.font: Theme.Font.ui(Theme.Search.fieldTextSize), .foregroundColor: Theme.Review.mute])
        status.textColor = Theme.Review.mute
        quiet.textColor = Theme.Color.soft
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
        ring.layer?.cornerRadius = review.filterRadius + look.ringWidth
        glyph.frame = NSRect(x: review.filterPaddingX, y: (review.filterHeight - review.filterIcon) / 2, width: review.filterIcon, height: review.filterIcon)
        let fieldX = review.filterPaddingX + review.filterIcon + review.filterGap
        let fieldHeight = fittedSize(field).height
        field.frame = NSRect(
            x: fieldX, y: ((review.filterHeight - fieldHeight) / 2).rounded(), width: max(0, box.frame.width - fieldX - review.filterPaddingX),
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
        onQuery?(field.stringValue)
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
    private(set) var files: [PWSearchFile] = []
    private(set) var shown: [[Shown]] = []
    private(set) var more = 0
    /// Each row and its place: its top and its height.
    private(set) var rows: [(row: Row, y: CGFloat, height: CGFloat)] = []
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

    func show(files: [PWSearchFile], more: Int) {
        guard files != self.files || more != self.more else { return }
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
        rows = []
        var y: CGFloat = 0
        for (index, file) in files.enumerated() {
            y += index == 0 ? look.firstFileTop : look.fileTop
            rows.append((.file(index), y, look.fileHeight))
            y += look.fileHeight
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
    }

    /// "<n> more lines match. Type more to narrow the search."
    private var noteText: NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = Theme.Search.statusLineHeight
        paragraph.maximumLineHeight = Theme.Search.statusLineHeight
        return NSAttributedString(
            string: "\(SearchController.count(more)) more lines match. Type more to narrow the search.",
            attributes: [.font: Theme.Font.ui(Theme.Search.noteSize), .foregroundColor: Theme.Review.mute, .paragraphStyle: paragraph])
    }

    /// The text that a line shows and its matches (the web's `MatchText`):
    /// the leading spaces left out, a match that starts in them cut there.
    /// The ranges are bytes of the UTF-8 text (CONTRACTS-9.md 1.1.3): each
    /// goes through the text's `utf8` view to its UTF-16 place, and one that
    /// does not fall on a character boundary is left out.
    nonisolated static func shown(_ line: PWSearchLine) -> Shown {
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
            switch item.row {
            case .file(let file): drawFile(file, in: rect)
            case .line(let file, let line): drawLine(file, line, in: rect, hovered: index == hovered)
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
        let glyphSize = Theme.Review.glyph
        let box = CGRect(x: look.filePaddingX, y: rect.midY - glyphSize / 2, width: glyphSize, height: glyphSize)
        ReviewGlyph.file(name).draw(in: box, size: glyphSize, stroke: Theme.Review.glyphStroke, color: Theme.Review.mute)
        let right = rect.maxX - look.filePaddingX
        var x = box.maxX + look.fileGap
        let nameWidth = Self.drawText(
            NSAttributedString(string: name, attributes: [.font: Theme.Font.ui(look.nameSize), .foregroundColor: Theme.Color.text]),
            at: x, middle: rect.midY, width: right - x)
        x += nameWidth + look.fileGap
        guard !folder.isEmpty, right - x > 0 else { return }
        Self.drawText(
            NSAttributedString(string: folder, attributes: [.font: Theme.Font.ui(look.folderSize), .foregroundColor: Theme.Review.mute]),
            at: x, middle: rect.midY, width: right - x)
    }

    private func drawLine(_ file: Int, _ line: Int, in rect: CGRect, hovered: Bool) {
        let look = Theme.Search.self
        if hovered {
            Theme.Color.hoverWash.setFill()
            NSBezierPath(roundedRect: rect, xRadius: look.lineRadius, yRadius: look.lineRadius).fill()
        }
        let item = shown[file][line]
        let numbers = numberWidth(file)
        let number = NSAttributedString(
            string: item.number, attributes: [.font: Theme.Font.mono(look.numberSize), .foregroundColor: Theme.Review.faint])
        let numberLine = CTLineCreateWithAttributedString(number)
        let numberRight = look.linePaddingX + numbers
        Self.drawText(number, at: numberRight - CGFloat(CTLineGetTypographicBounds(numberLine, nil, nil, nil)), middle: rect.midY, width: numbers)

        let x = numberRight + look.lineGap
        let width = rect.maxX - look.linePaddingX - x
        guard width > 0 else { return }
        let font = Theme.Font.mono(look.codeSize)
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
        Theme.Search.markWash.setFill()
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
        guard let cut = CTLineCreateTruncatedLine(line, Double(width), .end, ellipsis) else { return (line, width) }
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
        setHover(lineRow(at: convert(event.locationInWindow, from: nil)))
    }

    override func mouseExited(with event: NSEvent) {
        setHover(nil)
    }

    override func mouseDown(with event: NSEvent) {
        pressed = lineRow(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseUp(with event: NSEvent) {
        defer { pressed = nil }
        guard let pressed, pressed == lineRow(at: convert(event.locationInWindow, from: nil)) else { return }
        open(row: pressed)
    }

    /// Opens the line of the row at this place of `rows`.
    func open(row: Int) {
        guard rows.indices.contains(row), case .line(let file, let line) = rows[row].row else { return }
        onOpen?(files[file].path, Int(files[file].lines[line].line))
    }

    private func lineRow(at point: CGPoint) -> Int? {
        guard let index = row(at: point), case .line = rows[index].row else { return nil }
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
