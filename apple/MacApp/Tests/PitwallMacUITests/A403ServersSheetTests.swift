import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Acceptance tests of card A403 in MacApp: the MCP servers sheet
// (CONTRACTS-4.md 3, 6.1, 7.2, 11.4). The rules are in the doc comments of
// `Tools/McpServersSheet.swift`. The fixture `mcp-servers.json` is read
// from the resources folder directly.

private func fixtureServers() throws -> [PWMcpServer] {
    let url = repoRoot.appendingPathComponent("apple/MacApp/Sources/PitwallMacUI/Resources/Fixtures/mcp-servers.json")
    return try PWHostSnapshot(jsonString: String(contentsOf: url, encoding: .utf8)).mcpServers
}

private func server(named name: String) throws -> PWMcpServer {
    try #require(try fixtureServers().first { $0.name == name })
}

@MainActor
private final class Box {
    var actions: [McpServersAction] = []
}

@MainActor
private func sheet(_ model: McpServersModel) -> (McpServersSheet, NSWindow, Box) {
    let view = McpServersSheet(model: model)
    let box = Box()
    view.onAction = { box.actions.append($0) }
    let window = host(view, size: NSSize(width: 640, height: 900))
    return (view, window, box)
}

private func stdioForm(_ line: String = "npx -y files") -> McpServerForm {
    var form = McpServerForm(onIn: "o1")
    form.name = "files"
    form.transport = .stdio
    form.commandLine = line
    return form
}

private func httpForm(_ url: String = "https://mcp.notion.com/mcp", auth: PWMcpAuth = .none) -> McpServerForm {
    var form = McpServerForm(onIn: "o1")
    form.name = "notion"
    form.transport = .http
    form.url = url
    form.auth = auth
    return form
}

@MainActor @Test func a403_secretFieldShowsSetNeverValue() throws {
    var model = McpServersModel()
    model.servers = try fixtureServers()
    model.form = McpServerForm(server: try server(named: "files"))
    let (view, window, box) = sheet(model)
    let slot = "env:FILES_TOKEN"
    #expect(text(view, McpServersID.secretSet(slot)) == "Set")
    #expect(isShown(view, McpServersID.replace(slot)))
    #expect(!isShown(view, McpServersID.secret(slot)))
    #expect(press(view, McpServersID.replace(slot)))
    view.layoutSubtreeIfNeeded()
    let field = try #require(find(view, McpServersID.secret(slot)) as? NSSecureTextField)
    #expect(field.stringValue.isEmpty)
    #expect(type(view, McpServersID.secret(slot), "tok-123456"))
    #expect(press(view, McpServersID.save))
    #expect(box.actions.contains(.setSecret(serverID: try server(named: "files").serverID, slot: slot, value: "tok-123456")))
    // After the save no field, no label and no model holds the value.
    #expect(field.stringValue.isEmpty)
    #expect(view.model.form?.typedSecrets.isEmpty ?? true)
    #expect(!shownText(view).contains("tok-123456"))
    _ = window
}

@MainActor @Test func a403_validationMatchesContract() throws {
    #expect(stdioForm().validate().isEmpty)
    #expect(httpForm().validate().isEmpty)
    let nameRule = "The name is 1 to \(Limits.mcpServerNameMax) characters of a-z, 0-9 and -, the first a letter."
    func named(_ name: String) -> [String] {
        var form = stdioForm()
        form.name = name
        return form.validate()
    }
    #expect(named("a" + String(repeating: "b", count: Limits.mcpServerNameMax - 1)).isEmpty)
    #expect(named("a" + String(repeating: "b", count: Limits.mcpServerNameMax)) == [nameRule])
    for bad in ["", "1abc", "Abc", "a_b", "-ab"] { #expect(named(bad) == [nameRule], "\(bad)") }
    #expect(named("pitwall") == ["The name pitwall is Bastion's own."])

    let parts = Limits.mcpCommandArgsMax
    let partRule = "A part of the command is empty or longer than \(Limits.mcpCommandArgMaxBytes) bytes."
    #expect(stdioForm(Array(repeating: "x", count: parts).joined(separator: " ")).validate().isEmpty)
    #expect(stdioForm(Array(repeating: "x", count: parts + 1).joined(separator: " ")).validate() == ["The command has more than \(parts) parts."])
    #expect(stdioForm("npx " + String(repeating: "a", count: Limits.mcpCommandArgMaxBytes)).validate().isEmpty)
    #expect(stdioForm("npx " + String(repeating: "a", count: Limits.mcpCommandArgMaxBytes + 1)).validate() == [partRule])
    #expect(stdioForm("npx ''").validate() == [partRule])
    #expect(stdioForm("   ").validate() == ["The command is empty."])
    #expect(stdioForm("npx 'files").validate() == ["A quote is not closed."])
    #expect(stdioForm("npx a\u{0}b").validate() == ["The command holds a NUL."])

    func env(_ names: [String]) -> [String] {
        var form = stdioForm()
        form.envNames = names
        return form.validate()
    }
    #expect(env((0..<Limits.mcpEnvMax).map { "N\($0)" }).isEmpty)
    #expect(env((0...Limits.mcpEnvMax).map { "N\($0)" }) == ["More than \(Limits.mcpEnvMax) environment names."])
    #expect(env(["A" + String(repeating: "B", count: Limits.mcpEnvNameMax - 1)]).isEmpty)
    let long = "A" + String(repeating: "B", count: Limits.mcpEnvNameMax)
    #expect(env([long]) == ["\(long) is not an environment name."])
    for bad in ["1A", "lower", "A-B", ""] { #expect(env([bad]) == ["\(bad) is not an environment name."], "\(bad)") }
    #expect(env(["TOKEN", "TOKEN"]) == ["TOKEN is there two times."])

    let base = "https://example.com/"
    #expect(httpForm(base + String(repeating: "a", count: Limits.mcpUrlMaxBytes - base.utf8.count)).validate().isEmpty)
    #expect(httpForm(base + String(repeating: "a", count: Limits.mcpUrlMaxBytes - base.utf8.count + 1)).validate() == ["The URL is longer than \(Limits.mcpUrlMaxBytes) bytes."])
    for good in ["http://127.0.0.1:8123/mcp", "http://localhost:9/mcp", "http://[::1]:9/mcp"] { #expect(httpForm(good).validate().isEmpty, "\(good)") }
    for bad in ["http://example.com/mcp", "ftp://example.com/mcp", "example.com/mcp"] {
        #expect(httpForm(bad).validate() == ["The URL must be https, or http on 127.0.0.1, [::1] or localhost."], "\(bad)")
    }
    #expect(httpForm("https://user:pass@example.com/mcp").validate() == ["The URL must not hold a user or a password."])
    #expect(httpForm("https://example.com/mcp#top").validate() == ["The URL must not have a fragment."])

    func header(_ name: String) -> [String] {
        var form = httpForm(auth: .header)
        form.headerName = name
        return form.validate()
    }
    let headerRule = "The header name is 1 to 64 characters of the token set of HTTP."
    #expect(header("X" + String(repeating: "a", count: Limits.mcpHeaderNameMax - 1)).isEmpty)
    #expect(header("X" + String(repeating: "a", count: Limits.mcpHeaderNameMax)) == [headerRule])
    for bad in ["", "X Api", "X:Api", "X\u{E9}"] { #expect(header(bad) == [headerRule], "\(bad)") }
    for own in ["Host", "content-type", "Content-Length", "ACCEPT", "mcp-session-id", "MCP-Protocol-Version"] {
        #expect(header(own) == ["Bastion sets the header \(own) itself."], "\(own)")
    }

    var secret = httpForm(auth: .header)
    secret.headerName = "X-Api-Key"
    secret.typedSecrets["header"] = String(repeating: "s", count: Limits.secretMaxBytes)
    #expect(secret.validate().isEmpty)
    secret.typedSecrets["header"] = String(repeating: "s", count: Limits.secretMaxBytes + 1)
    #expect(secret.validate() == ["The secret header is too long or holds a NUL."])
    secret.typedSecrets["header"] = "a\u{0}b"
    #expect(secret.validate() == ["The secret header is too long or holds a NUL."])

    // The fields of the other transport are not checked.
    var stdio = stdioForm()
    stdio.url = "not a url"
    stdio.headerName = "Host"
    #expect(stdio.validate().isEmpty)
    #expect(stdio.server().url.isEmpty && stdio.server().auth == .none && stdio.server().command == ["npx", "-y", "files"])
}

@MainActor @Test func a403_loginButtonOnlyForOauth() throws {
    var model = McpServersModel()
    model.servers = try fixtureServers()
    #expect(model.rows.filter(\.canLogIn).map(\.name) == ["linear", "notion"])
    let (view, window, box) = sheet(model)
    for server in model.servers {
        #expect(isShown(view, McpServersID.logIn(server.serverID)) == (server.auth == .oauth), "\(server.name)")
    }
    #expect(press(view, McpServersID.logIn(try server(named: "linear").serverID)))
    #expect(box.actions == [.logIn(serverID: try server(named: "linear").serverID)])
    _ = window
}

@MainActor @Test func a403_removeAsksFirst() throws {
    var model = McpServersModel()
    model.servers = try fixtureServers()
    let id = try server(named: "files").serverID
    let (view, window, box) = sheet(model)
    #expect(press(view, McpServersID.remove(id)))
    view.layoutSubtreeIfNeeded()
    #expect(box.actions.isEmpty)
    #expect(text(view, McpServersID.confirmText(id)) == "Remove files? Its tools, their settings and its secrets go.")
    #expect(press(view, McpServersID.keep(id)))
    view.layoutSubtreeIfNeeded()
    #expect(!isShown(view, McpServersID.confirmText(id)) && box.actions.isEmpty)
    #expect(press(view, McpServersID.remove(id)))
    view.layoutSubtreeIfNeeded()
    #expect(press(view, McpServersID.confirmRemove(id)))
    #expect(box.actions == [.remove(serverID: id)])
    _ = window
}

@MainActor @Test func a403_addTurnsOffInOtherOrganizations() throws {
    var model = McpServersModel()
    model.organizations = [makeOrganization("o1", "Personal"), makeOrganization("o2", "Work"), makeOrganization("o3", "Side")]
    var form = McpServerForm(onIn: "o2")
    form.name = "web"
    form.commandLine = "npx -y web-mcp"
    model.form = form
    let (view, window, box) = sheet(model)
    #expect(isShown(view, McpServersID.formOnIn))
    #expect(press(view, McpServersID.save))
    let upsert = try #require(box.actions.first)
    guard case .upsert(let sent) = upsert else {
        Issue.record("first action: \(upsert)")
        return
    }
    #expect(sent.serverID == form.serverID && sent.name == "web" && sent.transport == .stdio && sent.command == ["npx", "-y", "web-mcp"])
    #expect(
        Array(box.actions.dropFirst()) == [
            .setToolState(organizationID: "o1", key: "server:web", state: .off), .setToolState(organizationID: "o3", key: "server:web", state: .off),
        ])
    // Editing a server that exists turns nothing off, and has no "On in".
    box.actions = []
    var edit = model
    edit.form = McpServerForm(server: try server(named: "notion"))
    view.model = edit
    view.layoutSubtreeIfNeeded()
    #expect(!isShown(view, McpServersID.formOnIn))
    #expect(press(view, McpServersID.save))
    #expect(!box.actions.contains { if case .setToolState = $0 { true } else { false } })
    _ = window
}

@MainActor @Test func a403_listShowsOriginOnly() throws {
    #expect(McpServersModel.origin(of: "https://search.example.com/mcp?key=k-123") == "https://search.example.com")
    #expect(McpServersModel.origin(of: "http://127.0.0.1:8123/mcp") == "http://127.0.0.1:8123")
    #expect(McpServersModel.origin(of: "https://mcp.notion.com:443/mcp") == "https://mcp.notion.com:443")
    #expect(McpServersModel.origin(of: "not a url").isEmpty)
    var model = McpServersModel()
    model.servers = try fixtureServers()
    let (view, window, _) = sheet(model)
    let search = try server(named: "search").serverID
    #expect(text(view, McpServersID.detail(search)) == "https://search.example.com")
    // A path after the host is never shown. Not a plain "/mcp" check: the
    // origin "https://mcp.notion.com" holds "//mcp".
    #expect(!shownText(view).contains("k-123") && !shownText(view).contains(".com/mcp"))
    #expect(text(view, McpServersID.detail(try server(named: "files").serverID)) == "npx")
    _ = window
}

@MainActor @Test func a403_sheetRowsMatchTheFixture() throws {
    var model = McpServersModel()
    model.servers = try fixtureServers()
    let ids = Dictionary(uniqueKeysWithValues: model.servers.map { ($0.name, $0.serverID) })
    func id(_ name: String) -> String { ids[name] ?? "" }
    #expect(
        model.rows == [
            McpServerRow(serverID: id("archive"), name: "archive", detail: "npx", dot: .faint, stateText: "Off", error: "", canLogIn: false),
            McpServerRow(serverID: id("files"), name: "files", detail: "npx", dot: .del, stateText: "Failed", error: "The server stopped.", canLogIn: false),
            McpServerRow(
                serverID: id("linear"), name: "linear", detail: "https://mcp.linear.app", dot: .warn, stateText: "Log in to use this server.",
                error: "Log in to use this server.", canLogIn: true),
            McpServerRow(serverID: id("notion"), name: "notion", detail: "https://mcp.notion.com", dot: .ok, stateText: "Ready · 4 tools", error: "", canLogIn: true),
            McpServerRow(
                serverID: id("search"), name: "search", detail: "https://search.example.com", dot: .warn, stateText: "Connecting…", error: "", canLogIn: false),
        ])
    let (view, window, _) = sheet(model)
    for row in model.rows {
        #expect(text(view, McpServersID.name(row.serverID)) == row.name)
        #expect(text(view, McpServersID.state(row.serverID)) == row.stateText)
    }
    #expect(text(view, McpServersID.rowError(id("files"))) == "The server stopped.")
    #expect(isShown(view, McpServersID.add))
    _ = window
}
