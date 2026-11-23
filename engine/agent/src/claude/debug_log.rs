//! Card E1201. The lines of Claude's debug file that name a startup hook or
//! an MCP server, and their time (CONTRACTS-12.md 2.4). Pure: no file, no
//! clock. The session manager reads the file and gives each whole line.
//!
//! The format is not a stable API of Claude Code. Each line is matched on
//! its own by the rules of 2.4 (Claude Code 2.1.322); a line that matches no
//! rule gives `None`, never an error. A child never holds a URL, a header,
//! a path or the free text of an error: a hook is named by its plugin or by
//! the file name of its script, a failed server has only its error code.

use pitwall_core::limits::START_CHILD_TEXT_MAX_BYTES;
use pitwall_protocol::pb;

/// The step that a line of the debug file adds a child to.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Part {
    /// A `SessionStart` hook: the step `hooks`.
    Hooks,
    /// An MCP server: the step `mcp`.
    Mcp,
}

/// One line that matched a rule of 2.4.
#[derive(Debug, Clone, PartialEq)]
pub struct DebugLine {
    pub part: Part,
    /// `name` and `detail` are cut at `START_CHILD_TEXT_MAX_BYTES`.
    pub child: pb::StartStepChild,
}

/// The programs that run a hook's script: a hook named by its command is
/// named by the first word that is none of them.
const RUNNERS: [&str; 6] = ["env", "node", "bash", "sh", "python3", "python"];

/// The child of one line (2.4), or `None` for a line that matches no rule.
/// `line` has no line end.
pub fn parse_line(line: &str) -> Option<DebugLine> {
    // `<ISO time> [DEBUG] <rest>`: the other levels repeat what a debug
    // line says.
    let (_, rest) = line.split_once(' ')?;
    let rest = rest.strip_prefix("[DEBUG] ")?;
    if let Some(hook) = rest.strip_prefix("Hooks: SessionStart:") {
        return hook_line(hook);
    }
    server_line(rest.strip_prefix("MCP server \"")?)
}

/// `<matcher> [<command>] (plugin <name>@<marketplace>) finished with
/// status <n> (<ms>ms)`, or `moved to the background (<ms>ms)` for a hook
/// that goes on after the start (`ok`), the plugin part optional.
fn hook_line(text: &str) -> Option<DebugLine> {
    let (head, status, time) = match text.rsplit_once(" finished with status ") {
        Some((head, tail)) => {
            let (status, time) = tail.split_once(' ')?;
            let status: i64 = status.parse().ok()?;
            (head, if status == 0 { "ok" } else { "failed" }, time)
        }
        None => {
            let (head, time) = text.rsplit_once(" moved to the background ")?;
            (head, "ok", time)
        }
    };
    let duration_ms = millis(time.strip_prefix('(')?.strip_suffix("ms)")?)?;
    let name = match head.strip_suffix(')').and_then(|head| head.rsplit_once(" (plugin ")) {
        Some((_, plugin)) => plugin.rsplit_once('@').map_or(plugin, |(name, _)| name).to_string(),
        None => {
            let (_, command) = head.split_once(" [")?;
            script_name(command.strip_suffix(']')?)
        }
    };
    Some(child(Part::Hooks, &name, status, Some(duration_ms), ""))
}

/// The last path part of the first word of `command` that is not a runner
/// and holds no `=` (`KEY=value` can be a token), with its quotes taken off
/// and cut at the first `?` or `#` (a query can be a token too). `hook`
/// when there is none.
fn script_name(command: &str) -> String {
    words(command)
        .into_iter()
        .filter(|word| !word.contains('='))
        .map(|word| {
            let path = word.split(['?', '#']).next().unwrap_or_default();
            path.rsplit('/').next().unwrap_or_default().to_string()
        })
        .find(|name| !name.is_empty() && !RUNNERS.contains(&name.as_str()))
        .unwrap_or_else(|| "hook".to_string())
}

/// The words of a command, split at spaces outside quotes, quotes taken off.
fn words(command: &str) -> Vec<String> {
    let mut words = Vec::new();
    let mut word = String::new();
    let mut quote: Option<char> = None;
    for c in command.chars() {
        match (quote, c) {
            (Some(open), c) if c == open => quote = None,
            (Some(_), c) => word.push(c),
            (None, '"' | '\'') => quote = Some(c),
            (None, c) if c.is_whitespace() => {
                if !word.is_empty() {
                    words.push(std::mem::take(&mut word));
                }
            }
            (None, c) => word.push(c),
        }
    }
    if !word.is_empty() {
        words.push(word);
    }
    words
}

/// `<name>": <tail>` of an `MCP server "` line.
fn server_line(text: &str) -> Option<DebugLine> {
    let (name, tail) = text.split_once("\": ")?;
    if tail.starts_with("Starting connection with timeout of ") {
        return Some(child(Part::Mcp, name, "pending", None, ""));
    }
    if tail == "Skipping connection (cached needs-auth)" {
        return Some(child(Part::Mcp, name, "needs_auth", None, ""));
    }
    if tail.starts_with("Successfully connected") {
        let (_, time) = tail.rsplit_once(" in ")?;
        let duration_ms = millis(time.strip_suffix("ms")?)?;
        return Some(child(Part::Mcp, name, "connected", Some(duration_ms), ""));
    }
    let after = tail.strip_prefix("Connection failed after ")?;
    let digits = after.find(|c: char| !c.is_ascii_digit()).unwrap_or(after.len());
    let duration_ms = millis(&after[..digits])?;
    let rest = after[digits..].strip_prefix("ms")?;
    Some(child(Part::Mcp, name, "failed", Some(duration_ms), &error_code(rest)))
}

/// The text of the first parentheses of `rest`, when it is upper case
/// letters, digits and `_` only (`ENOENT`); else empty.
fn error_code(rest: &str) -> String {
    let Some((_, open)) = rest.split_once('(') else {
        return String::new();
    };
    let Some((code, _)) = open.split_once(')') else {
        return String::new();
    };
    let plain = !code.is_empty() && code.chars().all(|c| c.is_ascii_uppercase() || c.is_ascii_digit() || c == '_');
    if plain { code.to_string() } else { String::new() }
}

fn millis(text: &str) -> Option<u64> {
    if text.is_empty() || !text.bytes().all(|byte| byte.is_ascii_digit()) {
        return None;
    }
    text.parse().ok()
}

fn child(part: Part, name: &str, status: &str, duration_ms: Option<u64>, detail: &str) -> DebugLine {
    DebugLine {
        part,
        child: pb::StartStepChild {
            name: cut(name),
            status: status.to_string(),
            duration_ms,
            detail: cut(detail),
        },
    }
}

/// At most `START_CHILD_TEXT_MAX_BYTES`, cut at a character border.
pub fn cut(text: &str) -> String {
    let mut end = text.len().min(START_CHILD_TEXT_MAX_BYTES);
    while !text.is_char_boundary(end) {
        end -= 1;
    }
    text[..end].to_string()
}

/// The whole lines of a file that grows, from the bytes read so far: a line
/// is given once its line end came. A line that is not UTF-8 is given with
/// its bad bytes replaced; it then matches no rule, or matches with the
/// replaced characters.
#[derive(Debug, Default)]
pub struct Lines {
    partial: Vec<u8>,
}

impl Lines {
    /// The lines that `bytes` ends, in order, with no line end.
    pub fn push(&mut self, bytes: &[u8]) -> Vec<String> {
        let mut lines = Vec::new();
        let mut rest = bytes;
        while let Some(end) = rest.iter().position(|byte| *byte == b'\n') {
            self.partial.extend_from_slice(&rest[..end]);
            let line = std::mem::take(&mut self.partial);
            lines.push(String::from_utf8_lossy(&line).trim_end_matches('\r').to_string());
            rest = &rest[end + 1..];
        }
        self.partial.extend_from_slice(rest);
        lines
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const FIXTURE: &str = include_str!("../../../../tests/fixtures/claude-debug/start-hooks-mcp-startup.txt");

    fn parsed(line: &str) -> Option<(Part, String, String, Option<u64>, String)> {
        parse_line(line).map(|got| (got.part, got.child.name, got.child.status, got.child.duration_ms, got.child.detail))
    }

    #[test]
    fn e1201_each_rule_of_the_table() {
        let at = "2026-11-22T18:43:07.851Z [DEBUG] ";
        assert_eq!(
            parsed(&format!(
                "{at}Hooks: SessionStart:startup [node \"/u/.claude/plugins/cache/ponytail/hooks/a.js\"] (plugin ponytail@ponytail) finished with status 0 (87ms)"
            )),
            Some((Part::Hooks, "ponytail".into(), "ok".into(), Some(87), String::new()))
        );
        assert_eq!(
            parsed(&format!(
                "{at}Hooks: SessionStart:resume [bash \"/u/my hooks/start.sh\" --x] finished with status 2 (1500ms)"
            )),
            Some((Part::Hooks, "start.sh".into(), "failed".into(), Some(1500), String::new())),
            "no plugin: the script, quotes off, after the runner"
        );
        assert_eq!(
            parsed(&format!(
                "{at}Hooks: SessionStart:startup [/usr/bin/python3 tools/check.py] finished with status 0 (3ms)"
            )),
            Some((Part::Hooks, "check.py".into(), "ok".into(), Some(3), String::new()))
        );
        assert_eq!(
            parsed(&format!(
                "{at}MCP server \"plugin:a:b\": Starting connection with timeout of 30000ms"
            )),
            Some((Part::Mcp, "plugin:a:b".into(), "pending".into(), None, String::new()))
        );
        assert_eq!(
            parsed(&format!("{at}MCP server \"x\": Successfully connected (transport: stdio) in 12ms")),
            Some((Part::Mcp, "x".into(), "connected".into(), Some(12), String::new()))
        );
        assert_eq!(
            parsed(&format!(
                "{at}MCP server \"x\": Connection failed after 7ms: fetch failed (see https://a/b)"
            )),
            Some((Part::Mcp, "x".into(), "failed".into(), Some(7), String::new())),
            "a text in the parentheses that is not a code is not kept"
        );
        assert_eq!(
            parsed(&format!("{at}MCP server \"x\": Skipping connection (cached needs-auth)")),
            Some((Part::Mcp, "x".into(), "needs_auth".into(), None, String::new()))
        );
    }

    #[test]
    fn e1201_a_hook_moved_to_the_background_is_ok_with_its_time() {
        let at = "2026-11-22T18:43:07.850Z [DEBUG] Hooks: SessionStart:startup ";
        assert_eq!(
            parsed(&format!(
                "{at}[bash \"/u/sg.sh\" \"/u/sg.py\"] (plugin security-guidance@claude-plugins-official) moved to the background (86ms)"
            )),
            Some((Part::Hooks, "security-guidance".into(), "ok".into(), Some(86), String::new()))
        );
        assert_eq!(
            parsed(&format!("{at}[/u/hooks/warm.sh] moved to the background (12ms)")),
            Some((Part::Hooks, "warm.sh".into(), "ok".into(), Some(12), String::new()))
        );
    }

    /// 2.4 as changed on 22 Nov: a word `KEY=value` and the runner `env` are
    /// skipped, a query or a fragment is cut, and with no word left the
    /// hook is `hook`. A token never reaches a child.
    #[test]
    fn e1201_a_hook_name_never_holds_a_token_or_a_query() {
        let name = |command: &str| {
            let line = format!("t [DEBUG] Hooks: SessionStart:startup [{command}] finished with status 0 (5ms)");
            parse_line(&line).map(|got| got.child.name)
        };
        assert_eq!(name("SLACK_TOKEN=xoxb-x ~/hooks/notify.sh").as_deref(), Some("notify.sh"));
        assert_eq!(
            name("env SLACK_TOKEN=xoxb-x node ~/hooks/notify.js --now").as_deref(),
            Some("notify.js")
        );
        assert_eq!(
            name("/usr/bin/env A=1 bash 'https://hooks.example.com/v1/start.sh?sig=abc'").as_deref(),
            Some("hook"),
            "a word with `=` is skipped whole"
        );
        assert_eq!(
            name("\"https://hooks.example.com/v1/start.sh?sig#top\" now").as_deref(),
            Some("start.sh")
        );
        assert_eq!(name("node ./hooks/run.js#main").as_deref(), Some("run.js"));
        assert_eq!(name("env A=1 B=2").as_deref(), Some("hook"));
        assert_eq!(name("").as_deref(), Some("hook"));
    }

    #[test]
    fn e1201_a_line_that_matches_no_rule_is_skipped() {
        for line in [
            "",
            "no time",
            "2026-11-22T18:43:07.607Z [DEBUG] [STARTUP] Loading MCP configs...",
            "2026-11-22T18:43:07.804Z [ERROR] MCP server \"pencil\" Connection failed (ENOENT): ENOENT: no such file",
            "2026-11-22T18:43:09.344Z [DEBUG] MCP server \"gitnexus\": Connection abandoned after 1590ms (Claude Code is shutting down)",
            "2026-11-22T18:43:07.850Z [DEBUG] Hooks: SessionStart:startup [bash \"/x/sg.sh\"] (plugin security-guidance@o) moved to the background (soon)",
            "2026-11-22T18:43:07.850Z [DEBUG] Hooks: SessionStart:startup [node a.js] finished with status zero (86ms)",
            "2026-11-22T18:43:07.850Z [DEBUG] MCP server \"x\": Successfully connected (transport: http) in soon",
            "2026-11-22T18:43:07.850Z [DEBUG] MCP server \"x\": Connection failed after ms (ENOENT)",
        ] {
            assert_eq!(parse_line(line), None, "{line}");
        }
    }

    #[test]
    fn e1201_the_fixture_gives_the_hooks_and_servers_with_their_times() {
        let found: Vec<DebugLine> = FIXTURE.lines().filter_map(parse_line).collect();
        let hooks: Vec<(String, String, Option<u64>)> = found
            .iter()
            .filter(|line| line.part == Part::Hooks)
            .map(|line| (line.child.name.clone(), line.child.status.clone(), line.child.duration_ms))
            .collect();
        // security-guidance "moved to the background": `ok` (2.4).
        assert_eq!(
            hooks,
            [
                ("security-guidance".to_string(), "ok".to_string(), Some(86)),
                ("ponytail".to_string(), "ok".to_string(), Some(87)),
                ("caveman".to_string(), "ok".to_string(), Some(88)),
                ("codex".to_string(), "ok".to_string(), Some(103)),
                ("stripe".to_string(), "ok".to_string(), Some(834)),
            ]
        );
        let last = |name: &str| {
            found
                .iter()
                .rev()
                .find(|line| line.part == Part::Mcp && line.child.name == name)
                .map(|line| (line.child.status.clone(), line.child.duration_ms, line.child.detail.clone()))
        };
        assert_eq!(last("notion"), Some(("connected".into(), Some(118), String::new())));
        assert_eq!(last("claude.ai Claude Docs"), Some(("connected".into(), Some(283), String::new())));
        assert_eq!(last("posthog"), Some(("connected".into(), Some(598), String::new())));
        assert_eq!(last("pencil"), Some(("failed".into(), Some(53), "ENOENT".into())));
        assert_eq!(last("node_repl"), Some(("failed".into(), Some(50), "ENOENT".into())));
        assert_eq!(last("notion-marc"), Some(("needs_auth".into(), None, String::new())));
        assert_eq!(last("gitnexus"), Some(("pending".into(), None, String::new())));
        assert_eq!(last("blend"), Some(("pending".into(), None, String::new())));
        // No child holds a path, a URL or a header.
        for line in &found {
            for text in [&line.child.name, &line.child.detail] {
                assert!(!text.contains('/') && !text.contains("http") && !text.contains('{'), "{text}");
            }
        }
        // The lines that match nothing are most of the file.
        assert!(FIXTURE.lines().filter(|line| parse_line(line).is_none()).count() > 80);
    }

    #[test]
    fn e1201_a_name_is_cut_at_a_character() {
        let name = "é".repeat(START_CHILD_TEXT_MAX_BYTES);
        let line = format!("t [DEBUG] MCP server \"{name}\": Starting connection with timeout of 1ms");
        let got = parse_line(&line).expect("a child");
        assert!(got.child.name.len() <= START_CHILD_TEXT_MAX_BYTES && got.child.name.chars().all(|c| c == 'é'));
    }

    #[test]
    fn e1201_lines_are_given_whole() {
        let mut lines = Lines::default();
        assert!(lines.push(b"one par").is_empty());
        assert_eq!(lines.push(b"t\ntwo\r\nthr"), ["one part", "two"]);
        assert_eq!(lines.push(b"ee\n\xff\n"), ["three", "\u{fffd}"]);
        assert!(lines.push(b"").is_empty());
    }
}
