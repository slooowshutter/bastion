import AppKit
import DockModel
import DockUI
import PitwallKit

// `DockSpike` opens a window with the dock; the layout is saved on each
// change and read at start. `DockSpike --shots <folder>` draws the pictures of
// card A902 offscreen instead, driving the real views with events.

let arguments = CommandLine.arguments
_ = NSApplication.shared
if let flag = arguments.firstIndex(of: "--shots") {
    guard arguments.indices.contains(flag + 1) else {
        FileHandle.standardError.write(Data("usage: DockSpike --shots <folder>\n".utf8))
        exit(2)
    }
    NSApp.setActivationPolicy(.prohibited)
    do {
        let folder = URL(fileURLWithPath: arguments[flag + 1])
        for file in try Shots.take(into: folder) { print(file.path) }
    } catch {
        FileHandle.standardError.write(Data("DockSpike: the pictures failed: \(error)\n".utf8))
        exit(1)
    }
} else {
    let app = SpikeApp()
    NSApp.delegate = app
    NSApp.setActivationPolicy(.regular)
    NSApp.run()
}

@MainActor
enum Shots {
    /// Each picture of the card, as a name and what leads to it from the
    /// default layout.
    static func take(into folder: URL) throws -> [URL] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var written: [URL] = []
        func shoot(_ name: String, _ theme: String, _ steps: (DockScene, Pointer) throws -> Void = { _, _ in }) throws {
            let scene = DockScene(theme: theme)
            try steps(scene, Pointer(window: scene.window))
            let url = folder.appending(path: "a902-\(name)-\(theme).png")
            try scene.png().write(to: url)
            written.append(url)
        }
        for theme in ["graphite", "cursor"] {
            try shoot("default", theme)
            try shoot("files-right", theme) { scene, pointer in
                let chats = try scene.group(holding: "chat:tie-break")
                try pointer.drag(from: scene.tab("files"), to: CGPoint(x: chats.maxX - 40, y: chats.midY), in: scene.dock)
            }
            try shoot("terminal-below", theme) { scene, pointer in
                let chats = try scene.group(holding: "chat:tie-break")
                try pointer.drag(from: scene.tab("term:tests"), to: CGPoint(x: chats.midX, y: chats.maxY - 40), in: scene.dock)
            }
            try shoot("chat-into-tools", theme) { scene, pointer in
                try pointer.drag(from: scene.tab("chat:review"), to: scene.tab("files"), in: scene.dock)
            }
            try shoot("maximized", theme) { scene, pointer in
                try pointer.doubleClick(at: scene.tab("chat:tie-break"), in: scene.dock)
            }
            try shoot("dragging", theme) { scene, pointer in
                let chats = try scene.group(holding: "chat:tie-break")
                try pointer.drag(from: scene.tab("files"), to: CGPoint(x: chats.maxX - 60, y: chats.midY - 120), in: scene.dock, drop: false)
            }
        }
        try shoot("default", "clay")
        return written
    }
}

/// The spike as a program: one window, the layout saved on each change.
@MainActor
final class SpikeApp: NSObject, NSApplicationDelegate {
    private var window: NSWindow?
    private let store = LayoutStore.standard

    func applicationDidFinishLaunching(_ notification: Notification) {
        let size = CGSize(width: 1512, height: 945)
        let style = StyleTokens.of("graphite")
        let dock = DockView(layout: Layout(), style: style)
        let root = SpikeRootView(dock: dock)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = root
        root.layoutSubtreeIfNeeded()
        do {
            if let saved = try store.load() { dock.change { $0 = saved } } else { dock.reset() }
        } catch {
            FileHandle.standardError.write(Data("DockSpike: the saved layout was not read, the default is used: \(error)\n".utf8))
            dock.reset()
        }
        dock.onChange = { [store] layout in
            do { try store.save(layout) } catch { FileHandle.standardError.write(Data("DockSpike: the layout was not saved: \(error)\n".utf8)) }
        }
        NSApp.mainMenu = menu(for: dock)
        window.center()
        window.makeKeyAndOrderFront(nil)
        self.window = window
        NSApp.activate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    private func menu(for dock: DockView) -> NSMenu {
        let bar = NSMenu()
        let app = NSMenu()
        app.addItem(withTitle: "Quit DockSpike", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let view = NSMenu(title: "View")
        view.addItem(MenuAction.item("Reset the layout", key: "r") { dock.reset() })
        view.addItem(.separator())
        for theme in ["graphite", "cursor", "clay"] {
            view.addItem(MenuAction.item("Theme: \(theme)", key: "") { dock.style = .of(theme); dock.superview?.needsDisplay = true })
        }
        for menu in [app, view] {
            let item = NSMenuItem()
            item.submenu = menu
            bar.addItem(item)
        }
        return bar
    }
}
