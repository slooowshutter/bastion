import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

@MainActor private func a3614Mark(_ view: NSView) throws -> NSImageView {
    let image = try #require(view.subviews.compactMap { $0 as? NSImageView }.first)
    #expect(image.image != nil && !image.isAccessibilityElement())
    #expect(view.bounds.contains(image.frame))
    return image
}

@MainActor @Test func a3614_layoutChangeKeepsExpandedStepsAndTheSameActions() throws {
    let name = "a3614." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let settings = AppearanceSettings(defaults: defaults)
    let list = ChatListView()
    list.appearanceSettings = settings
    let window = host(list, size: NSSize(width: 720, height: 360))
    defer { window.orderOut(nil) }
    let tools = try #require(row(chatRows(ChatSamples.reference()), "tool-1"))
    var actions = [ChatListAction]()
    list.onAction = { actions.append($0) }
    list.setRows([tools], hasOlder: false)
    func group() throws -> NSView {
        list.applyPending()
        list.layoutSubtreeIfNeeded()
        return try #require(list.tableView.view(atColumn: 0, row: 0, makeIfNecessary: true))
    }
    let id = ChatBlockID.toolsToggle("tool-1")
    let classic = try #require(find(try group(), id))
    let chevron = try a3614Mark(classic)
    #expect(chevron.frame.width == Theme.Chat.toolChevron)
    settings.layout = .notion
    let closed = try group()
    let arrow = try a3614Mark(#require(find(closed, id)))
    #expect(arrow.frame.width == NotionMetrics.caret)
    #expect(press(closed, id))
    #expect(actions == [.toggle("tool-1")])
    list.expanded = ["tool-1"]
    let open = try group()
    let down = try a3614Mark(#require(find(open, id)))
    #expect(down.image?.tiffRepresentation != arrow.image?.tiffRepresentation)
    let lines = findAll(open, prefix: "chat.toolLine.")
    #expect(lines.count == 4)
    for line in lines {
        let icon = try a3614Mark(line)
        for label in line.subviews.compactMap({ $0 as? NSTextField }) {
            #expect(!icon.frame.intersects(label.frame))
        }
    }
    let height = open.frame.height
    settings.layout = .classic
    let back = try group()
    #expect(back.frame.height == height)
    #expect(list.expanded == ["tool-1"])
    let step = try #require(find(back, ChatBlockID.toolLine("tool-1")))
    #expect(step.subviews.allSatisfy { !($0 is NSImageView) })
    #expect(actions == [.toggle("tool-1")])
}

@MainActor @Test func a3614_onlyAnExpandableThoughtHasADisclosure() throws {
    let width: CGFloat = 281
    var actions = [ChatListAction]()
    func thought(_ redacted: Bool, open: Bool) -> NSView {
        let row = ChatRow.reasoning(ReasoningRow(
            id: "thought", gapAbove: .block, text: redacted ? "" : "The next step", redacted: redacted,
            isStreaming: false, title: "Thought", preview: redacted ? "" : "The next"))
        return ChatBlockViews.makeView(
            for: row, width: width, expanded: open ? ["thought"] : [], host: homeMac, off: nil, chatSize: Theme.Chat.textSize, notion: true
        ) { actions.append($0) }
    }
    let id = ChatBlockID.reasoningToggle("thought")
    let closed = thought(false, open: false)
    let button = try #require(find(closed, id))
    let icon = try a3614Mark(button)
    for label in button.subviews.compactMap({ $0 as? NSTextField }) {
        #expect(label.frame.minX >= icon.frame.maxX && label.frame.maxX <= width)
    }
    #expect(press(closed, id))
    let expanded = thought(false, open: true)
    #expect(expanded.frame.height > closed.frame.height)
    let down = try a3614Mark(#require(find(expanded, id)))
    #expect(down.image?.tiffRepresentation != icon.image?.tiffRepresentation)
    let hidden = try #require(find(thought(true, open: true), id) as? NSButton)
    #expect(!hidden.isEnabled && hidden.subviews.allSatisfy { !($0 is NSImageView) })
    #expect(actions == [.toggle("thought")])
}

@MainActor @Test func a3614_orangeCalloutPreservesApprovalSafeguards() throws {
    var actions = [ChatListAction]()
    func make(off: String? = nil, cut: Bool = false) -> NSView {
        let summary = ApprovalSummary(title: "Run a command", box: "git status", boxIsCommand: true, inputCut: cut)
        let row = ChatRow.approval(ApprovalRow(
            id: "approval", gapAbove: .block, requestID: "req", itemID: "cmd", summary: summary, isFirst: true))
        return ChatBlockViews.makeView(
            for: row, width: 336, expanded: [], host: homeMac, off: off, chatSize: Theme.Chat.textSize, notion: true
        ) { actions.append($0) }
    }
    let allow = ChatBlockID.allow("req")
    let deny = ChatBlockID.deny("req")
    let disconnected = make(off: "Offline")
    for action in [allow, deny] {
        let button = try #require(find(disconnected, action) as? NSButton)
        #expect(!button.isEnabled)
    }
    let cut = make(cut: true)
    let disabled = try #require(find(cut, allow) as? NSButton)
    #expect(!disabled.isEnabled)
    let view = make()
    let card = try #require(view.subviews.first)
    let colors = try #require((card.subviews.first?.layer as? CAGradientLayer)?.colors as? [CGColor])
    let tone = NotionTone.orange
    let fill = Theme.mix(tone.dot.rgb.color(), Theme.Color.bg, tone.wash.alpha).cgColor
    #expect(colors == [fill, fill])
    #expect(actions.isEmpty)
    #expect(press(view, allow))
    #expect(actions == [.answer(requestID: "req", allow: true)])
}

@MainActor @Test func a3614_narrowEditKeepsTheFileLinkAndLineCounts() throws {
    let path = "src/Changed.swift"
    let edit = BNItem.with {
        $0.itemID = "change"
        $0.kind = .toolCall
        $0.toolKind = .edit
        $0.name = "Edit"
        $0.status = .completed
        $0.title = path
        $0.inputJson = #"{"file_path":"src/Changed.swift","old_string":"a\nb","new_string":"c"}"#
    }
    var state = ChatState()
    state.entries = [ChatEntry(id: edit.itemID, turnID: "turn", tsMs: 1, body: .item(edit))]
    let rows = ChatRows.make(state, nestedRuns: [], timeZone: chatTimeZone, locale: chatLocale, agents: [], fileReferences: true)
    let name = "a3614." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let list = ChatListView()
    list.appearanceSettings = AppearanceSettings(defaults: defaults)
    list.appearanceSettings.layout = .notion
    list.host = homeMac
    let window = host(list, size: NSSize(width: 336, height: 190))
    defer { window.orderOut(nil) }
    var files = FileListing()
    files.items = [FileItem(path: path)]
    list.fileListing = ChatFileListing(.init(hostID: "mac", workspaceID: "ws"), listing: files)
    var opened = [String]()
    list.onFileReference = { opened.append($0.path) }
    list.expanded = ["change"]
    list.setRows(rows, hasOlder: false)
    list.applyPending()
    list.layoutSubtreeIfNeeded()
    let index = try #require(rows.firstIndex { $0.id == edit.itemID })
    let cell = try #require(list.tableView.view(atColumn: 0, row: index, makeIfNecessary: true))
    let control = try #require(find(cell, ChatBlockID.toolLine("change")))
    let count = try #require(control.subviews.compactMap { $0 as? NSTextField }.first { $0.stringValue == "+1 −2" })
    let link = try #require(control.superview?.subviews.compactMap { $0 as? ChatTextView }.first { $0.toolTip == path })
    #expect(link.frame.width > 0 && link.frame.maxX < count.convert(count.bounds, to: control.superview).minX)
    let reference = try #require(link.textStorage?.attribute(.link, at: 0, effectiveRange: nil) as? ChatFileReference)
    link.clicked(onLink: reference, at: 0)
    #expect(opened == [path])
    Attachment.record(try Snapshotter.png(of: list, size: list.frame.size), named: "a3614-edit.png")
}
