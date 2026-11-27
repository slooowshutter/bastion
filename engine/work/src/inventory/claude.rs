//! The inventory of Claude and its actions (CONTRACTS-12.md 9.2, 9.3): the
//! servers from `mcp_status` in the inventory session, the plugins from
//! `claude plugin list --json` and `claude plugin details`, the skills and
//! hooks from the disk.

use std::collections::{HashMap, HashSet};
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::time::Instant;

use pitwall_agent::claude::driver::Spec;
use pitwall_agent::claude::inventory::{
    Answer, McpStatusRow, PluginParts, PluginRow, ServerConfig, error_code, parse_mcp_status, parse_plugin_details, parse_plugin_list,
    plugin_server, server_config,
};
use pitwall_core::EngineError;
use pitwall_core::limits::{AGENT_SIGN_IN_WAIT, INVENTORY_ITEMS_MAX, INVENTORY_STATUS_EVERY, INVENTORY_WAIT};
use pitwall_protocol::ids::new_id;
use pitwall_protocol::pb;
use pitwall_protocol::pb::ErrorCode;
use serde_json::{Value, json};
use tokio::sync::OwnedMutexGuard;

use super::files::{self, Places, run_short};
use super::session::{Session, SessionKey, Slot};
use super::{Flow, Found, Inventories, Target, keep, lock, row_name};
use crate::agent_check::engine_env;
use crate::chats::accounts::{account_folder, config_folder};
use crate::chats::entry_program_async;
use crate::engine::{Engine, failed, now_ms};

type Live = OwnedMutexGuard<Option<Session>>;

impl Engine {
    /// The inventory of Claude for `target` (9.2). What could not be read is
    /// named in `error`; a workspace whose config is not allowed is an error.
    pub(super) async fn inv_claude_inventory(&self, target: &Target, state: &Arc<Inventories>) -> Result<pb::AgentInventory, EngineError> {
        self.inv_claude_place(target, state).await?;
        let servers = async {
            let (_slot, mut live) = self.inv_claude_session(target, state).await.map_err(|error| error.message)?;
            let session = live.as_mut().ok_or_else(|| "no session".to_string())?;
            let version = session.version.clone();
            let (rows, raw) = statuses(session, settled, Instant::now() + INVENTORY_WAIT).await?;
            Ok::<_, String>((rows, raw, version))
        };
        let (servers, plugins) = tokio::join!(servers, self.inv_claude_plugins(target, state));
        let name = &target.entry.name;
        let mut errors = Vec::new();
        let (rows, raw, version) = servers.unwrap_or_else(|cause| {
            tracing::warn!(agent = %target.keys.agent, account = %target.keys.account, %cause, "the MCP servers of Claude could not be read");
            errors.push(format!("Bastion could not read the MCP servers of {name}."));
            (Vec::new(), Value::Null, String::new())
        });
        let plugins = plugins.unwrap_or_else(|cause| {
            tracing::warn!(agent = %target.keys.agent, account = %target.keys.account, %cause, "the plugins of Claude could not be read");
            errors.push(format!("Bastion could not read the plugins of {name}."));
            Vec::new()
        });
        let servers = self.inv_finish_servers(target, claude_found(&rows, &raw, &plugins))?;
        let config = config_folder(&self.inner.options.home, &target.keys.account);
        let places = Places {
            home: self.inner.options.home.clone(),
            workspace: target.place.as_ref().map(|_| target.folder.clone()),
        };
        let folder = target.folder.clone();
        let owned: Vec<(PluginRow, PluginParts)> = plugins.clone();
        let (skills, hooks, synced) = tokio::task::spawn_blocking(move || claude_files(&config, &folder, &places, &owned))
            .await
            .map_err(|error| EngineError::internal("the files of Claude", error))?;
        let plugins = plugins
            .into_iter()
            .map(|(plugin, parts)| pb::AgentPlugin {
                synced: synced.contains(&plugin.id),
                id: plugin.id,
                version: plugin.version,
                enabled: plugin.enabled,
                scope: plugin.scope,
                skills: parts.skills,
                hooks: parts.hooks,
                servers: parts.servers,
                agents: parts.agents,
            })
            .collect();
        Ok(pb::AgentInventory {
            agent_version: version,
            servers,
            plugins,
            skills,
            hooks,
            error: errors.join(" "),
            ..Default::default()
        })
    }

    /// Claude's names of the row `server` in the session now. `NOT_FOUND`
    /// when it has none.
    pub(super) async fn inv_claude_names(
        &self,
        target: &Target,
        state: &Arc<Inventories>,
        server: &str,
    ) -> Result<Vec<String>, EngineError> {
        self.inv_claude_place(target, state).await?;
        let (_slot, mut live) = self.inv_claude_session(target, state).await?;
        let (rows, _) = self.inv_claude_statuses(&mut live, |_| true).await?;
        Ok(rows
            .into_iter()
            .filter(|row| row_name(&row.name) == server)
            .map(|row| row.name)
            .collect())
    }

    /// `reconnect` (9.3): `mcp_reconnect` in the session; its error, if any,
    /// is the row's `error_code`.
    pub(super) async fn inv_claude_reconnect(
        &self,
        target: &Target,
        state: &Arc<Inventories>,
        server: &str,
    ) -> Result<pb::AgentInventory, EngineError> {
        let names = self.inv_claude_names(target, state, server).await?;
        if names.is_empty() {
            return Err(no_server(target, server));
        }
        let mut code = String::new();
        {
            let (_slot, mut live) = self.inv_claude_session(target, state).await?;
            let session = live
                .as_mut()
                .ok_or_else(|| EngineError::internal("the inventory session", "it has no process"))?;
            // One wait for all of Claude's names of the row.
            let deadline = Instant::now() + INVENTORY_WAIT;
            for name in &names {
                let left = deadline.saturating_duration_since(Instant::now());
                if left.is_zero() {
                    tracing::warn!(agent = %target.keys.agent, server = %name, "no time left to reconnect a server of Claude");
                    break;
                }
                match session.ask(json!({ "subtype": "mcp_reconnect", "serverName": name }), left).await {
                    Ok(Answer::Success(_)) => {}
                    Ok(Answer::Error(error)) => {
                        code = error_code(&error);
                        tracing::info!(agent = %target.keys.agent, server = %name, code = %code, "a server of Claude did not connect again");
                    }
                    Err(cause) => tracing::warn!(agent = %target.keys.agent, server = %name, %cause, "mcp_reconnect got no answer"),
                }
            }
        }
        let mut inventory = self.inv_read(target, state).await?;
        if !code.is_empty()
            && let Some(row) = inventory.servers.iter_mut().find(|row| row.name == server)
        {
            row.error_code = code;
            keep(state, &target.keys, &inventory);
        }
        Ok(inventory)
    }

    /// `sign_in` (9.3): `mcp_authenticate` with the redirect to the app's
    /// catcher; when Claude refuses that address, once more without it, and
    /// the app asks for the address to paste.
    pub(super) async fn inv_claude_sign_in(
        &self,
        target: &Target,
        state: &Arc<Inventories>,
        server: &str,
        redirect_port: u32,
    ) -> Result<pb::AgentSignIn, EngineError> {
        if redirect_port == 0 || redirect_port > u32::from(u16::MAX) {
            return Err(EngineError::invalid("the redirect port is 1 to 65535"));
        }
        self.inv_claude_place(target, state).await?;
        let (slot, mut live) = self.inv_claude_session(target, state).await?;
        let (rows, _) = self.inv_claude_statuses(&mut live, |_| true).await?;
        let members: Vec<&McpStatusRow> = rows.iter().filter(|row| row_name(&row.name) == server).collect();
        let chosen = members
            .iter()
            .find(|row| row.status == "needs_auth")
            .or_else(|| members.iter().find(|row| matches!(row.transport.as_str(), "http" | "sse")))
            .or_else(|| members.first())
            .ok_or_else(|| no_server(target, server))?;
        let name = chosen.name.clone();
        let session = live
            .as_mut()
            .ok_or_else(|| EngineError::internal("the inventory session", "it has no process"))?;
        let redirect = format!("http://127.0.0.1:{redirect_port}/callback");
        let mut paste = false;
        let ask = json!({ "subtype": "mcp_authenticate", "serverName": name, "redirectUri": redirect, "redirectUriOnly": true });
        let deadline = Instant::now() + INVENTORY_WAIT;
        let mut answer = session.ask(ask, INVENTORY_WAIT).await;
        if let Ok(Answer::Error(error)) = &answer {
            tracing::info!(agent = %target.keys.agent, server = %name, code = %error_code(error), "Claude refused the redirect of the app: the sign-in goes on with its own");
            paste = true;
            let left = deadline.saturating_duration_since(Instant::now());
            answer = session
                .ask(json!({ "subtype": "mcp_authenticate", "serverName": name }), left)
                .await;
        }
        let response = match answer {
            Ok(Answer::Success(response)) => response,
            Ok(Answer::Error(error)) => {
                let code = error_code(&error);
                tracing::warn!(agent = %target.keys.agent, server = %name, code = %code, "Claude refused a sign-in");
                return Err(failed(
                    ErrorCode::FailedPrecondition,
                    match code.is_empty() {
                        true => format!("Claude could not start the sign-in to {server}."),
                        false => format!("Claude could not start the sign-in to {server} ({code})."),
                    },
                ));
            }
            Err(cause) => {
                tracing::warn!(agent = %target.keys.agent, server = %name, %cause, "mcp_authenticate got no answer");
                return Err(failed(
                    ErrorCode::FailedPrecondition,
                    format!("Claude did not answer the sign-in to {server}."),
                ));
            }
        };
        let authorize_url = response["authUrl"].as_str().unwrap_or_default().to_string();
        if authorize_url.is_empty() {
            return Err(failed(ErrorCode::FailedPrecondition, format!("{server} needs no sign-in.")));
        }
        paste = paste || response["redirectScheme"] == "localhost";
        // The browser comes back to the app's catcher, unless Claude uses
        // its own address (paste).
        let port = u16::try_from(redirect_port).ok().filter(|_| !paste);
        let flow_id = new_id();
        let until = Instant::now() + AGENT_SIGN_IN_WAIT;
        let flow = Flow {
            keys: target.keys.clone(),
            slot: slot.clone(),
            pid: session.pid(),
            server: name,
            until,
            port,
        };
        {
            let mut flows = lock(&state.flows);
            flows.retain(|_, flow| flow.until > Instant::now() && !flow.slot.is_ended());
            flows.insert(flow_id.clone(), flow);
            hold_for_flows(&slot, &flows);
        }
        Ok(pb::AgentSignIn {
            flow_id,
            authorize_url,
            expires_ms: now_ms() + AGENT_SIGN_IN_WAIT.as_millis() as u64,
            paste,
        })
    }

    /// `finish_agent_sign_in` (9.3): `mcp_oauth_callback_url` in the session
    /// of the flow `flow_id`; once Claude took it, the flow ends (and holds
    /// the session no more), and the inventory comes once the server left
    /// `needs_auth` (or `INVENTORY_WAIT` passed).
    pub(super) async fn inv_claude_finish_sign_in(
        &self,
        target: &Target,
        state: &Arc<Inventories>,
        flow_id: &str,
        flow: &Flow,
        callback_url: &str,
    ) -> Result<pb::AgentInventory, EngineError> {
        self.inv_claude_place(target, state).await?;
        let gone = || EngineError::not_found("the sign-in ended: start it again");
        {
            let mut live = flow.slot.live.clone().lock_owned().await;
            if flow.slot.is_ended() {
                return Err(gone());
            }
            // Another finish of the same flow took it meanwhile.
            if !lock(&state.flows).contains_key(flow_id) {
                return Err(EngineError::not_found("no sign-in with this ID is waiting: start it again"));
            }
            let session = live
                .as_mut()
                .filter(|session| session.alive() && session.pid() == flow.pid)
                .ok_or_else(gone)?;
            flow.slot.touch();
            let ask = json!({ "subtype": "mcp_oauth_callback_url", "serverName": flow.server, "callbackUrl": callback_url });
            match session.ask(ask, INVENTORY_WAIT).await {
                Ok(Answer::Success(_)) => {}
                Ok(Answer::Error(error)) => {
                    let code = error_code(&error);
                    tracing::warn!(agent = %target.keys.agent, server = %flow.server, code = %code, "Claude refused the address of a sign-in");
                    return Err(failed(ErrorCode::FailedPrecondition, "Claude refused the address of the sign-in."));
                }
                Err(cause) => {
                    tracing::warn!(agent = %target.keys.agent, server = %flow.server, %cause, "mcp_oauth_callback_url got no answer");
                    return Err(failed(
                        ErrorCode::FailedPrecondition,
                        "Claude did not answer the end of the sign-in.",
                    ));
                }
            }
            {
                let mut flows = lock(&state.flows);
                flows.remove(flow_id);
                hold_for_flows(&flow.slot, &flows);
            }
            let server = flow.server.clone();
            let done = move |rows: &[McpStatusRow]| {
                rows.iter()
                    .filter(|row| row.name == server)
                    .all(|row| row.status != "needs_auth" && row.status != "pending")
            };
            self.inv_claude_statuses(&mut live, done).await?;
        }
        tracing::info!(agent = %target.keys.agent, server = %flow.server, "a sign-in to a server of Claude ended");
        self.inv_read(target, state).await
    }

    /// `sign_out` (9.3): `mcp_clear_auth` for each of Claude's names of the row.
    pub(super) async fn inv_claude_sign_out(
        &self,
        target: &Target,
        state: &Arc<Inventories>,
        server: &str,
    ) -> Result<pb::AgentInventory, EngineError> {
        let names = self.inv_claude_names(target, state, server).await?;
        if names.is_empty() {
            return Err(no_server(target, server));
        }
        {
            let (_slot, mut live) = self.inv_claude_session(target, state).await?;
            let session = live
                .as_mut()
                .ok_or_else(|| EngineError::internal("the inventory session", "it has no process"))?;
            let deadline = Instant::now() + INVENTORY_WAIT;
            for name in &names {
                let left = deadline.saturating_duration_since(Instant::now());
                match session.ask(json!({ "subtype": "mcp_clear_auth", "serverName": name }), left).await {
                    Ok(Answer::Success(_)) => {}
                    Ok(Answer::Error(error)) => {
                        let code = error_code(&error);
                        tracing::warn!(agent = %target.keys.agent, server = %name, code = %code, "Claude refused mcp_clear_auth");
                        return Err(failed(
                            ErrorCode::FailedPrecondition,
                            format!("Claude could not sign out of {server}."),
                        ));
                    }
                    Err(cause) => {
                        tracing::warn!(agent = %target.keys.agent, server = %name, %cause, "mcp_clear_auth got no answer");
                        return Err(failed(
                            ErrorCode::FailedPrecondition,
                            format!("Claude did not answer the sign-out of {server}."),
                        ));
                    }
                }
            }
        }
        self.inv_read(target, state).await
    }

    /// The row `server` and its config with its values, for "Give to every
    /// agent" (9.3). Not copyable: `FAILED_PRECONDITION`.
    pub(super) async fn inv_claude_config(
        &self,
        target: &Target,
        state: &Arc<Inventories>,
        server: &str,
    ) -> Result<(pb::AgentServer, ServerConfig), EngineError> {
        self.inv_claude_place(target, state).await?;
        let (_slot, mut live) = self.inv_claude_session(target, state).await?;
        let (rows, raw) = self.inv_claude_statuses(&mut live, |_| true).await?;
        let found = claude_found(&rows, &raw, &[])
            .into_iter()
            .find(|found| found.row.name == server)
            .ok_or_else(|| no_server(target, server))?;
        let config = found
            .config
            .ok_or_else(|| failed(ErrorCode::FailedPrecondition, format!("Bastion cannot copy the server {server}.")))?;
        Ok((found.row, config))
    }

    /// `plugin_off` and `plugin_on` (9.3): `claude plugin disable|enable
    /// <id>` with the account's environment, then `reload_plugins` in the
    /// session. Its last line of output is the error.
    pub(super) async fn inv_claude_plugin(
        &self,
        target: &Target,
        state: &Arc<Inventories>,
        plugin: &str,
        on: bool,
    ) -> Result<pb::AgentInventory, EngineError> {
        self.inv_claude_place(target, state).await?;
        let listed = self.inv_claude_plugin_list(target).await.map_err(|cause| {
            tracing::warn!(agent = %target.keys.agent, %cause, "the plugins of Claude could not be read");
            failed(
                ErrorCode::FailedPrecondition,
                format!("Bastion could not read the plugins of {}.", target.entry.name),
            )
        })?;
        if plugin.starts_with('-') || !listed.iter().any(|row| row.id == plugin) {
            return Err(EngineError::not_found(format!("{} has no plugin {plugin}", target.entry.name)));
        }
        let verb = if on { "enable" } else { "disable" };
        let argv = [
            entry_program_async(self.paths(), &target.entry).await?,
            "plugin".to_string(),
            verb.to_string(),
            plugin.to_string(),
        ];
        let ran = run_short(&argv, &target.folder, &self.inv_claude_env(target), self.agent_waits().status)
            .await
            .map_err(|cause| {
                // The cause names the program by its path: the log only.
                tracing::warn!(agent = %target.keys.agent, plugin, %cause, "claude plugin did not run");
                failed(
                    ErrorCode::FailedPrecondition,
                    format!("claude plugin {verb} did not run. The log of the engine has the cause."),
                )
            })?;
        if !ran.ok {
            let last = ran.last_line();
            return Err(failed(
                ErrorCode::FailedPrecondition,
                if last.is_empty() {
                    format!("claude plugin {verb} failed.")
                } else {
                    last
                },
            ));
        }
        tracing::info!(agent = %target.keys.agent, account = %target.keys.account, plugin, on, "a plugin of Claude was turned off or on");
        {
            let (_slot, mut live) = self.inv_claude_session(target, state).await?;
            if let Some(session) = live.as_mut() {
                match session.ask(json!({ "subtype": "reload_plugins" }), INVENTORY_WAIT).await {
                    Ok(Answer::Success(_)) => {}
                    Ok(Answer::Error(error)) => tracing::warn!(code = %error_code(&error), "Claude refused reload_plugins"),
                    Err(cause) => tracing::warn!(%cause, "reload_plugins got no answer"),
                }
            }
        }
        self.inv_read(target, state).await
    }

    // ------------------------------------------------------------ helpers

    /// The check of CONTRACTS-5.md 5.10 before Claude runs in a workspace,
    /// and before each command to a session there: a place that is no longer
    /// allowed ends the session at once.
    async fn inv_claude_place(&self, target: &Target, state: &Arc<Inventories>) -> Result<(), EngineError> {
        let checked = self.inv_place_allowed(target, pb::AgentKind::Claude).await;
        if checked.is_err()
            && let Some(slot) = state.sessions.find(&session_key(target))
        {
            state.sessions.end(&slot);
        }
        checked
    }

    /// The live session of `target`, started when there is none (9.1).
    async fn inv_claude_session(&self, target: &Target, state: &Arc<Inventories>) -> Result<(Arc<Slot>, Live), EngineError> {
        let key = session_key(target);
        // A slot that ended while this command waited for it is made again.
        for _ in 0..2 {
            let (slot, new) = state.sessions.slot(&key);
            if new {
                self.inv_watch(state, &slot);
            }
            let mut live = slot.live.clone().lock_owned().await;
            if slot.is_ended() {
                continue;
            }
            slot.touch();
            if !live.as_ref().is_some_and(Session::alive) {
                if let Some(mut dead) = live.take() {
                    dead.kill();
                    slot.set_pid(None);
                }
                // In the planned stop of the engine nothing starts (9.1).
                if self.chats_stopping() {
                    state.sessions.end(&slot);
                    return Err(failed(ErrorCode::FailedPrecondition, "The engine is stopping."));
                }
                let spec = self.inv_claude_spec(target).await?;
                let started = Session::start(&spec, self.agent_waits().init_max, &slot).await;
                let session = started.map_err(|cause| {
                    // A session that did not start holds no place.
                    state.sessions.end(&slot);
                    tracing::warn!(agent = %target.keys.agent, account = %target.keys.account, %cause, "an inventory session of Claude did not start");
                    failed(
                        ErrorCode::FailedPrecondition,
                        format!("{} did not start on this host. The log of the engine has the cause.", target.entry.name),
                    )
                })?;
                tracing::info!(agent = %target.keys.agent, account = %target.keys.account, pid = session.pid(), "an inventory session of Claude started");
                *live = Some(session);
            }
            return Ok((slot, live));
        }
        Err(EngineError::internal(
            "the inventory session",
            "it ended twice while this command waited",
        ))
    }

    /// `mcp_status` in the session until `done`, as `statuses`. A session
    /// whose process ended is dropped: the next command starts one.
    async fn inv_claude_statuses(
        &self,
        live: &mut Live,
        done: impl Fn(&[McpStatusRow]) -> bool,
    ) -> Result<(Vec<McpStatusRow>, Value), EngineError> {
        let session = live
            .as_mut()
            .ok_or_else(|| EngineError::internal("the inventory session", "it has no process"))?;
        statuses(session, done, Instant::now() + INVENTORY_WAIT).await.map_err(|cause| {
            tracing::warn!(%cause, "mcp_status of an inventory session failed");
            failed(ErrorCode::FailedPrecondition, "Claude did not give its MCP servers.")
        })
    }

    /// Claude as a chat starts it (9.1): the same program, the variables of
    /// the workspace, the config folder of the account; no hub, no debug file.
    async fn inv_claude_spec(&self, target: &Target) -> Result<Spec, EngineError> {
        Ok(Spec {
            program: vec![entry_program_async(self.paths(), &target.entry).await?],
            cwd: target.folder.clone(),
            env: target.env.clone(),
            config_dir: account_folder(&self.inner.options.home, "claude", &target.keys.account),
            ..Spec::default()
        })
    }

    /// The variables of a `claude plugin …` command: those of the engine
    /// with the rule of CONTRACTS-3.md 6.2 (no `CLAUDECODE`, no
    /// `CLAUDE_CODE_*`), the workspace's, and `CLAUDE_CONFIG_DIR` of the
    /// account (not set for `a`).
    fn inv_claude_env(&self, target: &Target) -> Vec<(String, String)> {
        let mut env: Vec<(String, String)> = engine_env()
            .into_iter()
            .filter(|(name, _)| name != "CLAUDECODE" && !name.starts_with("CLAUDE_CODE_") && name != "CLAUDE_CONFIG_DIR")
            .filter(|(name, _)| !target.env.iter().any(|(own, _)| own == name))
            .collect();
        env.extend(target.env.iter().cloned());
        if let Some(folder) = account_folder(&self.inner.options.home, "claude", &target.keys.account) {
            env.push(("CLAUDE_CONFIG_DIR".to_string(), folder.to_string_lossy().into_owned()));
        }
        env
    }

    /// `claude plugin list --json`.
    async fn inv_claude_plugin_list(&self, target: &Target) -> Result<Vec<PluginRow>, String> {
        let argv = [
            entry_program_async(self.paths(), &target.entry)
                .await
                .map_err(|error| error.message)?,
            "plugin".to_string(),
            "list".to_string(),
            "--json".to_string(),
        ];
        let ran = run_short(&argv, &target.folder, &self.inv_claude_env(target), self.agent_waits().status).await?;
        if !ran.ok {
            return Err(format!("claude plugin list failed: {}", ran.last_line()));
        }
        parse_plugin_list(&ran.stdout).ok_or_else(|| "claude plugin list printed no list".to_string())
    }

    /// The plugins of the account, each with its parts from `claude plugin
    /// details` (kept for each config folder, ID and version: the parts of a
    /// version do not change). One `details` at a time, all of them within
    /// `INVENTORY_WAIT` of the start: a plugin left after that has no parts
    /// this time.
    async fn inv_claude_plugins(&self, target: &Target, state: &Arc<Inventories>) -> Result<Vec<(PluginRow, PluginParts)>, String> {
        let deadline = Instant::now() + INVENTORY_WAIT;
        let mut listed = self.inv_claude_plugin_list(target).await?;
        listed.truncate(INVENTORY_ITEMS_MAX);
        let program = entry_program_async(self.paths(), &target.entry)
            .await
            .map_err(|error| error.message)?;
        let env = self.inv_claude_env(target);
        let config = config_folder(&self.inner.options.home, &target.keys.account);
        let mut plugins = Vec::with_capacity(listed.len());
        for plugin in listed {
            let key = (config.clone(), plugin.id.clone(), plugin.version.clone());
            let kept = lock(&state.details).get(&key).cloned();
            let parts = match kept {
                Some(parts) => parts,
                // An ID that a command would read as a flag.
                None if plugin.id.starts_with('-') => PluginParts::default(),
                None if Instant::now() >= deadline => {
                    tracing::warn!(plugin = %plugin.id, "no time left for claude plugin details: the plugin is listed with no parts");
                    PluginParts::default()
                }
                None => {
                    let argv = [program.clone(), "plugin".to_string(), "details".to_string(), plugin.id.clone()];
                    let wait = self.agent_waits().status.min(deadline.saturating_duration_since(Instant::now()));
                    match run_short(&argv, &target.folder, &env, wait).await {
                        Ok(ran) if ran.ok => {
                            let parts = parse_plugin_details(&String::from_utf8_lossy(&ran.stdout));
                            lock(&state.details).insert(key, parts.clone());
                            parts
                        }
                        Ok(_) => {
                            tracing::warn!(plugin = %plugin.id, "claude plugin details failed: the plugin is listed with no parts");
                            PluginParts::default()
                        }
                        Err(cause) => {
                            tracing::warn!(plugin = %plugin.id, %cause, "claude plugin details failed: the plugin is listed with no parts");
                            PluginParts::default()
                        }
                    }
                }
            };
            plugins.push((plugin, parts));
        }
        Ok(plugins)
    }
}

fn session_key(target: &Target) -> SessionKey {
    SessionKey {
        agent: target.keys.agent.clone(),
        account: target.keys.account.clone(),
        folder: target.folder.clone(),
    }
}

fn no_server(target: &Target, server: &str) -> EngineError {
    EngineError::not_found(format!("{} has no server {server}", target.entry.name))
}

/// No server is `pending` (9.1).
fn settled(rows: &[McpStatusRow]) -> bool {
    rows.iter().all(|row| row.status != "pending")
}

/// `mcp_status` every `INVENTORY_STATUS_EVERY` until `done` holds for the
/// rows, or `deadline` (`INVENTORY_WAIT` after the start) passed: the last
/// rows, and the answer as it came (it holds the config of each server, for
/// the engine only). Each request waits at most the time left.
async fn statuses(
    session: &mut Session,
    done: impl Fn(&[McpStatusRow]) -> bool,
    deadline: Instant,
) -> Result<(Vec<McpStatusRow>, Value), String> {
    loop {
        let left = deadline.saturating_duration_since(Instant::now());
        let response = match session.ask(json!({ "subtype": "mcp_status" }), left).await? {
            Answer::Success(response) => response,
            Answer::Error(error) => return Err(format!("Claude refused mcp_status ({})", error_code(&error))),
        };
        let rows = parse_mcp_status(&response).ok_or_else(|| "the answer to mcp_status holds no list".to_string())?;
        if done(&rows) || Instant::now() + INVENTORY_STATUS_EVERY >= deadline {
            return Ok((rows, response));
        }
        tokio::time::sleep(INVENTORY_STATUS_EVERY).await;
    }
}

/// A slot is held while one of its sign-ins waits, and no longer (9.3).
fn hold_for_flows(slot: &Arc<Slot>, flows: &HashMap<String, Flow>) {
    let until = flows
        .values()
        .filter(|flow| Arc::ptr_eq(&flow.slot, slot))
        .map(|flow| flow.until)
        .max();
    slot.hold(until);
}

/// How bad a status is, for the one status of a row that merges several
/// servers: the worst one shows.
fn rank(status: &str) -> u8 {
    match status {
        "failed" => 0,
        "needs_auth" => 1,
        "pending" => 2,
        "connected" => 3,
        "disabled" => 4,
        _ => 5,
    }
}

/// The rows of 9.2 from the servers of `mcp_status`: one row for each name
/// (`row_name`), with every source and every plugin that ships it.
fn claude_found(rows: &[McpStatusRow], raw: &Value, plugins: &[(PluginRow, PluginParts)]) -> Vec<Found> {
    let mut found: Vec<Found> = Vec::new();
    for status in rows {
        let name = row_name(&status.name);
        let at = match found.iter().position(|found| found.row.name == name) {
            Some(at) => at,
            None => {
                found.push(Found {
                    row: pb::AgentServer {
                        name: name.to_string(),
                        status: status.status.clone(),
                        transport: status.transport.clone(),
                        ..Default::default()
                    },
                    names: Vec::new(),
                    urls: Vec::new(),
                    config: None,
                });
                found.len() - 1
            }
        };
        let entry = &mut found[at];
        let row = &mut entry.row;
        entry.names.push(status.name.clone());
        // The config of the first of Claude's names that Bastion can read.
        if matches!(entry.config, None | Some(ServerConfig::Other)) {
            entry.config = server_config(raw, &status.name).or(entry.config.take());
        }
        let source = if status.source.is_empty() { &status.scope } else { &status.source };
        if !source.is_empty() && !row.sources.contains(source) {
            row.sources.push(source.clone());
        }
        if let Some((plugin, _)) = plugin_server(&status.name)
            && let Some((listed, _)) = plugins.iter().find(|(listed, _)| listed.name() == plugin)
            && !row.plugins.contains(&listed.id)
        {
            row.plugins.push(listed.id.clone());
        }
        if rank(&status.status) < rank(&row.status) {
            row.status = status.status.clone();
        }
        if row.url_host.is_empty() {
            row.url_host = status.url_host.clone();
        }
        if row.error_code.is_empty() {
            row.error_code = status.error_code.clone();
        }
        row.tool_count = row.tool_count.max(status.tool_count);
        if !status.url_host.is_empty() {
            entry.urls.push((status.url_host.to_ascii_lowercase(), status.url_path.clone()));
        }
    }
    // Every enabled plugin that ships a server of that name, also one that
    // Claude did not list again (a duplicate it left out).
    for entry in &mut found {
        for (plugin, parts) in plugins.iter().filter(|(plugin, _)| plugin.enabled) {
            let ships = plugin.servers.iter().chain(&parts.servers).any(|server| *server == entry.row.name);
            if ships && !entry.row.plugins.contains(&plugin.id) {
                entry.row.plugins.push(plugin.id.clone());
            }
        }
    }
    found
}

/// The skills, the hooks and the synced plugin IDs of Claude from the disk
/// (9.2). Blocking.
fn claude_files(
    config: &Path,
    folder: &Path,
    places: &Places,
    plugins: &[(PluginRow, PluginParts)],
) -> (Vec<pb::AgentSkill>, Vec<pb::AgentHook>, HashSet<String>) {
    let project: PathBuf = folder.join(".claude");
    // In the home folder with the account `a`, the folder's `.claude/` is
    // the config folder itself: listed once, as the user's.
    let own_project = !files::same_place(&project, config);
    let mut skills = files::skills(config, &["skills"], "user", places);
    if own_project {
        skills.extend(files::skills(&project, &["skills"], "project", places));
    }
    for (plugin, _) in plugins.iter().filter(|(plugin, _)| !plugin.install_path.is_empty()) {
        skills.extend(files::skills(
            Path::new(&plugin.install_path),
            &["skills"],
            &format!("plugin:{}", plugin.id),
            places,
        ));
    }
    let mut hooks: Vec<pb::AgentHook> = plugins
        .iter()
        .filter(|(plugin, _)| plugin.enabled)
        .flat_map(|(plugin, parts)| {
            parts.hooks.iter().map(move |event| pb::AgentHook {
                event: event.clone(),
                source: format!("plugin:{}", plugin.id),
            })
        })
        .collect();
    hooks.extend(files::settings_hooks(&config.join("settings.json"), "user"));
    if own_project {
        hooks.extend(files::settings_hooks(&project.join("settings.json"), "project"));
    }
    (skills, hooks, files::synced_ids(config))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn status(name: &str, status: &str, source: &str) -> McpStatusRow {
        McpStatusRow {
            name: name.to_string(),
            status: status.to_string(),
            source: source.to_string(),
            transport: "http".to_string(),
            ..Default::default()
        }
    }

    fn plugin(id: &str, servers: &[&str]) -> (PluginRow, PluginParts) {
        (
            PluginRow {
                id: id.to_string(),
                enabled: true,
                servers: servers.iter().map(|server| server.to_string()).collect(),
                ..Default::default()
            },
            PluginParts::default(),
        )
    }

    #[test]
    fn e1202_a_server_of_six_plugins_is_one_row_with_six_plugins() {
        let mut rows = Vec::new();
        let mut plugins = Vec::new();
        for (at, name) in ["sales", "marketing", "data", "design", "productivity", "brand-voice"]
            .iter()
            .enumerate()
        {
            let state = if at == 2 { "failed" } else { "needs_auth" };
            rows.push(status(&format!("plugin:{name}:gmail"), state, "plugin"));
            plugins.push(plugin(&format!("{name}@knowledge-work-plugins"), &["gmail"]));
        }
        rows.push(status("gmail", "connected", "user"));
        rows.push(status("pencil", "failed", "user"));
        let found = claude_found(&rows, &Value::Null, &plugins);
        assert_eq!(found.len(), 2);
        let gmail = &found[0];
        assert_eq!(gmail.row.name, "gmail");
        assert_eq!(gmail.row.plugins.len(), 6);
        assert_eq!(gmail.row.sources, ["plugin", "user"]);
        assert_eq!(gmail.names.len(), 7, "every name of Claude, for the actions");
        assert_eq!(gmail.row.status, "failed", "the worst status shows");
    }

    /// 9.1, 9.5: `mcp_status` again every `INVENTORY_STATUS_EVERY` while a
    /// server is pending, and never past the deadline: neither the period
    /// nor a request that gets no answer waits longer.
    #[tokio::test]
    async fn e1202_mcp_status_is_asked_every_period_until_the_deadline() {
        use super::super::session::{Sessions, stand_in};
        let dir = tempfile::tempdir().expect("temp dir");
        let sessions = Sessions::default();
        let key = |name: &str| SessionKey {
            agent: "claude".to_string(),
            account: "a".to_string(),
            folder: dir.path().join(name),
        };
        let (slot, _) = sessions.slot(&key("pending"));
        let mut session = Session::start(&stand_in(dir.path(), false), std::time::Duration::from_secs(30), &slot)
            .await
            .expect("a session");
        let wait = std::time::Duration::from_millis(2_500);
        let started = Instant::now();
        let (rows, _) = statuses(&mut session, settled, started + wait).await.expect("the rows");
        let took = started.elapsed();
        assert_eq!(rows[0].status, "pending");
        let asked: u32 = rows[0].name.trim_start_matches('s').parse().expect("a number");
        assert!(asked >= 2, "asked again while pending: {asked}");
        assert!(
            took >= INVENTORY_STATUS_EVERY * (asked - 1),
            "one period between two asks: {took:?}"
        );
        assert!(took < wait + std::time::Duration::from_secs(1), "not past the deadline: {took:?}");

        let (slot, _) = sessions.slot(&key("mute"));
        let mut mute = Session::start(&stand_in(dir.path(), true), std::time::Duration::from_secs(30), &slot)
            .await
            .expect("a session");
        let started = Instant::now();
        let error = statuses(&mut mute, settled, started + std::time::Duration::from_secs(1)).await;
        assert!(error.is_err());
        assert!(
            started.elapsed() < std::time::Duration::from_secs(3),
            "the request waits the time left only: {:?}",
            started.elapsed()
        );
    }

    /// A row that merges several of Claude's servers copies the first one
    /// that Bastion can read, not a claude.ai proxy before it.
    #[test]
    fn e1202_a_merged_row_keeps_a_config_that_can_be_copied() {
        let rows = [
            status("plugin:a:gmail", "connected", "plugin"),
            status("gmail", "connected", "user"),
        ];
        let raw = json!({"mcpServers": [
            {"name": "plugin:a:gmail", "transport": "claudeai-proxy", "config": {"type": "claudeai-proxy"}},
            {"name": "gmail", "transport": "stdio", "config": {"type": "stdio", "command": "/bin/cat"}},
        ]});
        let found = claude_found(&rows, &raw, &[]);
        assert_eq!(found.len(), 1);
        assert!(matches!(&found[0].config, Some(ServerConfig::Stdio { command, .. }) if command == "/bin/cat"));
        let only_proxy = claude_found(&rows[..1], &raw, &[]);
        assert_eq!(only_proxy[0].config, Some(ServerConfig::Other));
    }

    #[test]
    fn e1202_a_plugin_that_ships_a_server_claude_left_out_is_named() {
        let rows = [status("plugin:stripe:stripe", "needs_auth", "plugin")];
        let plugins = [
            plugin("stripe@claude-plugins-official", &["stripe"]),
            plugin("other@m", &["stripe"]),
        ];
        let found = claude_found(&rows, &Value::Null, &plugins);
        assert_eq!(found[0].row.plugins, ["stripe@claude-plugins-official", "other@m"]);
        assert!(settled(&rows) && !settled(&[status("x", "pending", "user")]));
    }
}
