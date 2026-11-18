import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Tests of card A925: a chat at about 250 points wide (two chats side by
// side in a window of 1280, card A924) reads as the web's does: a tool
// group's state stays whole at the right of a title cut with "…", an
// approval card keeps its kind whole and cuts its machine first, the meta
// line under a turn is cut with "…", and no other row overlaps or is cut
// with no "…". At the reference width every block is laid out as before.
// Pictures go to `shotsDir`, with the prefix "a925-".

private typealias Look = Theme.Chat

/// A chat pane when two chats share a window of 1280 points.
private let narrow: CGFloat = 250
/// The column of the chat in such a pane: its side paddings left out.
private let narrowColumn = narrow - 2 * Look.sidePadding
/// The column of the chat at the reference size (`a909_`, `a912_`).
private let referenceColumn: CGFloat = 648

// MARK: - Helpers

/// The rows of every sample chat of the fixture, by the name of their picture.
private func sampleRows() -> [(name: String, rows: [ChatRow])] {
    var work = Fixture.chatWorkState()
    var chats = Fixture.chatStates()
    Fixture.addNestedSample(&work, &chats)
    var samples: [(String, [ChatRow])] = [("reference", chatRows(ChatSamples.reference()))]
    if let nested = chats[Fixture.chatIDs[0]] { samples.append(("nested", Array(chatRows(nested).suffix(4)))) }
    samples.append(("streaming", Array(chatRows(ChatSamples.streaming()).suffix(4))))
    if let review = chats[Fixture.chatIDs[1]] { samples.append(("review", chatRows(review))) }
    samples.append(("long", chatRows(ChatSamples.long(messages: 8))))
    samples.append(("codex", chatRows(AgentSamples.codexState())))
    samples.append(("opencode", chatRows(AgentSamples.openCodeState())))
    var notices: [ChatRow] = AgentSamples.notices.enumerated().map { index, notice in
        var row = NoticeRow(id: "notice-\(index)", gapAbove: .block, level: notice.level, text: notice.text)
        row.action = notice.action
        row.subject = notice.subject
        return .notice(row)
    }
    notices.append(.restored(RestoredRow(id: "restored-1", gapAbove: .block, n: 2, savedAs: 3, text: "Files restored to checkpoint 2. The files before are saved as checkpoint 3.")))
    notices.append(
        .turnEnd(TurnEndRow(id: "end-1", gapAbove: .block, model: "Opus 5.5", time: "2:15 PM", duration: "48s", status: "Failed: the agent stopped", isError: true)))
    samples.append(("notices", notices))
    return samples
}

/// A chat's list in a window that is never shown, `width` wide and as high as all its rows.
@MainActor
private final class WholeList {
    let list = ChatListView()
    let rows: [ChatRow]
    private var window: NSWindow?

    init(_ rows: [ChatRow], width: CGFloat) {
        self.rows = rows
        list.host = homeMac
        list.noticeContext = NoticeContext(agentID: "claude", agentName: "Claude Code", hostName: "Home Mac")
        window = host(list, size: NSSize(width: width, height: 4000))
        list.setRows(rows, hasOlder: false)
        list.applyPending()
        list.layoutSubtreeIfNeeded()
        let table = list.tableView
        list.frame.size.height = (rows.indices.last.map { table.rect(ofRow: $0).maxY } ?? 0) + Look.bottomPadding
        list.layoutSubtreeIfNeeded()
        list.scrollToBottom()
        list.layoutSubtreeIfNeeded()
    }

    func cell(_ id: String) -> NSView? {
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return nil }
        return list.tableView.view(atColumn: 0, row: index, makeIfNecessary: true)
    }
}

/// The view of a block row on the chat's ground, in a page as wide as the column.
@MainActor
private func blockPage(_ row: ChatRow, width: CGFloat, host: HostChip? = nil) -> (view: NSView, page: NSView, size: NSSize) {
    let view = ChatBlockViews.makeView(for: row, width: width, expanded: [], host: host) { _ in }
    let inset = Look.toolHeadInset + 4
    let (page, size) = blackPage(view, size: view.frame.size, inset: inset)
    return (view, page, size)
}

@MainActor private func allViews(under root: NSView) -> [NSView] {
    root.subviews.flatMap { [$0] + allViews(under: $0) }
}

/// The one-line label under `root` that shows `text`.
@MainActor private func label(_ root: NSView, _ text: String) -> NSTextField? {
    allViews(under: root).compactMap { $0 as? NSTextField }.first { $0.stringValue == text }
}

/// The bounds, in points from the top left, of the pixels of `png` (drawn
/// at 2x) inside `rect` that stand more than `threshold` (0 to 255) from
/// `background` in a channel. `nil`: none there.
private func ink(in png: Data, _ rect: NSRect, background: NSColor, threshold: CGFloat = 48) -> NSRect? {
    guard let bitmap = NSBitmapImageRep(data: png), let ground = background.usingColorSpace(.deviceRGB) else { return nil }
    let scale: CGFloat = 2
    var minX = Int.max, minY = Int.max, maxX = -1, maxY = -1
    let xs = max(0, Int(rect.minX * scale))..<min(bitmap.pixelsWide, Int(rect.maxX * scale))
    let ys = max(0, Int(rect.minY * scale))..<min(bitmap.pixelsHigh, Int(rect.maxY * scale))
    for y in ys {
        for x in xs {
            guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
            let far =
                abs(color.redComponent - ground.redComponent) * 255 > threshold || abs(color.greenComponent - ground.greenComponent) * 255 > threshold
                || abs(color.blueComponent - ground.blueComponent) * 255 > threshold
            guard far else { continue }
            minX = min(minX, x)
            maxX = max(maxX, x)
            minY = min(minY, y)
            maxY = max(maxY, y)
        }
    }
    guard maxX >= 0 else { return nil }
    return NSRect(x: CGFloat(minX) / scale, y: CGFloat(minY) / scale, width: CGFloat(maxX - minX + 1) / scale, height: CGFloat(maxY - minY + 1) / scale)
}

/// The color of `png` at the top left corner of `rect`: the ground under a
/// label, whose text is inset from that corner.
@MainActor
private func ground(_ png: Data, under rect: NSRect) -> NSColor {
    Snapshotter.color(in: png, at: NSPoint(x: rect.minX + 0.5, y: rect.minY + 0.5))?.usingColorSpace(.deviceRGB) ?? .black
}

/// True when the last glyph drawn in `rect` is "…": the ink of the last
/// half of an ellipsis's width is low dots on the line, not a glyph cut
/// through (a cut glyph stands as high as the letters).
@MainActor
private func endsWithEllipsis(_ png: Data, _ rect: NSRect, font: NSFont) -> Bool {
    let back = ground(png, under: rect)
    guard let text = ink(in: png, rect, background: back) else { return false }
    let dots = ("…" as NSString).size(withAttributes: [.font: font]).width
    let tail = NSRect(x: text.maxX - dots / 2, y: rect.minY, width: dots / 2, height: rect.height)
    guard let end = ink(in: png, tail, background: back) else { return false }
    return end.height <= text.height * 0.3 && end.minY >= text.minY + text.height * 0.4
}

/// The parts of a tool group's head: its title and the view of its state
/// at the right end (`nil`: none), in the head.
@MainActor
private func headParts(_ root: NSView, _ rowID: String) -> (head: NSView, title: NSTextField, status: NSView?)? {
    guard let head = find(root, ChatBlockID.toolsToggle(rowID)), let title = head.subviews.compactMap({ $0 as? NSTextField }).first else { return nil }
    let status = head.subviews.first { !($0 is NSTextField) && !($0 is NSImageView) }
    return (head, title, status)
}

private func line(_ id: String, _ status: ToolLineStatus) -> ToolLine {
    ToolLine(id: id, verb: "Ran", name: "git diff main --stat", isPath: false, status: status, command: "git diff main --stat", output: "", outputCut: false, inputJSON: "")
}

private func tools(_ title: String, _ lines: [ToolLine], failed: Int = 0, running: Bool = false) -> ChatRow {
    .tools(ToolsRow(id: "tools-1", gapAbove: .block, lines: lines, title: title, failed: failed, running: running))
}

/// The approval card of the reference chat ("Run a command" on Home Mac).
private func referenceApproval() throws -> ChatRow {
    try #require(chatRows(ChatSamples.reference()).last { if case .approval = $0 { true } else { false } })
}

// MARK: - 1. A tool group's head

@MainActor @Test func a925_aToolGroupKeepsItsStateWholeAtTheRightAndCutsItsTitleWithAnEllipsis() throws {
    let title = "Read the change of the branch"
    let rows: [(String, ChatRow)] = [
        ("done", tools(title, [line("l1", .done)])),
        ("running", tools(title, [line("l1", .running)])),
        ("failed", tools(title, [line("l1", .failed)])),
        ("waiting", tools(title, [line("l1", .waiting)])),
        ("two-failed", tools(title, [line("l1", .failed), line("l2", .failed), line("l3", .done)], failed: 2)),
    ]
    for (name, row) in rows {
        // Down to the narrowest a pane can be, the title never runs over the state.
        // A dock group is at least `DockLayout.minimumGroup` wide: its column then.
        for width in [referenceColumn, narrowColumn, 150, 100, 72, CGFloat(DockLayout.minimumGroup) - 2 * Look.sidePadding] {
            let view = ChatBlockViews.makeView(for: row, width: width, expanded: [], host: nil) { _ in }
            let parts = try #require(headParts(view, "tools-1"), "\(name) at \(width)")
            let status = try #require(parts.status, "\(name): its state")
            let chevron = try #require(parts.head.subviews.first { $0 is NSImageView })
            #expect(abs(status.frame.maxX - parts.head.bounds.width) < 0.5, "\(name) at \(width): the state ends at the right end")
            #expect(chevron.frame.maxX + Look.toolGap <= status.frame.minX + 0.5, "\(name) at \(width): the state never reaches the chevron")
            #expect(parts.title.lineBreakMode == .byTruncatingTail)
            if !parts.title.isHidden {
                #expect(parts.title.frame.maxX + Look.toolGap <= status.frame.minX + 0.5, "\(name) at \(width): the title ends before the state")
            }
            // A word of the state that is cut says so with "…".
            for word in status.subviews.compactMap({ $0 as? NSTextField }) where word.cell?.expansionFrame(withFrame: word.bounds, in: word).isEmpty == false {
                #expect(word.lineBreakMode == .byTruncatingTail && word.toolTip == word.stringValue)
            }
        }
    }

    // At 250 points the title is cut, with "…", and its whole text is its tooltip.
    let (view, page, size) = blockPage(rows[0].1, width: narrowColumn)
    let parts = try #require(headParts(view, "tools-1"))
    let status = try #require(parts.status)
    #expect(parts.title.cell?.expansionFrame(withFrame: parts.title.bounds, in: parts.title).isEmpty == false, "the title is cut")
    #expect(parts.title.toolTip == title)
    let png = try shoot(page, size: size, as: "a925-tool-head-250.png")
    let titleRect = topFrame(parts.title, in: page)
    let statusRect = topFrame(status, in: page)
    #expect(endsWithEllipsis(png, titleRect, font: Theme.Font.ui(Look.toolSize)), "the title ends with \"…\"")
    // The last glyph of the title lies wholly left of the state's check.
    let titleInk = try #require(ink(in: png, titleRect, background: ground(png, under: titleRect)))
    let statusInk = try #require(ink(in: png, statusRect, background: ground(png, under: titleRect)))
    #expect(titleInk.maxX + Look.toolGap / 2 < statusInk.minX, "\(titleInk) runs into \(statusInk)")

    // A group with no state: its title ends at the head's right end.
    let quiet = ChatBlockViews.makeView(for: tools(title, [line("l1", .done), line("l2", .done)]), width: 120, expanded: [], host: nil) { _ in }
    let alone = try #require(headParts(quiet, "tools-1"))
    #expect(alone.status == nil && alone.title.frame.maxX <= alone.head.bounds.width + 0.5)
}

// MARK: - 2. An approval card's head

@MainActor @Test func a925_anApprovalCardKeepsItsKindWholeAndCutsItsMachineFirst() throws {
    let row = try referenceApproval()
    let inset = 1 + Look.approvalPadding
    var whole = 0
    var cut: CGFloat?
    var leftOut = 0
    for width in stride(from: CGFloat(170), through: 420, by: 1) {
        let view = ChatBlockViews.makeView(for: row, width: width, expanded: [], host: homeMac) { _ in }
        let title = try #require(label(view, "Run a command"))
        let card = try #require(title.superview)
        #expect(title.cell?.expansionFrame(withFrame: title.bounds, in: title).isEmpty == true, "at \(width) the kind is whole")
        guard let machine = label(view, "on Home Mac") else {
            leftOut += 1
            #expect(title.toolTip == "Run a command on Home Mac", "at \(width) the title's tooltip names the machine")
            continue
        }
        #expect(machine.frame.minX >= title.frame.maxX + Look.approvalTitleGap - 0.5, "at \(width) the machine is after the kind")
        #expect(machine.frame.maxX <= card.bounds.width - inset + 0.5, "at \(width) the machine stays in the card")
        #expect(machine.lineBreakMode == .byTruncatingTail)
        if machine.cell?.expansionFrame(withFrame: machine.bounds, in: machine).isEmpty == true {
            whole += 1
        } else {
            #expect(machine.toolTip == "on Home Mac")
            cut = cut ?? width
        }
    }
    #expect(whole > 0 && leftOut > 0, "\(whole) whole, \(leftOut) left out")
    let cutWidth = try #require(cut, "a width where the machine is cut")

    // At 250 points: "Run a command" whole, the machine left out (never "o…").
    let (narrowView, narrowPage, narrowSize) = blockPage(row, width: narrowColumn, host: homeMac)
    #expect(label(narrowView, "Run a command") != nil && label(narrowView, "on Home Mac") == nil)
    try shoot(narrowPage, size: narrowSize, as: "a925-approval-250.png")

    // Where the machine is cut: "on Ho…", wholly right of the kind's last glyph.
    let (view, page, size) = blockPage(row, width: cutWidth + 6, host: homeMac)
    let title = try #require(label(view, "Run a command"))
    let machine = try #require(label(view, "on Home Mac"))
    let png = try shoot(page, size: size, as: "a925-approval-machine-cut.png")
    let machineRect = topFrame(machine, in: page)
    let titleRect = topFrame(title, in: page)
    #expect(endsWithEllipsis(png, machineRect, font: Theme.Font.ui(Look.approvalTitleSize)), "the machine ends with \"…\"")
    let titleInk = try #require(ink(in: png, titleRect, background: ground(png, under: titleRect)))
    let machineInk = try #require(ink(in: png, machineRect, background: ground(png, under: machineRect)))
    #expect(titleInk.maxX + Look.approvalTitleGap / 2 < machineInk.minX)
}

// MARK: - 3. The meta line

@MainActor @Test func a925_theMetaLineUnderATurnIsCutWithAnEllipsisNotInTheMiddleOfAGlyph() throws {
    let sentence = "Opus 5.5 at 2:15 PM, worked for 48s"
    let rows = chatRows(ChatSamples.reference())
    let bench = WholeList(rows, width: narrow)
    let cell = try #require(bench.cell("turn-t1"))
    let meta = try #require(allViews(under: cell).compactMap { $0 as? NSTextField }.first { $0.attributedStringValue.string == sentence })
    #expect(meta.toolTip == sentence)
    // The cut comes from the text's own paragraph style: a label cuts an
    // attributed text as that says.
    let text = meta.attributedStringValue
    for index in [0, text.length - 1] {
        let style = try #require(text.attribute(.paragraphStyle, at: index, effectiveRange: nil) as? NSParagraphStyle)
        #expect(style.lineBreakMode == .byTruncatingTail)
    }
    #expect(meta.cell?.expansionFrame(withFrame: meta.bounds, in: meta).isEmpty == false, "it does not fit at 250")
    #expect(meta.frame.maxX <= narrowColumn + 0.5)
    let png = try shoot(bench.list, size: bench.list.bounds.size, as: "a925-meta-line-250.png")
    let rect = topFrame(meta, in: bench.list)
    #expect(endsWithEllipsis(png, rect, font: NSFont.monospacedDigitSystemFont(ofSize: Look.turnEndSize, weight: .regular)), "it ends with \"…\"")

    // The line of a failed turn, in two colors, is cut the same way.
    let failed = TurnEndRow(id: "end-1", gapAbove: .block, model: "Opus 5.5", time: "2:15 PM", duration: "48s", status: "Failed: no answer", isError: true)
    let other = WholeList([.turnEnd(failed)], width: narrow)
    let endCell = try #require(other.cell("end-1"))
    let line = try #require(allViews(under: endCell).compactMap { $0 as? NSTextField }.first)
    let last = try #require(line.attributedStringValue.attribute(.paragraphStyle, at: line.attributedStringValue.length - 1, effectiveRange: nil) as? NSParagraphStyle)
    #expect(last.lineBreakMode == .byTruncatingTail)
}

// MARK: - 4. Every other row at 250 points

@MainActor @Test func a925_everyRowOfTheSampleChatsAt250PointsFitsItsColumnWithNoOverlap() throws {
    for sample in sampleRows() {
        let bench = WholeList(sample.rows, width: narrow)
        let list = bench.list
        try shoot(list, size: list.bounds.size, as: "a925-narrow-\(sample.name).png")
        // No label too narrow for its text that does not say so with "…".
        #expect(cutLabels(list).isEmpty, "\(sample.name): \(cutLabels(list))")
        // Nothing reaches out of its row, but the head of a tool group (by
        // design, to its left) and a label in a stack view (AppKit aligns
        // its text, not its frame).
        let out = strays(list).filter { !$0.hasPrefix("chat.toolsToggle.") && !$0.contains(" in NSStackView ") }
        #expect(out.isEmpty, "\(sample.name): \(out)")
        for row in sample.rows {
            guard let body = bench.cell(row.id)?.subviews.first else { continue }
            for view in allViews(under: body) where !view.isHiddenOrHasHiddenAncestor {
                let frame = view.convert(view.bounds, to: body)
                // Scroll views hold code and tables, which scroll sideways.
                if view.enclosingScrollView != nil, !(view is NSScrollView) { continue }
                #expect(frame.maxX <= narrowColumn + 1, "\(sample.name): \(view.identifier?.rawValue ?? String(describing: type(of: view))) passes the column")
            }
            // A button is never narrower than its title.
            for button in allViews(under: body).compactMap({ $0 as? NSButton }) where !button.isHiddenOrHasHiddenAncestor && !button.attributedTitle.string.isEmpty {
                if button.lineBreakMode == .byTruncatingTail { continue }
                #expect(button.frame.width + 0.5 >= ceil(button.attributedTitle.size().width), "\(sample.name): \"\(button.attributedTitle.string)\" is squeezed")
            }
            // A turn's meta line cuts with "…".
            guard case .turnEnd = row else { continue }
            for meta in allViews(under: body).compactMap({ $0 as? NSTextField }) where meta.attributedStringValue.length > 0 {
                let style = meta.attributedStringValue.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
                #expect(style?.lineBreakMode == .byTruncatingTail, "\(sample.name): \(meta.stringValue)")
            }
        }
        // The title of each tool group ends before its state.
        for row in sample.rows {
            guard case .tools(let tools) = row, let parts = headParts(list, tools.id), let status = parts.status else { continue }
            #expect(parts.title.frame.maxX + Look.toolGap <= status.frame.minX + 0.5, "\(sample.name): \(tools.title)")
        }
    }
}

@MainActor @Test func a925_theButtonsOfAnEngineQuestionWrapAt250PointsAsThoseOfPart5Do() throws {
    var work = Fixture.chatWorkState()
    var chats = Fixture.chatStates()
    Fixture.addNestedSample(&work, &chats)
    let rows = chatRows(try #require(chats[Fixture.chatIDs[0]]))
    let question = try #require(rows.last { if case .approval(let row) = $0 { row.engineQuestion != nil } else { false } })
    let requestID = Fixture.engineRequestID
    let ids = [NestedRunID.allowOnce(requestID), NestedRunID.always(requestID), NestedRunID.deny(requestID)]

    // Wide: one row, left to right.
    let wide = ChatBlockViews.makeView(for: question, width: referenceColumn, expanded: [], host: homeMac) { _ in }
    wide.layoutSubtreeIfNeeded()
    let one = try ids.map { try #require(find(wide, $0)) }.map { topFrame($0, in: wide) }
    #expect(Set(one.map(\.minY)).count == 1 && one.map(\.minX) == one.map(\.minX).sorted())
    #expect(abs(wide.frame.height - ChatBlockViews.height(for: question, width: referenceColumn, expanded: [])) < 0.5)

    // At 250 points: no button is squeezed, none passes the card, and the
    // row that holds them is as high as the list measures it.
    let (view, page, size) = blockPage(question, width: narrowColumn, host: homeMac)
    view.layoutSubtreeIfNeeded()
    let card = try #require(view.subviews.first)
    let inner = card.bounds.width - 1 - Look.approvalPadding
    var rowsSeen: Set<CGFloat> = []
    for id in ids {
        let button = try #require(find(view, id) as? NSButton)
        let frame = topFrame(button, in: card)
        #expect(frame.width + 0.5 >= ceil(button.attributedTitle.size().width), "\(button.attributedTitle.string) is whole")
        #expect(frame.maxX <= inner + 0.5, "\(button.attributedTitle.string) stays in the card")
        rowsSeen.insert(frame.minY)
    }
    #expect(rowsSeen.count == 2, "the buttons take two rows")
    let lastButton = try ids.map { topFrame(try #require(find(view, $0)), in: card) }.map(\.maxY).max() ?? 0
    #expect(lastButton <= card.bounds.height - 1 - Look.approvalPadding + 0.5, "the card is as high as its buttons")
    #expect(abs(view.frame.height - ChatBlockViews.height(for: question, width: narrowColumn, expanded: [])) < 0.5)
    try shoot(page, size: size, as: "a925-engine-question-250.png")
}

// MARK: - At the reference width

@MainActor @Test func a925_atTheReferenceWidthEveryBlockIsLaidOutAsBefore() throws {
    // The tool group: its title as wide as its text, with no tooltip.
    let group = ChatBlockViews.makeView(for: tools("Run the scoring tests", [line("l1", .done)]), width: referenceColumn, expanded: [], host: nil) { _ in }
    let parts = try #require(headParts(group, "tools-1"))
    #expect(parts.title.frame.width == parts.title.fittingSize.width && parts.title.toolTip == nil)
    #expect(parts.title.frame.minX == Look.toolHeadInset + Look.toolChevron + Look.toolGap)

    // The approval card: the title, then "on Home Mac" whole, `approvalTitleGap` after it.
    let card = ChatBlockViews.makeView(for: try referenceApproval(), width: referenceColumn, expanded: [], host: homeMac) { _ in }
    let title = try #require(label(card, "Run a command"))
    let machine = try #require(label(card, "on Home Mac"))
    #expect(title.frame.width == title.fittingSize.width && machine.frame.width == machine.fittingSize.width)
    #expect(machine.frame.minX == title.frame.maxX + Look.approvalTitleGap)
    #expect(machine.toolTip == nil && title.toolTip == "Run a command")

    // A deny note of part 5, whole.
    let opencode = try #require(chatRows(AgentSamples.openCodeState()).last { if case .approval = $0 { true } else { false } })
    guard case .approval(let approval) = opencode else { return }
    let partFive = ChatBlockViews.makeView(for: opencode, width: referenceColumn, expanded: [], host: homeMac) { _ in }
    let note = try #require(find(partFive, ChatBlockID.denyNote(approval.requestID)) as? NSTextField)
    #expect(note.frame.width == note.fittingSize.width && note.toolTip == nil)

    // The meta line, whole.
    let bench = WholeList(chatRows(ChatSamples.reference()), width: referenceColumn + 2 * Look.sidePadding)
    let turnCell = try #require(bench.cell("turn-t1"))
    let meta = try #require(allViews(under: turnCell).compactMap { $0 as? NSTextField }.first)
    #expect(meta.cell?.expansionFrame(withFrame: meta.bounds, in: meta).isEmpty == true && meta.frame.width == meta.fittingSize.width)
}
