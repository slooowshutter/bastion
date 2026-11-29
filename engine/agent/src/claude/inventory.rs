//! Card E1202. Pure readers of what Claude Code says it loads, and the lines
//! the engine sends for it (CONTRACTS-12.md 9.1 to 9.4): the rows of
//! `mcp_status`, `claude plugin list --json` and the text of `claude plugin
//! details`. The format is the one of Claude Code 2.1.322
//! (`tests/fixtures/claude-inventory/`); it is not a stable API, so each
//! reader skips what it does not know, and never fails for one entry.
//!
//! What leaves these readers for the app holds no URL path or query, no
//! header value, no environment value and no free text of an error. The one
//! exception is `server_config`, which the engine uses inside itself to copy
//! a server into Bastion's own list.

use serde_json::{Value, json};

/// One server of the answer to `mcp_status`.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct McpStatusRow {
    /// As Claude names it: `pencil`, `plugin:stripe:stripe`, `claude.ai Gmail`.
    pub name: String,
    /// `connected`, `needs_auth`, `failed`, `pending`, `disabled`, or another
    /// status as Claude gives it (`needs-auth` is written `needs_auth`).
    pub status: String,
    /// `user`, `project`, `local`, `dynamic` (a plugin), `claudeai`.
    pub scope: String,
    /// `user`, `project`, `local`, `plugin`, `claudeai`.
    pub source: String,
    /// `stdio`, `http`, `sse`, `claudeai-proxy`, or another.
    pub transport: String,
    /// The host of its URL (with the port when there is one). Empty: none.
    pub url_host: String,
    /// The path of its URL, for the engine's own comparison with Bastion's
    /// list only: never sent.
    pub url_path: String,
    /// The code of its error ("ENOENT"), or empty.
    pub error_code: String,
    pub tool_count: u32,
}

/// The config of one server, with its values: for the engine only (9.3,
/// "Give to every agent"). Never logged, never sent.
#[derive(Clone, PartialEq, Eq)]
pub enum ServerConfig {
    Stdio {
        command: String,
        args: Vec<String>,
        env: Vec<(String, String)>,
    },
    /// `http`, or `sse` when `sse` is true.
    Http {
        url: String,
        headers: Vec<(String, String)>,
        sse: bool,
    },
    /// Another transport (`claudeai-proxy`, …): it cannot be copied.
    Other,
}

impl std::fmt::Debug for ServerConfig {
    // The values stay out of every log and panic message.
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            ServerConfig::Stdio { args, env, .. } => write!(f, "Stdio({} args, {} env)", args.len(), env.len()),
            ServerConfig::Http { headers, sse, .. } => write!(f, "Http(sse {sse}, {} headers)", headers.len()),
            ServerConfig::Other => write!(f, "Other"),
        }
    }
}

/// One plugin of `claude plugin list --json`.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct PluginRow {
    /// `<name>@<marketplace>`.
    pub id: String,
    pub version: String,
    /// `user`, `project`, `local`.
    pub scope: String,
    pub enabled: bool,
    /// Its folder on the disk. Empty: none given.
    pub install_path: String,
    /// The keys of its `mcpServers`.
    pub servers: Vec<String>,
}

impl PluginRow {
    /// The part of the ID before `@`.
    pub fn name(&self) -> &str {
        self.id.split('@').next().unwrap_or_default()
    }
}

/// What `claude plugin details` says a plugin holds.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct PluginParts {
    pub skills: Vec<String>,
    /// Hook events: `SessionStart`, `PostToolUse`, …
    pub hooks: Vec<String>,
    pub servers: Vec<String>,
    pub agents: u32,
}

/// What came back for one control request.
#[derive(Debug, Clone, PartialEq)]
pub enum Answer {
    /// The `response` object of a `success` answer (`{}` when it has none).
    Success(Value),
    /// The `error` text of an `error` answer. It may hold a path: the engine
    /// keeps only its code (`error_code`).
    Error(String),
}

/// `{"type":"control_request","request_id":<id>,"request":<request>}`.
pub fn control_request(request_id: &str, request: Value) -> Vec<u8> {
    json!({ "type": "control_request", "request_id": request_id, "request": request })
        .to_string()
        .into_bytes()
}

/// The request `mcp_toggle` for one server (9.4): `enabled` false turns it
/// off, true turns it on. Claude saves it for the folder of the process.
pub fn mcp_toggle(request_id: &str, server: &str, enabled: bool) -> Vec<u8> {
    control_request(
        request_id,
        json!({ "subtype": "mcp_toggle", "serverName": server, "enabled": enabled }),
    )
}

/// A line of Claude that answers a control request: its `request_id` and
/// the answer. `None` for any other line.
pub fn control_response(line: &[u8]) -> Option<(String, Answer)> {
    let frame: Value = serde_json::from_slice(line).ok()?;
    if frame["type"] != "control_response" {
        return None;
    }
    let response = &frame["response"];
    let request_id = response["request_id"].as_str()?.to_string();
    let answer = match response["subtype"].as_str()? {
        "success" => Answer::Success(match &response["response"] {
            Value::Null => json!({}),
            value => value.clone(),
        }),
        "error" => Answer::Error(response["error"].as_str().unwrap_or_default().to_string()),
        _ => return None,
    };
    Some((request_id, answer))
}

/// The rows of the `response` of a `mcp_status` answer
/// (`{"mcpServers":[…]}`). `None` when it holds no such list. An entry with
/// no name is skipped.
pub fn parse_mcp_status(response: &Value) -> Option<Vec<McpStatusRow>> {
    let servers = response.get("mcpServers")?.as_array()?;
    Some(servers.iter().filter_map(status_row).collect())
}

fn status_row(entry: &Value) -> Option<McpStatusRow> {
    let text = |value: &Value| value.as_str().unwrap_or_default().to_string();
    let name = entry["name"].as_str().filter(|name| !name.is_empty())?.to_string();
    let config = &entry["config"];
    let url = config["url"].as_str().unwrap_or_default();
    let (host, path) = url_host_path(url).unwrap_or_default();
    let status = match entry["status"].as_str().unwrap_or_default() {
        "needs-auth" => "needs_auth".to_string(),
        other => other.to_string(),
    };
    let transport = match entry["transport"].as_str() {
        Some(transport) => transport.to_string(),
        None => config["type"].as_str().unwrap_or("stdio").to_string(),
    };
    Some(McpStatusRow {
        name,
        status,
        scope: text(&entry["scope"]),
        source: text(&entry["source"]),
        transport,
        url_host: entry["urlHost"].as_str().map(str::to_string).unwrap_or(host),
        url_path: path,
        error_code: entry["error"].as_str().map(error_code).unwrap_or_default(),
        tool_count: entry["tools"]
            .as_array()
            .map_or(0, |tools| u32::try_from(tools.len()).unwrap_or(u32::MAX)),
    })
}

/// The config of the server `name` in the `response` of a `mcp_status`
/// answer, with its values. `None`: no such server.
pub fn server_config(response: &Value, name: &str) -> Option<ServerConfig> {
    let entry = response
        .get("mcpServers")?
        .as_array()?
        .iter()
        .find(|entry| entry["name"].as_str() == Some(name))?;
    let config = &entry["config"];
    let transport = entry["transport"].as_str().or_else(|| config["type"].as_str()).unwrap_or("stdio");
    let pairs = |value: &Value| -> Vec<(String, String)> {
        value
            .as_object()
            .map(|object| {
                object
                    .iter()
                    .filter_map(|(key, value)| Some((key.clone(), value.as_str()?.to_string())))
                    .collect()
            })
            .unwrap_or_default()
    };
    Some(match transport {
        "stdio" => ServerConfig::Stdio {
            command: config["command"].as_str()?.to_string(),
            args: config["args"]
                .as_array()
                .map(|args| args.iter().filter_map(|arg| arg.as_str().map(str::to_string)).collect())
                .unwrap_or_default(),
            env: pairs(&config["env"]),
        },
        "http" | "sse" => ServerConfig::Http {
            url: config["url"].as_str()?.to_string(),
            headers: pairs(&config["headers"]),
            sse: transport == "sse",
        },
        _ => ServerConfig::Other,
    })
}

/// The plugins of `claude plugin list --json`. `None` when the output is
/// not a JSON list. An entry with no `id` is skipped.
pub fn parse_plugin_list(output: &[u8]) -> Option<Vec<PluginRow>> {
    let list: Value = serde_json::from_slice(output).ok()?;
    let text = |value: &Value| value.as_str().unwrap_or_default().to_string();
    Some(
        list.as_array()?
            .iter()
            .filter_map(|entry| {
                Some(PluginRow {
                    id: entry["id"].as_str().filter(|id| !id.is_empty())?.to_string(),
                    version: text(&entry["version"]),
                    scope: text(&entry["scope"]),
                    enabled: entry["enabled"].as_bool().unwrap_or(false),
                    install_path: text(&entry["installPath"]),
                    servers: entry["mcpServers"]
                        .as_object()
                        .map(|servers| servers.keys().cloned().collect())
                        .unwrap_or_default(),
                })
            })
            .collect(),
    )
}

/// The parts of a plugin from the text of `claude plugin details`: each
/// line is matched on its own (9.2), and a line that matches no rule is
/// skipped. The rules: `Skills (<n>)  a, b`, `Agents (<n>)  …`,
/// `Hooks (<n>)  E1, E2  (…)`, `MCP servers (<n>)  s  (…)`.
pub fn parse_plugin_details(text: &str) -> PluginParts {
    let mut parts = PluginParts::default();
    for line in text.lines() {
        let line = line.trim();
        for (label, kind) in [("Skills", 0), ("Agents", 1), ("Hooks", 2), ("MCP servers", 3)] {
            let Some((count, names)) = counted(line, label) else { continue };
            match kind {
                0 => parts.skills = names,
                1 => parts.agents = count,
                2 => parts.hooks = names,
                _ => parts.servers = names,
            }
        }
    }
    parts
}

/// `<label> (<n>)` then, after two spaces, the names joined with `, `, and
/// after two more spaces a note in parentheses that is not a name.
fn counted(line: &str, label: &str) -> Option<(u32, Vec<String>)> {
    let rest = line.strip_prefix(label)?.strip_prefix(" (")?;
    let (count, rest) = rest.split_once(')')?;
    let count: u32 = count.parse().ok()?;
    if !rest.is_empty() && !rest.starts_with("  ") {
        return None;
    }
    let list = rest.trim().split("  (").next().unwrap_or_default();
    let names = list
        .split(',')
        .map(str::trim)
        .filter(|name| !name.is_empty())
        .map(str::to_string)
        .collect();
    Some((count, names))
}

/// The code of an error text: its first word when that is a code
/// (`ENOENT: no such file …`), else the text in the first parentheses that
/// is one (`… after 30000ms (ETIMEDOUT): …`, the rule of CONTRACTS-12.md
/// 2.4). A code is upper case letters, digits and `_`, with a letter. Empty
/// when there is none: never free text.
pub fn error_code(text: &str) -> String {
    let is_code = |word: &str| {
        word.len() >= 2
            && word
                .bytes()
                .all(|byte| byte.is_ascii_uppercase() || byte.is_ascii_digit() || byte == b'_')
            && word.bytes().any(|byte| byte.is_ascii_uppercase())
    };
    let first = text.split([':', ' ']).next().unwrap_or_default();
    // "MCP error -32000: Connection closed": the word MCP names the
    // protocol, not the error.
    if is_code(first) && first != "MCP" {
        return first.to_string();
    }
    // Claude's own texts with no code: a fixed name for each.
    let lower = text.to_ascii_lowercase();
    for (phrase, code) in [("connection closed", "CONNECTION_CLOSED"), ("timed out", "TIMEOUT")] {
        if lower.contains(phrase) {
            return code.to_string();
        }
    }
    let mut rest = text;
    while let Some(open) = rest.find('(') {
        rest = &rest[open + 1..];
        let Some(close) = rest.find(')') else { break };
        if is_code(&rest[..close]) {
            return rest[..close].to_string();
        }
        rest = &rest[close..];
    }
    String::new()
}

/// The host (with its port) and the path of a URL, without user, query or
/// fragment. `None` for a text with no `://`.
pub fn url_host_path(url: &str) -> Option<(String, String)> {
    let (_, rest) = url.split_once("://")?;
    let end = rest.find(['/', '?', '#']).unwrap_or(rest.len());
    let authority = &rest[..end];
    let host = authority.rsplit('@').next().unwrap_or_default().to_ascii_lowercase();
    let after = &rest[end..];
    let path = match after.starts_with('/') {
        true => &after[..after.find(['?', '#']).unwrap_or(after.len())],
        false => "",
    };
    let path = path.trim_end_matches('/');
    Some((host, if path.is_empty() { "/".to_string() } else { path.to_string() }))
}

/// The plugin of a server that a plugin ships, as Claude names it:
/// `plugin:<plugin>:<server>` gives `(<plugin>, <server>)`.
pub fn plugin_server(name: &str) -> Option<(&str, &str)> {
    let rest = name.strip_prefix("plugin:")?;
    let (plugin, server) = rest.split_once(':')?;
    (!plugin.is_empty() && !server.is_empty()).then_some((plugin, server))
}

#[cfg(test)]
mod tests {
    use super::*;

    const FIXTURES: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../../tests/fixtures/claude-inventory");

    fn fixture(name: &str) -> String {
        std::fs::read_to_string(format!("{FIXTURES}/{name}")).expect("fixture")
    }

    fn answers() -> Vec<(String, Answer)> {
        fixture("control-responses.jsonl")
            .lines()
            .filter_map(|line| control_response(line.as_bytes()))
            .collect()
    }

    #[test]
    fn e1202_the_recorded_answers_are_read() {
        let answers = answers();
        let ids: Vec<&str> = answers.iter().map(|(id, _)| id.as_str()).collect();
        assert_eq!(ids, ["init", "s1", "s2", "t1"]);
        let Answer::Success(init) = &answers[0].1 else { panic!("init") };
        assert_eq!(init["claude_code_version"], "2.1.322");
        let Answer::Error(error) = &answers[3].1 else {
            panic!("the reconnect is an error")
        };
        assert_eq!(error_code(error), "ENOENT");
        assert_eq!(error_code("MCP error -32000: Connection closed"), "CONNECTION_CLOSED");
        assert_eq!(error_code("Connection closed"), "CONNECTION_CLOSED");
        assert_eq!(error_code("Request timed out after 30000ms"), "TIMEOUT");
        assert_eq!(error_code("something went wrong"), "");
        assert!(control_response(br#"{"type":"system","subtype":"init"}"#).is_none());
        assert!(control_response(b"not json").is_none());
    }

    #[test]
    fn e1202_mcp_status_rows_hold_no_url_path_and_no_error_text() {
        let answers = answers();
        let Answer::Success(first) = &answers[1].1 else { panic!("s1") };
        let rows = parse_mcp_status(first).expect("rows");
        assert_eq!(rows.len(), 11);
        let row = |name: &str| rows.iter().find(|row| row.name == name).expect(name).clone();
        let context7 = row("plugin:context7:context7");
        assert_eq!(
            (context7.status.as_str(), context7.source.as_str(), context7.scope.as_str()),
            ("needs_auth", "plugin", "dynamic")
        );
        // No `urlHost` in the answer: the host of the URL, never its query.
        assert_eq!(context7.url_host, "mcp.context7.com");
        assert_eq!(context7.url_path, "/mcp");
        let pencil = row("pencil");
        assert_eq!((pencil.status.as_str(), pencil.error_code.as_str()), ("failed", "ENOENT"));
        assert_eq!((pencil.transport.as_str(), pencil.url_host.as_str()), ("stdio", ""));
        assert_eq!(row("notion").tool_count, 3);
        assert_eq!(row("blend").url_host, "127.0.0.1:53076");
        assert_eq!(row("gitnexus").status, "pending");
        let docs = row("claude.ai Claude Docs");
        assert_eq!((docs.transport.as_str(), docs.source.as_str()), ("claudeai-proxy", "claudeai"));
        let Answer::Success(second) = &answers[2].1 else { panic!("s2") };
        let rows = parse_mcp_status(second).expect("rows");
        let gitnexus = rows.iter().find(|row| row.name == "gitnexus").expect("gitnexus");
        // "Connection closed" has a fixed code (the lead, 23 Nov: the page
        // showed "Failed · MCP" for "MCP error -32000: Connection closed").
        assert_eq!(
            (gitnexus.status.as_str(), gitnexus.error_code.as_str()),
            ("failed", "CONNECTION_CLOSED")
        );
        assert!(rows.iter().all(|row| row.status != "pending"));
        assert!(parse_mcp_status(&json!({"other": []})).is_none());
    }

    #[test]
    fn e1202_the_config_of_a_server_keeps_its_values_for_the_engine_only() {
        let answers = answers();
        let Answer::Success(first) = &answers[1].1 else { panic!("s1") };
        let Some(ServerConfig::Stdio { command, args, env }) = server_config(first, "pencil") else {
            panic!("pencil is stdio")
        };
        assert!(command.ends_with("mcp-server-darwin-arm64"));
        assert_eq!(args, ["--app", "cursor"]);
        assert!(env.is_empty());
        let Some(ServerConfig::Http { url, sse, .. }) = server_config(first, "plugin:stripe:stripe") else {
            panic!("stripe is http")
        };
        assert_eq!((url.as_str(), sse), ("https://mcp.stripe.com", false));
        assert_eq!(server_config(first, "claude.ai Claude Docs"), Some(ServerConfig::Other));
        assert_eq!(server_config(first, "nobody"), None);
        let with_values = json!({"mcpServers": [{"name": "x", "transport": "sse",
            "config": {"type": "sse", "url": "https://h.example/sse", "headers": {"Authorization": "Bearer s3cret"}}}]});
        let config = server_config(&with_values, "x").expect("x");
        assert!(!format!("{config:?}").contains("s3cret"), "no value in a debug text");
        let ServerConfig::Http { headers, sse, .. } = config else {
            panic!("http")
        };
        assert_eq!(
            (headers, sse),
            (vec![("Authorization".to_string(), "Bearer s3cret".to_string())], true)
        );
    }

    #[test]
    fn e1202_the_plugin_list_is_read() {
        let plugins = parse_plugin_list(fixture("plugin-list.json").as_bytes()).expect("a list");
        assert_eq!(plugins.len(), 10);
        let stripe = plugins
            .iter()
            .find(|plugin| plugin.id == "stripe@claude-plugins-official")
            .expect("stripe");
        assert_eq!(
            (stripe.version.as_str(), stripe.scope.as_str(), stripe.enabled),
            ("0.11.17", "user", true)
        );
        assert_eq!(
            (stripe.servers.as_slice(), stripe.name()),
            (["stripe".to_string()].as_slice(), "stripe")
        );
        assert!(stripe.install_path.ends_with("stripe/0.11.17"));
        assert!(parse_plugin_list(b"{}").is_none());
        assert_eq!(parse_plugin_list(br#"[{"version":"1"},{"id":"a@b"}]"#).expect("list").len(), 1);
    }

    #[test]
    fn e1202_plugin_details_are_read_line_by_line() {
        let stripe = parse_plugin_details(&fixture("plugin-details-stripe.txt"));
        assert_eq!(stripe.skills.len(), 12);
        assert_eq!(stripe.skills[0], "connect-recommend");
        assert_eq!(
            stripe.hooks,
            [
                "SessionStart",
                "PostToolUse",
                "PostToolUseFailure",
                "PostToolBatch",
                "UserPromptSubmit"
            ]
        );
        assert_eq!((stripe.servers.as_slice(), stripe.agents), (["stripe".to_string()].as_slice(), 1));
        let caveman = parse_plugin_details(&fixture("plugin-details-caveman.txt"));
        assert_eq!(caveman.skills, ["caveman", "caveman-commit", "caveman-review"]);
        assert_eq!(caveman.hooks, ["SessionStart", "UserPromptSubmit"]);
        assert!(caveman.servers.is_empty());
        assert_eq!(caveman.agents, 0);
        // A line that matches no rule is skipped, never an error.
        assert_eq!(parse_plugin_details("Skills (x)  a\nSkillsy (1)  b\n\u{0}"), PluginParts::default());
    }

    #[test]
    fn e1202_codes_hosts_and_plugin_names() {
        assert_eq!(error_code("Connection failed after 30000ms (ETIMEDOUT): x"), "ETIMEDOUT");
        assert_eq!(error_code("No URL configured for this server"), "");
        assert_eq!(error_code("failed (see https://x/y)"), "");
        assert_eq!(error_code("A"), "");
        assert_eq!(
            url_host_path("https://user:pw@Mcp.Example.com:8443/a/b/?q=secret#f"),
            Some(("mcp.example.com:8443".to_string(), "/a/b".to_string()))
        );
        assert_eq!(
            url_host_path("https://h.example?x=1"),
            Some(("h.example".to_string(), "/".to_string()))
        );
        assert_eq!(url_host_path("no url"), None);
        assert_eq!(plugin_server("plugin:stripe:stripe"), Some(("stripe", "stripe")));
        assert_eq!(plugin_server("pencil"), None);
        let line: Value = serde_json::from_slice(&mcp_toggle("r1", "pencil", false)).expect("JSON");
        assert_eq!(
            line,
            json!({"type":"control_request","request_id":"r1","request":{"subtype":"mcp_toggle","serverName":"pencil","enabled":false}})
        );
    }
}
