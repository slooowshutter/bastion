import AppKit
import Combine
import PitwallKit
import os

// Card A1204 (CONTRACTS-12.md 10.4, 10.5). Open of a file of another host:
// the app reads it with `read_log_file`, one piece of at most
// `LOG_READ_MAX_BYTES` after the other, into a window of its own: read-only,
// monospaced, with the find bar. The size of the first answer is the end of
// the read, whatever a later answer says, so a file written while it is
// read (or a host that says it grows) never makes the read go on; of a file
// larger than `LOG_VIEW_MAX_BYTES` only the last that many bytes before that
// end are read, from the first whole line, and the window says so. The
// first ask starts where those bytes start by the size known before (the
// list's), so a file that did not change since is read with no byte more.
// A Claude debug file comes redacted, each piece from a whole line: a
// redacted line is not as long as the line, so the next ask is only near
// the end of the piece before on the host, and the lines that it sends
// again are left out. Nothing is kept on this Mac.

private let readerLogger = Logger(subsystem: "pitwall", category: "settings.files.reader")

/// One read of a file of a host, from its start: the text as it comes, how much came, and why it stopped.
@MainActor
final class FilesReading: ObservableObject {
    enum State: Equatable {
        case reading
        case done
        case failed(String)
    }

    let hostID: String
    let hostName: String
    let entryID: String
    /// The kind of 10.1: what the app's log says of the file.
    let kind: String
    let name: String
    let path: String
    @Published private(set) var state = State.reading {
        didSet { onChange?() }
    }
    /// The offset read up to.
    @Published private(set) var received: UInt64 = 0 {
        didSet { onChange?() }
    }
    /// The end of the read: the size of the file at the first answer (the list's size before it).
    @Published private(set) var size: UInt64
    /// Where the text starts: 0, or `LOG_VIEW_MAX_BYTES` before the end of a larger file.
    @Published private(set) var from: UInt64 = 0
    /// The text starts after the end of the file's first `LOG_VIEW_MAX_BYTES`: it was cut.
    var isCut: Bool { from > 0 }
    /// Each piece of text as it comes, a read that starts again from the top, and a change of `status`.
    var onText: (@MainActor (String) -> Void)?
    var onRestart: (@MainActor () -> Void)?
    var onChange: (@MainActor () -> Void)?

    private let send: FilesSource.Send
    /// Grows at each start and at the close: an answer of an older read is dropped.
    private var run = 0
    /// The bytes at the end of a piece that begin a character the next piece ends.
    private var carry: [UInt8] = []
    /// False until the first answer fixes the end.
    private var ended = false
    /// A read from the middle of the file: its first line is cut, and left out.
    private var skipsLine = false
    /// The last piece of a debug file, when the host redacted something in it: the next piece can begin with its
    /// last lines.
    private var redacted: Data?

    init(
        hostID: String, hostName: String, entryID: String, kind: String, name: String, path: String, size: UInt64, send: @escaping FilesSource.Send
    ) {
        self.hostID = hostID
        self.hostName = hostName
        self.entryID = entryID
        self.kind = kind
        self.name = name
        self.path = path
        self.size = size
        self.send = send
    }

    /// Reads the file from its start, again if a read ran before.
    func start() {
        run += 1
        received = 0
        from = 0
        carry = []
        ended = false
        skipsLine = false
        redacted = nil
        state = .reading
        onRestart?()
        ask(from: Self.viewStart(size), run: run)
    }

    /// Where the last `LOG_VIEW_MAX_BYTES` of a file of `size` start.
    static func viewStart(_ size: UInt64) -> UInt64 {
        size > Limits.logViewMaxBytes ? size - Limits.logViewMaxBytes : 0
    }

    /// The window closed: what is on its way is dropped.
    func close() {
        run += 1
    }

    private func ask(from offset: UInt64, run: Int) {
        var read = PWReadLogFile()
        read.id = entryID
        read.offset = offset
        send(hostID, .readLogFile(read)) { [weak self] answer in
            guard let self, self.run == run else { return }
            self.take(answer, asked: offset, run: run)
        }
    }

    private func take(_ answer: FilesSource.Answer, asked offset: UInt64, run: Int) {
        switch answer {
        case .success(.logChunk(let chunk)):
            // A debug file's piece starts at the first whole line at or after the offset (10.2). A piece of another
            // file or offset, or larger than one read may be, is the host's mistake: no text of it.
            let whole = comesRedacted && offset > 0 && chunk.offset > offset
            guard chunk.id == entryID, chunk.offset == offset || whole, chunk.data.count <= Limits.logReadMaxBytes else {
                fail("the host sent a piece that was not asked for")
                return
            }
            if !ended {
                ended = true
                size = chunk.size
                from = Self.viewStart(chunk.size)
                // The file changed since its size was known: its last bytes start elsewhere, asked there.
                if from != offset {
                    received = from
                    ask(from: from, run: run)
                    return
                }
                // A log read from the middle of a line: that line is cut. A debug file's piece starts whole.
                skipsLine = from > 0 && !comesRedacted
            }
            // Never past the end of the first answer, also when the file grew since.
            let start = chunk.offset
            let data = chunk.data.prefix(Int(min(UInt64(chunk.data.count), size > start ? size - start : 0)))
            received = start + UInt64(data.count)
            let last = data.isEmpty || received >= size
            let again = redacted.map { Self.repeated(data, after: $0) } ?? 0
            redacted = comesRedacted && data.range(of: Self.redactedMark) != nil ? data : nil
            emit(data.dropFirst(again), last: last)
            if last {
                state = .done
            } else {
                ask(from: received, run: run)
            }
        case .success:
            fail(DashboardCommandFailure.unexpected.text)
        case .failure(let failure):
            fail(failure.text)
        }
    }

    private func fail(_ reason: String) {
        // The kind alone in public: a name can be a chat's title, and a host's reason can hold a path.
        readerLogger.error("read of a \(self.kind, privacy: .public) file failed on \(self.hostID, privacy: .private): \(reason, privacy: .private)")
        state = .failed(reason)
    }

    /// The text of `data`: a character cut at the end of a piece waits for the next one; the last piece gives all.
    private func emit(_ data: Data, last: Bool) {
        var bytes = carry
        bytes.append(contentsOf: data)
        if skipsLine {
            // The first line begins before the read: it starts at the first whole one, else at a whole character.
            skipsLine = false
            if let newline = bytes.firstIndex(of: 0x0A) {
                bytes.removeSubrange(...newline)
            } else {
                bytes = Array(bytes.drop { $0 & 0xC0 == 0x80 })
            }
        }
        let cut = last ? bytes.count : Self.whole(bytes)
        carry = Array(bytes[cut...])
        guard cut > 0 else { return }
        onText?(String(decoding: bytes[..<cut], as: UTF8.self))
    }

    /// A Claude debug file: the host sends it redacted, each piece from a whole line (10.2).
    private var comesRedacted: Bool { kind == "claude_debug" }

    /// What the host sends in place of a line that may hold a secret (10.2).
    static let redactedMark = Data("[redacted]".utf8)

    /// The length of the start of `data` that repeats whole lines at the end of `before`, the longest such.
    static func repeated(_ data: Data, after before: Data) -> Int {
        var line = before.startIndex
        while line < before.endIndex {
            if data.starts(with: before[line...]) { return before.endIndex - line }
            guard let newline = before[line...].firstIndex(of: 0x0A) else { return 0 }
            line = before.index(after: newline)
        }
        return 0
    }

    /// The length of the bytes that end with a whole UTF-8 character: a lead byte near the end whose character is
    /// not complete is left out, with what follows it.
    static func whole(_ bytes: [UInt8]) -> Int {
        var index = bytes.count
        while index > 0, bytes.count - index < 4 {
            index -= 1
            let byte = bytes[index]
            // A continuation byte: look further back for its lead.
            guard byte & 0xC0 == 0x80 else {
                let length = byte >= 0xF0 ? 4 : byte >= 0xE0 ? 3 : byte >= 0xC0 ? 2 : 1
                return bytes.count - index < length ? index : bytes.count
            }
        }
        return bytes.count
    }

    /// What the line under the text says.
    var status: String {
        switch state {
        case .reading: "Reading \(FilesFormat.size(received > from ? received - from : 0)) of \(FilesFormat.size(size > from ? size - from : 0)) from \(hostName)…"
        case .done where isCut: "Showing the last \(Self.viewMost) of \(FilesFormat.size(size)), from \(hostName). Read-only.\(redactedNote)"
        case .done: "\(FilesFormat.size(size)) from \(hostName). Read-only.\(redactedNote)"
        case .failed(let reason): "\(hostName) could not send it: \(reason)"
        }
    }

    /// What a debug file hides (10.2), after the status of its read.
    private var redactedNote: String { comesRedacted ? " A line that may hold a secret shows as [redacted]." : "" }

    /// `LOG_VIEW_MAX_BYTES` as the contract says it: "16 MB" (of 1024 × 1024 bytes).
    static var viewMost: String { ByteCountFormatter.string(fromByteCount: Int64(Limits.logViewMaxBytes), countStyle: .memory) }
}

/// The text view of the window: ⌘F shows its find bar.
final class FilesReaderTextView: NSTextView {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, event.charactersIgnoringModifiers == "f" {
            showFind()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    func showFind() {
        let item = NSMenuItem()
        item.tag = NSTextFinder.Action.showFindInterface.rawValue
        performTextFinderAction(item)
    }
}

/// The window of a file of another host, one for each host and entry: a second Open brings it forward and reads it
/// again.
@MainActor
final class FilesReaderWindow: NSWindowController, NSWindowDelegate {
    let reading: FilesReading
    let textView = FilesReaderTextView(frame: .zero)
    let statusLine = NSTextField(labelWithString: "")
    private let tokens: StyleTokens

    private static var open: [String: FilesReaderWindow] = [:]

    private static func key(_ reading: FilesReading) -> String { "\(reading.hostID)/\(reading.entryID)" }

    /// The window of `reading`'s file in front, read from its start.
    static func show(_ reading: FilesReading, tokens: StyleTokens) {
        if let shown = open[key(reading)] {
            shown.showWindow(nil)
            shown.window?.makeKeyAndOrderFront(nil)
            shown.reading.start()
            return
        }
        let made = FilesReaderWindow(reading: reading, tokens: tokens)
        open[key(reading)] = made
        made.showWindow(nil)
        made.window?.makeKeyAndOrderFront(nil)
        made.textView.showFind()
        reading.start()
    }

    /// A window that is not on the screen until `showWindow`: a test reads its text.
    init(reading: FilesReading, tokens: StyleTokens) {
        self.reading = reading
        self.tokens = tokens
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: FilesReaderMetrics.width, height: FilesReaderMetrics.height),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: true)
        window.title = reading.name
        window.subtitle = "\(reading.hostName) · \(reading.path)"
        // The title bar, the find bar and the scroller in the theme's own light: a theme the owner made light is
        // read on light.
        window.appearance = NSAppearance(named: Self.isLight(tokens) ? .aqua : .darkAqua)
        window.backgroundColor = tokens.sheet.color()
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: FilesReaderMetrics.minWidth, height: FilesReaderMetrics.minHeight)
        super.init(window: window)
        window.delegate = self
        window.contentView = layout()
        window.center()
        reading.onRestart = { [weak self] in self?.textView.string = "" }
        reading.onText = { [weak self] text in self?.append(text) }
        reading.onChange = { [weak self] in self?.showStatus() }
        showStatus()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    /// A theme whose window is brighter than its text.
    static func isLight(_ tokens: StyleTokens) -> Bool {
        let window = tokens.window
        let text = tokens.text
        return Int(window.red) + Int(window.green) + Int(window.blue) > Int(text.red) + Int(text.green) + Int(text.blue)
    }

    private func layout() -> NSView {
        let content = NSView()
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = true
        scroll.backgroundColor = tokens.window.color()
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.font = tokens.monoFont(FilesReaderMetrics.font)
        textView.textColor = tokens.text.color()
        textView.backgroundColor = tokens.window.color()
        textView.drawsBackground = true
        textView.insertionPointColor = tokens.text.color()
        textView.selectedTextAttributes = [.backgroundColor: tokens.accent.color(FilesReaderMetrics.selectionAlpha)]
        textView.textContainerInset = NSSize(width: FilesReaderMetrics.inset, height: FilesReaderMetrics.inset)
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.setAccessibilityLabel("\(reading.name) on \(reading.hostName)")
        scroll.documentView = textView

        // The bar under the text, on the window's color: a view of its own draws it in a picture too.
        let bar = NSView()
        bar.wantsLayer = true
        bar.layer?.backgroundColor = tokens.sheet.color().cgColor
        statusLine.font = tokens.font(FilesReaderMetrics.statusFont)
        statusLine.textColor = tokens.soft.color()
        statusLine.lineBreakMode = .byTruncatingMiddle
        // The web's `Button`, small: on the theme's text color at 0.08, so it shows on a light theme too.
        let again = NSButton(title: "Read again", target: self, action: #selector(readAgain(_:)))
        again.isBordered = false
        again.attributedTitle = NSAttributedString(
            string: "Read again", attributes: [.font: tokens.font(FilesReaderMetrics.statusFont), .foregroundColor: tokens.text.color()])
        again.wantsLayer = true
        again.layer?.backgroundColor = tokens.text.color(AgentsMetrics.buttonAlpha).cgColor
        again.layer?.cornerRadius = FilesReaderMetrics.buttonRadius
        again.toolTip = "Read the file from its start again"
        let line = NSBox()
        line.boxType = .custom
        line.borderWidth = 0
        line.fillColor = tokens.lineColor

        for view in [scroll, line, bar, statusLine, again] { view.translatesAutoresizingMaskIntoConstraints = false }
        content.addSubview(scroll)
        content.addSubview(line)
        content.addSubview(bar)
        bar.addSubview(statusLine)
        bar.addSubview(again)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: content.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            line.topAnchor.constraint(equalTo: scroll.bottomAnchor),
            line.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            line.heightAnchor.constraint(equalToConstant: 1),
            bar.topAnchor.constraint(equalTo: line.bottomAnchor),
            bar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            bar.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            bar.heightAnchor.constraint(equalToConstant: FilesReaderMetrics.bar),
            statusLine.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: FilesReaderMetrics.barInset),
            statusLine.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            again.leadingAnchor.constraint(greaterThanOrEqualTo: statusLine.trailingAnchor, constant: FilesReaderMetrics.barInset),
            again.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -FilesReaderMetrics.barInset),
            again.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            again.heightAnchor.constraint(equalToConstant: FilesReaderMetrics.buttonHeight),
            again.widthAnchor.constraint(equalToConstant: again.intrinsicContentSize.width + 2 * FilesReaderMetrics.buttonPadding),
        ])
        statusLine.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return content
    }

    private func append(_ text: String) {
        textView.textStorage?.append(NSAttributedString(string: text, attributes: textAttributes))
    }

    /// The text of the file: a line that wraps goes on a few characters in, so each line's start stands out.
    private lazy var textAttributes: [NSAttributedString.Key: Any] = {
        let font = tokens.monoFont(FilesReaderMetrics.font)
        let paragraph = NSMutableParagraphStyle()
        paragraph.headIndent = (" " as NSString).size(withAttributes: [.font: font]).width * FilesReaderMetrics.wrapIndent
        return [.font: font, .foregroundColor: tokens.text.color(), .paragraphStyle: paragraph]
    }()

    private func showStatus() {
        statusLine.stringValue = reading.status
        if case .failed = reading.state {
            statusLine.textColor = SettingsMetrics.removed.color()
        } else {
            statusLine.textColor = tokens.soft.color()
        }
    }

    @objc private func readAgain(_ sender: Any?) {
        reading.start()
    }

    func windowWillClose(_ notification: Notification) {
        reading.close()
        Self.open[Self.key(reading)] = nil
    }
}

/// The lengths of the window.
enum FilesReaderMetrics {
    static let width: CGFloat = 900
    static let height: CGFloat = 640
    static let minWidth: CGFloat = 420
    static let minHeight: CGFloat = 240
    /// The text: the editor's size of code, with room around it.
    static let font: CGFloat = 12
    static let inset: CGFloat = 10
    /// How far in, in characters, a line that wraps goes on.
    static let wrapIndent: CGFloat = 4
    /// The line under the text: the status and "Read again".
    static let bar: CGFloat = 30
    static let barInset: CGFloat = 12
    static let statusFont: CGFloat = 12
    /// "Read again": `h-[22px] rounded-[6px] px-2.5`.
    static let buttonHeight: CGFloat = 22
    static let buttonRadius: CGFloat = 6
    static let buttonPadding: CGFloat = 10
    static let selectionAlpha = 0.35
}
