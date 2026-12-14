import AppKit
import BastionKit

// Card A913. The menu of the "+" of a tab bar, as the web's `GroupActions`
// (testing-ui/shots/v11-plus-menu.png): "New chat", "New terminal", the window's
// Dashboard, Home, Data and Feed, "Open again" with the closed tabs, then "Reset the layout".

/// What the owner of the dock (the app, or the fixture) gives the "+": the
/// agents that a new chat can have, the machines that a new terminal can
/// run on, and what to do when one is picked. The dock holds no workspace
/// and no connection, so this is all it knows of them.
struct DockPlusSource {
    struct Agent: Equatable {
        var id: String
        var name: String
        /// Not installed or not logged in: its line is shown off.
        var isBlocked = false
    }

    struct Machine: Equatable {
        var id: String
        var name: String
        var colorHex: String
        var isConnected = true
        /// Why a machine that is not connected is off (its tooltip).
        var reason = ""
    }

    /// The agents of the workspace, the default first. `nil`: no chat can be
    /// made (no workspace, or one that is not ready): "New chat" is off.
    var agents: @MainActor () -> [Agent]?
    /// Makes the chat; `nil` is the default agent.
    var newChat: @MainActor (String?) -> Void
    /// The machines, in order. `nil`: no terminal can be made: "New terminal" is off.
    var machines: @MainActor () -> [Machine]?
    /// Opens a terminal on the machine with this ID.
    var newTerminal: @MainActor (String) -> Void
    /// Card A918. Opens a terminal on the machine, with the room of the tab
    /// that it lands in (the group's content under its paddings), so that it
    /// opens at that size. When it is nil, `newTerminal` is used.
    var newTerminalSized: (@MainActor (String, CGSize) -> Void)?
}

/// The `identifier` of the items of the menu, for tests. (The `representedObject`
/// keeps the item's action alive.)
enum DockPlusID {
    static let newChat = NSUserInterfaceItemIdentifier("dock.plus.newChat")
    static let newTerminal = NSUserInterfaceItemIdentifier("dock.plus.newTerminal")
    static let openAgain = NSUserInterfaceItemIdentifier("dock.plus.openAgain")
    static let reset = NSUserInterfaceItemIdentifier("dock.plus.reset")
    /// Card A955.
    static let dashboard = NSUserInterfaceItemIdentifier("dock.plus.dashboard")
    static let home = NSUserInterfaceItemIdentifier("dock.plus.home")
    static let data = NSUserInterfaceItemIdentifier("dock.plus.data")
    static let feed = NSUserInterfaceItemIdentifier("dock.plus.feed")
    static let projectSettings = NSUserInterfaceItemIdentifier("dock.plus.projectSettings")
    static func tool(_ id: String) -> NSUserInterfaceItemIdentifier { .init("dock.plus.tool.\(id)") }
    static func agent(_ id: String) -> NSUserInterfaceItemIdentifier { .init("dock.plus.agent.\(id)") }
    static func machine(_ id: String) -> NSUserInterfaceItemIdentifier { .init("dock.plus.machine.\(id)") }
    static func reopen(_ panel: String) -> NSUserInterfaceItemIdentifier { .init("dock.plus.reopen.\(panel)") }
}

@MainActor
enum DockPlusMenu {
    /// The kind of a closed tab, said at the right of its line: the web
    /// names only chats and terminals.
    static func kind(of panel: DockPanel) -> String? {
        if panel.id.hasPrefix("chat:") { return "Chat" }
        if panel.id.hasPrefix("term:") { return "Terminal" }
        return nil
    }

    /// The menu. `agents` and `machines` are `nil` when "New chat" or "New
    /// terminal" is off; one entry makes the item act, several make a
    /// submenu. Card A955: `dashboard` opens the Dashboard's tab ("Dashboard",
    /// after "New terminal", where the web lists its tools); `nil` for a
    /// window with no Dashboard. A3146: `home` opens Overview over the dock.
    static func make(
        tokens: StyleTokens, closed: [DockPanel], agents: [DockPlusSource.Agent]?, machines: [DockPlusSource.Machine]?,
        newChat: @escaping @MainActor (String?) -> Void, newTerminal: @escaping @MainActor (String) -> Void,
        reopen: @escaping @MainActor (DockPanel) -> Void, reset: @escaping @MainActor () -> Void,
        dashboard: (@MainActor () -> Void)? = nil, home: (@MainActor () -> Void)? = nil, data: (@MainActor () -> Void)? = nil,
        projectSettings: (@MainActor () -> Void)? = nil, feed: (@MainActor () -> Void)? = nil,
        tools: DockToolMenu? = nil
    ) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        // A menu is system chrome: it follows the theme's light or dark, not its colors.
        let luminance = 0.299 * Double(tokens.raised.red) + 0.587 * Double(tokens.raised.green) + 0.114 * Double(tokens.raised.blue)
        menu.appearance = NSAppearance(named: luminance < 128 ? .darkAqua : .aqua)
        let text = tokens.text.color()
        let quiet = tokens.faint.color()
        func attributed(_ string: String, _ color: NSColor, size: CGFloat = 13) -> NSAttributedString {
            NSAttributedString(string: string, attributes: [.font: tokens.font(size), .foregroundColor: color])
        }

        // New chat. One agent, or none to choose from, and the item acts; several, and it opens their list.
        let chat: NSMenuItem
        if let agents, agents.count > 1 {
            chat = NSMenuItem(title: "New chat", action: nil, keyEquivalent: "")
            chat.submenu = submenu(
                agents.map { agent in
                    let item = DockMenuAction.item(agent.name) { newChat(agent.id) }
                    item.identifier = DockPlusID.agent(agent.id)
                    item.isEnabled = !agent.isBlocked
                    return item
                })
        } else {
            chat = DockMenuAction.item("New chat") { newChat(nil) }
            chat.isEnabled = agents != nil
        }
        chat.identifier = DockPlusID.newChat
        menu.addItem(chat)

        // New terminal, as ⌘T: one machine opens it, several list them.
        let terminal: NSMenuItem
        if let machines, machines.count > 1 {
            terminal = NSMenuItem(title: "New terminal", action: nil, keyEquivalent: "")
            terminal.submenu = submenu(
                machines.map { machine in
                    let item = DockMenuAction.item(machine.name) { newTerminal(machine.id) }
                    item.identifier = DockPlusID.machine(machine.id)
                    item.image = dot(machine.colorHex, tokens: tokens)
                    item.isEnabled = machine.isConnected
                    if !machine.isConnected { item.toolTip = machine.reason }
                    return item
                })
        } else if let only = machines?.first {
            terminal = DockMenuAction.item("New terminal") { newTerminal(only.id) }
            // The only machine is not connected: nothing can open, as ⌘T beeps.
            terminal.isEnabled = only.isConnected
            if !only.isConnected { terminal.toolTip = only.reason }
        } else {
            terminal = DockMenuAction.item("New terminal") {}
            terminal.isEnabled = false
        }
        terminal.identifier = DockPlusID.newTerminal
        menu.addItem(terminal)

        // Card A955. The Dashboard, with the web's mark in the soft color.
        if let dashboard {
            let item = DockMenuAction.item("Dashboard") { dashboard() }
            item.identifier = DockPlusID.dashboard
            item.image = glyph(DockGlyph.dashboard.draw, color: tokens.soft.color())
            menu.addItem(item)
        }
        if let home {
            let item = DockMenuAction.item(HomeText.title) { home() }
            item.identifier = DockPlusID.home
            item.image = glyph(HomeGlyph.draw, color: tokens.soft.color())
            menu.addItem(item)
        }
        if let data {
            let item = DockMenuAction.item("Data") { data() }
            item.identifier = DockPlusID.data
            item.image = glyph(DockGlyph.database.draw, color: tokens.soft.color())
            if let count = tools?.count {
                let detail = count == 1 ? "1 connection" : "\(count) connections"
                if #available(macOS 14.4, *) { item.subtitle = detail }
                else { item.title = "Data — \(detail)" }
                item.setAccessibilityLabel("Data, \(detail)")
                item.toolTip = "Data, \(detail)"
            }
            menu.addItem(item)
        }

        tools?.beforeFeed.forEach(menu.addItem)
        if let feed {
            let item = DockMenuAction.item("Feed") { if tools?.current() != false { feed() } }
            item.identifier = DockPlusID.feed
            item.image = NSImage(systemSymbolName: "clock.arrow.circlepath", accessibilityDescription: nil)
            menu.addItem(item)
        }
        if let tools { menu.addItem(tools.search) }

        if let projectSettings {
            let item = DockMenuAction.item("Project settings") { if tools?.current() != false { projectSettings() } }
            item.identifier = DockPlusID.projectSettings
            item.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
            item.toolTip = DockProjectTab.help
            menu.addItem(item)
        }

        // Open again.
        if !closed.isEmpty {
            let header = NSMenuItem(title: "Open again", action: nil, keyEquivalent: "")
            header.identifier = DockPlusID.openAgain
            header.isEnabled = false
            header.attributedTitle = attributed("Open again", quiet, size: 12)
            menu.addItem(.separator())
            menu.addItem(header)
            for panel in closed {
                let item = DockMenuAction.item(panel.title) { reopen(panel) }
                item.identifier = DockPlusID.reopen(panel.id)
                if let kind = kind(of: panel) {
                    let line = NSMutableAttributedString(string: panel.title, attributes: [.font: panel.monospaced ? tokens.monoFont(12.5) : tokens.font(13), .foregroundColor: text])
                    let paragraph = NSMutableParagraphStyle()
                    paragraph.tabStops = [NSTextTab(textAlignment: .right, location: tabStop)]
                    line.append(NSAttributedString(string: "\t"))
                    line.append(attributed(kind, quiet, size: 12))
                    line.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: line.length))
                    item.attributedTitle = line
                }
                menu.addItem(item)
            }
        }

        // Reset the layout.
        menu.addItem(.separator())
        let resetItem = DockMenuAction.item("Reset the layout") { reset() }
        resetItem.identifier = DockPlusID.reset
        menu.addItem(resetItem)
        return menu
    }

    /// The right edge of the kind of a closed tab: the menu's width, as the web's.
    private static let tabStop: CGFloat = 220

    private static func submenu(_ items: [NSMenuItem]) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        items.forEach(menu.addItem)
        return menu
    }

    /// Card A955. A line icon of the tabs, 16 points square, drawn now into a
    /// bitmap (a drawing handler could run off the main thread).
    private static func glyph(_ draw: (CGRect, CGFloat, NSColor) -> Void, color: NSColor) -> NSImage {
        let side = 16
        let scale = 2
        guard
            let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: side * scale, pixelsHigh: side * scale, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                isPlanar: false, colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0),
            let context = NSGraphicsContext(bitmapImageRep: rep)
        else { return NSImage(size: NSSize(width: side, height: side)) }
        NSGraphicsContext.saveGraphicsState()
        // The glyphs are drawn for a flipped view: y down, in points.
        let cg = context.cgContext
        cg.translateBy(x: 0, y: CGFloat(side * scale))
        cg.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))
        NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
        draw(CGRect(x: 0, y: 0, width: side, height: side), 14, color)
        NSGraphicsContext.restoreGraphicsState()
        rep.size = NSSize(width: side, height: side)
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return image
    }

    /// A dot in the color of a machine, as the "+" of design 15 shows it. A
    /// calibrated bitmap keeps the exact color through the menu's profile.
    private static func dot(_ hex: String, tokens: StyleTokens) -> NSImage {
        let color = NSColor(hexString: hex) ?? tokens.faint.color()
        let side = 8
        let size = NSSize(width: CGFloat(side), height: CGFloat(side))
        guard
            let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                isPlanar: false, colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0),
            let context = NSGraphicsContext(bitmapImageRep: rep)
        else { return NSImage(size: size) }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        color.setFill()
        NSBezierPath(ovalIn: NSRect(origin: .zero, size: size)).fill()
        NSGraphicsContext.restoreGraphicsState()
        let image = NSImage(size: size)
        image.addRepresentation(rep)
        return image
    }
}
