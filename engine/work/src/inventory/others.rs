//! Codex and OpenCode (CONTRACTS-12.md 9.2 to 9.4): their servers from
//! their own config (Codex: `config/read` in a side process, CONTRACTS-5.md
//! 5.8 and 5.9; OpenCode: `debug config`, 7.1), their skills from the disk,
//! and the config form of the servers turned off in Bastion. Nothing that
//! their config holds is logged: it can hold the owner's keys.

use pitwall_agent::acp::process::debug_config_command;
use pitwall_agent::claude::inventory::{ServerConfig, url_host_path};
use pitwall_agent::codex::process::Side;
use pitwall_agent::codex::wire;
use pitwall_core::EngineError;
use pitwall_protocol::pb;
use pitwall_protocol::pb::ErrorCode;
use serde_json::{Map, Value};

use super::files::{self, Places, run_short};
use super::{Found, Target};
use crate::agent_check::{chat_env, engine_env};
use crate::chats::accounts::codex_folder;
use crate::engine::{Engine, failed};

impl Engine {
    /// The inventory of Codex (9.2): the servers of `config/read`, the
    /// skills of `CODEX_HOME`. No plugins and no hooks.
    pub(super) async fn inv_codex_inventory(&self, target: &Target) -> Result<pb::AgentInventory, EngineError> {
        let mut inventory = pb::AgentInventory::default();
        match self.inv_codex_found(target).await {
            Ok(found) => inventory.servers = self.inv_finish_servers(target, found)?,
            Err(error) => {
                tracing::warn!(%error, agent = %target.keys.agent, "the MCP servers of Codex are not listed");
                inventory.error = format!("Bastion could not read the MCP servers of {}.", target.entry.name);
            }
        }
        let home = self.inner.options.home.clone();
        let codex_home = codex_folder(&home, &target.keys.account).unwrap_or_else(|| home.join(".codex"));
        let places = self.inv_places(target);
        inventory.skills = tokio::task::spawn_blocking(move || files::skills(&codex_home, &["skills"], "user", &places))
            .await
            .map_err(|error| EngineError::internal("the skills of Codex", error))?;
        inventory.agent_version = self.inv_version_of(target).await;
        Ok(inventory)
    }

    /// The inventory of OpenCode (9.2): the servers of `debug config`, the
    /// skills of `~/.config/opencode/` and of the folder's `.opencode/`.
    pub(super) async fn inv_opencode_inventory(&self, target: &Target) -> Result<pb::AgentInventory, EngineError> {
        let mut inventory = pb::AgentInventory::default();
        match self.inv_opencode_found(target).await {
            Ok(found) => inventory.servers = self.inv_finish_servers(target, found)?,
            Err(error) if error.code == ErrorCode::FailedPrecondition => return Err(error),
            Err(error) => {
                tracing::warn!(%error, agent = %target.keys.agent, "the MCP servers of OpenCode are not listed");
                inventory.error = format!("Bastion could not read the MCP servers of {}.", target.entry.name);
            }
        }
        let user = self.inner.options.home.join(".config/opencode");
        let project = target.folder.join(".opencode");
        let places = self.inv_places(target);
        inventory.skills = tokio::task::spawn_blocking(move || {
            let mut skills = files::skills(&user, &["skill", "skills"], "user", &places);
            if !files::same_place(&user, &project) {
                skills.extend(files::skills(&project, &["skill", "skills"], "project", &places));
            }
            skills
        })
        .await
        .map_err(|error| EngineError::internal("the skills of OpenCode", error))?;
        inventory.agent_version = self.inv_version_of(target).await;
        Ok(inventory)
    }

    /// The servers of Codex's own config (`config/read`, 5.8 rule 2), each
    /// `configured`.
    pub(super) async fn inv_codex_found(&self, target: &Target) -> Result<Vec<Found>, EngineError> {
        let servers = self
            .inv_codex_servers(target)
            .await
            .map_err(|cause| self.inv_unread(target, &cause))?;
        Ok(servers
            .iter()
            .map(|(name, entry)| found(name, "codex", &codex_config(entry)))
            .collect())
    }

    /// The servers of OpenCode's own config (`debug config`, 7.1), each
    /// `configured`. In a workspace, after the check of CONTRACTS-5.md 5.10:
    /// the command loads the project's config and runs its plugins.
    pub(super) async fn inv_opencode_found(&self, target: &Target) -> Result<Vec<Found>, EngineError> {
        self.inv_place_allowed(target, pb::AgentKind::Acp).await?;
        let servers = self
            .inv_opencode_servers(target)
            .await
            .map_err(|cause| self.inv_unread(target, &cause))?;
        Ok(servers
            .iter()
            .map(|(name, entry)| found(name, "opencode", &opencode_config(entry)))
            .collect())
    }

    /// The row `server` of Codex and its config with its values (9.3).
    pub(super) async fn inv_codex_copy(&self, target: &Target, server: &str) -> Result<(pb::AgentServer, ServerConfig), EngineError> {
        let servers = self
            .inv_codex_servers(target)
            .await
            .map_err(|cause| self.inv_unread(target, &cause))?;
        let entry = servers.get(server).ok_or_else(|| no_server(target, server))?;
        let config = codex_config(entry);
        Ok((found(server, "codex", &config).row, config))
    }

    /// The row `server` of OpenCode and its config with its values (9.3).
    pub(super) async fn inv_opencode_copy(&self, target: &Target, server: &str) -> Result<(pb::AgentServer, ServerConfig), EngineError> {
        self.inv_place_allowed(target, pb::AgentKind::Acp).await?;
        let servers = self
            .inv_opencode_servers(target)
            .await
            .map_err(|cause| self.inv_unread(target, &cause))?;
        let entry = servers.get(server).ok_or_else(|| no_server(target, server))?;
        let config = opencode_config(entry);
        Ok((found(server, "opencode", &config).row, config))
    }

    /// `result.config.mcp_servers` of `config/read`, asked in a side process
    /// as 5.9 runs it: in `<root>/state/probe/`, with the environment of the
    /// account and no workspace, at most the wait of a probe.
    async fn inv_codex_servers(&self, target: &Target) -> Result<Map<String, Value>, String> {
        let entry = &target.entry;
        let program = self
            .agent_program(entry)
            .await
            .map_err(|error| error.message)?
            .ok_or_else(|| format!("{} is not installed on this host", entry.name))?;
        let folder = self.paths().state().join("probe");
        tokio::fs::create_dir_all(&folder)
            .await
            .map_err(|error| format!("the folder of a side process could not be made: {error}"))?;
        let rest: Vec<String> = entry.command.iter().skip(1).cloned().collect();
        let provider = entry.model_provider.as_ref().map_or("", |provider| provider.provider.as_str());
        let mut argv = vec![program.to_string_lossy().into_owned()];
        argv.extend(wire::side_args(&rest, provider));
        let env = chat_env(&engine_env(), entry, &self.inner.options.home, &target.keys.account, &[], &[]);
        let mut side = Side::start_command(&argv, &folder, &env, pitwall_core::BUILD, self.agent_waits().probe)
            .await
            .map_err(|error| error.to_string())?;
        let answer = side.ask(wire::config_read).await.map_err(|error| error.to_string());
        side.end();
        let config = answer?;
        let config = config
            .get("config")
            .ok_or_else(|| "the answer of config/read holds no config".to_string())?;
        // A config with no server has no such table.
        Ok(config.get("mcp_servers").and_then(Value::as_object).cloned().unwrap_or_default())
    }

    /// The member `mcp` of `<program> debug config`, run in the folder with
    /// the environment of a chat and without `OPENCODE_CONFIG_CONTENT`, at
    /// most `AGENT_STATUS_WAIT` (7.1).
    async fn inv_opencode_servers(&self, target: &Target) -> Result<Map<String, Value>, String> {
        let entry = &target.entry;
        let program = self
            .agent_program(entry)
            .await
            .map_err(|error| error.message)?
            .ok_or_else(|| format!("{} is not installed on this host", entry.name))?;
        let env = chat_env(&engine_env(), entry, &self.inner.options.home, "a", &target.env, &[]);
        let argv = debug_config_command(&program.to_string_lossy());
        let ran = run_short(&argv, &target.folder, &env, self.agent_waits().status).await?;
        if !ran.ok {
            return Err("debug config of OpenCode failed".to_string());
        }
        let config: Value =
            serde_json::from_slice(&ran.stdout).map_err(|_| "the output of debug config of OpenCode is no JSON".to_string())?;
        let config = config
            .as_object()
            .ok_or_else(|| "the output of debug config of OpenCode is no JSON object".to_string())?;
        Ok(config.get("mcp").and_then(Value::as_object).cloned().unwrap_or_default())
    }

    /// The error of a config that could not be read, with the cause in the log.
    fn inv_unread(&self, target: &Target, cause: &str) -> EngineError {
        tracing::warn!(agent = %target.keys.agent, %cause, "the MCP servers of an agent could not be read");
        failed(
            ErrorCode::ToolFailed,
            format!("Bastion could not read the MCP servers of {}.", target.entry.name),
        )
    }

    fn inv_places(&self, target: &Target) -> Places {
        Places {
            home: self.inner.options.home.clone(),
            workspace: target.place.as_ref().map(|_| target.folder.clone()),
        }
    }

    /// The version of the agent as `check_agent` gives it (kept by E57).
    async fn inv_version_of(&self, target: &Target) -> String {
        let check = pb::CheckAgent {
            agent_id: target.keys.agent.clone(),
            account: target.keys.account.clone(),
        };
        match self.check_agent(check).await {
            Ok(status) => status.version,
            Err(error) => {
                tracing::warn!(%error, agent = %target.keys.agent, "the version of an agent could not be read");
                String::new()
            }
        }
    }
}

fn no_server(target: &Target, server: &str) -> EngineError {
    EngineError::not_found(format!("{} has no server {server}", target.entry.name))
}

/// The row of a server of an agent's own config: `configured`, its
/// transport and the host of its URL.
fn found(name: &str, source: &str, config: &ServerConfig) -> Found {
    let (transport, url) = match config {
        ServerConfig::Stdio { .. } => ("stdio", None),
        ServerConfig::Http { url, sse: false, .. } => ("http", Some(url)),
        ServerConfig::Http { url, sse: true, .. } => ("sse", Some(url)),
        ServerConfig::Other => ("other", None),
    };
    let urls: Vec<(String, String)> = url.and_then(|url| url_host_path(url)).into_iter().collect();
    Found {
        row: pb::AgentServer {
            name: name.to_string(),
            status: "configured".to_string(),
            sources: vec![source.to_string()],
            transport: transport.to_string(),
            url_host: urls.first().map(|(host, _)| host.clone()).unwrap_or_default(),
            ..Default::default()
        },
        names: vec![name.to_string()],
        urls,
        config: Some(config.clone()),
    }
}

/// The texts of an object of texts, as pairs.
fn pairs(value: &Value) -> Vec<(String, String)> {
    value
        .as_object()
        .map(|object| {
            object
                .iter()
                .filter_map(|(key, value)| Some((key.clone(), value.as_str()?.to_string())))
                .collect()
        })
        .unwrap_or_default()
}

fn texts(value: &Value) -> Vec<String> {
    value
        .as_array()
        .map(|list| list.iter().filter_map(|item| item.as_str().map(str::to_string)).collect())
        .unwrap_or_default()
}

/// A server of Codex's `mcp_servers`: `url` (Streamable HTTP, with
/// `http_headers`), or `command`, `args` and `env`.
fn codex_config(entry: &Value) -> ServerConfig {
    if let Some(url) = entry["url"].as_str() {
        return ServerConfig::Http {
            url: url.to_string(),
            headers: pairs(&entry["http_headers"]),
            sse: false,
        };
    }
    match entry["command"].as_str() {
        Some(command) => ServerConfig::Stdio {
            command: command.to_string(),
            args: texts(&entry["args"]),
            env: pairs(&entry["env"]),
        },
        None => ServerConfig::Other,
    }
}

/// A server of OpenCode's `mcp`: `local` (`command` as a list,
/// `environment`) or `remote` (`url`, `headers`).
fn opencode_config(entry: &Value) -> ServerConfig {
    match entry["type"].as_str() {
        Some("local") => {
            let mut command = texts(&entry["command"]).into_iter();
            match command.next() {
                Some(program) => ServerConfig::Stdio {
                    command: program,
                    args: command.collect(),
                    env: pairs(&entry["environment"]),
                },
                None => ServerConfig::Other,
            }
        }
        Some("remote") => match entry["url"].as_str() {
            Some(url) => ServerConfig::Http {
                url: url.to_string(),
                headers: pairs(&entry["headers"]),
                sse: false,
            },
            None => ServerConfig::Other,
        },
        _ => ServerConfig::Other,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    // The two models below serve the test of E1202 only; no start uses
    // them. A Codex start builds its flags with `ToolStart::servers_off` and
    // `wire::chat_args_with_tools` (`chats::codex`), which refuse the start
    // for a name that `codex_off_flags` leaves out. An OpenCode start uses
    // `servers_off` and `acp::wire::opencode_mode_config` (`chats::acp`),
    // which also turn off an owner server named `pitwall`.

    /// The flags of 9.4 for a Codex chat: `-c mcp_servers.<name>.enabled=false`
    /// for each server turned off in Bastion that the owner's config has now
    /// (`configured`: the names of `config/read`, 5.8 rule 2; a table with only
    /// `enabled` for a name that is not there would stop Codex's config from
    /// loading), in the form of CONTRACTS-5.md 5.8. A name that cannot be a bare
    /// key (5.8 rule 4), and `pitwall` (the hub), are left out, with a line in
    /// the log.
    fn codex_off_flags(choices: &[(String, bool)], configured: &[String]) -> Vec<String> {
        let mut flags = Vec::new();
        for (name, _) in choices.iter().filter(|(name, off)| *off && configured.contains(name)) {
            if !wire::server_name_ok(name) || name == "pitwall" {
                tracing::warn!(server = %name, "a server of Codex turned off in Bastion has a name that cannot be turned off");
                continue;
            }
            flags.extend(["-c".to_string(), format!("mcp_servers.{name}.enabled=false")]);
        }
        flags
    }

    /// The members of `mcp` of 9.4 for `OPENCODE_CONFIG_CONTENT`:
    /// `{"<name>":{"enabled":false}}` for each server turned off in Bastion that
    /// the owner's config has now (`configured`: the keys of `mcp` of `debug
    /// config`, CONTRACTS-5.md 7.1). The hub (`pitwall`) is never one of them.
    fn opencode_off_mcp(choices: &[(String, bool)], configured: &[String]) -> Map<String, Value> {
        choices
            .iter()
            .filter(|(name, off)| *off && name != "pitwall" && configured.contains(name))
            .map(|(name, _)| (name.clone(), json!({ "enabled": false })))
            .collect()
    }

    #[test]
    fn e1202_the_choices_in_the_config_form_of_codex_and_opencode() {
        let choices = vec![
            ("a.b".to_string(), true),
            ("node_repl".to_string(), true),
            ("on-again".to_string(), false),
            ("pitwall".to_string(), true),
        ];
        let configured: Vec<String> = ["a.b", "node_repl", "on-again", "pitwall"].map(String::from).to_vec();
        assert_eq!(
            codex_off_flags(&choices, &configured),
            ["-c", "mcp_servers.node_repl.enabled=false"]
        );
        let mcp = opencode_off_mcp(&choices, &configured);
        assert_eq!(
            Value::Object(mcp),
            json!({"a.b": {"enabled": false}, "node_repl": {"enabled": false}})
        );
        // A server that left the config is not named: it would be a table of nothing.
        assert!(codex_off_flags(&choices, &[]).is_empty());
        assert!(opencode_off_mcp(&choices, &["gone".to_string()]).is_empty());
    }

    #[test]
    fn e1202_the_servers_of_codex_and_opencode_configs() {
        let codex = json!({
            "plain": {"command": "node", "args": ["s.js"], "env": {"KEY": "v"}},
            "web": {"url": "https://mcp.example.com/mcp?k=secret", "http_headers": {"Authorization": "Bearer t"}}
        });
        let ServerConfig::Stdio { command, args, env } = codex_config(&codex["plain"]) else {
            panic!("stdio")
        };
        assert_eq!(
            (command.as_str(), args, env),
            ("node", vec!["s.js".to_string()], vec![("KEY".to_string(), "v".to_string())])
        );
        let web = found("web", "codex", &codex_config(&codex["web"]));
        assert_eq!(
            (web.row.transport.as_str(), web.row.url_host.as_str(), web.row.status.as_str()),
            ("http", "mcp.example.com", "configured")
        );
        assert_eq!(web.urls, [("mcp.example.com".to_string(), "/mcp".to_string())]);
        let opencode = json!({
            "local": {"type": "local", "command": ["npx", "-y", "x"], "environment": {"A": "1"}},
            "remote": {"type": "remote", "url": "https://r.example/mcp", "headers": {"Authorization": "k"}},
            "odd": {"type": "local", "command": []}
        });
        let ServerConfig::Stdio { command, args, .. } = opencode_config(&opencode["local"]) else {
            panic!("stdio")
        };
        assert_eq!((command.as_str(), args.len()), ("npx", 2));
        assert!(matches!(opencode_config(&opencode["remote"]), ServerConfig::Http { .. }));
        assert_eq!(opencode_config(&opencode["odd"]), ServerConfig::Other);
        assert_eq!(found("odd", "opencode", &ServerConfig::Other).row.transport, "other");
    }
}
