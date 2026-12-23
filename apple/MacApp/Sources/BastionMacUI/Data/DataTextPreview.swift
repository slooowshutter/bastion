import AppKit
import BastionKit
import SwiftUI

/// Only ranges into the already escaped presentation. A lowercase copy
/// would give the wrong offsets for characters whose case changes length.
struct DataPreviewFind {
    let query: String
    private(set) var hits: [Range<String.Index>] = []
    private(set) var index = 0

    init(_ query: String = "", in value: String = "") {
        self.query = query
        guard !query.isEmpty else { return }
        let source = value as NSString
        var start = 0
        while start < source.length && hits.count < Limits.dataPreviewMatchesMax {
            let search = NSRange(location: start, length: source.length - start)
            let hit = source.range(of: query, options: .caseInsensitive, range: search)
            guard hit.location != NSNotFound, hit.length > 0 else { break }
            if let range = Range(hit, in: value) {
                hits.append(range)
                start = NSMaxRange(hit)
            } else {
                // Foundation can find a single scalar inside a grapheme.
                start = hit.location + 1
            }
        }
    }

    var current: Range<String.Index>? { hits.isEmpty ? nil : hits[index] }

    var status: String {
        guard !query.isEmpty else { return "" }
        guard !hits.isEmpty else { return "Not found" }
        let count = hits.count.formatted()
        return hits.count == Limits.dataPreviewMatchesMax
            ? "\(index + 1) of \(count) · Count stopped at \(count)"
            : "\(index + 1) of \(count)"
    }

    mutating func step(backward: Bool) {
        guard !hits.isEmpty else { return }
        index = (index + (backward ? hits.count - 1 : 1)) % hits.count
    }

    func section(in value: String) -> Int? {
        guard let current else { return nil }
        // A character spanning two sections is displayed in the second.
        let edge = value.index(after: current.lowerBound)
        let length = value.utf8.distance(from: value.startIndex, to: edge)
        return (length - 1) / Limits.dataCellMaxBytes
    }
}

struct DataTextPreview: View {
    let value: String
    let prefix: String
    let number: Bool
    @State private var section = 0
    @State private var finding = false
    @State private var search = DataPreviewFind()
    @State private var wrap = true
    @State private var size: String?
    @FocusState private var focused: Bool

    var body: some View {
        let range = RedisStringPreview.sectionRange(value, at: section, revealing: search.current)
        let page = value[range]
        let fontSize = size.flatMap(Double.init).map { CGFloat($0) } ?? (number ? 24 : 12)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button("Find", systemImage: "magnifyingglass", action: open)
                    .help("Find in this preview (⌘F)")
                    .accessibilityIdentifier(prefix + ".find")
                Toggle("Wrap", isOn: $wrap).toggleStyle(.button)
                    .help("Wrap lines (⌥Z)")
                    .accessibilityIdentifier(prefix + ".wrap")
                Picker("Text size", selection: $size) {
                    Text("Default").tag(String?.none)
                    ForEach(EditorSetting.sizes, id: \.self) { size in
                        Text(verbatim: "\(size) pt").tag(Optional(size))
                    }
                }
                .labelsHidden().fixedSize().accessibilityLabel("Preview text size")
                .accessibilityIdentifier(prefix + ".font")
            }
            .controlSize(.small)
            if finding { bar }
            RedisPreviewSections(bytes: value.utf8.count, prefix: prefix, section: Binding(
                get: { section },
                set: { close(); section = $0 }
            ))
            if let current = search.current, current.upperBound > range.upperBound {
                Text("Match continues beyond this section.").foregroundStyle(DataLook.mute)
            }
            DataPreviewPage(
                page: page, firstLine: 1 + value.utf8[..<range.lowerBound].count(where: { $0 == 10 }),
                search: search, wrap: $wrap, size: fontSize, prefix: prefix, open: open
            )
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(DataLook.wash, in: RoundedRectangle(cornerRadius: 8))
        }
        .privacySensitive()
    }

    private var bar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                TextField("Find in preview", text: Binding(
                    get: { search.query },
                    set: {
                        search = DataPreviewFind($0, in: value)
                        reveal()
                    }
                ))
                .autocorrectionDisabled()
                .focused($focused)
                .onAppear { focused = true }
                .onSubmit { step(backward: NSEvent.modifierFlags.contains(.shift)) }
                .onExitCommand(perform: close)
                .accessibilityIdentifier(prefix + ".query")
                Button("Previous match", systemImage: "chevron.up") { step(backward: true) }
                    .disabled(search.current == nil).accessibilityIdentifier(prefix + ".previous")
                Button("Next match", systemImage: "chevron.down") { step(backward: false) }
                    .disabled(search.current == nil).accessibilityIdentifier(prefix + ".next")
                Button("Close Find", systemImage: "xmark", action: close)
                    .accessibilityIdentifier(prefix + ".closeFind")
            }
            .labelStyle(.iconOnly).controlSize(.small)
            if !search.query.isEmpty {
                Text(verbatim: search.status).monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(prefix + ".matches")
            }
        }
    }

    private func open() {
        finding = true
        focused = true
    }

    private func close() {
        focused = false
        finding = false
        search = DataPreviewFind()
    }

    private func step(backward: Bool) {
        search.step(backward: backward)
        reveal()
    }

    private func reveal() {
        if let match = search.section(in: value) { section = match }
    }
}

/// TextKit lays out only the visible section. The drawing surface is not
/// an editor or a selection source, even inside a selectable SQL inspector.
private struct DataPreviewPage: NSViewRepresentable {
    let page: Substring
    let firstLine: Int
    let search: DataPreviewFind
    @Binding var wrap: Bool
    let size: CGFloat
    let prefix: String
    let open: () -> Void

    func makeNSView(context: Context) -> PreviewScroll {
        let scroll = PreviewScroll()
        scroll.documentView = scroll.canvas
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true
        scroll.hasVerticalScroller = true
        scroll.canvas.identifier = NSUserInterfaceItemIdentifier(prefix + ".content")
        scroll.canvas.setAccessibilityElement(true)
        scroll.canvas.setAccessibilityRole(.staticText)
        scroll.canvas.setAccessibilityIdentifier(prefix + ".content")
        scroll.canvas.storage.addLayoutManager(scroll.canvas.manager)
        scroll.canvas.manager.addTextContainer(scroll.canvas.container)
        scroll.canvas.container.lineFragmentPadding = 0
        return scroll
    }

    func updateNSView(_ scroll: PreviewScroll, context: Context) {
        let view = scroll.canvas
        scroll.hasHorizontalScroller = !wrap
        let changed = view.wrap != wrap || view.face.pointSize != size || view.firstLine != firstLine
        let previous = view.active
        view.wrap = wrap
        view.open = context.environment.isEnabled ? open : nil
        view.toggleWrap = { [binding = $wrap] in binding.wrappedValue.toggle() }
        view.firstLine = firstLine
        view.starts = [0]
        for (offset, unit) in page.utf16.enumerated() where unit == 10 { view.starts.append(offset + 1) }
        view.face = Theme.Font.mono(size)
        view.inset = shellTextSize("\(firstLine + view.starts.count - 1)  ", font: view.face).width
        let text = view.storage
        let changedPage = !text.string.utf8.elementsEqual(page.utf8)
        text.beginEditing()
        if changedPage { text.mutableString.setString(String(page)) }
        text.setAttributes([.font: view.face, .foregroundColor: Theme.Color.text], range: NSRange(location: 0, length: text.length))
        view.active = nil
        for hit in search.hits {
            if hit.lowerBound >= page.endIndex { break }
            guard hit.upperBound > page.startIndex else { continue }
            let visible = max(page.startIndex, hit.lowerBound)..<min(page.endIndex, hit.upperBound)
            let range = NSRange(visible, in: page)
            let active = hit == search.current
            text.addAttribute(.backgroundColor, value: active ? Theme.Code.findCurrent : Theme.Code.findMatch, range: range)
            if active { view.active = range }
        }
        text.endEditing()
        view.setAccessibilityValue(text.string)
        view.needsDisplay = true
        if changed || changedPage || previous != view.active { scroll.reveal = true }
        scroll.needsLayout = true
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView scroll: PreviewScroll, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        let canvas = scroll.canvas
        let saved = canvas.container.containerSize
        let height = canvas.measure(width).height
        canvas.container.containerSize = saved
        return CGSize(width: width, height: min(width, max(height, DataLook.row)))
    }

    static func dismantleNSView(_ scroll: PreviewScroll, coordinator: ()) {
        scroll.canvas.open = nil
        scroll.canvas.toggleWrap = nil
        scroll.canvas.starts.removeAll()
        scroll.canvas.active = nil
        scroll.canvas.storage.mutableString.setString("")
        scroll.canvas.setAccessibilityValue(nil)
    }

    final class PreviewScroll: NSScrollView {
        let canvas = DataPreviewCanvas()
        var reveal = false

        override func layout() {
            super.layout()
            guard contentSize.width > 0 else { return }
            let measured = canvas.measure(contentSize.width)
            if canvas.frame.size != measured { canvas.setFrameSize(measured) }
            guard reveal else { return }
            reveal = false
            if let active = canvas.active {
                let glyphs = canvas.manager.glyphRange(forCharacterRange: active, actualCharacterRange: nil)
                let box = canvas.manager.boundingRect(forGlyphRange: glyphs, in: canvas.container)
                canvas.scrollToVisible(box.offsetBy(dx: canvas.inset, dy: 0))
            } else {
                contentView.scroll(to: .zero)
                reflectScrolledClipView(contentView)
            }
        }
    }
}

final class DataPreviewCanvas: NSView {
    let storage = NSTextStorage()
    let manager = NSLayoutManager()
    let container = NSTextContainer(size: .zero)
    var starts = [Int]()
    var firstLine = 1
    var inset: CGFloat = 0
    var face = Theme.Code.font
    var wrap = true
    var active: NSRange?
    var open: (() -> Void)?
    var toggleWrap: (() -> Void)?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { open != nil }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown, event.window == nil || event.window === window,
              window?.firstResponder === self, !isHiddenOrHasHiddenAncestor, let open else { return false }
        let flags = event.modifierFlags.intersection([.command, .shift, .control, .option])
        switch (flags, event.charactersIgnoringModifiers?.lowercased()) {
        case (.command, "f"): open()
        case (.option, "z"): if !event.isARepeat { toggleWrap?() }
        default: return false
        }
        return true
    }

    override func keyDown(with event: NSEvent) {
        if !performKeyEquivalent(with: event) { super.keyDown(with: event) }
    }

    func measure(_ width: CGFloat) -> CGSize {
        container.containerSize = CGSize(width: wrap ? max(1, width - inset) : .greatestFiniteMagnitude,
                                         height: .greatestFiniteMagnitude)
        manager.ensureLayout(for: container)
        let used = manager.usedRect(for: container)
        return CGSize(width: wrap ? width : max(width, ceil(used.width + inset)), height: ceil(used.height))
    }

    override func draw(_ dirtyRect: NSRect) {
        let origin = CGPoint(x: inset, y: 0)
        let glyphs = manager.glyphRange(forBoundingRect: dirtyRect.offsetBy(dx: -inset, dy: 0), in: container)
        manager.drawBackground(forGlyphRange: glyphs, at: origin)
        manager.drawGlyphs(forGlyphRange: glyphs, at: origin)
        for (line, start) in starts.enumerated() {
            let rect = start == storage.length ? manager.extraLineFragmentRect
                : manager.lineFragmentRect(forGlyphAt: manager.glyphIndexForCharacter(at: start), effectiveRange: nil)
            guard rect.maxY >= dirtyRect.minY else { continue }
            if rect.minY > dirtyRect.maxY { break }
            let label = "\(firstLine + line)  " as NSString
            let style: [NSAttributedString.Key: Any] = [.font: face, .foregroundColor: Theme.Code.gutter]
            label.draw(at: CGPoint(x: inset - label.size(withAttributes: style).width, y: rect.minY), withAttributes: style)
        }
    }
}
