import AppKit
import BastionKit

// Card A1301. The web's Organized page of an env file (testing-ui/app/variants/v11-env.tsx, `EnvView` 89 to 235):
// the bar (the summary, the filter, Services or Headings, "+"), then the groups (`Group`, 259 to 323) and their
// rows (`Row`, 404 to 514, in EnvRowView.swift), and the form of a new key (`DraftRow`, 329 to 402, in
// EnvDraftView.swift). The reading and the masks are BastionKit's `EnvFile`. The page never writes: a new key goes
// to its owner (`onAdd`) as the file's whole new text, the text it was given plus the one new line.

/// The identifiers of the views of the `.env` view.
enum EnvID {
    static let tab = "env.tab"
    static let page = "env.page"
    static let organized = "env.mode.organized"
    static let raw = "env.mode.raw"
    static let summary = "env.summary"
    static let filter = "env.filter"
    static let byService = "env.by.service"
    static let byHeading = "env.by.heading"
    static let add = "env.add"
    static let quiet = "env.quiet"
    static let draft = "env.draft"
    static let draftHeading = "env.draft.heading"
    static let draftKey = "env.draft.key"
    static let draftValue = "env.draft.value"
    static let draftNote = "env.draft.note"
    static let draftAdd = "env.draft.add"
    static let draftCancel = "env.draft.cancel"
    static func group(_ id: String) -> String { "env.group.\(id)" }
    static func groupAdd(_ id: String) -> String { "env.groupAdd.\(id)" }
    static func row(_ id: String) -> String { "env.row.\(id)" }
    static func line(_ id: String) -> String { "env.line.\(id)" }
    static func value(_ id: String) -> String { "env.value.\(id)" }
    static func copy(_ id: String) -> String { "env.copy.\(id)" }
    static func set(_ key: String) -> String { "env.set.\(key)" }
}

/// What the page shows: the file, its template, and whether a key can be added now.
struct EnvPage: Equatable {
    var path = ""
    var text = ""
    /// The template (`templateOf`) and its text, once read. `nil`: none.
    var templatePath: String?
    var templateText = ""
    /// The owner can edit the file (it is not read-only): the "+" buttons show.
    var editable = false
    /// No save is on its way: "Add" writes now.
    var canWrite = false
}

/// A row's id, as the web keys it: its line, "m" before the line of a missing key (the template's line).
func envRowID(_ row: EnvRow) -> String { "\(row.missing ? "m" : "")\(row.line)" }

/// The page. It lays out with no window, and draws with the theme in front (`applyColors`).
@MainActor
final class EnvView: NSView {
    enum By: String { case service, heading }
    /// Where the form of a new key is open: at the top, at the end of a group, or in place of a missing key.
    enum Draft: Equatable {
        case top
        case group(String)
        case missing(String)
    }
    struct Entry: Equatable {
        var key: String
        var value: String
        var heading: String
    }

    /// A click on a line number: Raw at that line, or the template at the line of a missing key.
    var onLine: (@MainActor (EnvRow) -> Void)?
    /// A new key: the file's whole new text, and the line the key landed on.
    var onAdd: (@MainActor (_ text: String, _ line: Int) -> Void)?
    /// Copy of a value: the pasteboard, a test's own store.
    var copyValue: @MainActor (String) -> Void = { EnvView.copyToPasteboard($0) }

    private(set) var page = EnvPage()
    private(set) var by = By.service
    private(set) var query = ""
    /// The rows whose value shows (`envRowID`). Forgotten whenever the text changes: a line number may then name
    /// another key, whose value must not show without a click.
    private(set) var revealed: Set<String> = []
    private(set) var draft: Draft?
    /// The line of a key just added: its row comes into view and lights up once the new text is here.
    private var pendingFlash: Int?

    // The reading of the page.
    private(set) var vars: [EnvVar] = []
    private var sections: [EnvSection] = []
    private(set) var missing: [EnvRow] = []
    private var rows: [EnvRow] = []
    private(set) var groups: [EnvGroup] = []
    private var taken: [String: Int] = [:]
    private var headed = false
    private(set) var isTemplate = false

    private let summary = NSTextField(labelWithString: "")
    private let filterBox = EnvFieldBox()
    private let filterGlyph = EnvGlyphView(.search, size: EnvLook.filterIcon, stroke: EnvLook.searchStroke) { EnvLook.faint }
    let filterField = EnvTextField(placeholder: "Filter", label: "Filter the variables", font: Theme.Font.ui(EnvLook.barTextSize))
    private let bySwitch = EnvSegmented(
        label: "Group the variables by", value: By.service.rawValue,
        options: [(By.service.rawValue, "Services", EnvID.byService), (By.heading.rawValue, "Headings", EnvID.byHeading)])
    private let addButton = EnvIconButton(glyph: .plus, iconSize: EnvLook.plusIcon, stroke: EnvLook.plusStroke, label: "Add a variable")
    private let scroll = NSScrollView()
    private let list = FlippedView()
    private let quiet = EnvQuietView()
    private var groupViews: [EnvGroupView] = []
    private var draftView: EnvDraftView?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        // It lies over the editor's code, never over its foot.
        clipsToBounds = true
        identifier = NSUserInterfaceItemIdentifier(EnvID.page)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("The variables of the file")

        summary.identifier = NSUserInterfaceItemIdentifier(EnvID.summary)
        summary.lineBreakMode = .byTruncatingTail
        summary.maximumNumberOfLines = 1
        summary.cell?.truncatesLastVisibleLine = true
        addSubview(summary)

        filterBox.ground = { EnvLook.tint }
        filterBox.radius = EnvLook.filterRadius
        addSubview(filterBox)
        filterBox.addSubview(filterGlyph)
        filterField.identifier = NSUserInterfaceItemIdentifier(EnvID.filter)
        filterField.onChange = { [weak self] text in self?.setQuery(text) }
        filterField.onEscape = { [weak self] in
            self?.filterField.setText("")
            self?.setQuery("")
        }
        filterField.onFocus = { [weak self] focused in self?.filterBox.focused = focused }
        filterBox.addSubview(filterField)

        bySwitch.onChange = { [weak self] id in self?.setBy(By(rawValue: id) ?? .service) }
        addSubview(bySwitch)

        addButton.identifier = NSUserInterfaceItemIdentifier(EnvID.add)
        addButton.onPress = { [weak self] in self?.open(.top) }
        addSubview(addButton)

        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.automaticallyAdjustsContentInsets = false
        scroll.documentView = list
        addSubview(scroll)
        quiet.identifier = NSUserInterfaceItemIdentifier(EnvID.quiet)
        quiet.onAdd = { [weak self] in self?.open(.top) }
        list.addSubview(quiet)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    // MARK: - What it shows

    /// Shows `next`. A new text is read again and forgets what was revealed; the form of a new key stays open.
    func update(_ next: EnvPage) {
        guard next != page else { return }
        var same = next
        same.canWrite = page.canWrite
        if same == page {
            // A save started or ended: only "Add" changes; the rows, and a row that lights up, stay.
            page = next
            draftView?.canWrite = next.canWrite
            return
        }
        let reread = next.text != page.text || next.path != page.path || next.templatePath != page.templatePath || next.templateText != page.templateText
        // The template can arrive after the file. Keep the existing fade on the same row.
        let lit = reread && next.text == page.text && next.path == page.path ? rowViews.first(where: \.isFlashing) : nil
        if next.text != page.text { revealed = [] }
        page = next
        if reread { read() }
        if !next.editable, draft != nil { draft = nil }
        rebuild()
        if let lit, let start = lit.flashStart, let row = rowView(line: lit.row.line) { row.flash(start: start) }
    }

    private func read() {
        let parsed = EnvFile.parseEnv(page.text)
        vars = parsed.vars
        sections = parsed.sections
        isTemplate = EnvFile.isEnvTemplate(page.path)
        missing = page.templatePath == nil ? [] : EnvFile.missingFrom(vars, template: EnvFile.parseEnv(page.templateText).vars)
        rows = vars + missing
        // The file already sorts its keys under # headings: a new group gets one too.
        headed = vars.contains { !$0.section.isEmpty }
        taken = [:]
        for item in vars where !item.commented { taken[item.key] = item.line }
        regroup()
    }

    private func regroup() {
        groups = by == .heading ? EnvFile.groupBySection(rows, sections) : EnvFile.groupByService(rows)
    }

    private func setBy(_ next: By) {
        guard next != by else { return }
        by = next
        bySwitch.select(next.rawValue)
        addButton.setAccessibilityLabel(next == .service ? "Add a variable" : "Add a heading")
        addButton.toolTip = next == .service ? "Add a variable" : "Add a heading"
        // The web's form at the top is keyed by the switch: it starts again.
        draft = nil
        regroup()
        rebuild()
    }

    private func setQuery(_ text: String) {
        guard text != query else { return }
        query = text
        rebuild()
    }

    /// Opens the form of a new key, the filter cleared.
    func open(_ next: Draft) {
        guard page.editable else { return }
        query = ""
        filterField.setText("")
        draft = next
        draftView?.removeFromSuperview()
        draftView = nil
        rebuild()
        // As a browser brings a field that takes the keyboard into view.
        if let draftView { draftView.scrollToVisible(draftView.bounds) }
        draftView?.focusFirst()
    }

    /// Shows or hides the value of a row. Only that row draws again.
    func toggle(_ id: String) {
        if revealed.remove(id) == nil { revealed.insert(id) }
        for group in groupViews {
            for row in group.rowViews where envRowID(row.row) == id { row.open = revealed.contains(id) }
        }
    }

    /// The groups and their rows as the filter leaves them (the web's `visible`, 108 to 116).
    var visibleGroups: [EnvGroup] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return groups }
        return groups.compactMap { group in
            var kept = group
            if !group.name.lowercased().contains(needle) {
                kept.rows = group.rows.filter { row in
                    let value = EnvFile.shown(row, template: isTemplate).hidden ? "" : row.value
                    return "\(row.key) \(row.note) \(value)".lowercased().contains(needle)
                }
            }
            return kept.rows.isEmpty ? nil : kept
        }
    }

    /// "41 variables in 19 services · 2 missing from .env.example" (169 to 179).
    var summaryText: String { summaryAttributed.string }

    private var summaryAttributed: NSAttributedString {
        let font = Theme.Font.ui(EnvLook.barTextSize)
        let out = NSMutableAttributedString()
        func add(_ text: String, _ color: NSColor) { out.append(NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])) }
        func count(_ n: Int, _ one: String, _ many: String? = nil) -> String { "\(n) \(n == 1 ? one : many ?? "\(one)s")" }
        add(count(vars.filter { !$0.commented }.count, "variable"), EnvLook.text)
        if by == .service {
            add(" in \(count(groups.filter { $0.id != "other" }.count, "service"))", EnvLook.mute)
        } else {
            add(" under \(count(groups.filter { $0.id != "missing" && !$0.id.isEmpty }.count, "heading"))", EnvLook.mute)
        }
        if !missing.isEmpty {
            add(" · ", EnvLook.mute)
            add(count(missing.count, "missing", "missing"), EnvLook.apricot)
            add(" from \((page.templatePath ?? "").split(separator: "/").last.map(String.init) ?? "")", EnvLook.mute)
        }
        if isTemplate { add(" · a template, values shown", EnvLook.mute) }
        return out
    }

    private var templateName: String { (page.templatePath ?? "").split(separator: "/").last.map(String.init) ?? "" }

    /// The width of the key column: the longest key and one, in the rows' `ch`, between 12 and 38, at most 36
    /// percent of a row (`--key`, 117 and 196).
    private func keyColumn(rowWidth: CGFloat) -> CGFloat {
        let longest = rows.map(\.key.utf16.count).max() ?? 0
        let chars = min(EnvLook.keyMaxChars, max(EnvLook.keyMinChars, longest)) + 1
        return min(CGFloat(chars) * EnvLook.ch, EnvLook.keyShare * (rowWidth - EnvLook.rowPaddingRight))
    }

    /// Makes the groups, their rows and the form again from the state.
    private func rebuild() {
        let keep = draftView
        for view in groupViews { view.removeFromSuperview() }
        groupViews = []
        let visible = visibleGroups
        // The form of a new key: kept while it stays open in the same place, so what was typed stays.
        if let draft {
            if keep == nil || keep?.draft != draft {
                keep?.removeFromSuperview()
                draftView = makeDraft(draft)
            }
        } else {
            draftView?.removeFromSuperview()
            draftView = nil
        }
        if case .top = draft, let draftView, draftView.superview !== list { list.addSubview(draftView) }
        for group in visible {
            let view = EnvGroupView(group: group)
            view.identifier = NSUserInterfaceItemIdentifier(EnvID.group(group.id))
            // A group of missing keys gets its keys one by one, with "+" on each.
            if page.editable, group.id != "missing", !group.rows.allSatisfy(\.missing) {
                view.onAdd = { [weak self] in self?.open(.group(group.id)) }
            }
            for row in group.rows {
                if row.missing, case .missing(let key) = draft, key == row.key, let draftView {
                    view.add(draft: draftView)
                    continue
                }
                view.add(row: makeRow(row))
            }
            if case .group(let id) = draft, id == group.id, let draftView { view.add(draft: draftView) }
            list.addSubview(view)
            groupViews.append(view)
        }
        // A form whose place the filter or the switch took away closes.
        if let draftView, draftView.superview == nil || (draftView.superview !== list && !groupViews.contains { $0 === draftView.superview }) {
            draftView.removeFromSuperview()
            self.draftView = nil
            self.draft = nil
        }
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if rows.isEmpty, draft != .top {
            quiet.show(text: "This file sets no variable yet.", link: page.editable ? "Add one" : nil)
        } else if !needle.isEmpty, visible.isEmpty {
            quiet.show(text: "No variable matches “\(needle)”.", link: nil)
        } else {
            quiet.show(text: nil, link: nil)
        }
        summary.attributedStringValue = summaryAttributed
        addButton.isHidden = !page.editable
        draftView?.canWrite = page.canWrite
        layoutBar()
        layoutList()
        if let line = pendingFlash, let row = rowView(line: line) {
            pendingFlash = nil
            reveal(row)
            row.flash()
        }
    }

    private func makeRow(_ row: EnvRow) -> EnvRowView {
        let id = envRowID(row)
        let view = EnvRowView(row: row, template: isTemplate, templateName: templateName, editable: page.editable)
        view.open = revealed.contains(id)
        view.onToggle = { [weak self] in self?.toggle(id) }
        view.onLine = { [weak self] in self?.onLine?(row) }
        view.onSet = { [weak self] in self?.open(.missing(row.key)) }
        view.onCopy = { [weak self] in self?.copyValue(row.value) }
        return view
    }

    private func makeDraft(_ draft: Draft) -> EnvDraftView {
        let view: EnvDraftView
        switch draft {
        case .top:
            view = EnvDraftView(draft: draft, start: "", fixedKey: nil, heading: by == .heading, home: nil)
        case .group(let id):
            view = EnvDraftView(draft: draft, start: EnvFile.prefixOf(groups.first { $0.id == id }?.rows ?? []), fixedKey: nil, heading: false, home: id)
        case .missing(let key):
            view = EnvDraftView(draft: draft, start: "", fixedKey: key, heading: false, home: nil)
        }
        view.taken = { [weak self] key in self?.taken[key] }
        // Where a key will land, said while it is typed (services view only).
        if by == .service {
            view.preview = { [weak self] key in
                guard let self, !key.isEmpty else { return nil }
                let place = EnvFile.placeFor(self.vars, key: key)
                return (place.group, place.isNew)
            }
        }
        view.onAdd = { [weak self] entry in self?.add(entry) }
        view.onCancel = { [weak self] in self?.close() }
        view.canWrite = page.canWrite
        return view
    }

    private func close() {
        draft = nil
        rebuild()
    }

    /// In the services view a key's name decides its group, wherever its form was opened; in the headings view the
    /// heading does (141 to 158). The line is written into the text as given; nothing else of it changes.
    private func add(_ entry: Entry) {
        guard let draft, page.canWrite else { return }
        var after: Int?
        var heading: String?
        switch (by, draft) {
        case (.heading, .top):
            heading = entry.heading
        case (.heading, .group(let id)):
            after = EnvFile.lastLineOf(groups.first { $0.id == id }?.rows ?? [])
        default:
            let found = EnvFile.placeFor(vars, key: entry.key, value: entry.value)
            // A missing key that starts a group goes under the template's heading for it.
            var title = found.group.name
            if case .missing(let key) = draft, let section = missing.first(where: { $0.key == key })?.section, !section.isEmpty { title = section }
            after = found.after
            heading = found.after == nil && headed && found.group.id != "other" ? title : nil
        }
        let out = EnvFile.addVariable(page.text, line: EnvFile.envLine(key: entry.key, value: entry.value), after: after, heading: heading)
        self.draft = nil
        revealed = []
        pendingFlash = out.line
        rebuild()
        onAdd?(out.text, out.line)
    }

    // MARK: - Rows

    /// The row of a line of the file (not of a missing key), if it shows.
    func rowView(line: Int) -> EnvRowView? {
        groupViews.lazy.flatMap(\.rowViews).first { !$0.row.missing && $0.row.line == line }
    }

    /// Every row that shows, from the top.
    var rowViews: [EnvRowView] { groupViews.flatMap(\.rowViews) }

    func stopFlash() {
        for row in rowViews where row.isFlashing { row.stopFlash() }
    }

    /// Only actual file rows own lines. A continuation belongs to its opening assignment.
    func flash(line: Int) {
        guard let item = vars.first(where: { $0.line <= line && line <= $0.end }) else { return }
        if rowView(line: item.line) == nil, !query.isEmpty {
            filterField.setText("")
            setQuery("")
        }
        guard let row = rowView(line: item.line) else { return }
        reveal(row)
        row.flash()
    }

    /// Scrolls the list so `row` sits in the middle, as the web's `scrollIntoView({ block: "center" })`.
    private func reveal(_ row: EnvRowView) {
        layoutSubtreeIfNeeded()
        let frame = row.convert(row.bounds, to: list)
        let visible = scroll.contentView.bounds.height
        let top = min(max(0, frame.midY - visible / 2), max(0, list.frame.height - visible))
        scroll.contentView.scroll(to: NSPoint(x: 0, y: top))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    // MARK: - Layout

    private var narrow: Bool { bounds.width <= 640 }

    override func layout() {
        super.layout()
        layoutBar()
        layoutList()
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        layoutBar()
        layoutList()
    }

    /// The bar (168 to 195): the summary at the left, then from the right the "+", Services and Headings, the
    /// filter, `barGap` apart.
    private func layoutBar() {
        let height = EnvLook.barHeight
        var right = bounds.width - EnvLook.barRight
        if !addButton.isHidden {
            addButton.frame = NSRect(x: right - EnvLook.barAdd, y: (height - EnvLook.barAdd) / 2, width: EnvLook.barAdd, height: EnvLook.barAdd)
            right = addButton.frame.minX - EnvLook.barGap
        }
        let switchSize = bySwitch.wantedSize
        bySwitch.frame = NSRect(x: right - switchSize.width, y: (height - switchSize.height) / 2, width: switchSize.width, height: switchSize.height)
        right = bySwitch.frame.minX - EnvLook.barGap
        filterBox.frame = NSRect(x: right - EnvLook.filterWidth, y: (height - EnvLook.filterHeight) / 2, width: EnvLook.filterWidth, height: EnvLook.filterHeight)
        filterGlyph.frame = NSRect(x: EnvLook.filterPaddingX, y: (EnvLook.filterHeight - EnvLook.filterIcon) / 2, width: EnvLook.filterIcon, height: EnvLook.filterIcon)
        let fieldX = EnvLook.filterPaddingX + EnvLook.filterIcon + EnvLook.filterGap
        let fieldHeight = fittedSize(filterField).height
        filterField.frame = NSRect(
            x: fieldX, y: ((EnvLook.filterHeight - fieldHeight) / 2).rounded(), width: max(0, EnvLook.filterWidth - fieldX - EnvLook.filterPaddingX),
            height: fieldHeight)
        right = filterBox.frame.minX - EnvLook.barGap
        let summaryHeight = fittedSize(summary).height
        summary.frame = NSRect(
            x: EnvLook.barLeft, y: ((height - summaryHeight) / 2).rounded(), width: max(0, right - EnvLook.barLeft), height: summaryHeight)
        scroll.frame = NSRect(x: 0, y: height, width: bounds.width, height: max(0, bounds.height - height))
    }

    /// The list (`px-2 pb-28 pt-1`): the form at the top, the groups, the quiet line, from the top.
    private func layoutList() {
        let width = scroll.contentSize.width
        let inner = max(0, width - 2 * EnvLook.listInset)
        let key = keyColumn(rowWidth: inner)
        var y = EnvLook.listTop
        if case .top = draft, let draftView, draftView.superview === list {
            y += EnvLook.draftTop
            draftView.keyWidth = key
            draftView.narrow = narrow
            let height = draftView.height(forWidth: inner)
            draftView.frame = NSRect(x: EnvLook.listInset, y: y, width: inner, height: height)
            y += height
        }
        for view in groupViews {
            view.keyWidth = key
            view.narrow = narrow
            let height = view.height(forWidth: inner)
            view.frame = NSRect(x: EnvLook.listInset, y: y, width: inner, height: height)
            y += height
        }
        if quiet.isShown {
            y += EnvLook.quietTop
            let height = quiet.height
            quiet.frame = NSRect(x: EnvLook.listInset + EnvLook.quietPaddingX, y: y, width: max(0, inner - 2 * EnvLook.quietPaddingX), height: height)
            y += height
        }
        quiet.isHidden = !quiet.isShown
        y += EnvLook.listBottom
        list.frame = NSRect(x: 0, y: 0, width: width, height: max(y, scroll.contentSize.height))
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        // The page covers the editor's code: it has the ground of the file's tab, and the bar its line under it.
        EnvLook.surface.setFill()
        bounds.fill()
        EnvLook.line.setFill()
        NSRect(x: 0, y: EnvLook.barHeight - 1, width: bounds.width, height: 1).fill()
    }

    /// The colors of the theme in front, which `Theme.style` holds already.
    func applyColors() {
        filterField.applyColors()
        draftView?.applyColors()
        summary.attributedStringValue = summaryAttributed
        bySwitch.applyColors()
        envRedraw(self)
    }

    /// The pasteboard, marked concealed: clipboard managers that honour it keep no copy of a secret.
    static func copyToPasteboard(_ value: String) {
        let board = NSPasteboard.general
        board.clearContents()
        let item = NSPasteboardItem()
        item.setString(value, forType: .string)
        item.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        board.writeObjects([item])
    }
}

/// Every view under `view` draws again.
@MainActor
func envRedraw(_ view: NSView) {
    view.needsDisplay = true
    for child in view.subviews { envRedraw(child) }
}

/// A glyph of the view, drawn in a color that follows the theme.
@MainActor
final class EnvGlyphView: NSView {
    let glyph: EnvGlyph
    let size: CGFloat
    let stroke: CGFloat
    let color: @MainActor () -> NSColor

    init(_ glyph: EnvGlyph, size: CGFloat, stroke: CGFloat, color: @escaping @MainActor () -> NSColor) {
        self.glyph = glyph
        self.size = size
        self.stroke = stroke
        self.color = color
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        glyph.draw(in: bounds, size: size, stroke: stroke, color: color())
    }
}

/// What the list says when it has no row to show (219 to 231): the text, and "Add one" underlined after it.
@MainActor
final class EnvQuietView: NSView {
    var onAdd: (@MainActor () -> Void)?
    private(set) var text: String?
    private let label = NSTextField(labelWithString: "")
    private let link = EnvLinkButton()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        label.font = Theme.Font.ui(EnvLook.barTextSize)
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)
        link.onPress = { [weak self] in self?.onAdd?() }
        addSubview(link)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    var isShown: Bool { text != nil }
    var height: CGFloat { ceil(fittedSize(label).height) }

    func show(text: String?, link word: String?) {
        self.text = text
        label.stringValue = text ?? ""
        label.textColor = EnvLook.mute
        link.word = word ?? ""
        link.isHidden = word == nil
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let size = fittedSize(label)
        label.frame = NSRect(x: 0, y: 0, width: min(size.width, bounds.width), height: size.height)
        link.frame = NSRect(x: label.frame.maxX + 3, y: 0, width: link.wantedWidth, height: size.height)
    }
}

/// "Add one": an underlined word in `mute`, `text` under the pointer.
@MainActor
final class EnvLinkButton: HoverControl {
    var word = "" {
        didSet {
            setAccessibilityLabel(word)
            needsDisplay = true
        }
    }

    var wantedWidth: CGFloat { envWidth(NSAttributedString(string: word, attributes: [.font: Theme.Font.ui(EnvLook.barTextSize)])) + 1 }

    override func draw(_ dirtyRect: NSRect) {
        let text = NSAttributedString(
            string: word,
            attributes: [
                .font: Theme.Font.ui(EnvLook.barTextSize), .foregroundColor: isHovered ? EnvLook.text : EnvLook.mute,
                .underlineStyle: NSUnderlineStyle.single.rawValue, .underlineColor: EnvLook.faint,
            ])
        text.draw(at: .zero)
    }
}

/// A group (`Group`, 285 to 300): its head (the dot of its family, its name, its family, its count and "+") and
/// its rows. The "+" shows under the pointer.
@MainActor
final class EnvGroupView: NSView {
    let group: EnvGroup
    private(set) var rowViews: [EnvRowView] = []
    /// The rows and the form, in their order.
    private var items: [NSView] = []
    var onAdd: (@MainActor () -> Void)? {
        didSet {
            addButton.isHidden = onAdd == nil
            addButton.onPress = { [weak self] in self?.onAdd?() }
        }
    }
    var keyWidth: CGFloat = 0
    var narrow = false
    private let addButton: EnvIconButton
    private var hovered = false {
        didSet { addButton.alphaValue = hovered ? 1 : 0 }
    }

    init(group: EnvGroup) {
        self.group = group
        addButton = EnvIconButton(glyph: .plus, iconSize: EnvLook.plusIcon, stroke: EnvLook.plusStroke, label: "Add a variable to \(group.name)")
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(group.name)
        addButton.identifier = NSUserInterfaceItemIdentifier(EnvID.groupAdd(group.id))
        addButton.isHidden = true
        addButton.alphaValue = 0
        addSubview(addButton)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    func add(row: EnvRowView) {
        rowViews.append(row)
        items.append(row)
        addSubview(row)
    }

    func add(draft: EnvDraftView) {
        items.append(draft)
        addSubview(draft)
    }

    func height(forWidth width: CGFloat) -> CGFloat {
        EnvLook.groupTop + EnvLook.groupHeight + items.reduce(0) { $0 + height(of: $1, width: width) }
    }

    private func height(of item: NSView, width: CGFloat) -> CGFloat {
        if let row = item as? EnvRowView {
            row.keyWidth = keyWidth
            row.narrow = narrow
            return row.height(forWidth: width)
        }
        if let draft = item as? EnvDraftView {
            draft.keyWidth = keyWidth
            draft.narrow = narrow
            return draft.height(forWidth: width)
        }
        return 0
    }

    override func layout() {
        super.layout()
        let headTop = EnvLook.groupTop
        addButton.frame = NSRect(
            x: bounds.width - EnvLook.groupRight - EnvLook.groupAdd, y: headTop + (EnvLook.groupHeight - EnvLook.groupAdd) / 2, width: EnvLook.groupAdd,
            height: EnvLook.groupAdd)
        var y = headTop + EnvLook.groupHeight
        for item in items {
            let height = height(of: item, width: bounds.width)
            item.frame = NSRect(x: 0, y: y, width: bounds.width, height: height)
            y += height
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let top = EnvLook.groupTop
        let middle = top + EnvLook.groupHeight / 2
        let dot = EnvLook.groupDot
        let dotRect = NSRect(x: EnvLook.groupLeft, y: middle - dot / 2, width: dot, height: dot)
        EnvLook.color(group.family.color).setFill()
        NSBezierPath(ovalIn: dotRect).fill()
        // The count at the right, before the "+" (or the room it keeps).
        let countText = NSAttributedString(
            string: "\(group.rows.count)",
            attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: EnvLook.segmentSize, weight: .regular), .foregroundColor: EnvLook.faint])
        let countRight = bounds.width - EnvLook.groupRight - EnvLook.groupAdd - EnvLook.groupGap
        let countWidth = envWidth(countText)
        envDraw(countText, in: NSRect(x: countRight - countWidth, y: top, width: countWidth + 1, height: EnvLook.groupHeight))
        var x = dotRect.maxX + EnvLook.groupGap
        let room = countRight - countWidth - EnvLook.groupGap
        let name = NSAttributedString(string: group.name, attributes: [.font: Theme.Font.ui(EnvLook.groupSize, .medium), .foregroundColor: EnvLook.text])
        x += envDraw(name, in: NSRect(x: x, y: top, width: max(0, room - x), height: EnvLook.groupHeight)) + EnvLook.groupGap
        if !group.family.name.isEmpty, group.family.name != group.name, room > x {
            let family = NSAttributedString(
                string: group.family.name, attributes: [.font: Theme.Font.ui(EnvLook.segmentSize), .foregroundColor: EnvLook.mute])
            envDraw(family, in: NSRect(x: x, y: top, width: room - x, height: EnvLook.groupHeight))
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }
}
