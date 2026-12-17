import AppKit
import BastionKit

// Card A922. The views of the command bar, drawn as the web's (the end of
// `CommandPalette`, `Keys`, `Marked`, `FileMark` and `Toast` in
// testing-ui/app/variants/v11-palette.tsx), with the values of `Theme.Bar`
// and the colors of the theme in front of the window's `StyleModel`.

/// A view over the dock window's content that places itself at each layout
/// of the window (`DockRootView.layout`).
@MainActor
protocol DockRootOverlay: NSView {
    func place(in bounds: CGRect)
}

/// Text of the bar: one line, cut with "…" when it has no room.
@MainActor
enum PaletteText {
    static func line(_ string: String, _ font: NSFont, _ color: NSColor) -> NSAttributedString {
        NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: truncating])
    }

    /// The web's `Marked`: the characters at `hits` semibold in the match blue.
    static func marked(_ text: String, hits: [Int], size: CGFloat, color: NSColor, tokens: StyleTokens) -> NSAttributedString {
        let lit = Set(hits)
        let plain: [NSAttributedString.Key: Any] = [.font: tokens.font(size), .foregroundColor: color, .paragraphStyle: truncating]
        guard !lit.isEmpty else { return NSAttributedString(string: text, attributes: plain) }
        var bold = plain
        bold[.font] = tokens.font(size, .semibold)
        bold[.foregroundColor] = Theme.Bar.match.color()
        let result = NSMutableAttributedString()
        for (index, character) in text.enumerated() {
            result.append(NSAttributedString(string: String(character), attributes: lit.contains(index) ? bold : plain))
        }
        return result
    }

    static let truncating: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        return style
    }()

    static func width(_ text: NSAttributedString) -> CGFloat { ceil(text.size().width) }

    /// Draws one line whose middle is at `midY`, at most `width` wide. Returns the width it took.
    @discardableResult
    static func draw(_ text: NSAttributedString, x: CGFloat, midY: CGFloat, width: CGFloat? = nil) -> CGFloat {
        let size = text.size()
        let room = min(size.width, width ?? .greatestFiniteMagnitude)
        guard room > 0 else { return 0 }
        let height = ceil(size.height)
        // A line just as wide as its text: a rounded width would cut its last letter.
        text.draw(
            with: CGRect(x: x, y: (midY - height / 2).rounded(), width: room < size.width ? room : ceil(size.width), height: height),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        return room
    }

    // The web's `Keys`.

    static func keyFont() -> NSFont { .systemFont(ofSize: Theme.Bar.keySize) }

    private static func capWidth(_ key: String) -> CGFloat {
        let text = NSAttributedString(string: key, attributes: [.font: keyFont()])
        return max(Theme.Bar.keyMinWidth, width(text) + 2 * Theme.Bar.keyPaddingX)
    }

    static func keysWidth(_ keys: [String]) -> CGFloat {
        guard !keys.isEmpty else { return 0 }
        return keys.map(capWidth).reduce(0, +) + CGFloat(keys.count - 1) * Theme.Bar.keyGap
    }

    /// Draws the caps of `keys` from `x`, their middle at `midY`. Returns their width.
    @discardableResult
    static func drawKeys(_ keys: [String], quiet: Bool = false, x: CGFloat, midY: CGFloat, tokens: StyleTokens) -> CGFloat {
        var left = x
        for key in keys {
            let cap = CGRect(x: left, y: (midY - Theme.Bar.keyHeight / 2).rounded(), width: capWidth(key), height: Theme.Bar.keyHeight)
            Theme.Bar.white(tokens, quiet ? Theme.Bar.quietKeyAlpha : Theme.Bar.keyAlpha).setFill()
            NSBezierPath(roundedRect: cap, xRadius: Theme.Bar.keyRadius, yRadius: Theme.Bar.keyRadius).fill()
            let text = NSAttributedString(string: key, attributes: [.font: keyFont(), .foregroundColor: tokens.soft.color()])
            let size = text.size()
            text.draw(at: CGPoint(x: cap.midX - size.width / 2, y: cap.midY - size.height / 2))
            left = cap.maxX + Theme.Bar.keyGap
        }
        return keys.isEmpty ? 0 : left - Theme.Bar.keyGap - x
    }
}

/// The field of the bar: no border and no ground, the theme's text.
@MainActor
final class PaletteField: NSTextField {
    static let id = "palette.field"
    weak var results: PaletteListView?

    init() {
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(Self.id)
        isBordered = false
        isBezeled = false
        drawsBackground = false
        focusRingType = .none
        usesSingleLineMode = true
        lineBreakMode = .byClipping
        cell?.isScrollable = true
        cell?.wraps = false
        setAccessibilityRole(.comboBox)
        setAccessibilityExpanded(true)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func accessibilitySharedFocusElements() -> [Any]? {
        results?.accessibilitySelectedRows()
    }

    override func becomeFirstResponder() -> Bool {
        let took = super.becomeFirstResponder()
        if took, let editor = currentEditor() as? NSTextView { editor.insertionPointColor = textColor ?? .textColor }
        return took
    }
}

/// The card of the bar: its shadow and ground, the heading of a second
/// step, the field, the rows and the foot. Its frame runs `shadowRoom` past
/// the card so that the shadow is drawn; only the card takes the pointer.
@MainActor
final class PaletteCardView: NSView, DockRootOverlay {
    static let id = "palette"

    let field = PaletteField()
    let ideaButton: PaletteIdeaButton
    let scroll = NSScrollView()
    let list: PaletteListView
    private weak var controller: PaletteController?
    private let style: StyleModel

    init(controller: PaletteController, style: StyleModel) {
        self.controller = controller
        self.style = style
        list = PaletteListView(controller: controller, style: style)
        ideaButton = PaletteIdeaButton(controller)
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(Self.id)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilitySubrole(.dialog)
        setAccessibilityLabel("Command palette")
        field.results = list
        field.setAccessibilityLinkedUIElements([list])
        field.delegate = controller
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.contentView.drawsBackground = false
        scroll.documentView = list
        addSubview(scroll)
        addSubview(field)
        addSubview(ideaButton)
        applyLook()
        NotificationCenter.default.addObserver(self, selector: #selector(styleChanged(_:)), name: StyleModel.didChange, object: style)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    @objc private func styleChanged(_ note: Notification) {
        applyLook()
        needsDisplay = true
        list.needsDisplay = true
    }

    /// The card, in this view.
    var cardRect: CGRect { bounds.insetBy(dx: Theme.Bar.shadowRoom, dy: Theme.Bar.shadowRoom) }

    private var step: PaletteStep { controller?.step ?? .root }
    private var text: String { controller?.text ?? "" }
    private var hasTitle: Bool { !step.isRoot }
    /// The foot with the modes: on the first step with nothing typed.
    private var hasFoot: Bool { step.isRoot && text.isEmpty }
    private var hasSearchGlyph: Bool {
        if step.isInput { return false }
        return !(step.isRoot && text.hasPrefix(">"))
    }

    private var title: String? {
        switch step {
        case .root: return nil
        case .pick(let pick): return pick.title
        case .input(let row): return "\(PaletteController.settingsCategory): \(row.label)"
        case .previewPath: return "Project: Preview path"
        }
    }

    private var placeholder: String {
        switch step {
        case .root: return "Find a file by name. > for commands, ? for help"
        case .pick(let pick): return pick.placeholder
        case .input: return "#7AA2F7 or #7AF, or nothing for the theme's own"
        case .previewPath: return "/"
        }
    }

    private var fieldLabel: String {
        if let title { return title }
        switch text.first {
        case ">": return "Commands and settings"
        case ":": return "Go to line"
        case "@": return "Go to symbol in file"
        case "?": return "Help"
        default: return "Find a file, or type > for commands"
        }
    }

    /// The field in the theme's text and size, its placeholder in `mute`.
    private func applyLook() {
        let tokens = style.tokens
        field.font = tokens.font(Theme.Bar.fieldSize)
        ideaButton.refresh(tokens)
        field.textColor = tokens.text.color()
        (field.currentEditor() as? NSTextView)?.insertionPointColor = tokens.text.color()
        field.placeholderAttributedString = NSAttributedString(
            string: placeholder, attributes: [.font: tokens.font(Theme.Bar.fieldSize), .foregroundColor: Theme.Bar.mute(tokens)])
    }

    /// The rows changed: the heights, the placeholder and the drawing follow.
    func reload(scrollToTop: Bool) {
        applyLook()
        field.setAccessibilityLabel(fieldLabel)
        if case .pick(let pick) = step, pick.previews {
            field.setAccessibilityHelp(pick.placeholder)
        } else if case .previewPath = step {
            field.setAccessibilityHelp(controller?.note)
        } else {
            field.setAccessibilityHelp(nil)
        }
        list.reload()
        superview?.needsLayout = true
        needsLayout = true
        needsDisplay = true
        if scrollToTop {
            scroll.contentView.scroll(to: .zero)
            scroll.reflectScrolledClipView(scroll.contentView)
        }
    }

    func moveCursorToEnd() {
        guard let editor = field.currentEditor() else { return }
        editor.selectedRange = NSRange(location: (field.stringValue as NSString).length, length: 0)
    }

    // MARK: Layout

    /// The card's height for its rows, in a window `windowHeight` high.
    private func cardHeight(width: CGFloat, windowHeight: CGFloat) -> CGFloat {
        (hasTitle ? Theme.Bar.stepHeight : 0) + Theme.Bar.fieldHeight + Theme.Bar.rule + listHeight(width: width, windowHeight: windowHeight)
            + (hasFoot ? Theme.Bar.footHeight : 0)
    }

    private func listHeight(width: CGFloat, windowHeight: CGFloat) -> CGFloat {
        min(list.contentHeight(width: width), max(0, min(Theme.Bar.listMax, windowHeight - Theme.Bar.listWindowRoom)))
    }

    /// At the top of the window, in the middle: 640 wide, or the window less 48.
    func place(in bounds: CGRect) {
        let width = max(0, min(Theme.Bar.width, bounds.width - Theme.Bar.sideRoom))
        let card = CGRect(
            x: ((bounds.width - width) / 2).rounded(), y: Theme.Bar.top, width: width, height: cardHeight(width: width, windowHeight: bounds.height))
        let target = card.insetBy(dx: -Theme.Bar.shadowRoom, dy: -Theme.Bar.shadowRoom)
        if frame != target { frame = target }
        windowHeight = bounds.height
        needsLayout = true
    }

    private var windowHeight: CGFloat = 0

    override func layout() {
        super.layout()
        let card = cardRect
        var y = card.minY + (hasTitle ? Theme.Bar.stepHeight : 0)
        let fieldLeft = card.minX + Theme.Bar.paddingX + (hasSearchGlyph ? Theme.Bar.searchGlyph + Theme.Bar.fieldGap : 0) - Theme.Bar.fieldTextInset
        let fieldHeight = ceil(field.intrinsicContentSize.height)
        var fieldRight = card.maxX - Theme.Bar.paddingX
        if !ideaButton.isHidden {
            let size = ideaButton.fittingSize
            let width = min(size.width, max(0, fieldRight - fieldLeft - Theme.Bar.fieldGap))
            ideaButton.frame = CGRect(x: fieldRight - width, y: (y + (Theme.Bar.fieldHeight - size.height) / 2).rounded(), width: width, height: size.height)
            fieldRight = ideaButton.frame.minX - Theme.Bar.fieldGap
        }
        field.frame = CGRect(
            x: fieldLeft, y: (y + (Theme.Bar.fieldHeight - fieldHeight) / 2).rounded(), width: max(0, fieldRight - fieldLeft),
            height: fieldHeight)
        y += Theme.Bar.fieldHeight + Theme.Bar.rule
        let height = listHeight(width: card.width, windowHeight: windowHeight > 0 ? windowHeight : superview?.bounds.height ?? 0)
        scroll.frame = CGRect(x: card.minX, y: y, width: card.width, height: height)
        list.frame = CGRect(x: 0, y: 0, width: card.width, height: list.contentHeight(width: card.width))
    }

    /// Only the card takes the pointer: its shadow lets it through.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let superview, cardRect.contains(convert(point, from: superview)) else { return nil }
        return super.hitTest(point) ?? self
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        let tokens = style.tokens
        let card = cardRect
        let ground = Theme.Bar.ground(tokens)
        let mute = Theme.Bar.mute(tokens)
        Depth.outer(Theme.Bar.shadows, of: card, radius: Theme.Bar.radius, fill: ground)
        Theme.Bar.white(tokens, Theme.Bar.ringAlpha).setFill()
        NSBezierPath(roundedRect: card.insetBy(dx: -1, dy: -1), xRadius: Theme.Bar.radius + 1, yRadius: Theme.Bar.radius + 1).fill()
        ground.setFill()
        NSBezierPath(roundedRect: card, xRadius: Theme.Bar.radius, yRadius: Theme.Bar.radius).fill()

        var y = card.minY
        let small = tokens.font(Theme.Bar.smallSize)
        if let title {
            // `h-8 pt-2`: the line sits in the lower 24.
            let middle = y + Theme.Bar.stepTop + (Theme.Bar.stepHeight - Theme.Bar.stepTop) / 2
            let back = PaletteText.line("back", small, mute)
            let backWidth = PaletteText.width(back)
            let keys = PaletteText.keysWidth(["⌫"])
            let right = card.maxX - Theme.Bar.paddingX
            PaletteText.draw(back, x: right - backWidth, midY: middle)
            PaletteText.drawKeys(["⌫"], quiet: true, x: right - backWidth - Theme.Bar.keysTextGap - keys, midY: middle, tokens: tokens)
            let room = right - backWidth - Theme.Bar.keysTextGap - keys - Theme.Bar.fieldGap - (card.minX + Theme.Bar.paddingX)
            PaletteText.draw(PaletteText.line(title, small, mute), x: card.minX + Theme.Bar.paddingX, midY: middle, width: room)
            y += Theme.Bar.stepHeight
        }
        if hasSearchGlyph {
            let box = CGRect(x: card.minX + Theme.Bar.paddingX, y: y, width: Theme.Bar.searchGlyph, height: Theme.Bar.fieldHeight)
            PaletteGlyph.search.draw(in: box, size: Theme.Bar.searchGlyph, color: mute)
        }
        y += Theme.Bar.fieldHeight
        tokens.lineColor.setFill()
        CGRect(x: card.minX, y: y, width: card.width, height: Theme.Bar.rule).fill()
        if hasFoot { drawFoot(in: CGRect(x: card.minX, y: card.maxY - Theme.Bar.footHeight, width: card.width, height: Theme.Bar.footHeight), tokens) }
    }

    /// The web's foot: the modes at the left, the help at the right, a line over them.
    private func drawFoot(in rect: CGRect, _ tokens: StyleTokens) {
        let mute = Theme.Bar.mute(tokens)
        let small = tokens.font(Theme.Bar.smallSize)
        tokens.lineColor.setFill()
        CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: Theme.Bar.rule).fill()
        let middle = rect.midY
        var x = rect.minX + Theme.Bar.paddingX
        for (key, words) in [(">", "commands and settings"), (":", "line"), ("@", "symbol")] {
            x += PaletteText.drawKeys([key], quiet: true, x: x, midY: middle, tokens: tokens) + Theme.Bar.keysTextGap
            x += PaletteText.draw(PaletteText.line(words, small, mute), x: x, midY: middle) + Theme.Bar.footGap
        }
        let help = PaletteText.line("type ? for help", small, mute)
        let helpWidth = PaletteText.width(help)
        let right = rect.maxX - Theme.Bar.paddingX
        guard right - helpWidth - Theme.Bar.keysTextGap - Theme.Bar.helpGlyph >= x else { return }
        PaletteText.draw(help, x: right - helpWidth, midY: middle)
        let glyph = CGRect(
            x: right - helpWidth - Theme.Bar.keysTextGap - Theme.Bar.helpGlyph, y: middle - Theme.Bar.helpGlyph / 2, width: Theme.Bar.helpGlyph,
            height: Theme.Bar.helpGlyph)
        PaletteGlyph.help.draw(in: glyph, size: Theme.Bar.helpGlyph, color: mute)
    }

    // MARK: Motion

    /// The web's entrance: from 6 higher, at a scale of 0.985 and clear, to its place in 0.14 s.
    func appear() {
        wantsLayer = true
        let final = frame.origin
        alphaValue = 0
        setFrameOrigin(CGPoint(x: final.x, y: final.y - Theme.Bar.rise))
        let ease = CAMediaTimingFunction(controlPoints: 0.2, 0, 0, 1)
        if let layer {
            let middle = CGPoint(x: bounds.midX, y: bounds.midY)
            var start = CATransform3DMakeTranslation(-middle.x, -middle.y, 0)
            start = CATransform3DConcat(start, CATransform3DMakeScale(Theme.Bar.startScale, Theme.Bar.startScale, 1))
            start = CATransform3DConcat(start, CATransform3DMakeTranslation(middle.x, middle.y, 0))
            let grow = CABasicAnimation(keyPath: "transform")
            grow.fromValue = NSValue(caTransform3D: start)
            grow.toValue = NSValue(caTransform3D: CATransform3DIdentity)
            grow.duration = Theme.Bar.appear
            grow.timingFunction = ease
            layer.add(grow, forKey: "appear")
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Theme.Bar.appear
            context.timingFunction = ease
            animator().alphaValue = 1
            animator().setFrameOrigin(final)
        }
    }
}

/// The rows of the bar, in its scroll view: the web's list (857), with a
/// note in place of rows, the headings of the groups, and the rows.
@MainActor
final class PaletteListView: NSView {
    static let id = "palette.list"

    enum Part: Equatable {
        case note(CGRect)
        case heading(String, CGRect)
        case row(Int, CGRect)
    }

    private weak var controller: PaletteController?
    private let style: StyleModel
    /// The parts laid out for `laidWidth`.
    private(set) var parts: [Part] = []
    private var laidWidth: CGFloat = -1
    private var height: CGFloat = 0
    /// The gear under the pointer, and the row or gear the pointer pressed.
    private var hoveredGear: Int?
    private var pressed: (row: Int, gear: Bool)?
    private var accessibleGear: PaletteActionElement?
    private var accessibleRows: [Int: PaletteActionElement] = [:]
    private var accessibleText: [Int: NSAccessibilityElement] = [:]
    private var accessibleSelection: Int?
    private var workspace: ReviewController.Key?

    init(controller: PaletteController, style: StyleModel) {
        self.controller = controller
        self.style = style
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(Self.id)
        setAccessibilityElement(true)
        setAccessibilityRole(.list)
        setAccessibilityLabel("Command palette results")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    private var items: [PaletteItem] { controller?.items ?? [] }

    /// The rows changed: they are laid out again at the next ask.
    func reload() {
        laidWidth = -1
        hoveredGear = nil
        pressed = nil
        workspace = controller?.owner?.review?.key
        accessibleRows.removeAll()
        accessibleText.removeAll()
        updateSelection()
        NSAccessibility.post(element: self, notification: .layoutChanged)
        needsDisplay = true
    }

    func selectionChanged() {
        updateSelection()
        needsDisplay = true
    }

    // MARK: Accessibility

    /// Only the information drawn on a result. In particular neither its key
    /// nor any surrounding file contents belong in its accessible description.
    private func spoken(_ item: PaletteItem) -> String {
        var words = [item.label]
        if case .content(let kind) = item.glyph { words.insert(kind.rawValue, at: 0) }
        if case .mode(let prefix) = item.glyph { words.append(prefix) }
        if let detail = item.detail { words.append(detail) }
        if let aside = item.aside {
            if case .line(let line) = aside { words.append("Line \(line)") }
            else { words.append(asideText(aside, style.tokens).string) }
        }
        if !item.keys.isEmpty { words.append(item.keys.joined()) }
        if item.checked { words.append("Checked") }
        return words.joined(separator: ", ")
    }

    private func updateSelection() {
        guard let controller, let card = controller.card, card.list === self else { return }
        let index = controller.selected
        if let old = accessibleSelection, old != index, let row = accessibleRows.removeValue(forKey: old) {
            row.setAccessibilitySelected(false)
            row.setAccessibilityEnabled(false)
        }
        accessibleGear?.setAccessibilityEnabled(false)
        accessibleGear = nil
        accessibleSelection = items.indices.contains(index) ? index : nil
        accessibleRows[index]?.setAccessibilitySelected(true)
        let description = accessibleSelection.map { spoken(items[$0]) } ?? controller.note ?? "No results"
        card.field.setAccessibilityValueDescription(description)
        NSAccessibility.post(element: self, notification: .selectedRowsChanged)
        NSAccessibility.post(element: card.field, notification: .valueChanged)
    }

    /// Selection can bring an offscreen option into view. A press must
    /// already be on screen and still belong to this opening and query.
    private func available(_ index: Int) -> PaletteController? {
        guard let controller, let card = controller.card, card.list === self,
              let owner = controller.owner, let window, owner.window === window,
              owner.review?.key == workspace, !owner.root.hasSheet,
              window.attachedSheet == nil, NSApp.modalWindow == nil,
              !isHiddenOrHasHiddenAncestor, !visibleRect.isEmpty, card.field.isEnabled, !card.field.isHidden,
              card.field.stringValue.utf8.elementsEqual(controller.text.utf8),
              items.indices.contains(index), items[index].contentAvailable?() != false else { return nil }
        let item = items[index]
        if controller.step.isRoot, item.key == "show.local" {
            guard item.contentAvailable != nil, let fresh = controller.showLink()?.items.first,
                  fresh.key == item.key, fresh.label.utf8.elementsEqual(item.label.utf8) else { return nil }
        } else if item.key == "overview.talk" {
            guard item.contentAvailable != nil else { return nil }
        } else if controller.step.isRoot, controller.text.hasPrefix(">"), item.gear == nil,
                  !controller.commands().contains(where: { $0.id == item.key }) { return nil }
        return controller
    }

    private func action(_ index: Int, gear: Bool) -> PaletteActionElement {
        let element = PaletteActionElement { [weak self, generation = controller?.rowGeneration] in
            guard let self, self.controller?.rowGeneration == generation, let controller = self.available(index),
                  let row = self.rect(ofRow: index), self.visibleRect.intersects(row) else { return false }
            if gear {
                guard controller.selected == index, let open = self.items[index].gear,
                      let rect = self.gearRect(self.items[index], in: row), self.visibleRect.intersects(rect) else { return false }
                open()
            } else {
                let item = self.items[index]
                let select: Bool
                if case .content = item.glyph { select = true } else { select = item.key == "overview.talk" }
                if select && controller.selected != index {
                    controller.hover(index)
                    // Selection notifications can replace the query or close the palette.
                    guard controller.rowGeneration == generation, controller.selected == index,
                          self.available(index) === controller, let rect = self.rect(ofRow: index),
                          self.visibleRect.intersects(rect) else { return false }
                }
                controller.run(index)
            }
            return true
        }
        element.setAccessibilityParent(self)
        element.setAccessibilityEnabled(true)
        element.setAccessibilityRole(gear ? .button : .row)
        element.setAccessibilityLabel(gear ? "Open \(items[index].label) in Settings" : spoken(items[index]))
        if !gear {
            element.setAccessibilityIndex(index)
            element.setAccessibilitySelected(index == accessibleSelection)
        }
        return element
    }

    /// Keep a row's identity while VoiceOver moves from the list to that
    /// option. Use the same rectangles as drawing and pointer hit testing.
    private func option(_ index: Int, _ frame: CGRect) -> PaletteActionElement {
        let row = accessibleRows[index] ?? action(index, gear: false)
        accessibleRows[index] = row
        row.setAccessibilityFrameInParentSpace(frame)
        return row
    }

    private func elements(onlyRows: Bool, visible: Bool) -> [NSAccessibilityElement] {
        guard controller?.card?.list === self, !isHiddenOrHasHiddenAncestor else { return [] }
        layOut(bounds.width)
        var children: [NSAccessibilityElement] = []
        if !onlyRows, let index = accessibleSelection, let row = rect(ofRow: index),
           let rect = gearRect(items[index], in: row), visibleRect.intersects(rect) {
            let button = accessibleGear ?? action(index, gear: true)
            button.setAccessibilityFrameInParentSpace(rect)
            accessibleGear = button
            children.append(button)
        }
        for (offset, part) in parts.enumerated() {
            switch part {
            case .row(let index, let rect):
                if !visible || visibleRect.intersects(rect) { children.append(option(index, rect)) }
            case .heading(_, let rect), .note(let rect):
                guard !onlyRows, !visible || visibleRect.intersects(rect) else { continue }
                let element = accessibleText[offset] ?? NSAccessibilityElement()
                element.setAccessibilityParent(self)
                element.setAccessibilityRole(.staticText)
                if case .heading(let title, _) = part {
                    if #available(macOS 26, *) { element.setAccessibilityRole(NSAccessibility.Role(rawValue: "AXHeading")) }
                    else { element.setAccessibilityRoleDescription("Heading") }
                    element.setAccessibilityLabel(title)
                } else {
                    element.setAccessibilityLabel(controller?.note)
                }
                element.setAccessibilityFrameInParentSpace(rect)
                accessibleText[offset] = element
                children.append(element)
            }
        }
        return children
    }

    override func accessibilityChildren() -> [Any]? { elements(onlyRows: false, visible: false) }
    override func accessibilityVisibleChildren() -> [Any]? { elements(onlyRows: false, visible: true) }
    override func accessibilityRows() -> [Any]? { elements(onlyRows: true, visible: false) }
    override func accessibilityVisibleRows() -> [Any]? { elements(onlyRows: true, visible: true) }
    override func accessibilityRowCount() -> Int { controller?.card?.list === self ? items.count : 0 }

    override func accessibilitySelectedRows() -> [Any]? {
        guard controller?.card?.list === self, !isHiddenOrHasHiddenAncestor,
              let index = accessibleSelection, let rect = rect(ofRow: index) else { return [] }
        return [option(index, rect)]
    }

    override func accessibilitySelectedChildren() -> [Any]? { accessibilitySelectedRows() }

    override func setAccessibilitySelectedRows(_ rows: [Any]?) {
        guard rows?.count == 1, let row = rows?.first as? PaletteActionElement, row.isAccessibilityEnabled(),
              accessibleRows[row.accessibilityIndex()] === row,
              let controller = available(row.accessibilityIndex()) else { return }
        controller.hover(row.accessibilityIndex())
        showSelected()
    }

    override func setAccessibilitySelectedChildren(_ children: [Any]?) {
        setAccessibilitySelectedRows(children)
    }

    /// The height of the parts at `width`: the list's `p-1.5`, a note, the headings and the rows.
    func contentHeight(width: CGFloat) -> CGFloat {
        layOut(width)
        return height
    }

    private func layOut(_ width: CGFloat) {
        guard width != laidWidth else { return }
        laidWidth = width
        parts = []
        let pad = Theme.Bar.listPadding
        let inner = max(0, width - 2 * pad)
        var y = pad
        if let note = controller?.note {
            let tokens = style.tokens
            let textWidth = max(1, inner - 2 * Theme.Bar.rowPaddingX - noteGlyphRoom)
            let text = NSAttributedString(string: note, attributes: [.font: tokens.font(Theme.Bar.noteSize)])
            let needed = ceil(text.boundingRect(with: CGSize(width: textWidth, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin]).height)
            let rect = CGRect(x: pad, y: y, width: inner, height: max(Theme.Bar.noteHeight, needed + 2 * Theme.Bar.listPadding))
            parts.append(.note(rect))
            y = rect.maxY
        }
        var group: String?
        for (index, item) in items.enumerated() {
            if let heading = item.group, heading != group {
                let top = index == 0 ? Theme.Bar.headingTopFirst : Theme.Bar.headingTop
                let rect = CGRect(x: pad, y: y, width: inner, height: top + Theme.Bar.headingLine + Theme.Bar.headingBottom)
                parts.append(.heading(heading, rect))
                y = rect.maxY
            }
            group = item.group
            let rect = CGRect(x: pad, y: y, width: inner, height: Theme.Bar.rowHeight)
            parts.append(.row(index, rect))
            y = rect.maxY
        }
        height = y + pad
    }

    /// The room of the return glyph before a note of a step that asks for a value.
    private var noteGlyphRoom: CGFloat {
        if controller?.step.isInput == true { return Theme.Bar.returnGlyph + Theme.Bar.rowGap }
        return 0
    }

    func rect(ofRow row: Int) -> CGRect? {
        layOut(bounds.width)
        for case .row(let index, let rect) in parts where index == row { return rect }
        return nil
    }

    /// The selected row comes into view, as the web's `scrollIntoView({ block: "nearest" })`.
    func showSelected() {
        guard let controller, let rect = rect(ofRow: controller.selected) else { return }
        scrollToVisible(rect)
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        layOut(bounds.width)
        let tokens = style.tokens
        let mute = Theme.Bar.mute(tokens)
        let selected = controller?.selected
        for part in parts {
            switch part {
            case .note(let rect):
                guard rect.intersects(dirtyRect), let note = controller?.note else { continue }
                var x = rect.minX + Theme.Bar.rowPaddingX
                if noteGlyphRoom > 0 {
                    let box = CGRect(x: x, y: rect.midY - Theme.Bar.returnGlyph / 2, width: Theme.Bar.returnGlyph, height: Theme.Bar.returnGlyph)
                    PaletteGlyph.enter.draw(in: box, size: Theme.Bar.returnGlyph, color: mute)
                    x += noteGlyphRoom
                }
                let text = NSAttributedString(string: note, attributes: [.font: tokens.font(Theme.Bar.noteSize), .foregroundColor: mute])
                let width = rect.maxX - Theme.Bar.rowPaddingX - x
                let height = ceil(text.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin]).height)
                text.draw(with: CGRect(x: x, y: (rect.midY - height / 2).rounded(), width: width, height: height), options: [.usesLineFragmentOrigin])
            case .heading(let name, let rect):
                guard rect.intersects(dirtyRect) else { continue }
                let middle = rect.maxY - Theme.Bar.headingBottom - Theme.Bar.headingLine / 2
                PaletteText.draw(
                    PaletteText.line(name, tokens.font(Theme.Bar.smallSize), mute), x: rect.minX + Theme.Bar.rowPaddingX, midY: middle,
                    width: rect.width - 2 * Theme.Bar.rowPaddingX)
            case .row(let index, let rect):
                guard rect.intersects(dirtyRect), items.indices.contains(index) else { continue }
                drawRow(items[index], in: rect, selected: index == selected, gearHovered: hoveredGear == index, tokens)
            }
        }
    }

    /// The parts at the right of a row: the value, the keys, the check, the gear.
    private struct Right {
        var width: CGFloat = 0
        var maxX: CGFloat = 0
    }

    private func asideText(_ aside: PaletteItem.Aside, _ tokens: StyleTokens) -> NSAttributedString {
        let mute = Theme.Bar.mute(tokens)
        switch aside {
        case .text(let text): return PaletteText.line(text, tokens.font(Theme.Bar.detailSize), mute)
        case .line(let line):
            return PaletteText.line("\(line)", .monospacedDigitSystemFont(ofSize: Theme.Bar.detailSize, weight: .regular), mute)
        case .toggle(let on):
            return PaletteText.line(on ? "On" : "Off", tokens.font(Theme.Bar.chipSize), on ? Theme.Bar.match.color() : mute)
        case .color(_, let hex): return PaletteText.line(hex, tokens.monoFont(Theme.Bar.codeSize), mute)
        }
    }

    private func asideWidth(_ aside: PaletteItem.Aside, _ tokens: StyleTokens) -> CGFloat {
        let text = PaletteText.width(asideText(aside, tokens))
        switch aside {
        case .text: return min(text, Theme.Bar.asideMax)
        case .line: return text
        case .toggle: return text + 2 * Theme.Bar.chipPaddingX
        case .color: return Theme.Bar.swatch + Theme.Bar.keysTextGap + text
        }
    }

    private func glyphWidth(_ glyph: PaletteItem.Glyph) -> CGFloat {
        switch glyph {
        case .file, .content: return Theme.Bar.fileGlyph
        case .hash: return Theme.Bar.hashGlyph
        case .at: return Theme.Bar.atGlyph
        case .mode: return Theme.Bar.fileGlyph
        }
    }

    /// Where the gear of a row is, when it has one.
    private func gearRect(_ item: PaletteItem, in rect: CGRect) -> CGRect? {
        guard item.gear != nil else { return nil }
        let right = rect.maxX - Theme.Bar.rowPaddingX + Theme.Bar.gearOverlap
        return CGRect(x: right - Theme.Bar.gear, y: rect.midY - Theme.Bar.gear / 2, width: Theme.Bar.gear, height: Theme.Bar.gear)
    }

    private func drawRow(_ item: PaletteItem, in rect: CGRect, selected: Bool, gearHovered: Bool, _ tokens: StyleTokens) {
        let mute = Theme.Bar.mute(tokens)
        if selected {
            Theme.Bar.press(tokens).setFill()
            NSBezierPath(roundedRect: rect, xRadius: Theme.Bar.rowRadius, yRadius: Theme.Bar.rowRadius).fill()
        }
        let content = rect.insetBy(dx: Theme.Bar.rowPaddingX, dy: 0)
        let middle = rect.midY

        // The right, from its end: the gear (whose room is kept also while it is not shown), the check, the keys, the value.
        var right = content.maxX
        if let gear = gearRect(item, in: rect) {
            if selected || gearHovered {
                if gearHovered {
                    Theme.Bar.white(tokens, Theme.Bar.gearHoverAlpha).setFill()
                    NSBezierPath(roundedRect: gear, xRadius: Theme.Bar.gearRadius, yRadius: Theme.Bar.gearRadius).fill()
                }
                PaletteGlyph.settings.draw(in: gear, size: Theme.Bar.gearGlyph, color: gearHovered ? tokens.text.color() : mute)
            }
            right = gear.minX - Theme.Bar.asideGap
        }
        if item.checked {
            let box = CGRect(x: right - Theme.Bar.checkGlyph, y: middle - Theme.Bar.checkGlyph / 2, width: Theme.Bar.checkGlyph, height: Theme.Bar.checkGlyph)
            PaletteGlyph.check.draw(in: box, size: Theme.Bar.checkGlyph, color: tokens.text.color())
            right = box.minX - Theme.Bar.asideGap
        }
        if !item.keys.isEmpty {
            let width = PaletteText.keysWidth(item.keys)
            PaletteText.drawKeys(item.keys, x: right - width, midY: middle, tokens: tokens)
            right -= width + Theme.Bar.asideGap
        }
        if let aside = item.aside {
            let width = asideWidth(aside, tokens)
            drawAside(aside, x: right - width, width: width, midY: middle, tokens)
            right -= width + Theme.Bar.asideGap
        }
        // `pl-3` of the right part, and the row's gap before it.
        let end = right + Theme.Bar.asideGap - Theme.Bar.asideLead - Theme.Bar.rowGap

        var x = content.minX
        if let glyph = item.glyph {
            let width = glyphWidth(glyph)
            let box = CGRect(x: x, y: middle - width / 2, width: width, height: width)
            switch glyph {
            case .file(let path): PaletteGlyph.file(path).draw(in: box, size: Theme.Bar.fileGlyph, color: mute, stroke: Theme.Bar.fileStroke)
            case .hash: PaletteGlyph.hash.draw(in: box, size: Theme.Bar.hashGlyph, color: mute)
            case .at: PaletteGlyph.at.draw(in: box, size: Theme.Bar.atGlyph, color: mute)
            case .content(let kind):
                let config = NSImage.SymbolConfiguration(pointSize: width, weight: .regular).applying(.init(paletteColors: [mute]))
                NSImage(systemSymbolName: kind.symbol, accessibilityDescription: nil)?.withSymbolConfiguration(config)?.draw(in: box)
            case .mode(let sign):
                let text = NSAttributedString(string: sign, attributes: [.font: tokens.monoFont(Theme.Bar.modeSize), .foregroundColor: tokens.soft.color()])
                let size = text.size()
                text.draw(at: CGPoint(x: box.midX - size.width / 2, y: middle - size.height / 2))
            }
            x += width + Theme.Bar.rowGap
        }
        let label = PaletteText.marked(item.label, hits: item.hits, size: Theme.Bar.labelSize, color: tokens.text.color(), tokens: tokens)
        var labelRoom = max(0, end - x)
        if item.detail != nil { labelRoom = min(labelRoom, (content.width * Theme.Bar.labelShare).rounded(.down)) }
        x += PaletteText.draw(label, x: x, midY: middle, width: labelRoom) + Theme.Bar.rowGap
        if let detail = item.detail, end - x > 0 {
            let text = PaletteText.marked(detail, hits: item.detailHits, size: Theme.Bar.detailSize, color: mute, tokens: tokens)
            PaletteText.draw(text, x: x, midY: middle, width: end - x)
        }
    }

    private func drawAside(_ aside: PaletteItem.Aside, x: CGFloat, width: CGFloat, midY: CGFloat, _ tokens: StyleTokens) {
        let text = asideText(aside, tokens)
        switch aside {
        case .text, .line:
            PaletteText.draw(text, x: x, midY: midY, width: width)
        case .toggle(let on):
            let chip = CGRect(x: x, y: (midY - Theme.Bar.chipHeight / 2).rounded(), width: width, height: Theme.Bar.chipHeight)
            (on ? Theme.Bar.chipOn.color(Theme.Bar.chipOnAlpha) : Theme.Bar.white(tokens, Theme.Bar.chipOffAlpha)).setFill()
            NSBezierPath(roundedRect: chip, xRadius: Theme.Bar.chipRadius, yRadius: Theme.Bar.chipRadius).fill()
            PaletteText.draw(text, x: x + Theme.Bar.chipPaddingX, midY: midY)
        case .color(let color, _):
            let swatch = CGRect(x: x, y: (midY - Theme.Bar.swatch / 2).rounded(), width: Theme.Bar.swatch, height: Theme.Bar.swatch)
            (color?.color() ?? .clear).setFill()
            NSBezierPath(roundedRect: swatch, xRadius: Theme.Bar.swatchRadius, yRadius: Theme.Bar.swatchRadius).fill()
            Depth.band(of: swatch, radius: Theme.Bar.swatchRadius, inset: 1, color: Theme.Bar.white(tokens, Theme.Bar.swatchRingAlpha))
            PaletteText.draw(text, x: swatch.maxX + Theme.Bar.keysTextGap, midY: midY)
        }
    }

    // MARK: The pointer

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    /// The row at `point`, and whether the point is on its gear.
    private func hit(_ point: CGPoint) -> (row: Int, gear: Bool)? {
        layOut(bounds.width)
        for case .row(let index, let rect) in parts where rect.contains(point) {
            guard items.indices.contains(index) else { return nil }
            return (index, gearRect(items[index], in: rect)?.contains(point) ?? false)
        }
        return nil
    }

    override func mouseMoved(with event: NSEvent) {
        let found = hit(convert(event.locationInWindow, from: nil))
        let gear = found.flatMap { $0.gear ? $0.row : nil }
        if gear != hoveredGear {
            hoveredGear = gear
            needsDisplay = true
        }
        if let row = found?.row { controller?.hover(row) }
    }

    override func mouseExited(with event: NSEvent) {
        guard hoveredGear != nil else { return }
        hoveredGear = nil
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        pressed = hit(convert(event.locationInWindow, from: nil))
        if let row = pressed?.row { controller?.hover(row) }
    }

    /// A click runs the row (the web's `onClick`), or opens its setting in the Settings window from its gear.
    override func mouseUp(with event: NSEvent) {
        guard let down = pressed, let up = hit(convert(event.locationInWindow, from: nil)), up == down else {
            pressed = nil
            return
        }
        pressed = nil
        let item = items[up.row]
        if up.gear, let gear = item.gear {
            gear()
        } else {
            controller?.run(up.row)
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private final class PaletteActionElement: NSAccessibilityElement {
    private let press: @MainActor @Sendable () -> Bool

    init(press: @escaping @MainActor @Sendable () -> Bool) {
        self.press = press
        super.init()
    }

    override func accessibilityPerformPress() -> Bool {
        guard Thread.isMainThread, isAccessibilityEnabled() else { return false }
        return MainActor.assumeIsolated(press)
    }
}

/// The web's `Toast`: a short line at the foot of the window after a
/// setting changed, or when a value is refused. It lets the pointer through.
/// A problem of the app (`isProblem`) has the sign of an alert in place of
/// the check, and wraps to at most `Theme.Bar.problemLines` lines of at
/// most `problemMaxWidth`, the sign beside the first: a long message is read
/// whole, not cut at one line.
@MainActor
final class PaletteToastView: NSView, DockRootOverlay {
    static let id = "palette.toast"
    let text: String
    let isProblem: Bool
    private let style: StyleModel

    init(text: String, style: StyleModel, isProblem: Bool = false) {
        self.text = text
        self.isProblem = isProblem
        self.style = style
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(Self.id)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(text)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    private var line: NSAttributedString {
        let tokens = style.tokens
        let font = tokens.font(Theme.Bar.toastSize)
        guard isProblem else { return PaletteText.line(text, font, tokens.text.color()) }
        let wrapping = NSMutableParagraphStyle()
        wrapping.lineBreakMode = .byWordWrapping
        return NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: tokens.text.color(), .paragraphStyle: wrapping])
    }

    /// The sign, the gap and the paddings: the pill's width beside its text.
    private static let chrome = 2 * Theme.Bar.toastPaddingX + Theme.Bar.toastCheck + Theme.Bar.toastGap

    /// The height of one line of the text.
    private var lineHeight: CGFloat {
        ceil(NSAttributedString(string: "X", attributes: [.font: style.tokens.font(Theme.Bar.toastSize)]).size().height)
    }

    /// The height of the text at `width`: one line, or for a problem up to `problemLines`.
    private func textHeight(width: CGFloat) -> CGFloat {
        guard isProblem, width > 0 else { return lineHeight }
        let wrapped = ceil(line.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin]).height)
        return min(max(wrapped, lineHeight), CGFloat(Theme.Bar.problemLines) * lineHeight)
    }

    private var pillRect: CGRect { bounds.insetBy(dx: Theme.Bar.shadowRoom, dy: Theme.Bar.shadowRoom) }

    func place(in bounds: CGRect) {
        let room = max(0, bounds.width - Theme.Bar.sideRoom)
        let width = min(Self.chrome + PaletteText.width(line), isProblem ? min(room, Theme.Bar.problemMaxWidth) : room)
        // One line is the web's 36; each more line adds its height.
        let height = Theme.Bar.toastHeight + textHeight(width: width - Self.chrome) - lineHeight
        let pill = CGRect(
            x: ((bounds.width - width) / 2).rounded(), y: bounds.height - Theme.Bar.toastBottom - height, width: width, height: height)
        let target = pill.insetBy(dx: -Theme.Bar.shadowRoom, dy: -Theme.Bar.shadowRoom)
        if frame != target, !isMoving { frame = target }
    }

    /// True while it comes in from below.
    private var isMoving = false

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let tokens = style.tokens
        let pill = pillRect
        guard !pill.isNull, !pill.isEmpty else { return }
        let ground = Theme.Bar.ground(tokens)
        Depth.outer(Theme.Bar.shadows, of: pill, radius: Theme.Bar.toastRadius, fill: ground)
        Theme.Bar.white(tokens, Theme.Bar.ringAlpha).setFill()
        NSBezierPath(roundedRect: pill.insetBy(dx: -1, dy: -1), xRadius: Theme.Bar.toastRadius + 1, yRadius: Theme.Bar.toastRadius + 1).fill()
        ground.setFill()
        NSBezierPath(roundedRect: pill, xRadius: Theme.Bar.toastRadius, yRadius: Theme.Bar.toastRadius).fill()
        var x = pill.minX + Theme.Bar.toastPaddingX
        let width = pill.maxX - Theme.Bar.toastPaddingX - x - Theme.Bar.toastCheck - Theme.Bar.toastGap
        let height = textHeight(width: width)
        let top = (pill.midY - height / 2).rounded()
        // The sign beside the first line.
        let firstMid = top + lineHeight / 2
        let check = CGRect(x: x, y: firstMid - Theme.Bar.toastCheck / 2, width: Theme.Bar.toastCheck, height: Theme.Bar.toastCheck)
        let (glyph, color) = isProblem ? (PaletteGlyph.alert, Theme.Bar.red) : (PaletteGlyph.check, Theme.Bar.green)
        glyph.draw(in: check, size: Theme.Bar.toastCheck, color: color.color(), stroke: Theme.Bar.toastStroke)
        x = check.maxX + Theme.Bar.toastGap
        if isProblem {
            line.draw(with: CGRect(x: x, y: top, width: width, height: height), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        } else {
            PaletteText.draw(line, x: x, midY: pill.midY, width: width)
        }
    }

    /// In from 6 lower and clear, in 0.16 s; at once when nothing moves (`Motion`: "Less", or the Mac's "Reduce motion").
    func appear() {
        guard Motion.moves else { return }
        wantsLayer = true
        let final = frame.origin
        alphaValue = 0
        isMoving = true
        setFrameOrigin(CGPoint(x: final.x, y: final.y + Theme.Bar.rise))
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Theme.Bar.toastIn
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0, 0, 1)
            animator().alphaValue = 1
            animator().setFrameOrigin(final)
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated { self?.isMoving = false }
        }
    }

    /// Out in 0.12 s, then gone.
    func disappear() {
        guard Motion.moves else {
            removeFromSuperview()
            return
        }
        wantsLayer = true
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Theme.Bar.toastOut
            animator().alphaValue = 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated { self?.removeFromSuperview() }
        }
    }
}
