import AppKit
import ChatBenchCore
import QuartzCore

/// A scroll view that tells its owner when the width changed, because every
/// cached row height is wrong at a new width.
@MainActor
final class CandidateAScrollView: NSScrollView {
    var onWidthChange: ((CGFloat) -> Void)?
    private var lastWidth: CGFloat = -1

    override func layout() {
        super.layout()
        let width = contentView.bounds.width
        if width > 0, width != lastWidth {
            lastWidth = width
            onWidthChange?(width)
        }
    }
}

/// Candidate A of test D2. Card D2a writes it.
///
/// A view-based `NSTableView` in an `NSScrollView`, one row for each block.
/// Heights are cached and estimated; only the rows on the screen are measured.
/// A stream never reloads the table: it inserts rows and notes the one that
/// grew.
@MainActor
public final class CandidateA: NSObject, ChatListCandidate {
    public static let name = "A"

    private struct Row {
        var id: Int
        var kind: BlockKind
        var isUser: Bool
        var text: String
    }

    private struct HeightKey: Hashable {
        var id: Int
        var width: Int
        var length: Int
    }

    private let scrollView = CandidateAScrollView()
    private let tableView = NSTableView()
    private let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("CandidateA.column"))

    private var rows: [Row] = []
    private var heightCache: [HeightKey: CGFloat] = [:]

    private var currentWidth: CGFloat = 0
    private var currentRole: Role = .assistant

    private var pending: [StreamEvent] = []
    private var displayLink: CADisplayLink?

    private let textFont = NSFont.systemFont(ofSize: 13)
    private let monoFont = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
    private let verticalPadding: CGFloat = 16
    private let horizontalPadding: CGFloat = 28
    private let fallbackRowHeight: CGFloat = 30

    public override init() {
        super.init()
        setup()
    }

    public var view: NSView { scrollView }

    private func setup() {
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.allowsColumnReordering = false
        tableView.allowsColumnResizing = false
        tableView.allowsMultipleSelection = false
        tableView.usesAutomaticRowHeights = false
        tableView.intercellSpacing = .zero
        tableView.selectionHighlightStyle = .none
        tableView.backgroundColor = .clear
        tableView.delegate = self
        tableView.dataSource = self

        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .textBackgroundColor
        scrollView.documentView = tableView
        scrollView.autoresizingMask = [.width, .height]
        scrollView.onWidthChange = { [weak self] width in self?.widthChanged(width) }
    }

    // MARK: - Candidate

    public func open(_ chat: Chat) async {
        pending.removeAll(keepingCapacity: true)
        displayLink?.invalidate()
        displayLink = nil

        view.layoutSubtreeIfNeeded()
        if currentWidth == 0 {
            widthChanged(scrollView.contentView.bounds.width)
        }

        rows.removeAll(keepingCapacity: true)
        rows.reserveCapacity(chat.messages.reduce(0) { $0 + $1.blocks.count })
        for message in chat.messages {
            let isUser = message.role == .user
            for block in message.blocks {
                rows.append(Row(id: block.id, kind: block.kind, isUser: isUser, text: block.text))
            }
        }
        currentRole = chat.messages.last?.role ?? .assistant
        heightCache.removeAll(keepingCapacity: true)
        tableView.reloadData()
        view.layoutSubtreeIfNeeded()
        scrollToBottomStable()
    }

    public func apply(_ event: StreamEvent) {
        pending.append(event)
        scheduleUpdate()
    }

    public var isAtBottom: Bool {
        let clip = scrollView.contentView
        let documentHeight = tableView.frame.height
        if documentHeight <= clip.bounds.height + 2 { return true }
        return documentHeight - clip.documentVisibleRect.maxY <= 2
    }

    public func scrollUp(by points: CGFloat) async {
        let clip = scrollView.contentView
        let y = max(0, clip.bounds.origin.y - points)
        clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: y))
        scrollView.reflectScrolledClipView(clip)
        view.layoutSubtreeIfNeeded()
    }

    public func settle() async {
        if displayLink != nil {
            displayLink?.invalidate()
            displayLink = nil
        }
        processPending()
        view.layoutSubtreeIfNeeded()
    }

    public func selectLastBlockAndCopy() async -> String {
        guard let last = rows.indices.last else { return "" }
        let row = rows[last]
        let cell: BlockRowView
        if let existing = tableView.view(atColumn: 0, row: last, makeIfNecessary: false) as? BlockRowView {
            cell = existing
        } else if let made = tableView.view(atColumn: 0, row: last, makeIfNecessary: true) as? BlockRowView {
            cell = made
        } else {
            return row.text
        }
        cell.configure(text: row.text, kind: row.kind, isUser: row.isUser)
        cell.textView.setSelectedRange(NSRange(location: 0, length: (row.text as NSString).length))
        let string = cell.textView.string as NSString
        let range = cell.textView.selectedRange()
        guard range.location != NSNotFound, range.location + range.length <= string.length else { return row.text }
        return string.substring(with: range)
    }

    public func snapshot() async -> NSBitmapImageRep? {
        view.layoutSubtreeIfNeeded()
        let bounds = view.bounds
        guard bounds.width > 0, bounds.height > 0, let rep = view.bitmapImageRepForCachingDisplay(in: bounds) else {
            return nil
        }
        view.cacheDisplay(in: bounds, to: rep)
        return rep
    }

    public func frameTimes() async -> [Double] { [] }

    // MARK: - The update of one frame

    private func scheduleUpdate() {
        guard displayLink == nil else { return }
        let link = view.displayLink(target: self, selector: #selector(displayTick(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    @objc private func displayTick(_ link: CADisplayLink) {
        processPending()
        link.invalidate()
        displayLink = nil
    }

    /// One pass for every event that is waiting. A finished block does not
    /// change; only the last row can change during a stream.
    private func processPending() {
        guard !pending.isEmpty else { return }
        let wasAtBottom = isAtBottom

        var inserted = IndexSet()
        var grewLast = false
        var lastIndex = -1

        for event in pending {
            switch event {
            case .beginMessage(_, let role):
                currentRole = role
            case .beginBlock(let id, let kind):
                rows.append(Row(id: id, kind: kind, isUser: currentRole == .user, text: ""))
                inserted.insert(rows.count - 1)
            case .text(let more):
                guard !rows.isEmpty else { continue }
                rows[rows.count - 1].text += more
                lastIndex = rows.count - 1
                grewLast = true
            }
        }
        pending.removeAll(keepingCapacity: true)

        if !inserted.isEmpty {
            tableView.insertRows(at: inserted, withAnimation: [])
        }
        if grewLast, lastIndex >= 0, lastIndex < rows.count {
            if let cell = tableView.view(atColumn: 0, row: lastIndex, makeIfNecessary: false) as? BlockRowView {
                let row = rows[lastIndex]
                cell.configure(text: row.text, kind: row.kind, isUser: row.isUser)
            }
            tableView.noteHeightOfRows(withIndexesChanged: IndexSet(integer: lastIndex))
        }

        if wasAtBottom {
            view.layoutSubtreeIfNeeded()
            scrollToBottomStable()
        }
    }

    // MARK: - Heights

    private func widthChanged(_ width: CGFloat) {
        guard width > 0, width != currentWidth else { return }
        currentWidth = width
        column.width = width
        tableView.frame.size.width = width
        // A key holds the width, so old entries could never be used again.
        heightCache.removeAll(keepingCapacity: true)
        if !rows.isEmpty {
            tableView.noteHeightOfRows(withIndexesChanged: IndexSet(integersIn: 0..<rows.count))
        }
        let wasAtBottom = isAtBottom
        view.layoutSubtreeIfNeeded()
        if wasAtBottom {
            scrollToBottomStable()
        }
    }

    private func measuredHeight(for row: Row) -> CGFloat {
        let font = row.kind == .code ? monoFont : textFont
        let width = max(20, currentWidth - horizontalPadding)
        let text = row.text.isEmpty ? " " : row.text
        let attributed = NSAttributedString(string: text, attributes: [.font: font])
        let rect = attributed.boundingRect(
            with: NSSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading])
        return ceil(rect.height) + verticalPadding
    }

    /// A cheap guess from the length of the text, used before a row is on the
    /// screen. Measuring every block at open would not fit in 100 ms.
    private func estimateHeight(for row: Row) -> CGFloat {
        let available = max(20, currentWidth - horizontalPadding)
        let count = max(1, row.text.count)
        if row.kind == .code {
            let charsPerLine = max(1, Int(available / 7.2))
            let explicitLines = row.text.split(separator: "\n", omittingEmptySubsequences: false).count
            let wrapped = (count + charsPerLine - 1) / charsPerLine
            return CGFloat(max(explicitLines, wrapped)) * 15 + verticalPadding
        }
        let charsPerLine = max(1, Int(available / 6.6))
        let lines = (count + charsPerLine - 1) / charsPerLine
        return CGFloat(max(1, lines)) * 16 + verticalPadding
    }

    private func key(for row: Row) -> HeightKey {
        HeightKey(id: row.id, width: Int(currentWidth.rounded()), length: row.text.count)
    }

    /// Measures the rows on the screen and notes the ones that changed. The
    /// last scroll can land a few points off while heights are estimates, so
    /// this runs until nothing is new.
    @discardableResult
    private func measureVisibleRows() -> Bool {
        guard currentWidth > 0, !rows.isEmpty else { return false }
        let range = tableView.rows(in: tableView.visibleRect)
        guard range.length > 0 else { return false }
        let lower = max(0, range.location)
        let upper = min(rows.count, range.location + range.length)
        guard lower < upper else { return false }

        var changed = IndexSet()
        for index in lower..<upper {
            let row = rows[index]
            let cacheKey = key(for: row)
            if heightCache[cacheKey] == nil {
                heightCache[cacheKey] = measuredHeight(for: row)
                changed.insert(index)
            }
        }
        guard !changed.isEmpty else { return false }
        tableView.noteHeightOfRows(withIndexesChanged: changed)
        return true
    }

    // MARK: - Scrolling

    private func scrollToBottom() {
        let clip = scrollView.contentView
        let y = max(0, tableView.frame.height - clip.bounds.height)
        clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: y))
        scrollView.reflectScrolledClipView(clip)
    }

    /// Scrolls, measures the rows that appeared, and scrolls again until the
    /// real end is at the bottom.
    private func scrollToBottomStable() {
        for _ in 0..<10 {
            scrollToBottom()
            view.layoutSubtreeIfNeeded()
            if !measureVisibleRows() { break }
        }
        scrollToBottom()
        view.layoutSubtreeIfNeeded()
    }
}

extension CandidateA: NSTableViewDataSource, NSTableViewDelegate {
    public func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    public func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard row >= 0, row < rows.count else { return fallbackRowHeight }
        let block = rows[row]
        if let cached = heightCache[key(for: block)] { return cached }
        return estimateHeight(for: block)
    }

    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row >= 0, row < rows.count else { return nil }
        let block = rows[row]
        let cell: BlockRowView
        if let reused = tableView.makeView(withIdentifier: BlockRowView.identifier, owner: self) as? BlockRowView {
            cell = reused
        } else {
            cell = BlockRowView(frame: .zero)
            cell.identifier = BlockRowView.identifier
        }
        cell.configure(text: block.text, kind: block.kind, isUser: block.isUser)
        return cell
    }
}
