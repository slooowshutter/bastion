import AppKit
import BastionKit
@testable import BastionMacUI
import Testing

@MainActor @Test func a3110_sqlHistoryStaysBesideTheHostsFileOfEachAppRoot() throws {
    keepTheMainLoop()
    _ = NSApplication.shared
    let original = Theme.style
    defer { Theme.style = original }
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer {
        do { try FileManager.default.removeItem(at: folder) }
        catch { Issue.record(error) }
    }

    for (name, statement) in [("first", "SELECT 1"), ("second", "SELECT 2")] {
        let root = folder.appendingPathComponent(name)
        let file = root.appendingPathComponent("data-history.json")
        let config = AppConfig(
            enginePath: root.appendingPathComponent("bastiond"), toolPath: root.appendingPathComponent("bastion"),
            hostsFile: root.appendingPathComponent("hosts.json"), localRoot: root)
        let defaults = MemoryDefaults()
        let tokens = FileTokenStore(url: root.appendingPathComponent("app-tokens.json"))
        let (app, window) = AppWindow.open(style: StyleModel(defaults: defaults), layouts: root.appendingPathComponent("dock")) {
            AppModel(config: config, tokens: tokens, defaults: defaults, dock: $0)
        }
        defer { window.close() }
        try #require(window.dataHistoryURL == file)
        let data = try #require(window.data)
        #expect(data.history.statements(host: "mac", connection: "main").isEmpty)
        data.history.record(statement, host: "mac", connection: "main")
        let restored = DataHistory(url: file)
        #expect(restored.statements(host: "mac", connection: "main") == [statement])
        withExtendedLifetime(app) {}
    }
}
