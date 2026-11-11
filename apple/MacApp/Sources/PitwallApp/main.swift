import AppKit
import PitwallMacUI

// The program of the Mac app. Card A9 (lead) adds the real mode.
//
//   PitwallApp --fixture                       the window with sample data, no engine
//   PitwallApp --fixture --screenshot out.png  draws the window into a PNG and ends
//   PitwallApp --fixture --drawer terminal     with one drawer open
//   PitwallApp --fixture --size 1512x945       the size of the screenshot

let arguments = CommandLine.arguments

func value(after flag: String) -> String? {
    guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
    return arguments[index + 1]
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("pitwall: \(message)\n".utf8))
    exit(2)
}

guard arguments.contains("--fixture") else {
    fail("only --fixture works until card A9")
}

MainActor.assumeIsolated {
    do {
        var model = try Fixture.shellModel()
        if let name = value(after: "--drawer") {
            guard let kind = DrawerKind(rawValue: name) else { fail("unknown drawer \(name)") }
            model.drawer = kind
        }
        let shell = FocusShellView(model: model)

        if let path = value(after: "--screenshot") {
            var size = Theme.Metric.referenceSize
            if let text = value(after: "--size") {
                let parts = text.split(separator: "x").compactMap { Double($0) }
                guard parts.count == 2 else { fail("--size wants WIDTHxHEIGHT") }
                size = NSSize(width: parts[0], height: parts[1])
            }
            try Snapshotter.png(of: shell, size: size).write(to: URL(fileURLWithPath: path))
            exit(0)
        }

        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let controller = FocusWindowController(shell: shell)
        shell.onAction = { action in
            switch action {
            case .selectTab(let id): shell.model.selectedTabID = id
            case .toggleDrawer(let kind): shell.model.drawer = shell.model.drawer == kind ? nil : kind
            case .closeDrawer: shell.model.drawer = nil
            default: break
            }
        }
        controller.showWindow(nil)
        app.activate(ignoringOtherApps: true)
        app.run()
    } catch {
        fail("\(error)")
    }
}
