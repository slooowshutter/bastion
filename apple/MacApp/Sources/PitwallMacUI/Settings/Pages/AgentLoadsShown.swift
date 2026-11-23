import Foundation
import PitwallKit

// Card A1202. What the section "What each agent loads" shows of one
// inventory (CONTRACTS-12.md 9.2, 9.7), as values the page draws and a test
// reads: the agent's own MCP servers grouped by source, its plugins, its
// skills and its hooks. Pure: no command and no state here.

/// The inventory of one agent, account and folder, as the page shows it.
struct AgentLoadsShown: Equatable {
    /// One MCP server of the agent: a row.
    struct Server: Equatable, Identifiable {
        enum State: Equatable {
            case connected, needsSignIn, pending, disabled, off, configured
            /// With the code of its error ("ENOENT"), or empty.
            case failed(String)
            /// A status this app does not know, as the agent wrote it.
            case other(String)
        }

        /// The name as the agent names it: every action sends it.
        let id: String
        /// The name without the agent's prefix ("plugin:<plugin>:", "claude.ai ").
        let name: String
        let state: State
        /// The transport and the host of its URL: "http · mcp.notion.com", "stdio", "claude.ai".
        let detail: String
        let toolCount: Int
        /// The plugin IDs that ship it, and their names for the row ("from 6 plugins").
        let plugins: [String]
        let pluginNames: [String]
        /// Where it was found besides the user's settings: "project", "local".
        let scope: String
        let inBastion: Bool
        let copyable: Bool
        let urlHost: String

        var statusText: String {
            switch state {
            case .connected: "Connected"
            // A connector has no "Sign in" here: the row says where it signs in.
            case .needsSignIn: detail == AgentLoadsShown.claudeAIDetail ? "Needs sign-in on claude.ai" : "Needs sign-in"
            case .pending: "Pending"
            case .disabled: "Disabled"
            case .off: "Off"
            case .configured: "Configured"
            case .failed(let code): code.isEmpty ? "Failed" : "Failed · \(code)"
            case .other(let status): status.prefix(1).uppercased() + status.dropFirst().replacingOccurrences(of: "_", with: " ")
            }
        }

        var dot: ToolsDot {
            switch state {
            case .connected: .ok
            case .needsSignIn: .warn
            case .failed: .del
            default: .faint
            }
        }

        /// What follows the status on its line: the tools, the plugins, the scope, "Also in Bastion".
        var notes: [String] {
            var notes: [String] = []
            if toolCount > 0 { notes.append(AgentLoadsShown.count(toolCount, "tool")) }
            if plugins.count > 1 { notes.append("from \(plugins.count) plugins") }
            if !scope.isEmpty { notes.append(scope == "project" ? "this project" : "this folder only") }
            if inBastion { notes.append("Also in Bastion") }
            return notes
        }

        /// It needs sign-in or failed: the group's "Turn off the <n> that need sign-in or failed" takes it.
        var isBroken: Bool {
            switch state {
            case .needsSignIn, .failed: true
            default: false
            }
        }

        var isOff: Bool { state == .off || state == .disabled }
        /// A server that waits for a sign-in, but not a claude.ai connector: those sign in on claude.ai.
        var canSignIn: Bool { state == .needsSignIn && detail != AgentLoadsShown.claudeAIDetail }
        var canReconnect: Bool {
            if case .failed = state { return true }
            return false
        }

        var canGive: Bool { copyable && !inBastion }
    }

    /// A group of servers under its source.
    struct ServerGroup: Equatable, Identifiable {
        enum Kind: Equatable {
            /// "Your <agent> settings": user, project, local (and Codex's and OpenCode's own config).
            case settings
            /// One plugin, by its ID.
            case plugin(String)
            /// Servers that several plugins ship.
            case shared
            case claudeAI
        }

        let kind: Kind
        let title: String
        /// After the title, quiet: the marketplace, "Synced from your claude.ai organization".
        let note: String
        let servers: [Server]

        var id: String {
            switch kind {
            case .settings: "settings"
            case .plugin(let plugin): "plugin:\(plugin)"
            case .shared: "shared"
            case .claudeAI: "claudeai"
            }
        }

        /// The names that "Turn off the <n> that need sign-in or failed" sends.
        var broken: [String] { servers.filter(\.isBroken).map(\.id) }

        /// Shown from two such servers on: one alone is turned off from its own row.
        var turnOffBrokenTitle: String? {
            let count = broken.count
            guard count > 1 else { return nil }
            return "Turn off the \(count) that need sign-in or failed"
        }
    }

    struct Plugin: Equatable, Identifiable {
        /// "<name>@<marketplace>".
        let id: String
        let name: String
        let marketplace: String
        let version: String
        let enabled: Bool
        let synced: Bool
        let skills: [String]
        let hooks: [String]
        let servers: [String]
        let agents: Int

        /// Under its name: where it comes from (no marketplace that only repeats its name: "caveman@caveman").
        var note: String { synced ? AgentLoadsShown.syncedNote : marketplace == name ? "" : marketplace }

        /// "12 skills · 5 hooks · 1 MCP server · 1 agent"; empty when it holds none of them.
        var countsText: String {
            var parts: [String] = []
            if !skills.isEmpty { parts.append(AgentLoadsShown.count(skills.count, "skill")) }
            if !hooks.isEmpty { parts.append(AgentLoadsShown.count(hooks.count, "hook")) }
            if !servers.isEmpty { parts.append(AgentLoadsShown.count(servers.count, "MCP server")) }
            if agents > 0 { parts.append(AgentLoadsShown.count(agents, "agent")) }
            return parts.joined(separator: " · ")
        }
    }

    /// Skills or hooks of one source.
    struct ItemGroup: Equatable, Identifiable {
        struct Item: Equatable, Identifiable {
            let id: String
            let name: String
            /// A skill's folder ("~/.claude/skills/x"); empty for a hook.
            let folder: String
        }

        /// "user", "project", "plugin:<id>".
        let id: String
        let title: String
        let note: String
        let items: [Item]
        /// The folder that holds every item's folder ("~/.claude/skills"), when they share one: the row shows it once.
        /// Empty for hooks, and for skills in several folders (each shows its own).
        var folder = ""

        /// The parent folder of every item, when it is the same for all.
        static func commonFolder(_ items: [Item]) -> String {
            let parents = Set(items.map { item -> String in
                guard let slash = item.folder.lastIndex(of: "/") else { return "" }
                return String(item.folder[..<slash])
            })
            guard parents.count == 1, let parent = parents.first else { return "" }
            return parent
        }

        /// A folder in the forms a column can show, longest first: whole, then with one run of its middle folders
        /// as "…" ("~/.claude/plugins/synced/…/data/skills"). Its first two folders and its last stay, and a cut
        /// never falls inside a folder's name.
        static func folderForms(_ folder: String) -> [String] {
            let parts = folder.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            guard parts.count > 3 else { return [folder] }
            var forms: Set<String> = []
            for start in 2..<(parts.count - 1) {
                for end in (start + 1)...(parts.count - 1) {
                    forms.insert((parts[..<start] + ["…"] + parts[end...]).joined(separator: "/"))
                }
            }
            return [folder] + forms.sorted { ($1.count, $0) < ($0.count, $1) }
        }
    }

    var servers: [ServerGroup] = []
    var plugins: [Plugin] = []
    var skills: [ItemGroup] = []
    var hooks: [ItemGroup] = []
    /// Every server of the agent's own, all groups.
    var serverCount = 0

    static let syncedNote = "Synced from your claude.ai organization"
    static let claudeAIDetail = "claude.ai"

    /// The synced plugins that are on: "Turn off all synced plugins" turns these off.
    var syncedOn: [String] { plugins.filter { $0.synced && $0.enabled }.map(\.id) }

    /// "1 skill", "2 skills".
    static func count(_ count: Int, _ word: String) -> String {
        "\(count) \(word)\(count == 1 ? "" : "s")"
    }

    /// The name of a plugin ID ("stripe" of "stripe@claude-plugins-official").
    static func pluginName(_ id: String) -> String {
        id.split(separator: "@", maxSplits: 1).first.map(String.init) ?? id
    }

    static func marketplace(_ id: String) -> String {
        let parts = id.split(separator: "@", maxSplits: 1)
        return parts.count == 2 ? String(parts[1]) : ""
    }

    /// The inventory, for the agent named `agentName` ("Claude Code"), with the folder named `folderName` for a
    /// project's own items ("fitfight-main", or empty for the home folder).
    static func of(_ inventory: PWAgentInventory, agentName: String, folderName: String) -> AgentLoadsShown {
        var shown = AgentLoadsShown()
        let plugins = inventory.plugins.map { plugin in
            Plugin(
                id: plugin.id, name: pluginName(plugin.id), marketplace: marketplace(plugin.id), version: plugin.version, enabled: plugin.enabled,
                synced: plugin.synced, skills: plugin.skills, hooks: plugin.hooks, servers: plugin.servers, agents: Int(plugin.agents))
        }
        let byID = Dictionary(plugins.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // The agent's own plugins first, then the synced ones, each by name.
        shown.plugins = plugins.sorted { ($0.synced ? 1 : 0, $0.name, $0.id) < ($1.synced ? 1 : 0, $1.name, $1.id) }
        let pluginOrder = Dictionary(shown.plugins.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })

        // One row by name (9.2): a name the agent gave twice is one row, with the sources and plugins of both.
        var merged: [PWAgentServer] = []
        for server in inventory.servers {
            if let at = merged.firstIndex(where: { $0.name == server.name }) {
                merged[at].sources += server.sources.filter { !merged[at].sources.contains($0) }
                merged[at].plugins += server.plugins.filter { !merged[at].plugins.contains($0) }
            } else {
                merged.append(server)
            }
        }
        shown.serverCount = merged.count

        var settings: [Server] = []
        var byPlugin: [String: [Server]] = [:]
        var shared: [Server] = []
        var claudeAI: [Server] = []
        for var server in merged {
            // A plugin's server with no plugin listed: its plugin from Claude's name, "plugin:<plugin>:<server>".
            if server.plugins.isEmpty, server.sources.contains("plugin"), server.name.hasPrefix("plugin:") {
                let name = server.name.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false).dropFirst().first.map(String.init) ?? ""
                if !name.isEmpty { server.plugins = [plugins.first { $0.name == name }?.id ?? name] }
            }
            let row = Self.server(server, plugins: byID)
            let sources = Set(server.sources)
            if !sources.isDisjoint(with: ["user", "project", "local", "codex", "opencode"]) || (server.plugins.isEmpty && !sources.contains("claudeai")) {
                settings.append(row)
            } else if server.plugins.count == 1, let plugin = server.plugins.first {
                byPlugin[plugin, default: []].append(row)
            } else if server.plugins.count > 1 {
                shared.append(row)
            } else {
                claudeAI.append(row)
            }
        }
        let byName: (Server, Server) -> Bool = { ($0.name.lowercased(), $0.id) < ($1.name.lowercased(), $1.id) }
        if !settings.isEmpty {
            shown.servers.append(ServerGroup(kind: .settings, title: "Your \(agentName) settings", note: "", servers: settings.sorted(by: byName)))
        }
        for plugin in byPlugin.keys.sorted(by: { (pluginOrder[$0] ?? Int.max, $0) < (pluginOrder[$1] ?? Int.max, $1) }) {
            let known = byID[plugin]
            shown.servers.append(
                ServerGroup(
                    kind: .plugin(plugin), title: known?.name ?? pluginName(plugin), note: known?.note ?? marketplace(plugin),
                    servers: (byPlugin[plugin] ?? []).sorted(by: byName)))
        }
        if !shared.isEmpty {
            let allSynced = shared.allSatisfy { $0.plugins.allSatisfy { byID[$0]?.synced == true } }
            shown.servers.append(ServerGroup(kind: .shared, title: "Shared by several plugins", note: allSynced ? syncedNote : "", servers: shared.sorted(by: byName)))
        }
        if !claudeAI.isEmpty {
            shown.servers.append(ServerGroup(kind: .claudeAI, title: "claude.ai connectors", note: "", servers: claudeAI.sorted(by: byName)))
        }

        let sourceTitle = { (source: String) -> (title: String, note: String) in
            switch source {
            case "user": return ("Your \(agentName) settings", "")
            case "project": return (folderName.isEmpty ? "This folder" : folderName, "This project")
            default:
                guard source.hasPrefix("plugin:") else { return (source, "") }
                let plugin = String(source.dropFirst("plugin:".count))
                return (byID[plugin]?.name ?? pluginName(plugin), byID[plugin]?.note ?? marketplace(plugin))
            }
        }
        let sourceRank = { (source: String) -> (Int, Int, String) in
            switch source {
            case "user": return (0, 0, source)
            case "project": return (1, 0, source)
            default:
                if source.hasPrefix("plugin:") { return (2, pluginOrder[String(source.dropFirst("plugin:".count))] ?? Int.max, source) }
                return (3, 0, source)
            }
        }
        func groups(_ items: [(source: String, name: String, folder: String)]) -> [ItemGroup] {
            var bySource: [String: [ItemGroup.Item]] = [:]
            for item in items {
                bySource[item.source, default: []].append(ItemGroup.Item(id: "\(item.source)/\(item.name)/\(item.folder)", name: item.name, folder: item.folder))
            }
            return bySource.keys.sorted { sourceRank($0) < sourceRank($1) }.map { source in
                let (title, note) = sourceTitle(source)
                var seen = Set<String>()
                let items = (bySource[source] ?? []).filter { seen.insert($0.id).inserted }
                return ItemGroup(id: source, title: title, note: note, items: items)
            }
        }
        shown.skills = groups(inventory.skills.map { ($0.source, $0.name, $0.folder) }).map { group in
            let items = group.items.sorted { $0.name.lowercased() < $1.name.lowercased() }
            return ItemGroup(id: group.id, title: group.title, note: group.note, items: items, folder: ItemGroup.commonFolder(items))
        }
        // The agent's own hooks are in its settings: the account's, or the project's.
        shown.hooks = groups(inventory.hooks.map { ($0.source, $0.event, "") }).map { group in
            let note = group.id == "user" ? "settings.json" : group.id == "project" ? ".claude/settings.json" : group.note
            return ItemGroup(id: group.id, title: group.title, note: note, items: group.items)
        }
        return shown
    }

    private static func server(_ server: PWAgentServer, plugins: [String: Plugin]) -> Server {
        let state: Server.State
        if server.off || server.status == "off" {
            state = .off
        } else {
            switch server.status {
            case "connected": state = .connected
            case "needs_auth", "needs-auth": state = .needsSignIn
            case "failed": state = .failed(server.errorCode)
            case "pending": state = .pending
            case "disabled": state = .disabled
            case "configured": state = .configured
            default: state = .other(server.status)
            }
        }
        let detail: String
        switch server.transport {
        case "claudeai-proxy": detail = claudeAIDetail
        case "": detail = server.urlHost
        default: detail = server.urlHost.isEmpty ? server.transport : "\(server.transport) · \(server.urlHost)"
        }
        let sources = Set(server.sources)
        let scope = sources.contains("user") ? "" : sources.contains("project") ? "project" : sources.contains("local") ? "local" : ""
        return Server(
            id: server.name, name: shownName(server.name), state: state, detail: detail, toolCount: Int(server.toolCount), plugins: server.plugins,
            pluginNames: server.plugins.map { plugins[$0]?.name ?? pluginName($0) }, scope: scope, inBastion: server.inBastion, copyable: server.copyable,
            urlHost: server.urlHost)
    }

    /// Claude names a plugin's server "plugin:<plugin>:<server>" and a connector "claude.ai <name>": the row shows
    /// the last part, under its plugin or the connectors.
    static func shownName(_ name: String) -> String {
        if name.hasPrefix("plugin:") {
            let parts = name.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
            if parts.count == 3, !parts[2].isEmpty { return String(parts[2]) }
        }
        if name.hasPrefix("claude.ai "), name.count > "claude.ai ".count { return String(name.dropFirst("claude.ai ".count)) }
        return name
    }
}
