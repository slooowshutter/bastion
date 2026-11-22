import AppKit
import Combine
import PitwallKit
import os

// Card A1204 (CONTRACTS-12.md 10.5). Open of a file of another host: the app
// reads it with `read_log_file`, one piece of at most `LOG_READ_MAX_BYTES`
// after the other from offset 0, into a window of its own: read-only,
// monospaced, with the find bar. A file written while it is read is read to
// the size of the last answer. A Claude debug file comes redacted from the
// host. The window shows the same text the host sent: nothing is kept on
// this Mac.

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
    /// Bytes read, and the size of the file at the last answer.
    @Published private(set) var received: UInt64 = 0 {
        didSet { onChange?() }
    }
    @Published private(set) var size: UInt64
    /// Each piece of text as it comes, a read that starts again from the top, and a change of `status`.
    var onText: (@MainActor (String) -> Void)?
    var onRestart: (@MainActor () -> Void)?
    var onChange: (@MainActor () -> Void)?

    private let send: FilesSource.Send
    /// Grows at each start and at the close: an answer of an older read is dropped.
    private var run = 0
    /// The bytes at the end of a piece that begin a character the next piece ends.
    private var carry: [UInt8] = []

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
        carry = []
        state = .reading
        onRestart?()
        ask(from: 0, run: run)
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
            // A piece of another file or offset, or larger than one read may be, is the host's mistake: no text of it.
            guard chunk.id == entryID, chunk.offset == offset, chunk.data.count <= Limits.logReadMaxBytes else {
                fail("the host sent a piece that was not asked for")
                return
            }
            received = offset + UInt64(chunk.data.count)
            size = chunk.size
            let last = chunk.data.isEmpty || received >= chunk.size
            emit(chunk.data, last: last)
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
        let cut = last ? bytes.count : Self.whole(bytes)
        carry = Array(bytes[cut...])
        guard cut > 0 else { return }
        onText?(String(decoding: bytes[..<cut], as: UTF8.self))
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
        case .reading: "Reading \(FilesFormat.size(received)) of \(FilesFormat.size(size)) from \(hostName)…"
        case .done: "\(FilesFormat.size(received)) from \(hostName). Read-only."
        case .failed(let reason): "\(hostName) could not send it: \(reason)"
        }
    }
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
        // Every theme is dark, as the Settings window is.
        window.appearance = NSAppearance(named: .darkAqua)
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
        // The web's `Button`, small: the text on white at 0.08, in the theme's text color.
        let again = NSButton(title: "Read again", target: self, action: #selector(readAgain(_:)))
        again.isBordered = false
        again.attributedTitle = NSAttributedString(
            string: "Read again", attributes: [.font: tokens.font(FilesReaderMetrics.statusFont), .foregroundColor: tokens.text.color()])
        again.wantsLayer = true
        again.layer?.backgroundColor = SettingsMetrics.white.color(AgentsMetrics.buttonAlpha).cgColor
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
        let attributes: [NSAttributedString.Key: Any] = [.font: tokens.monoFont(FilesReaderMetrics.font), .foregroundColor: tokens.text.color()]
        textView.textStorage?.append(NSAttributedString(string: text, attributes: attributes))
    }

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
