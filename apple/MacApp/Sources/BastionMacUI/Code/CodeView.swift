import AppKit
import BastionKit

// Card A26b. The code view of the app (PLAN.md B18): an `NSTextView` with
// line numbers, the code colors in front from `SyntaxRules` and `CodeKind`
// (card A2208), "find" and "go to line". The peek (card A25b) shows it
// read-only, the editor (card A26c) lets the owner write in it.
// CONTRACTS-6.md 3.6.

/// What the owner did in a code view.
public enum CodeViewAction: Equatable, Sendable {
    /// The text changed by the hand of the owner (a key, a paste, a cut,
    /// an undo). The owner of the view reads `text`.
    case textChanged
    /// cmd-S, in a view that can be edited.
    case save
}

/// The identifiers of the views of a code view.
public enum CodeViewID {
    /// The `NSTextView` with the code.
    public static let text = "code.text"
    /// The column of the line numbers.
    public static let gutter = "code.gutter"
    /// The bar of "find", its text field, its count ("2 of 7"), and its
    /// three buttons.
    public static let findBar = "code.find"
    public static let findField = "code.find.field"
    public static let findCount = "code.find.count"
    public static let findPrevious = "code.find.previous"
    public static let findNext = "code.find.next"
    public static let findClose = "code.find.close"
    /// The bar of "go to line" and its text field.
    public static let lineBar = "code.line"
    public static let lineField = "code.line.field"
}

/// A code view.
///
/// **The parts.** The view fills its bounds with `Theme.Color.bg` and holds
/// a scroll view (both scrollers, of the overlay style, no border). The
/// document of the scroll view is an `NSTextView` (a subclass, for the
/// keys) with the identifier `CodeViewID.text`:
/// - plain text only (`isRichText` false), no background of its own, undo
///   allowed, and none of the helpers of AppKit that change what is typed:
///   no automatic quotes, dashes, text replacement, spelling correction,
///   link detection or data detection;
/// - `Theme.Font.mono(Theme.Code.size)` in `Theme.Code.fg`, every line
///   `Theme.Code.lineHeight` high (the minimum and the maximum line height
///   of the paragraph style), tab stops every `Theme.Code.tabColumns`
///   columns of that font;
/// - lines never wrap: the text container is as wide as the longest line,
///   and the view scrolls sideways;
/// - a line fragment padding of 0, and around the text
///   `Theme.Code.paddingTop` above, `paddingBottom` under and
///   `paddingRight` at the right;
/// - a white insertion point (`Theme.Color.text`), and a selection in
///   white at 18 percent.
///
/// **The gutter** is at the left of the scroll view and does not scroll
/// sideways: a view (an `NSRulerView` of the scroll view, or a view beside
/// the clip view) with the identifier `CodeViewID.gutter`,
/// `Theme.Code.gutterWidth` wide, on `bg`. It draws the number of each
/// line that is on the screen, beside the first row of that line, right
/// aligned with `Theme.Code.gutterPaddingRight` to the code, in the font
/// of the code: `Theme.Code.gutter`, and `Theme.Code.gutterActive` for the
/// line of the cursor. A line is what ends at "\n"; an empty text has the
/// line 1; a text that ends with "\n" has one more, empty, line. The
/// gutter draws again when the text, the scroll place or the cursor changes.
///
/// **The line of the cursor** has `Theme.Code.activeLine` behind it, over
/// the whole width of the text, while the selection is empty.
///
/// **The colors.** After every change of the text and of `language`, the
/// view asks `SyntaxRules.spans(text, language:)` and sets the foreground
/// color of the whole text: `Theme.Code.fg`, and for each span of
/// `CodeKind.spans` the color of its kind in the code colors in front
/// (`Theme.style.code`, card A2208). It does this before the change
/// returns to its caller (no timer), inside one `beginEditing` and
/// `endEditing` of the text storage, and it is not an undo step and sends
/// no action. A change by the hand of
/// the owner colors only the lines that it can reach, with the same result
/// (fix wave, item 5).
///
/// **Keys** go through `handleKey` first.
///
/// **Find.** A bar with the identifier `CodeViewID.findBar` at the top
/// right of the view, `Theme.Code.barInset` from the top and from the
/// right, over the code: `barWidth` by `barHeight`, `raised`, corners of
/// `barRadius`, a border of 1 in `lineStrong`. From the left, with
/// `barPaddingX` at the sides and `barGap` between the parts: a text field
/// (`CodeViewID.findField`, no border, no background, no focus ring,
/// `Theme.Font.ui(barTextSize)` in `text`, the placeholder "Find"), the
/// count (`CodeViewID.findCount`, `Theme.Font.ui(barMetaSize)`, `mute`),
/// and three buttons with the SF Symbols `chevron.up`
/// (`CodeViewID.findPrevious`), `chevron.down` (`CodeViewID.findNext`) and
/// `xmark` (`CodeViewID.findClose`), in `soft`. The bar is hidden until
/// `openFind()`.
/// - The matches are the places of the text of the field in the code,
///   with no regard to case, taken from the start, never overlapping. An
///   empty field has no match.
/// - Each change of the field (by its notification and by its action, as
///   in every field of part 6) searches again and makes the first match at
///   or after the cursor the current one (with none after it: the first of
///   the text). A change of the code by the owner searches again after
///   `searchDelay` with no other change; reading the matches, and moving
///   to a match, search at once.
/// - Every match has `Theme.Code.findMatch` behind it (a temporary
///   attribute of the layout manager: it is no change of the text). The
///   current match is also the selection of the text view and is scrolled
///   into the view.
/// - The count reads "<n> of <count>" (the current match from 1), "No
///   results" for a field with text and no match, and nothing for an
///   empty field.
/// - Return in the field and the button `findNext` go to the next match,
///   Shift+Return and `findPrevious` to the one before; both go around the
///   ends. With no match they do nothing.
/// - `closeFind()` (the button `findClose`, and Escape) hides the bar,
///   removes the backgrounds and gives the keyboard back to the code.
///
/// **Go to line.** A bar with the identifier `CodeViewID.lineBar` at the
/// same place and of the same look, with one text field
/// (`CodeViewID.lineField`, the placeholder "Go to line"). Return in the
/// field calls `goToLine` with its text and, when that answers true, hides
/// the bar and gives the keyboard back to the code. Escape hides it. Only
/// one of the two bars shows at a time.
///
/// The view lays out with no window on the screen, and a test reads and
/// drives it with no key window.
///
/// Card A916. The lengths and the colors of the parts are the web's
/// (`Theme.Code`), and the view takes the colors of a new theme with
/// `applyColors()`; card A2208: also new code colors, which color the
/// whole text again.
@MainActor
public final class CodeView: NSView {
    private let scrollView = NSScrollView()
    private let gutter = GutterView()
    private let textView: CodeTextView
    private let findBar = CodeBarView()
    private let lineBar = CodeBarView()
    private let findField = CodeBarView.makeField(placeholder: "Find", id: CodeViewID.findField)
    private let lineField = CodeBarView.makeField(placeholder: "Go to line", id: CodeViewID.lineField)
    private let findCount = NSTextField(labelWithString: "")
    private let findPrevious = CodeBarView.makeIconButton("chevron.up", id: CodeViewID.findPrevious)
    private let findNext = CodeBarView.makeIconButton("chevron.down", id: CodeViewID.findNext)
    private let findClose = CodeBarView.makeIconButton("xmark", id: CodeViewID.findClose)

    var importFiles: (@MainActor () -> ChatFileListing?)?
    var onImport: (@MainActor (ChatFileReference) -> Void)?
    var searchDefinition: (@MainActor (String, String) async -> CodeWorkspaceDefinition?)?
    private var workspacePreview = false
    private var jumping = false
    var definitionPath: String? {
        didSet { cancelPreview() }
    }
    private var preview: CodeDefinitionPreview?
    private var previewRange: NSRange?
    private(set) var pendingPreview: Task<Void, Never>?

    private var storedLanguage: CodeLanguage?
    /// The offset of the start of each line, from line 1; made again after a change of the text.
    private var storedStarts: [Int]?
    /// Card A936. Each name that the file declares, with the line of its first declaration.
    private var storedDefinitions: [String: Int]?
    /// Card A936b. The reading of the names off the main thread, and the count of changes of the text that
    /// tells a reading of an old text from the last one.
    private var definitionsReading: Task<Void, Never>?
    /// The editor also reads its dirtiness again only when this count moved (fix wave, item 5).
    private(set) var textGeneration = 0
    /// Card A936c. How many times the names were read, on the main thread or
    /// off it: a test proves by it that a question reads nothing, which a
    /// clock cannot prove while the whole suite shares the main thread.
    private(set) var definitionsReadCount = 0
    private var matches: [NSRange] = []
    private var current: Int?
    /// The search after a change of the code, while the owner types (fix wave, item 5). A test waits for it.
    private(set) var pendingSearch: Task<Void, Never>?
    /// The spans of the text as it was colored last, in the order of the text. `nil` before the first coloring.
    private var spans: [ColoredSpan]?
    /// The changes of the characters since the last coloring: the range of the new characters and the change in
    /// length. A key makes one; with more, the next coloring takes the whole text.
    private var uncolored: [(range: NSRange, delta: Int)] = []
    /// The characters that the last coloring set, for tests.
    private(set) var lastColoredRange = NSRange(location: 0, length: 0)
    /// Card A2208. The code colors of the last coloring: new ones color the whole text again.
    private var paintedCode: CodeColors?
    private var isColoring = false
    private var isApplyingText = false
    private var flashWork: DispatchWorkItem?

    /// The whole text. Setting it replaces the text, empties the undo
    /// stack, puts the cursor at the start, scrolls to the top, closes no
    /// bar, and sends no action. Setting the text that the view has
    /// already changes nothing (the cursor and the scroll place stay).
    public var text: String {
        get { textView.string }
        set {
            guard newValue != textView.string else { return }
            isApplyingText = true
            clearFlash()
            textView.undoManager?.removeAllActions()
            textView.string = newValue
            forgetLines()
            textView.setSelectedRange(NSRange(location: 0, length: 0))
            scrollView.contentView.scroll(to: .zero)
            scrollView.reflectScrolledClipView(scrollView.contentView)
            isApplyingText = false
            updateActiveLine()
            recolor()
            needsLayout = true
        }
    }

    /// The language of the colors. `nil`: one color.
    public var language: CodeLanguage? {
        get { storedLanguage }
        set {
            guard newValue != storedLanguage else { return }
            storedLanguage = newValue
            recolor()
        }
    }

    /// Card A936. The look that the Editor page of Settings gives
    /// (`EditorSettings`): the size of the code and so its lines, the
    /// columns of a tab, wrapping, the indent guides. A new value draws the
    /// text again with it: the text, the cursor, the selection and the undo
    /// stack stay.
    var look = EditorLook.initial {
        didSet {
            guard look != oldValue else { return }
            applyLook()
        }
    }

    /// The face of the code at the look's size.
    var codeFont: NSFont { Theme.Font.mono(look.size) }
    /// The height of a line of code: the web's `leading` (`CodeLook.leading`) of the look's size.
    var lineHeight: CGFloat { (look.size * CodeLook.leading).rounded() }

    /// False: the owner can select and copy, and cannot change the text.
    /// cmd-S then sends nothing.
    public var isEditable: Bool {
        get { textView.isEditable }
        set { textView.isEditable = newValue }
    }

    public var onAction: (@MainActor (CodeViewAction) -> Void)?

    /// An empty view that can be edited, with no language.
    public init() {
        textView = CodeTextView.make()
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Theme.Color.bg.cgColor
        build()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("CodeView is made in code")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    /// The color of a span: `Theme.Code.comment`, `.keyword`, `.string`
    /// or `.number`.
    public static func color(of color: CodeColor) -> NSColor {
        switch color {
        case .comment: Theme.Code.comment
        case .keyword: Theme.Code.keyword
        case .string: Theme.Code.string
        case .number: Theme.Code.number
        }
    }

    /// Card A916. The colors of a new theme, which `Theme.style` holds
    /// already: the ground, the cursor, the selection, the numbers, the
    /// line of the cursor and the bars. Card A2208: new code colors color the
    /// whole text again; the same ones leave it as it is.
    func applyColors() {
        cancelPreview()
        if paintedCode != nil, paintedCode != Theme.style.code { recolor() }
        layer?.backgroundColor = Theme.Color.bg.cgColor
        textView.insertionPointColor = Theme.Color.text
        textView.selectedTextAttributes = [.backgroundColor: findBar.isHidden ? Theme.Code.selection : Theme.Code.findCurrent]
        findCount.textColor = Theme.Color.mute
        for field in [findField, lineField] { field.textColor = Theme.Color.text }
        for button in [findPrevious, findNext, findClose] { button.contentTintColor = Theme.Color.soft }
        for bar in [findBar, lineBar] { bar.applyColors() }
        textView.needsDisplay = true
        gutter.needsDisplay = true
    }

    /// Card A936. The look of now on the text: its face and its lines, the
    /// tab stops, wrapping (no sideways scroll then) and the guides.
    private func applyLook() {
        textView.lineHeight = lineHeight
        textView.font = codeFont
        let wrap = look.wrap
        scrollView.hasHorizontalScroller = !wrap
        textView.isHorizontallyResizable = !wrap
        if wrap {
            // The code goes back to the left: nothing is beside it any more.
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: scrollView.contentView.bounds.origin.y))
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
        recolor()
        needsLayout = true
        textView.needsDisplay = true
        gutter.needsDisplay = true
    }

    /// The count of lines: 1 for an empty text, and one more for each "\n".
    public var lineCount: Int {
        lineStarts.count
    }

    /// The length of the text in UTF-16 units, with no copy of the text.
    var textLength: Int { textView.textStorage?.length ?? 0 }

    /// The offset (in UTF-16 units) of the start of each line, from line 1.
    private var lineStarts: [Int] {
        if let storedStarts { return storedStarts }
        var starts = [0]
        for (index, unit) in textView.string.utf16.enumerated() where unit == 0x0A { starts.append(index + 1) }
        storedStarts = starts
        return starts
    }

    /// The text changed: its lines and its names are read again when asked,
    /// and the names soon, off the main thread (card A936b).
    fileprivate func forgetLines() {
        cancelPreview()
        correctionMarker = nil
        storedStarts = nil
        storedDefinitions = nil
        readDefinitionsSoon()
    }

    /// The line (from 1) of the character at `offset`.
    fileprivate func line(at offset: Int) -> Int {
        let starts = lineStarts
        var low = 0
        var high = starts.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if starts[middle] <= offset { low = middle } else { high = middle - 1 }
        }
        return low + 1
    }

    /// The line of the cursor (of the start of the selection), from 1.
    public var cursorLine: Int {
        line(at: textView.selectedRange().location)
    }

    /// The foreground color of the character at this place (in UTF-16
    /// units) of the text, as the text storage has it. `nil` outside the
    /// text. A test reads the colors with it.
    public func textColor(at offset: Int) -> NSColor? {
        guard let storage = textView.textStorage, offset >= 0, offset < storage.length else { return nil }
        return storage.attribute(.foregroundColor, at: offset, effectiveRange: nil) as? NSColor
    }

    /// Puts the cursor at the start of a line (from 1; a number outside
    /// the text counts as the nearest line) and scrolls so that the line
    /// is in the middle of the view. With `flash`, `Theme.Code.flash` is
    /// behind the line and fades out in 1.2 seconds (the peek calls it for
    /// a line of a diff).
    public func show(line: Int, flash: Bool) {
        cancelPreview()
        let number = min(max(line, 1), lineCount)
        let range = characterRange(ofLine: number)
        textView.setSelectedRange(NSRange(location: range.location, length: 0))
        updateActiveLine()
        scrollLineToCenter(number)
        if flash {
            setFlash(number)
        } else {
            clearFlash()
        }
    }

    /// A key that goes to the text view. The text view calls it first in
    /// `keyDown(with:)` and in `performKeyEquivalent(with:)`, and passes
    /// the event on to `super` only when the answer is false. A test calls
    /// it with an event that it made. With exactly the Command key held
    /// (and Shift only where it is named), by `charactersIgnoringModifiers`
    /// in lower case:
    /// - "f": `openFind()`. True.
    /// - "l": `openGoToLine()`. True.
    /// - "g": the next match; with Shift the one before. True.
    /// - "s": in a view that can be edited, sends `.save`. True in both cases.
    ///
    /// Escape (the key code 53) with a bar open: closes it. True. Every
    /// other key, and Escape with no bar: false.
    public func handleKey(_ event: NSEvent) -> Bool {
        cancelPreview()
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains(.command), flags.subtracting([.command, .shift]).isEmpty {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "f":
                openFind()
                return true
            case "l":
                openGoToLine()
                return true
            case "g":
                moveMatch(next: !flags.contains(.shift))
                return true
            case "s":
                if isEditable { onAction?(.save) }
                return true
            default:
                break
            }
        }
        if event.keyCode == 53 {
            if !findBar.isHidden {
                closeFind()
                return true
            }
            if !lineBar.isHidden {
                closeGoToLine()
                return true
            }
        }
        return false
    }

    /// Shows the bar of "find", with the keyboard in its field and the
    /// text of the field selected. A selection of the code on one line
    /// becomes the text of the field.
    public func openFind() {
        lineBar.isHidden = true
        findBar.isHidden = false
        updateBarInset()
        let selected = textView.selectedRange()
        if selected.length > 0 {
            let piece = (textView.string as NSString).substring(with: selected)
            if !piece.contains("\n") {
                findField.stringValue = piece
            }
        }
        search()
        needsLayout = true
        if window != nil {
            window?.makeFirstResponder(findField)
            findField.currentEditor()?.selectAll(nil)
        }
    }

    /// Hides the bar of "find" (see the type).
    public func closeFind() {
        guard !findBar.isHidden else { return }
        findBar.isHidden = true
        pendingSearch?.cancel()
        pendingSearch = nil
        updateBarInset()
        clearMatchBackgrounds()
        matches = []
        current = nil
        giveKeyboardBack()
    }

    /// The matches of the bar of "find", in the order of the text. Empty
    /// while the bar is hidden.
    public var findMatches: [NSRange] {
        searchIfPending()
        return findBar.isHidden ? [] : matches
    }

    /// The place of the current match in `findMatches`. `nil`: none.
    public var currentMatch: Int? {
        searchIfPending()
        return findBar.isHidden ? nil : current
    }

    /// Shows the bar of "go to line", with the keyboard in its field.
    public func openGoToLine() {
        findBar.isHidden = true
        lineBar.isHidden = false
        updateBarInset()
        needsLayout = true
        if window != nil {
            window?.makeFirstResponder(lineField)
            lineField.currentEditor()?.selectAll(nil)
        }
    }

    /// Goes to the line that `input` names: a whole number in decimal
    /// digits, with white space around it allowed. A number below 1 goes
    /// to line 1, one above `lineCount` to the last line, as
    /// `show(line:flash:)` with no flash. Any other text: false, and
    /// nothing moves.
    public func goToLine(_ input: String) -> Bool {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        for scalar in trimmed.unicodeScalars where !(scalar.value >= 0x30 && scalar.value <= 0x39) {
            return false
        }
        guard let number = Int(trimmed) else { return false }
        show(line: number, flash: false)
        return true
    }

    // MARK: - Build

    private func build() {
        scrollView.identifier = NSUserInterfaceItemIdentifier("code.scroll")
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false
        scrollView.scrollerStyle = .overlay
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = false
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentView.postsBoundsChangedNotifications = true
        scrollView.documentView = textView

        textView.identifier = NSUserInterfaceItemIdentifier(CodeViewID.text)
        textView.code = self
        // Card A936: a change of the characters by any way (a key, or the text set straight, as a half of a
        // conflict is) makes the lines and the names be read again.
        textView.textStorage?.delegate = self

        gutter.identifier = NSUserInterfaceItemIdentifier(CodeViewID.gutter)
        gutter.code = self

        findCount.identifier = NSUserInterfaceItemIdentifier(CodeViewID.findCount)
        findCount.font = Theme.Font.ui(Theme.Code.barMetaSize)
        findCount.textColor = Theme.Color.mute
        findCount.lineBreakMode = .byClipping

        findBar.identifier = NSUserInterfaceItemIdentifier(CodeViewID.findBar)
        findBar.addParts([findField, findCount, findPrevious, findNext, findClose])
        findBar.isHidden = true
        lineBar.identifier = NSUserInterfaceItemIdentifier(CodeViewID.lineBar)
        lineBar.addParts([lineField])
        lineBar.isHidden = true

        addSubview(scrollView)
        addSubview(gutter)
        addSubview(findBar)
        addSubview(lineBar)

        findField.delegate = self
        findField.target = self
        findField.action = #selector(findFieldAction)
        lineField.delegate = self
        lineField.target = self
        lineField.action = #selector(lineFieldAction)

        findPrevious.target = self
        findPrevious.action = #selector(findPreviousAction)
        findNext.target = self
        findNext.action = #selector(findNextAction)
        findClose.target = self
        findClose.action = #selector(findCloseAction)

        NotificationCenter.default.addObserver(
            self, selector: #selector(scrollBoundsChanged), name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
        NotificationCenter.default.addObserver(
            self, selector: #selector(selectionChanged), name: NSTextView.didChangeSelectionNotification, object: textView)
        NotificationCenter.default.addObserver(
            self, selector: #selector(findFieldNotified), name: NSControl.textDidChangeNotification, object: findField)
    }

    // MARK: - Layout

    public override func layout() {
        super.layout()
        gutter.frame = NSRect(x: 0, y: 0, width: Theme.Code.gutterWidth, height: bounds.height)
        scrollView.frame = NSRect(
            x: Theme.Code.gutterWidth, y: 0, width: max(0, bounds.width - Theme.Code.gutterWidth), height: bounds.height)
        let barY = bounds.height - Theme.Code.barInset - Theme.Code.barHeight
        for bar in [findBar, lineBar] {
            bar.frame = NSRect(
                x: max(0, bounds.width - Theme.Code.barInset - Theme.Code.barWidth), y: barY, width: Theme.Code.barWidth,
                height: Theme.Code.barHeight)
            bar.needsLayout = true
        }
        updateDocumentSize()
        updateActiveLine()
        positionCorrectionMarker()
    }

    private func updateDocumentSize() {
        guard let container = textView.textContainer, let manager = textView.layoutManager else { return }
        let clip = scrollView.contentSize
        if look.wrap {
            // Card A936. Lines wrap at the width of the code, less the room at its right: the whole text is laid
            // out, its height is what the layout gives.
            container.containerSize = NSSize(width: max(1, clip.width - Theme.Code.paddingRight), height: .greatestFiniteMagnitude)
            manager.ensureLayout(for: container)
            let used = manager.usedRect(for: container).height
            let frame = NSRect(x: 0, y: 0, width: ceil(clip.width), height: ceil(max(clip.height, used + Theme.Code.paddingTop + Theme.Code.paddingBottom)))
            if textView.frame != frame { textView.frame = frame }
            return
        }
        let content = contentSize()
        let documentHeight = content.height + Theme.Code.paddingTop + Theme.Code.paddingBottom
        container.containerSize = NSSize(width: max(1, content.width + Theme.Code.paddingRight + 1), height: max(1, documentHeight))
        // Lay out only what is on the screen, as drawing would: a file of
        // the largest size must open fast, and its whole text is never laid
        // out to count lines or to size the document.
        let end = visibleEndOffset(clipHeight: clip.height)
        if end > 0 { manager.ensureLayout(forCharacterRange: NSRange(location: 0, length: end)) }
        let width = max(clip.width, content.width + Theme.Code.paddingRight + 1)
        let height = max(clip.height, documentHeight)
        let frame = NSRect(x: 0, y: 0, width: ceil(width), height: ceil(height))
        if textView.frame != frame { textView.frame = frame }
    }

    /// The character offset just after the last line that the screen shows.
    private func visibleEndOffset(clipHeight: CGFloat) -> Int {
        let offset = scrollView.contentView.bounds.origin.y
        let total = lineCount
        let first = max(1, Int(floor((offset - Theme.Code.paddingTop) / lineHeight)) + 1)
        let last = min(total, first + Int(ceil(clipHeight / lineHeight)) + 1)
        let range = characterRange(ofLine: last)
        return min((textView.string as NSString).length, range.location + range.length + 1)
    }

    /// The size of the text, with no layout of the whole text: the longest
    /// line's width and one `lineHeight` for each line. The font is
    /// monospaced, so a line's width is its columns: a tab is
    /// `look.tabSize` columns (card A936; `Theme.Code.tabColumns` until then).
    private func contentSize() -> NSSize {
        let font = codeFont
        let column = ("0" as NSString).size(withAttributes: [.font: font]).width
        let lines = textView.string.split(separator: "\n", omittingEmptySubsequences: false)
        var columns = 0
        for line in lines {
            var count = 0
            for character in line { count += character == "\t" ? look.tabSize : 1 }
            if count > columns { columns = count }
        }
        return NSSize(width: CGFloat(columns) * column, height: CGFloat(max(1, lines.count)) * lineHeight)
    }

    // MARK: - The colors

    /// Colors the whole text again, and searches again. It changes
    /// attributes only, never the characters, so it is no undo step and
    /// sends no action.
    private func recolor() {
        guard !isColoring else { return }
        colorAll()
        if !findBar.isHidden { search() }
    }

    private func colorAll() {
        guard !isColoring, let storage = textView.textStorage else { return }
        let found = SyntaxRules.spans(storage.string, language: storedLanguage)
        paint(NSRange(location: 0, length: storage.length), found, all: found)
    }

    /// Colors again only the lines that one change of the characters can
    /// reach. The scan of `SyntaxRules` starts afresh after a "\n" that no
    /// span holds, so it is cut at such a line start before the change, and
    /// at one after it where the old spans also had one: from there on they
    /// stay, moved by the change in length. A span that runs on past the cut
    /// moves the cut further; the whole text is the last resort.
    private func colorLines(after edit: (range: NSRange, delta: Int)) {
        guard let storage = textView.textStorage, let old = spans else { return colorAll() }
        let text = storage.mutableString
        let length = text.length
        guard edit.range.location >= 0, NSMaxRange(edit.range) <= length else { return colorAll() }
        var start = Self.lineStart(text, at: edit.range.location)
        while start > 0, let span = Self.span(covering: start - 1, in: old) { start = Self.lineStart(text, at: span.start) }
        var end = Self.lineEnd(text, from: NSMaxRange(edit.range))
        let head = Array(old[..<Self.firstSpan(at: start, in: old)])
        while true {
            let range = NSRange(location: start, length: end - start)
            let found = SyntaxRules.spans(text.substring(with: range), language: storedLanguage).map {
                ColoredSpan(start: $0.start + start, length: $0.length, color: $0.color)
            }
            if end >= length {
                paint(range, found, all: head + found)
                return
            }
            // The "\n" before `end` is past the change: in the old text it stands `delta` earlier.
            let newCut = found.last.map { $0.start + $0.length < end } ?? true
            if newCut, Self.span(covering: end - 1 - edit.delta, in: old) == nil {
                let tail = old[Self.firstSpan(at: end - edit.delta, in: old)...].map {
                    ColoredSpan(start: $0.start + edit.delta, length: $0.length, color: $0.color)
                }
                paint(range, found, all: head + found + tail)
                return
            }
            end = Self.lineEnd(text, from: end + (end - start))
        }
    }

    /// Sets the look of `range` and the colors of `found` in it; `all` are the spans of the whole text then.
    /// Card A2208: each run of `range` in the color of its kind (`CodeKind.spans`), read from the line start that
    /// `range` starts at.
    private func paint(_ range: NSRange, _ found: [ColoredSpan], all: [ColoredSpan]) {
        guard !isColoring, let storage = textView.textStorage else { return }
        isColoring = true
        let base = baseAttributes()
        let code = Theme.style.code
        var colors: [CodeKind: NSColor] = [:]
        for kind in CodeKind.allCases { colors[kind] = code[kind].color() }
        let local = found.map { ColoredSpan(start: $0.start - range.location, length: $0.length, color: $0.color) }
        let text = range.location == 0 && range.length == storage.length ? storage.string : (storage.string as NSString).substring(with: range)
        let highlights = code.highlights(in: text, language: storedLanguage, rules: local)
        storage.beginEditing()
        if range.length > 0 { storage.setAttributes(base, range: range) }
        for span in highlights.kinds {
            let spanRange = NSRange(location: range.location + span.start, length: span.length)
            guard spanRange.location >= 0, spanRange.location + spanRange.length <= storage.length else { continue }
            storage.addAttribute(.foregroundColor, value: colors[span.kind] ?? Theme.Code.fg, range: spanRange)
        }
        if let color = code.custom[.functions]?.color() {
            for call in highlights.functions {
                let callRange = NSRange(location: range.location + call.lowerBound, length: call.count)
                storage.addAttribute(.foregroundColor, value: color, range: callRange)
            }
        }
        storage.endEditing()
        paintedCode = code
        textView.typingAttributes = base
        isColoring = false
        spans = all
        uncolored = []
        lastColoredRange = range
        gutter.needsDisplay = true
    }

    /// The start of the line that holds `offset`.
    private static func lineStart(_ text: NSString, at offset: Int) -> Int {
        var index = offset
        while index > 0, text.character(at: index - 1) != 0x0A { index -= 1 }
        return index
    }

    /// Just after the first "\n" at or after `offset`; the end of the text with none.
    private static func lineEnd(_ text: NSString, from offset: Int) -> Int {
        var index = offset
        while index < text.length {
            if text.character(at: index) == 0x0A { return index + 1 }
            index += 1
        }
        return text.length
    }

    /// The index of the first of `spans` that starts at or after `offset`.
    private static func firstSpan(at offset: Int, in spans: [ColoredSpan]) -> Int {
        var low = 0
        var high = spans.count
        while low < high {
            let middle = (low + high) / 2
            if spans[middle].start < offset { low = middle + 1 } else { high = middle }
        }
        return low
    }

    /// The span that holds the character at `offset`, if any.
    private static func span(covering offset: Int, in spans: [ColoredSpan]) -> ColoredSpan? {
        let index = firstSpan(at: offset + 1, in: spans)
        guard index > 0 else { return nil }
        let span = spans[index - 1]
        return span.start + span.length > offset ? span : nil
    }

    private func baseAttributes() -> [NSAttributedString.Key: Any] {
        let font = codeFont
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = lineHeight
        style.maximumLineHeight = lineHeight
        // Card A936: a wrapped line breaks between words, and its rows are lines of the same height.
        style.lineBreakMode = look.wrap ? .byWordWrapping : .byClipping
        let column = (" " as NSString).size(withAttributes: [.font: font]).width
        style.defaultTabInterval = column * CGFloat(look.tabSize)
        style.tabStops = [NSTextTab(textAlignment: .left, location: column * CGFloat(look.tabSize))]
        return [
            .font: font,
            .foregroundColor: Theme.Code.fg,
            .paragraphStyle: style,
            .baselineOffset: (lineHeight - (font.ascender - font.descender)) / 2,
        ]
    }

    // MARK: - The text changes

    fileprivate func textViewDidChange() {
        guard !isApplyingText else { return }
        forgetLines()
        if uncolored.count == 1, let edit = uncolored.first {
            colorLines(after: edit)
        } else {
            colorAll()
        }
        if !findBar.isHidden { searchSoon() }
        updateActiveLine()
        needsLayout = true
        onAction?(.textChanged)
    }

    // MARK: - The cursor

    private func updateActiveLine() {
        textView.activeLine = cursorLine
        textView.showsActiveLine = textView.selectedRange().length == 0
        textView.needsDisplay = true
        gutter.needsDisplay = true
    }

    private func scrollLineToCenter(_ number: Int) {
        let clip = scrollView.contentView
        let frame = lineFrame(number)
        let viewHeight = clip.bounds.height
        var target = frame.minY - (viewHeight - frame.height) / 2
        let maxY = max(0, textView.frame.height - viewHeight)
        target = min(max(0, target), maxY)
        clip.scroll(to: NSPoint(x: 0, y: target))
        scrollView.reflectScrolledClipView(clip)
    }

    private func characterRange(ofLine number: Int) -> NSRange {
        let length = (textView.string as NSString).length
        let starts = lineStarts
        guard number >= 1, number <= starts.count else { return NSRange(location: length, length: 0) }
        let start = starts[number - 1]
        let end = number < starts.count ? starts[number] - 1 : length
        return NSRange(location: start, length: end - start)
    }

    /// Card A936. The top and the height of line `number` (from 1) in the
    /// text view: one line's height a line apart, or, while lines wrap,
    /// every row of it as the layout has it.
    fileprivate func lineFrame(_ number: Int) -> NSRect {
        let top = Theme.Code.paddingTop
        guard look.wrap, let manager = textView.layoutManager, let container = textView.textContainer else {
            return NSRect(x: 0, y: top + CGFloat(number - 1) * lineHeight, width: 0, height: lineHeight)
        }
        let length = (textView.string as NSString).length
        let range = characterRange(ofLine: number)
        guard range.location < length else {
            // The empty line after a last "\n", or the line of an empty text.
            manager.ensureLayout(for: container)
            let extra = manager.extraLineFragmentRect
            let y = extra.isEmpty ? manager.usedRect(for: container).maxY : extra.minY
            return NSRect(x: 0, y: top + y, width: 0, height: lineHeight)
        }
        // An empty line is its "\n".
        let characters = NSRange(location: range.location, length: max(1, range.length))
        let glyphs = manager.glyphRange(forCharacterRange: characters, actualCharacterRange: nil)
        guard glyphs.length > 0 else { return NSRect(x: 0, y: top + CGFloat(number - 1) * lineHeight, width: 0, height: lineHeight) }
        let first = manager.lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: nil)
        let last = manager.lineFragmentRect(forGlyphAt: NSMaxRange(glyphs) - 1, effectiveRange: nil)
        return NSRect(x: 0, y: top + first.minY, width: 0, height: max(lineHeight, last.maxY - first.minY))
    }

    // MARK: - The flash

    private func setFlash(_ number: Int) {
        clearFlash()
        flashWork?.cancel()
        guard let manager = textView.layoutManager else { return }
        let range = characterRange(ofLine: number)
        if range.length > 0 {
            manager.addTemporaryAttribute(.backgroundColor, value: Theme.Code.flash, forCharacterRange: range)
        }
        textView.flashLine = number
        textView.needsDisplay = true
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.clearFlash() }
        }
        flashWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
    }

    private func clearFlash() {
        flashWork?.cancel()
        flashWork = nil
        if let manager = textView.layoutManager, let line = textView.flashLine {
            let range = characterRange(ofLine: line)
            if range.length > 0 {
                manager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: range)
            }
        }
        textView.flashLine = nil
        textView.needsDisplay = true
    }

    // MARK: - Find

    /// The height that the find bar takes at the top of the code while it is
    /// open: the bar and its margin from the top. Zero when it is hidden.
    /// The scroll view and the gutter move down by it, so the bar never
    /// covers the first line, and the current match is scrolled below it.
    private var findBarInset: CGFloat {
        findBar.isHidden ? 0 : Theme.Code.barHeight + Theme.Code.barInset
    }

    private func updateBarInset() {
        let top = findBarInset
        if scrollView.contentInsets.top != top {
            scrollView.contentInsets = NSEdgeInsets(top: top, left: 0, bottom: 0, right: 0)
        }
        // While find is open the selection is the current match.
        textView.selectedTextAttributes = [.backgroundColor: findBar.isHidden ? Theme.Code.selection : Theme.Code.findCurrent]
        gutter.needsDisplay = true
    }

    /// How long the code rests after a key before "find" searches it again:
    /// the same pause in typing as for the names, so that each key in a
    /// large file does not search it all.
    static let searchDelay = CodeLook.declarationDelay

    /// The text was edited: the search runs again after the pause, and only
    /// its highlights and its count change. The selection and the scroll stay
    /// where the owner types, so the next key never lands on a match.
    private func searchSoon() {
        pendingSearch?.cancel()
        pendingSearch = Task { [weak self] in
            try? await Task.sleep(for: CodeView.searchDelay)
            guard !Task.isCancelled else { return }
            self?.search(selecting: false)
        }
    }

    /// A search that waits for a pause runs now: the matches are read.
    private func searchIfPending() {
        if pendingSearch != nil { search(selecting: false) }
    }

    /// `selecting`: the current match is selected and scrolled to (a new
    /// query, Return, ⌘G); false after an edit of the text.
    private func search(selecting: Bool = true) {
        pendingSearch?.cancel()
        pendingSearch = nil
        guard !findBar.isHidden else {
            matches = []
            current = nil
            updateCount()
            return
        }
        let needle = findField.stringValue
        clearMatchBackgrounds()
        guard !needle.isEmpty else {
            matches = []
            current = nil
            updateCount()
            return
        }
        let ns = textView.string as NSString
        var found: [NSRange] = []
        var start = 0
        while start < ns.length {
            let range = ns.range(of: needle, options: [.caseInsensitive], range: NSRange(location: start, length: ns.length - start))
            if range.location == NSNotFound { break }
            found.append(range)
            start = range.location + max(1, range.length)
        }
        matches = found
        if found.isEmpty {
            current = nil
        } else {
            let cursor = textView.selectedRange().location
            current = found.firstIndex(where: { $0.location >= cursor }) ?? 0
        }
        for range in found {
            textView.layoutManager?.addTemporaryAttribute(.backgroundColor, value: Theme.Code.findMatch, forCharacterRange: range)
        }
        updateCount()
        if selecting { selectCurrentMatch(scroll: true) }
    }

    private func clearMatchBackgrounds() {
        guard let manager = textView.layoutManager, let storage = textView.textStorage else { return }
        manager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: NSRange(location: 0, length: storage.length))
    }

    private func updateCount() {
        if findField.stringValue.isEmpty {
            findCount.stringValue = ""
        } else if matches.isEmpty {
            findCount.stringValue = "No results"
        } else {
            findCount.stringValue = "\( (current ?? 0) + 1) of \(matches.count)"
        }
        findBar.needsLayout = true
    }

    private func selectCurrentMatch(scroll: Bool) {
        guard let current, current < matches.count else { return }
        let range = matches[current]
        textView.setSelectedRange(range)
        if scroll { textView.scrollRangeToVisible(range) }
        updateActiveLine()
    }

    private func moveMatch(next: Bool) {
        searchIfPending()
        guard !matches.isEmpty, let current else { return }
        // After a search that an edit ran, the count names the first match
        // from the cursor, which is not selected: Cmd-G goes there first.
        if next, textView.selectedRange() != matches[current] {
            updateCount()
            selectCurrentMatch(scroll: true)
            return
        }
        let count = matches.count
        self.current = next ? (current + 1) % count : (current - 1 + count) % count
        updateCount()
        selectCurrentMatch(scroll: true)
    }

    private func closeGoToLine() {
        guard !lineBar.isHidden else { return }
        lineBar.isHidden = true
        giveKeyboardBack()
    }

    private func giveKeyboardBack() {
        if window != nil { window?.makeFirstResponder(textView) }
    }

    /// Card A922. The keyboard goes to the text. False when the view is in no window.
    func takeKeyboard() -> Bool {
        window?.makeFirstResponder(textView) ?? false
    }

    // MARK: - The actions of the field and the buttons

    @objc private func findFieldAction() {
        search()
    }

    @objc private func lineFieldAction() {
        if goToLine(lineField.stringValue) { closeGoToLine() }
    }

    @objc private func findFieldNotified(_ note: Notification) {
        if (note.object as? NSTextField) === findField { search() }
    }

    @objc private func findPreviousAction() {
        moveMatch(next: false)
    }

    @objc private func findNextAction() {
        moveMatch(next: true)
    }

    @objc private func findCloseAction() {
        closeFind()
    }

    @objc private func scrollBoundsChanged(_ note: Notification) {
        cancelPreview()
        positionCorrectionMarker()
        gutter.needsDisplay = true
    }

    @objc private func selectionChanged(_ note: Notification) {
        cancelPreview()
        updateActiveLine()
    }

    // MARK: - The gutter

    var correctionMarker: (view: NSView, offset: Int)? {
        didSet {
            oldValue?.view.removeFromSuperview()
            guard let correctionMarker else { return }
            gutter.addSubview(correctionMarker.view)
            positionCorrectionMarker()
        }
    }

    private func positionCorrectionMarker() {
        guard let (view, offset) = correctionMarker else { return }
        guard (0..<textLength).contains(offset) else { view.isHidden = true; return }
        let top: CGFloat
        if look.wrap, let layout = textView.layoutManager {
            // A wrapped name may start several rows below its line number.
            let glyph = layout.glyphIndexForCharacter(at: offset)
            let row = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            top = row.minY + textView.textContainerOrigin.y - scrollView.contentView.bounds.minY
        } else {
            top = gutterLineTop(line(at: offset))
        }
        // Share the gap after the number with the statement marker.
        let width = Theme.Code.gutterPaddingRight / 2
        let rect = NSRect(x: Theme.Code.gutterWidth - width, y: top, width: width, height: lineHeight)
        let hidden = top < findBarInset || !gutter.bounds.contains(rect)
        if view.isHidden != hidden { view.isHidden = hidden }
        if !hidden, view.frame != rect { view.frame = rect }
    }

    fileprivate var visibleLines: ClosedRange<Int> {
        let bounds = scrollView.contentView.bounds
        let total = lineCount
        if look.wrap, let manager = textView.layoutManager, let container = textView.textContainer {
            // Card A936. The lines whose rows the screen shows, as the layout has them.
            let rect = bounds.offsetBy(dx: 0, dy: -Theme.Code.paddingTop)
            let glyphs = manager.glyphRange(forBoundingRect: rect, in: container)
            let characters = manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            let first = line(at: characters.location)
            let last = min(total, line(at: NSMaxRange(characters)))
            return first...max(first, last)
        }
        let offset = bounds.origin.y
        let first = max(1, Int(floor((offset - Theme.Code.paddingTop) / lineHeight)) + 1)
        let last = min(total, Int(ceil((offset + bounds.height - Theme.Code.paddingTop) / lineHeight)) + 1)
        return first...max(first, last)
    }

    /// The top of the line `number` in the gutter. The scroll offset already
    /// holds the find bar's inset (it is minus the inset at the top), so the
    /// inset is not added again.
    func gutterLineTop(_ number: Int) -> CGFloat {
        lineFrame(number).minY - scrollView.contentView.bounds.origin.y
    }
}

// MARK: - Card A936: the guides and the definitions

extension CodeView: NSTextStorageDelegate {
    public nonisolated func textStorage(
        _ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions, range editedRange: NSRange, changeInLength delta: Int
    ) {
        guard editedMask.contains(.editedCharacters) else { return }
        MainActor.assumeIsolated {
            uncolored.append((editedRange, delta))
            forgetLines()
        }
    }
}

extension CodeView {
    /// The indent guides of the lines in `rect` (of the text view): a line
    /// of `CodeLook.guideWidth` at each step of `look.tabSize` columns of a
    /// line's indent, over all its rows. A blank line takes the indent of
    /// the next line with text.
    fileprivate func drawGuides(in rect: NSRect) {
        guard look.guides else { return }
        let column = (" " as NSString).size(withAttributes: [.font: codeFont]).width
        let step = column * CGFloat(look.tabSize)
        guard step > 0 else { return }
        let ns = text as NSString
        Theme.Color.text.withAlphaComponent(CodeLook.guideAlpha).setFill()
        for number in visibleLines {
            let frame = lineFrame(number)
            guard frame.maxY >= rect.minY, frame.minY <= rect.maxY else { continue }
            let levels = indentColumns(ofLine: number, in: ns) / max(1, look.tabSize)
            for level in 0..<levels {
                NSRect(x: CGFloat(level) * step, y: frame.minY, width: CodeLook.guideWidth, height: frame.height).fill()
            }
        }
    }

    /// The columns of the indent of line `number`: spaces count one, a tab
    /// goes to the next stop of `look.tabSize`. A blank line has the indent
    /// of the next line with text (within `CodeLook.guideLookAhead` lines).
    private func indentColumns(ofLine number: Int, in ns: NSString) -> Int {
        var current = number
        while current <= min(lineCount, number + CodeLook.guideLookAhead) {
            let range = characterRange(ofLine: current)
            var columns = 0
            var index = range.location
            var blank = true
            while index < NSMaxRange(range) {
                let unit = ns.character(at: index)
                if unit == 0x20 {
                    columns += 1
                } else if unit == 0x09 {
                    columns += look.tabSize - columns % look.tabSize
                } else if unit == 0x0D {
                    // The end of a CRLF line: no indent.
                } else {
                    blank = false
                    break
                }
                index += 1
            }
            if !blank { return columns }
            current += 1
        }
        return 0
    }

    fileprivate func isPreviewing(_ range: NSRange) -> Bool {
        workspacePreview && previewRange == range && preview != nil
    }

    fileprivate func cancelPreview() {
        if workspacePreview { textView.disarm() }
        workspacePreview = false
        jumping = false
        pendingPreview?.cancel()
        pendingPreview = nil
        previewRange = nil
        preview?.removeFromSuperview()
        preview = nil
    }

    fileprivate func hover(at point: NSPoint, command: Bool, flagsChanged: Bool = false) {
        if jumping, flagsChanged { return }
        guard definitionPath != nil, let range = nameRange(at: point) else {
            cancelPreview()
            return
        }
        let workspace = command && language == .typescript
        guard range != previewRange || (!jumping && workspace != workspacePreview) else { return }
        cancelPreview()
        previewRange = range
        workspacePreview = workspace
        let generation = textGeneration
        // A plain pointer move must not run a synchronous scan of the document.
        let reading = definitionsReading
        pendingPreview = Task { [weak self] in
            do { try await Task.sleep(for: CodeDefinitionPreview.delay) }
            catch { return }
            await reading?.value
            guard let self, !Task.isCancelled, self.textGeneration == generation, self.previewRange == range else { return }
            if workspace, let name = self.workspaceName(at: range) {
                await self.lookup(name, range: range, generation: generation)
            } else {
                self.showDefinition(range)
            }
        }
    }

    private func workspaceName(at range: NSRange) -> String? {
        guard language == .typescript, let path = definitionPath, path.hasSuffix(".ts") || path.hasSuffix(".tsx"),
              searchDefinition != nil, let spans, Self.span(covering: range.location, in: spans) == nil,
              range.length >= Limits.searchQueryMinChars, range.length <= Limits.searchQueryMaxBytes,
              let storage = textView.textStorage?.mutableString, NSMaxRange(range) <= storage.length
        else { return nil }
        let name = storage.substring(with: range)
        guard name.first?.isNumber == false, storedDefinitions?[name] == nil else { return nil }
        var previous = range.location
        while previous > 0 {
            previous -= 1
            let unit = storage.character(at: previous)
            if unit == 46 { return nil } // A member access is not a top-level declaration.
            if unit != 32 && unit != 9 { break }
        }
        return name
    }

    fileprivate func jumpToWorkspaceName(at point: NSPoint) -> Bool {
        guard let range = nameRange(at: point), let name = workspaceName(at: range) else { return false }
        cancelPreview()
        previewRange = range
        jumping = true
        let generation = textGeneration
        pendingPreview = Task { [weak self] in
            await self?.lookup(name, range: range, generation: generation)
        }
        return true
    }

    private func lookup(_ name: String, range: NSRange, generation: Int) async {
        guard !Task.isCancelled, textGeneration == generation, let searchDefinition,
              let path = definitionPath, window != nil, !isHiddenOrHasHiddenAncestor else { return }
        let answer = await searchDefinition(name, path)
        guard !Task.isCancelled, textGeneration == generation, previewRange == range, window != nil,
              !isHiddenOrHasHiddenAncestor, let answer else { return }

        if case .found(let destination, let line, let source) = answer,
           !EnvFile.isEnvFile(destination), let file = importFiles?()?.reference("\(destination):\(line)"),
           file.path.utf8.elementsEqual(destination.utf8), file.line == line {
            if jumping {
                cancelPreview()
                onImport?(file)
            } else {
                textView.arm(range)
                presentPreview(source, location: "\(destination):\(line), ⌘-click to open", range: range)
            }
        } else if jumping {
            jumping = false
            let reason = answer.explanation ?? "This definition is unavailable in Files."
            presentPreview("Go to definition", location: reason, range: range)
            NSAccessibility.post(element: self, notification: .announcementRequested,
                                 userInfo: [.announcement: reason, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        }
    }

    private func showDefinition(_ range: NSRange) {
        guard let path = definitionPath, window != nil, !isHiddenOrHasHiddenAncestor,
              let storage = textView.textStorage?.mutableString, NSMaxRange(range) <= storage.length,
              let line = storedDefinitions?[storage.substring(with: range)], line != self.line(at: range.location)
        else { return }
        let source = storage.substring(with: characterRange(ofLine: line)).trimmingCharacters(in: .whitespacesAndNewlines)
        presentPreview(source, location: "\(path):\(line), ⌘-click to open", range: range)
    }

    private func presentPreview(_ source: String, location: String, range: NSRange) {
        guard let manager = textView.layoutManager, let container = textView.textContainer else { return }
        let glyphs = manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        let origin = textView.textContainerOrigin
        let bounds = manager.boundingRect(forGlyphRange: glyphs, in: container).offsetBy(dx: origin.x, dy: origin.y)
        let anchor = convert(bounds, from: textView)
        guard let card = CodeDefinitionPreview(text: source, location: location, anchor: anchor, visible: visibleRect) else { return }
        preview = card
        addSubview(card)
    }

    public override func viewWillMove(toWindow newWindow: NSWindow?) {
        cancelPreview()
        super.viewWillMove(toWindow: newWindow)
    }

    public override func viewDidHide() {
        cancelPreview()
        super.viewDidHide()
    }

    fileprivate enum Target {
        case local(Int)
        case imported(ChatFileReference)
    }

    fileprivate func link(at point: NSPoint) -> (range: NSRange, target: Target)? {
        guard let offset = character(at: point) else { return nil }
        let ns = text as NSString
        if language == .typescript, let spans, let span = Self.span(covering: offset, in: spans) {
            if span.color == .comment { return nil }
            if span.color == .string {
                let range = NSRange(location: span.start, length: span.length)
                let line = characterRange(ofLine: line(at: offset))
                guard NSMaxRange(range) <= ns.length, NSLocationInRange(range.location, line),
                      NSMaxRange(range) <= NSMaxRange(line), let path = definitionPath,
                      let files = importFiles?() else { return nil }
                let prefix = ns.substring(with: NSRange(location: line.location, length: range.location - line.location))
                guard let module = CodeImportLink.specifier(before: prefix, literal: ns.substring(with: range)),
                      let file = CodeImportLink.target(module, from: path, files: files) else { return nil }
                return (range, .imported(file))
            }
        }
        guard let line = definitionLine(ofNameAt: offset) else { return nil }
        return (Self.name(around: offset, in: ns), .local(line))
    }

    /// The line of the definition of the name that holds the character at
    /// `offset`, in this file, when it is declared on another line; else
    /// `nil`. What a ⌘-click there opens.
    func definitionLine(ofNameAt offset: Int) -> Int? {
        let ns = text as NSString
        guard offset >= 0, offset < ns.length, Self.isNameUnit(ns.character(at: offset)) else { return nil }
        let range = Self.name(around: offset, in: ns)
        guard let line = definitions()[ns.substring(with: range)], line != self.line(at: offset) else { return nil }
        return line
    }

    /// The characters of a name around the glyph at `point`, or `nil` when the point is on no name.
    private func nameRange(at point: NSPoint) -> NSRange? {
        guard let offset = character(at: point) else { return nil }
        if language == .typescript, let spans, let span = Self.span(covering: offset, in: spans),
           span.color == .string || span.color == .comment { return nil }
        let ns = text as NSString
        guard Self.isNameUnit(ns.character(at: offset)) else { return nil }
        return Self.name(around: offset, in: ns)
    }

    private func character(at point: NSPoint) -> Int? {
        let view: NSTextView = textView
        guard let manager = view.layoutManager, let container = view.textContainer else { return nil }
        let inner = NSPoint(x: point.x - view.textContainerOrigin.x, y: point.y - view.textContainerOrigin.y)
        let glyph = manager.glyphIndex(for: inner, in: container, fractionOfDistanceThroughGlyph: nil)
        guard glyph < manager.numberOfGlyphs else { return nil }
        // The point must be on the glyph, not beyond the end of its line.
        let box = manager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
        guard box.insetBy(dx: -1, dy: 0).contains(inner) else { return nil }
        let offset = manager.characterIndexForGlyph(at: glyph)
        return offset < textLength ? offset : nil
    }

    private static func isNameUnit(_ unit: unichar) -> Bool {
        (unit >= 0x30 && unit <= 0x39) || (unit >= 0x41 && unit <= 0x5A) || (unit >= 0x61 && unit <= 0x7A) || unit == 0x5F || unit == 0x24
    }

    private static func name(around offset: Int, in ns: NSString) -> NSRange {
        var start = offset
        var end = offset + 1
        while start > 0, isNameUnit(ns.character(at: start - 1)) { start -= 1 }
        while end < ns.length, isNameUnit(ns.character(at: end)) { end += 1 }
        return NSRange(location: start, length: end - start)
    }

    /// Every name that the file declares, with the line of its first
    /// declaration (`CodeDeclarations`), read once for each text. Card
    /// A936b: read off the main thread a moment after the text changes
    /// (`readDefinitionsSoon`); a question that comes before that reads it
    /// here, which is a few milliseconds even for a file as large as the
    /// editor opens.
    private func definitions() -> [String: Int] {
        if let storedDefinitions { return storedDefinitions }
        definitionsReadCount += 1
        let found = CodeDeclarations.definitions(in: text)
        storedDefinitions = found
        return found
    }

    /// Card A936b. True once the names of the text are read, before any question.
    var hasReadDefinitions: Bool { storedDefinitions != nil }

    /// Card A936b. Reads the names of the text off the main thread once the
    /// text has rested `CodeLook.declarationDelay`, so that the first
    /// ⌘-hover after a change finds them read. A change before the end
    /// starts it again; a result for a text that changed since is dropped.
    private func readDefinitionsSoon() {
        definitionsReading?.cancel()
        textGeneration += 1
        let generation = textGeneration
        definitionsReading = Task { [weak self] in
            try? await Task.sleep(for: CodeLook.declarationDelay)
            guard !Task.isCancelled, let text = self?.text else { return }
            self?.definitionsReadCount += 1
            let found = await Task.detached(priority: .utility) { CodeDeclarations.definitions(in: text) }.value
            guard let self, self.textGeneration == generation, self.storedDefinitions == nil else { return }
            self.storedDefinitions = found
        }
    }
}

// MARK: - The text view

/// The `NSTextView` of the code: it gives the keys to `CodeView` first, it
/// pastes plain text only, and it draws the line of the cursor and the
/// flash of a jump.
private final class CodeTextView: NSTextView {
    weak var code: CodeView?
    var activeLine = 1
    var showsActiveLine = true
    var flashLine: Int?
    /// The height of one line of the code (card A916: of the view's look).
    var lineHeight = Theme.Code.lineHeight

    static func make() -> CodeTextView {
        let storage = NSTextStorage()
        let manager = NSLayoutManager()
        storage.addLayoutManager(manager)
        let container = NSTextContainer(size: NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.widthTracksTextView = false
        container.heightTracksTextView = false
        manager.addTextContainer(container)

        let view = CodeTextView(frame: .zero, textContainer: container)
        view.isRichText = false
        view.isEditable = true
        view.isSelectable = true
        view.drawsBackground = false
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = true
        view.autoresizingMask = []
        view.minSize = NSSize(width: 0, height: 0)
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.allowsUndo = true
        view.usesFindBar = false
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isAutomaticLinkDetectionEnabled = false
        view.isAutomaticDataDetectionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.textContainerInset = NSSize(width: 0, height: Theme.Code.paddingTop)
        view.insertionPointColor = Theme.Color.text
        view.selectedTextAttributes = [.backgroundColor: Theme.Code.selection]
        view.font = Theme.Code.font
        view.textColor = Theme.Code.fg
        view.lineHeight = Theme.Code.lineHeight
        return view
    }

    override func keyDown(with event: NSEvent) {
        if code?.handleKey(event) == true { return }
        super.keyDown(with: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if code?.handleKey(event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func didChangeText() {
        super.didChangeText()
        code?.textViewDidChange()
    }

    override func paste(_ sender: Any?) {
        guard let string = NSPasteboard.general.string(forType: .string) else { return }
        insertText(string, replacementRange: selectedRange())
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        let width = bounds.width
        // Card A936: a line's rows as the code view has them (several while lines wrap).
        func frame(_ number: Int) -> NSRect {
            code?.lineFrame(number) ?? NSRect(x: 0, y: textContainerInset.height + CGFloat(number - 1) * lineHeight, width: 0, height: lineHeight)
        }
        if showsActiveLine {
            let line = frame(activeLine)
            Theme.Code.activeLine.setFill()
            NSRect(x: 0, y: line.minY, width: width, height: line.height).fill()
        }
        if let flashLine {
            let line = frame(flashLine)
            Theme.Code.flash.setFill()
            NSRect(x: 0, y: line.minY, width: width, height: line.height).fill()
        }
        code?.drawGuides(in: rect)
    }

    // MARK: Card A936: ⌘ and a name

    /// The name that ⌘ arms under the pointer, underlined, with its line.
    private var armed: NSRange?
    /// The area that tells the pointer's moves (the text view keeps its own).
    private var pointerArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let pointerArea { removeTrackingArea(pointerArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        pointerArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        code?.hover(at: convert(event.locationInWindow, from: nil), command: Self.onlyCommand(event.modifierFlags))
        arm(at: convert(event.locationInWindow, from: nil), flags: event.modifierFlags)
    }

    override func flagsChanged(with event: NSEvent) {
        super.flagsChanged(with: event)
        guard let window else { return }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        code?.hover(at: point, command: Self.onlyCommand(event.modifierFlags), flagsChanged: true)
        arm(at: point, flags: event.modifierFlags)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        code?.cancelPreview()
        disarm()
    }

    /// ⌘-click on a name that the file declares elsewhere opens its line,
    /// with the flash of a jump. Any other click is the text view's.
    override func mouseDown(with event: NSEvent) {
        code?.cancelPreview()
        if Self.onlyCommand(event.modifierFlags), let code, let link = code.link(at: convert(event.locationInWindow, from: nil)) {
            disarm()
            switch link.target {
            case .local(let line): code.show(line: line, flash: true)
            case .imported(let file): code.onImport?(file)
            }
            return
        }
        if Self.onlyCommand(event.modifierFlags), code?.jumpToWorkspaceName(at: convert(event.locationInWindow, from: nil)) == true {
            disarm()
            return
        }
        super.mouseDown(with: event)
    }

    private static func onlyCommand(_ flags: NSEvent.ModifierFlags) -> Bool {
        flags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function]) == .command
    }

    /// With ⌘ held, the name under `point` that has a definition is
    /// underlined in `text`, and the pointer is a hand; else nothing is.
    private func arm(at point: NSPoint, flags: NSEvent.ModifierFlags) {
        let link = Self.onlyCommand(flags) ? code?.link(at: point) : nil
        if link == nil, let armed, Self.onlyCommand(flags), code?.isPreviewing(armed) == true {
            NSCursor.pointingHand.set()
            return
        }
        guard link?.range != armed else {
            if link != nil { NSCursor.pointingHand.set() }
            return
        }
        disarm()
        if let link { arm(link.range) }
    }

    fileprivate func arm(_ range: NSRange) {
        guard let manager = layoutManager else { return }
        armed = range
        manager.addTemporaryAttributes(
            [.underlineStyle: CodeLook.linkUnderline.rawValue, .foregroundColor: Theme.Color.text], forCharacterRange: range)
        NSCursor.pointingHand.set()
    }

    fileprivate func disarm() {
        guard let armed, let manager = layoutManager else { return }
        self.armed = nil
        guard NSMaxRange(armed) <= (textStorage?.length ?? 0) else { return }
        manager.removeTemporaryAttribute(.underlineStyle, forCharacterRange: armed)
        manager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: armed)
        NSCursor.iBeam.set()
    }
}

// MARK: - The gutter

/// The column of the line numbers, at the left of the scroll view, on the
/// black of the code. It does not scroll sideways: a scrolled view would
/// move with the text.
private final class GutterView: NSView {
    weak var code: CodeView?

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let code else { return }
        let font = code.codeFont
        let active = code.cursorLine
        let lines = code.visibleLines
        let gutterColor = Theme.Code.gutter
        let activeColor = Theme.Code.gutterActive
        for number in lines {
            let top = code.gutterLineTop(number)
            let text = "\(number)" as NSString
            let color = number == active ? activeColor : gutterColor
            let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
            let size = text.size(withAttributes: attributes)
            let x = Theme.Code.gutterWidth - Theme.Code.gutterPaddingRight - size.width
            let y = top + (code.lineHeight - size.height) / 2
            text.draw(at: NSPoint(x: x, y: y), withAttributes: attributes)
        }
    }
}

// MARK: - The bars

/// The bar of "find" and of "go to line": `raised`, corners of `barRadius`,
/// a border of 1 in `lineStrong`. Its parts lie from the left, `barGap`
/// apart, with `barPaddingX` at the sides.
private final class CodeBarView: NSView {
    private var parts: [NSView] = []

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = Theme.Color.raised.cgColor
        layer?.cornerRadius = Theme.Code.barRadius
        layer?.borderWidth = 1
        layer?.borderColor = Theme.Color.lineStrong.cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("CodeBarView is made in code")
    }

    /// Card A916. The colors of a new theme.
    func applyColors() {
        layer?.backgroundColor = Theme.Color.raised.cgColor
        layer?.borderColor = Theme.Color.lineStrong.cgColor
    }

    func addParts(_ views: [NSView]) {
        parts = views
        for view in views { addSubview(view) }
    }

    static func makeField(placeholder: String, id: String) -> NSTextField {
        let field = NSTextField()
        field.identifier = NSUserInterfaceItemIdentifier(id)
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = Theme.Font.ui(Theme.Code.barTextSize)
        field.textColor = Theme.Color.text
        field.placeholderString = placeholder
        field.usesSingleLineMode = true
        field.lineBreakMode = .byClipping
        field.cell?.isScrollable = true
        return field
    }

    static func makeIconButton(_ symbol: String, id: String) -> NSButton {
        let button = NSButton()
        button.identifier = NSUserInterfaceItemIdentifier(id)
        button.isBordered = false
        button.bezelStyle = .inline
        button.imagePosition = .imageOnly
        button.contentTintColor = Theme.Color.soft
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: Theme.Code.barMetaSize, weight: .regular))
        return button
    }

    override func layout() {
        super.layout()
        let height = bounds.height
        let paddingX = Theme.Code.barPaddingX
        let gap = Theme.Code.barGap
        let buttons = parts.compactMap { $0 as? NSButton }
        let fields = parts.compactMap { ($0 as? NSTextField).flatMap { $0.isEditable ? $0 : nil } }
        let labels = parts.compactMap { ($0 as? NSTextField).flatMap { $0.isEditable ? nil : $0 } }
        let buttonWidth: CGFloat = 18
        let metaWidth = labels.map { ceil($0.fittingSize.width) }.reduce(0, +)
        let fixed = CGFloat(max(0, parts.count - 1)) * gap + metaWidth + buttonWidth * CGFloat(buttons.count)
        var x = paddingX
        let fieldWidth = max(40, bounds.width - 2 * paddingX - fixed)
        for field in fields {
            let fieldHeight = min(height - 8, ceil(field.fittingSize.height))
            field.frame = NSRect(x: x, y: (height - fieldHeight) / 2, width: fieldWidth, height: fieldHeight)
            x += fieldWidth + gap
        }
        for label in labels {
            let width = ceil(label.fittingSize.width)
            let labelHeight = min(height - 8, ceil(label.fittingSize.height))
            label.frame = NSRect(x: x, y: (height - labelHeight) / 2, width: width, height: labelHeight)
            x += width + gap
        }
        for button in buttons {
            button.frame = NSRect(x: x, y: (height - buttonWidth) / 2, width: buttonWidth, height: buttonWidth)
            x += buttonWidth + gap
        }
    }
}

// MARK: - The fields

extension CodeView: NSTextFieldDelegate {
    public func controlTextDidChange(_ notification: Notification) {
        if (notification.object as? NSTextField) === findField { search() }
    }

    public func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if control === findField {
            if selector == #selector(NSResponder.insertNewline(_:)) {
                moveMatch(next: true)
                return true
            }
            if selector == #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)) {
                moveMatch(next: false)
                return true
            }
            if selector == #selector(NSResponder.cancelOperation(_:)) {
                closeFind()
                return true
            }
        }
        if control === lineField {
            if selector == #selector(NSResponder.insertNewline(_:)) {
                if goToLine(lineField.stringValue) { closeGoToLine() }
                return true
            }
            if selector == #selector(NSResponder.cancelOperation(_:)) {
                closeGoToLine()
                return true
            }
        }
        return false
    }
}

