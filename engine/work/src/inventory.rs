//! Card E1202. What each agent loads (CONTRACTS-12.md 9.1 to 9.4): the
//! inventory session of Claude, the inventory of each agent, its actions,
//! the sign-in of an agent's server, and the servers turned off in Bastion.
//!
//! - `session.rs`: the inventory session of Claude (9.1).
//! - `claude.rs`: the inventory of Claude and its actions (9.2, 9.3).
//! - `others.rs`: Codex and OpenCode (9.2, 9.3), and the config form of the
//!   choices of 9.4 for them.
//! - `files.rs`: skills, hooks and synced plugins read from the disk, and the
//!   short commands of an agent.
//!
//! What goes to the app or a log never holds a URL path or query, a header
//! value, an environment value or a token: `url_host` and `error_code` only.
//! "Give to every agent" copies the values inside the engine.

mod claude;
mod files;
mod others;
mod session;

use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::{Arc, Mutex, PoisonError, Weak};
use std::time::{Duration, Instant};

use pitwall_agent::claude::inventory::{PluginParts, ServerConfig, url_host_path};
use pitwall_core::limits::{INVENTORY_FRESH, INVENTORY_IDLE, INVENTORY_ITEMS_MAX, MCP_SERVER_NAME_MAX};
use pitwall_core::{EngineError, Secret};
use pitwall_protocol::ids::new_id;
use pitwall_protocol::pb;
use pitwall_protocol::pb::ErrorCode;
use pitwall_protocol::pb::agent_inventory_action::Action;
use pitwall_protocol::pb::command_result::Result as Outcome;
use pitwall_store::{McpServerRow, ProjectRow};

use crate::chats::Check;
use crate::chats::accounts::{account_folder, kind_accounts};
use crate::engine::{Engine, Inner, failed, now_ms, workspace_env, workspace_folder};

// The lead wires these in the start paths after E1101 and E1103 merge
// (CONTRACTS-12.md 9.4).
#[allow(unused_imports)]
pub(crate) use others::{codex_off_flags, opencode_off_mcp};

/// How often an idle inventory session looks whether the engine stops.
/// Not a limit of the contract: the period of a poll, so that a planned
/// stop of the engine ends every session within it (9.1).
const STOP_LOOK: Duration = Duration::from_secs(1);

/// The four keys of 9.2, resolved.
#[derive(Debug, Clone, PartialEq, Eq, Hash)]
struct Keys {
    agent: String,
    account: String,
    organization_id: String,
    workspace_id: String,
}

/// The kinds of 9.2, each with its own sources.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Kind {
    Claude,
    Codex,
    OpenCode,
    /// An ACP agent that is not OpenCode: the engine knows no setting of it.
    Acp,
}

/// Where and as whom the inventory of one agent is read.
struct Target {
    keys: Keys,
    entry: pb::Agent,
    kind: Kind,
    /// The folder the agent starts in: the workspace's, else the home folder
    /// of the host user.
    folder: PathBuf,
    /// The workspace and its project, when one was given.
    place: Option<(pb::Workspace, ProjectRow)>,
    /// The variables of the workspace (CONTRACTS-2.md 3.4). Empty with none.
    env: Vec<(String, String)>,
}

/// One server as an agent's config gives it, before the choices of 9.4.
struct Found {
    row: pb::AgentServer,
    /// The agent's own names of it: for Claude, every name that this row
    /// merges (`pencil`, `plugin:a:gmail`, `plugin:b:gmail`).
    names: Vec<String>,
    /// The host and path of each URL of it, for `in_bastion`.
    urls: Vec<(String, String)>,
}

/// A sign-in of 9.3 that waits for `finish_agent_sign_in`.
struct Flow {
    keys: Keys,
    slot: Arc<session::Slot>,
    /// The process that started it: Claude keeps the flow in its memory.
    pid: u32,
    /// The server as Claude names it.
    server: String,
    until: Instant,
}

/// What the engine keeps for this card (9.1 to 9.3).
#[derive(Default)]
struct Inventories {
    sessions: session::Sessions,
    /// The last inventory of each four keys, and when it was read.
    kept: Mutex<HashMap<Keys, (Instant, pb::AgentInventory)>>,
    /// The parts of each plugin (`claude plugin details`), by the config
    /// folder of the account, the plugin ID and its version.
    details: Mutex<HashMap<(PathBuf, String, String), PluginParts>>,
    flows: Mutex<HashMap<String, Flow>>,
}

/// The state of this card for each engine. `Inner` has no field for it, and
/// this card may not change `engine.rs`: the state lives beside the engine,
/// and goes with it.
static ALL: Mutex<Vec<(Weak<Inner>, Arc<Inventories>)>> = Mutex::new(Vec::new());

fn lock<T>(mutex: &Mutex<T>) -> std::sync::MutexGuard<'_, T> {
    mutex.lock().unwrap_or_else(PoisonError::into_inner)
}

impl Engine {
    /// `list_agent_inventory` (9.2).
    pub(crate) async fn list_agent_inventory(&self, list: pb::ListAgentInventory) -> Result<pb::AgentInventory, EngineError> {
        let target = self
            .inv_target(&list.agent, &list.account, &list.organization_id, &list.workspace_id)
            .await?;
        let state = self.inv_state();
        if !list.refresh
            && let Some((read, inventory)) = lock(&state.kept).get(&target.keys)
            && read.elapsed() < INVENTORY_FRESH
        {
            return Ok(inventory.clone());
        }
        self.inv_read(&target, &state).await
    }

    /// `agent_inventory_action` (9.3): `agent_inventory`, `agent_sign_in` for
    /// `sign_in`, or `mcp_server` for `give_to_every_agent`.
    pub(crate) async fn agent_inventory_action(&self, action: pb::AgentInventoryAction) -> Result<Outcome, EngineError> {
        let target = self
            .inv_target(&action.agent, &action.account, &action.organization_id, &action.workspace_id)
            .await?;
        let state = self.inv_state();
        let name = target.entry.name.clone();
        let only_claude = |text: String| match target.kind {
            Kind::Claude => Ok(()),
            _ => Err(failed(ErrorCode::FailedPrecondition, text)),
        };
        match action.action.ok_or_else(|| EngineError::invalid("an action"))? {
            Action::ServerOff(server) => self
                .inv_switch_server(&target, &state, &server, true)
                .await
                .map(Outcome::AgentInventory),
            Action::ServerOn(server) => self
                .inv_switch_server(&target, &state, &server, false)
                .await
                .map(Outcome::AgentInventory),
            Action::Reconnect(server) => {
                only_claude(format!("Bastion cannot reconnect a server of {name}."))?;
                self.inv_claude_reconnect(&target, &state, &server)
                    .await
                    .map(Outcome::AgentInventory)
            }
            Action::SignIn(server) => {
                only_claude(format!("Sign in to this server in {name}."))?;
                self.inv_claude_sign_in(&target, &state, &server, action.redirect_port)
                    .await
                    .map(Outcome::AgentSignIn)
            }
            Action::SignOut(server) => {
                only_claude(format!("Sign in to this server in {name}."))?;
                self.inv_claude_sign_out(&target, &state, &server)
                    .await
                    .map(Outcome::AgentInventory)
            }
            Action::GiveToEveryAgent(server) => self.inv_give(&target, &state, &server).await.map(Outcome::McpServer),
            Action::PluginOff(plugin) => {
                only_claude(format!("{name} has no plugins that Bastion can turn off."))?;
                self.inv_claude_plugin(&target, &state, &plugin, false)
                    .await
                    .map(Outcome::AgentInventory)
            }
            Action::PluginOn(plugin) => {
                only_claude(format!("{name} has no plugins that Bastion can turn on."))?;
                self.inv_claude_plugin(&target, &state, &plugin, true)
                    .await
                    .map(Outcome::AgentInventory)
            }
        }
    }

    /// `finish_agent_sign_in` (9.3).
    pub(crate) async fn finish_agent_sign_in(&self, finish: pb::FinishAgentSignIn) -> Result<pb::AgentInventory, EngineError> {
        let state = self.inv_state();
        let gone = || EngineError::not_found("no sign-in with this ID is waiting: start it again");
        let flow = {
            let mut flows = lock(&state.flows);
            flows.retain(|_, flow| flow.until > Instant::now() && !flow.slot.is_ended());
            if !flows.contains_key(&finish.flow_id) {
                return Err(gone());
            }
            // The whole address the browser was sent to: a scheme and a host.
            let whole = (finish.callback_url.starts_with("http://") || finish.callback_url.starts_with("https://"))
                && url_host_path(&finish.callback_url).is_some_and(|(host, _)| !host.is_empty());
            if !whole {
                return Err(EngineError::invalid(
                    "the callback is the whole address that the browser was sent to",
                ));
            }
            flows.remove(&finish.flow_id).ok_or_else(gone)?
        };
        let target = self
            .inv_target(
                &flow.keys.agent,
                &flow.keys.account,
                &flow.keys.organization_id,
                &flow.keys.workspace_id,
            )
            .await?;
        self.inv_claude_finish_sign_in(&target, &state, &flow, &finish.callback_url).await
    }

    /// The owner's choices of 9.4 for one agent entry and account: each
    /// server name with `true` when it is off. The start of a chat applies
    /// them (Claude: `mcp_toggle` after `initialize`; Codex and OpenCode:
    /// their config). The lead wires the calls in the start paths.
    // The lead wires the call after E1101 merges (CONTRACTS-12.md 9.4).
    #[allow(dead_code)]
    pub(crate) fn server_choices(&self, agent: &str, account: &str) -> Result<Vec<(String, bool)>, EngineError> {
        self.store(|s| s.server_choices(agent, account))
    }

    // ------------------------------------------------------------ helpers

    /// The state of this card for this engine (`ALL`).
    fn inv_state(&self) -> Arc<Inventories> {
        let mut all = lock(&ALL);
        // An engine that is gone takes its sessions with it: their processes
        // see the end of their stdin.
        all.retain(|(engine, _)| engine.strong_count() > 0);
        let me = Arc::as_ptr(&self.inner);
        if let Some((_, state)) = all.iter().find(|(engine, _)| std::ptr::eq(engine.as_ptr(), me)) {
            return state.clone();
        }
        let state = Arc::new(Inventories::default());
        all.push((Arc::downgrade(&self.inner), state.clone()));
        state
    }

    /// The keys of 9.2 resolved: the entry (empty: `claude`), the
    /// organization (empty: the workspace's, else the first), the workspace
    /// of that organization (`NOT_FOUND` else), and the account (empty: the
    /// organization's first of that kind, else `a`).
    async fn inv_target(&self, agent: &str, account: &str, organization_id: &str, workspace_id: &str) -> Result<Target, EngineError> {
        let agent_id = if agent.is_empty() { "claude" } else { agent };
        let entry = self
            .store(|s| s.agent(agent_id))?
            .ok_or_else(|| EngineError::not_found(format!("no agent {agent_id}")))?;
        let kind = match entry.kind() {
            pb::AgentKind::Claude => Kind::Claude,
            pb::AgentKind::Codex => Kind::Codex,
            pb::AgentKind::Acp if entry.flavor == "opencode" => Kind::OpenCode,
            pb::AgentKind::Acp => Kind::Acp,
            pb::AgentKind::Unspecified => return Err(EngineError::internal("the agent entry", "it has no kind")),
        };
        let place = match workspace_id {
            "" => None,
            id => {
                let workspace = self.workspace(id)?;
                let project = self.project(&workspace.project_id)?;
                Some((workspace, project))
            }
        };
        let organization_id = match (organization_id, &place) {
            ("", Some((_, project))) => project.organization_id.clone(),
            ("", None) => self.store(|s| s.first_organization_id())?,
            (id, _) => id.to_string(),
        };
        let organization = self
            .store(|s| s.organization(&organization_id))?
            .ok_or_else(|| EngineError::not_found(format!("no organization {organization_id}")))?;
        if let Some((workspace, project)) = &place
            && project.organization_id != organization_id
        {
            return Err(EngineError::not_found(format!(
                "no workspace {} in that organization",
                workspace.workspace_id
            )));
        }
        let account = self.inv_account(&entry, kind, &organization, account).await?;
        let (folder, env) = match &place {
            Some((workspace, project)) => {
                self.not_archived(workspace)?;
                let login = self.login_of(&project.organization_id)?;
                (
                    workspace_folder(self.paths(), project, workspace),
                    workspace_env(self.paths(), project, workspace, &login),
                )
            }
            None => (self.inner.options.home.clone(), Vec::new()),
        };
        Ok(Target {
            keys: Keys {
                agent: entry.agent_id.clone(),
                account,
                organization_id,
                workspace_id: workspace_id.to_string(),
            },
            entry,
            kind,
            folder,
            place,
            env,
        })
    }

    /// The account of 9.2 for an entry, as a chat takes it (CONTRACTS-5.md
    /// 13.1): an ACP agent has `a` only; a Codex entry with a model provider
    /// has `provider:<provider>`. An account other than `a` must have its
    /// config folder on this host: the engine never makes it.
    async fn inv_account(
        &self,
        entry: &pb::Agent,
        kind: Kind,
        organization: &pb::Organization,
        asked: &str,
    ) -> Result<String, EngineError> {
        let home = &self.inner.options.home;
        let (kind_name, accounts) = match kind {
            Kind::Codex if entry.model_provider.is_some() => {
                let provider = entry.model_provider.as_ref().map_or("", |provider| provider.provider.as_str());
                let own = format!("provider:{provider}");
                return match asked {
                    "" => Ok(own),
                    asked if asked == own => Ok(own),
                    _ => Err(EngineError::invalid(format!(
                        "{} uses a model provider: it has no account to choose",
                        entry.name
                    ))),
                };
            }
            Kind::OpenCode | Kind::Acp => {
                return match asked {
                    "" | "a" => Ok("a".to_string()),
                    named => Err(EngineError::not_found(format!("an ACP agent has no account {named}"))),
                };
            }
            Kind::Claude => ("claude", kind_accounts(organization, "claude")),
            Kind::Codex => ("codex", kind_accounts(organization, "codex")),
        };
        let account = match asked {
            "" => accounts.first().cloned().unwrap_or_else(|| "a".to_string()),
            "a" => "a".to_string(),
            named if accounts.iter().any(|account| account == named) => named.to_string(),
            named => {
                return Err(EngineError::not_found(format!(
                    "the organization has no {kind_name} account {named}"
                )));
            }
        };
        if account != "a" {
            let folder = account_folder(home, kind_name, &account)
                .ok_or_else(|| EngineError::invalid(format!("the account name {account} cannot be a folder")))?;
            if !tokio::fs::metadata(&folder).await.is_ok_and(|meta| meta.is_dir()) {
                return Err(failed(
                    ErrorCode::FailedPrecondition,
                    format!("The account {account} of {} never logged in on this host.", entry.name),
                ));
            }
        }
        Ok(account)
    }

    /// The check of CONTRACTS-5.md 5.10 before any program of the agent runs
    /// in a workspace: the one a chat start takes (`project_config_check`,
    /// rule 8 above a `FOLDER` project included). Neither plain nor allowed:
    /// refused with the text of the chat's notice, and nothing starts.
    async fn inv_place_allowed(&self, target: &Target, kind: pb::AgentKind) -> Result<(), EngineError> {
        let Some((workspace, project)) = &target.place else {
            return Ok(());
        };
        match self.project_config_check(workspace, project, kind, &target.entry.name).await? {
            Check::Plain | Check::Allowed => Ok(()),
            Check::Refused(refused) => {
                tracing::info!(agent = %target.keys.agent, workspace = %workspace.workspace_id, action = refused.action, "the config of the workspace failed the check of 5.10: no inventory there");
                Err(failed(ErrorCode::FailedPrecondition, refused.text))
            }
        }
    }

    /// Reads the inventory of `target` now, and keeps it (9.2).
    async fn inv_read(&self, target: &Target, state: &Arc<Inventories>) -> Result<pb::AgentInventory, EngineError> {
        let mut inventory = match target.kind {
            Kind::Claude => self.inv_claude_inventory(target, state).await?,
            Kind::Codex => self.inv_codex_inventory(target).await?,
            Kind::OpenCode => self.inv_opencode_inventory(target).await?,
            Kind::Acp => pb::AgentInventory {
                error: format!("Bastion cannot read what {} loads.", target.entry.name),
                ..Default::default()
            },
        };
        inventory.agent = target.keys.agent.clone();
        inventory.account = target.keys.account.clone();
        inventory.workspace_id = target.keys.workspace_id.clone();
        inventory.read_ms = now_ms();
        inventory.servers.truncate(INVENTORY_ITEMS_MAX);
        inventory.plugins.truncate(INVENTORY_ITEMS_MAX);
        inventory.skills.truncate(INVENTORY_ITEMS_MAX);
        inventory.hooks.truncate(INVENTORY_ITEMS_MAX);
        lock(&state.kept).insert(target.keys.clone(), (Instant::now(), inventory.clone()));
        Ok(inventory)
    }

    /// The rows of 9.2 from what the agent's config gave: the choices of 9.4
    /// (`off`, and the status `off`), `in_bastion` and `copyable`.
    fn inv_finish_servers(&self, target: &Target, found: Vec<Found>) -> Result<Vec<pb::AgentServer>, EngineError> {
        let choices: HashMap<String, bool> = self
            .store(|s| s.server_choices(&target.keys.agent, &target.keys.account))?
            .into_iter()
            .collect();
        let bastion = self.store(|s| s.mcp_servers())?;
        Ok(found
            .into_iter()
            .map(|found| {
                let mut row = found.row;
                row.off = !found.names.is_empty() && found.names.iter().all(|name| choices.get(name) == Some(&true));
                if row.off {
                    row.status = "off".to_string();
                }
                row.in_bastion = in_bastion(&row.name, &found.urls, &bastion);
                row.copyable = matches!(row.transport.as_str(), "stdio" | "http" | "sse") && copy_name(&row.name).is_some();
                row
            })
            .collect())
    }

    /// `server_off` and `server_on` (9.4): the choice for each of the
    /// agent's names of the row, `tools_changed` for every organization, and
    /// for Claude `mcp_toggle` in the session too.
    async fn inv_switch_server(
        &self,
        target: &Target,
        state: &Arc<Inventories>,
        server: &str,
        off: bool,
    ) -> Result<pb::AgentInventory, EngineError> {
        let mut names = match target.kind {
            Kind::Claude => self.inv_claude_names(target, state, server).await?,
            Kind::Codex | Kind::OpenCode => {
                let found = match target.kind {
                    Kind::Codex => self.inv_codex_found(target).await?,
                    _ => self.inv_opencode_found(target).await?,
                };
                found
                    .into_iter()
                    .filter(|found| found.row.name == server)
                    .flat_map(|found| found.names)
                    .collect()
            }
            Kind::Acp => Vec::new(),
        };
        // A server that left the config can still be turned back on.
        for (name, _) in self.store(|s| s.server_choices(&target.keys.agent, &target.keys.account))? {
            if row_name(&name) == server && !names.contains(&name) {
                names.push(name);
            }
        }
        if names.is_empty() {
            return Err(EngineError::not_found(format!("{} has no server {server}", target.entry.name)));
        }
        let now = now_ms();
        for name in &names {
            self.store(|s| s.set_server_choice(&target.keys.agent, &target.keys.account, name, off, now))?;
        }
        tracing::info!(agent = %target.keys.agent, account = %target.keys.account, server, off, "a server of an agent was turned off or on in Bastion");
        // CONTRACTS-4.md 10.6 rule 2: the processes of that agent start
        // again at their next prompt.
        self.tools_changed("", "");
        // The choice is stored, and each chat start sends it: a session
        // that does not take it now is no failure of the action.
        if target.kind == Kind::Claude
            && let Err(error) = self.inv_claude_toggle(target, state, &names, !off).await
        {
            tracing::warn!(%error, agent = %target.keys.agent, server, "the inventory session of Claude did not take a server turned off or on");
        }
        self.inv_read(target, state).await
    }

    /// `give_to_every_agent` (9.3): a new server in Bastion's own list from
    /// the server's config, with its values copied into the secret store by
    /// the engine itself.
    async fn inv_give(&self, target: &Target, state: &Arc<Inventories>, server: &str) -> Result<pb::McpServer, EngineError> {
        let (row, config) = match target.kind {
            Kind::Claude => self.inv_claude_config(target, state, server).await?,
            Kind::Codex => self.inv_codex_copy(target, server).await?,
            Kind::OpenCode => self.inv_opencode_copy(target, server).await?,
            Kind::Acp => return Err(EngineError::not_found(format!("{} has no server {server}", target.entry.name))),
        };
        let refused = || failed(ErrorCode::FailedPrecondition, format!("Bastion cannot copy the server {server}."));
        let name = copy_name(&row.name).ok_or_else(refused)?;
        let (made, secrets) = new_server(name, config, &row.status).ok_or_else(refused)?;
        let made = self.upsert_mcp_server(pb::UpsertMcpServer { server: Some(made) }).await?;
        for (slot, value) in secrets {
            let set = pb::SetMcpSecret {
                server_id: made.server_id.clone(),
                slot: slot.clone(),
                value: value.expose().to_string(),
            };
            if let Err(error) = self.set_mcp_secret(set).await {
                // The value never goes to the log: the slot and the cause only.
                tracing::error!(%error, server = %made.name, slot = %slot, "a value of a server given to every agent was not copied");
                return Err(error);
            }
        }
        tracing::info!(agent = %target.keys.agent, server = %made.name, "a server of an agent was given to every agent");
        Ok(self
            .mcp_server_snapshot()
            .into_iter()
            .find(|listed| listed.server_id == made.server_id)
            .unwrap_or(made))
    }

    /// The end of an inventory session, when it was idle for `INVENTORY_IDLE`
    /// (or a sign-in held it longer), when the engine stops, or when another
    /// took its place (9.1).
    fn inv_watch(&self, state: &Arc<Inventories>, slot: &Arc<session::Slot>) {
        let (engine, state, slot) = (Arc::downgrade(&self.inner), state.clone(), slot.clone());
        tokio::spawn(async move {
            loop {
                tokio::time::sleep(STOP_LOOK).await;
                let stopping = engine.upgrade().is_none_or(|inner| Engine { inner }.chats_stopping());
                if stopping || slot.is_ended() || slot.idle_until(INVENTORY_IDLE) <= Instant::now() {
                    state.sessions.end(&slot).await;
                    return;
                }
            }
        });
    }
}

/// The name of a row of 9.2 for an agent's own name: a server that a plugin
/// ships (`plugin:<plugin>:<server>`) is the row `<server>`, so a server of
/// six plugins is one row.
fn row_name(name: &str) -> &str {
    pitwall_agent::claude::inventory::plugin_server(name).map_or(name, |(_, server)| server)
}

/// The name of a server in Bastion's own list: lower case, every other
/// character as `-` (9.2). `None` when that does not fit `McpServer.name`
/// (CONTRACTS-4.md 6.1).
fn copy_name(name: &str) -> Option<String> {
    let copy: String = name
        .chars()
        .map(|c| c.to_ascii_lowercase())
        .map(|c| if c.is_ascii_lowercase() || c.is_ascii_digit() { c } else { '-' })
        .collect();
    let fits = copy.chars().count() <= MCP_SERVER_NAME_MAX && copy.starts_with(|c: char| c.is_ascii_lowercase()) && copy != "pitwall";
    fits.then_some(copy)
}

/// A server of Bastion's own list has the same name, or the same URL host
/// and path (9.2).
fn in_bastion(name: &str, urls: &[(String, String)], bastion: &[McpServerRow]) -> bool {
    let copy = copy_name(name);
    bastion.iter().any(|row| {
        row.name == name
            || copy.as_deref() == Some(row.name.as_str())
            || url_host_path(&row.url).is_some_and(|(host, path)| urls.iter().any(|(h, p)| *h == host && *p == path))
    })
}

/// The entry of Bastion's list for a server of an agent, and the secrets
/// to copy (slot, value) (9.3): `stdio` keeps `command` and `args`, and
/// each `env` name is a slot `env:<NAME>`; `http` and `sse` keep `url`, and
/// an `Authorization` header is `auth` `HEADER`; with none, a server on
/// this machine has no login and any other signs in with OAuth in Bastion
/// (the agent's token stays the agent's). `None`: it cannot be copied.
fn new_server(name: String, config: ServerConfig, status: &str) -> Option<(pb::McpServer, Vec<(String, Secret)>)> {
    let base = pb::McpServer {
        server_id: new_id(),
        name,
        enabled: true,
        ..Default::default()
    };
    match config {
        ServerConfig::Stdio { command, args, env } => {
            let mut argv = vec![command];
            argv.extend(args);
            let env_names = env.iter().map(|(name, _)| name.clone()).collect();
            let secrets = env
                .into_iter()
                .filter(|(_, value)| !value.is_empty())
                .map(|(name, value)| (format!("env:{name}"), Secret::new(value)))
                .collect();
            Some((
                pb::McpServer {
                    transport: pb::McpTransport::Stdio as i32,
                    command: argv,
                    env_names,
                    auth: pb::McpAuth::None as i32,
                    ..base
                },
                secrets,
            ))
        }
        ServerConfig::Http { url, headers, .. } => {
            let header = headers.into_iter().find(|(name, _)| name.eq_ignore_ascii_case("authorization"));
            let local = url_host_path(&url).is_some_and(|(host, _)| {
                let host = host.rsplit_once(':').map_or(host.as_str(), |(host, _)| host).to_string();
                matches!(host.as_str(), "127.0.0.1" | "localhost" | "[::1]")
            });
            let (auth, header_name, secrets) = match header {
                Some((name, value)) => (pb::McpAuth::Header, name, vec![("header".to_string(), Secret::new(value))]),
                None if local && status != "needs_auth" => (pb::McpAuth::None, String::new(), Vec::new()),
                None => (pb::McpAuth::Oauth, String::new(), Vec::new()),
            };
            Some((
                pb::McpServer {
                    transport: pb::McpTransport::Http as i32,
                    url,
                    auth: auth as i32,
                    header_name,
                    ..base
                },
                secrets,
            ))
        }
        ServerConfig::Other => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn bastion(name: &str, url: &str) -> McpServerRow {
        McpServerRow {
            server_id: new_id(),
            name: name.to_string(),
            transport: "http".to_string(),
            command: Vec::new(),
            env_names: Vec::new(),
            url: url.to_string(),
            auth: "none".to_string(),
            header_name: String::new(),
            enabled: true,
            oauth_issuer: String::new(),
            oauth_redirect_uri: String::new(),
            created_ms: 0,
        }
    }

    #[test]
    fn e1202_names_of_rows_and_of_copies() {
        assert_eq!(row_name("plugin:sales:gmail"), "gmail");
        assert_eq!(row_name("pencil"), "pencil");
        assert_eq!(row_name("claude.ai Gmail"), "claude.ai Gmail");
        assert_eq!(copy_name("node_repl").as_deref(), Some("node-repl"));
        assert_eq!(copy_name("Claude.ai Gmail").as_deref(), Some("claude-ai-gmail"));
        assert_eq!(copy_name("1password"), None);
        assert_eq!(copy_name("pitwall"), None);
        assert_eq!(copy_name(&"a".repeat(MCP_SERVER_NAME_MAX + 1)), None);
    }

    #[test]
    fn e1202_a_server_is_in_bastion_by_name_or_by_host_and_path() {
        let list = [bastion("notion-work", "https://mcp.notion.com/mcp?x=1"), bastion("node-repl", "")];
        let notion = [("mcp.notion.com".to_string(), "/mcp".to_string())];
        assert!(in_bastion("notion", &notion, &list));
        assert!(in_bastion("node_repl", &[], &list));
        assert!(!in_bastion(
            "notion",
            &[("mcp.notion.com".to_string(), "/other".to_string())],
            &list
        ));
        assert!(!in_bastion("posthog", &[], &list));
    }

    #[test]
    fn e1202_a_copy_keeps_values_in_slots_only() {
        let stdio = ServerConfig::Stdio {
            command: "npx".to_string(),
            args: vec!["-y".to_string(), "x".to_string()],
            env: vec![("API_KEY".to_string(), "v1".to_string())],
        };
        let (server, secrets) = new_server("x".to_string(), stdio, "connected").expect("stdio");
        assert_eq!(server.command, ["npx", "-y", "x"]);
        assert_eq!(server.env_names, ["API_KEY"]);
        assert_eq!(server.transport, pb::McpTransport::Stdio as i32);
        assert_eq!(secrets.len(), 1);
        assert_eq!((secrets[0].0.as_str(), secrets[0].1.expose()), ("env:API_KEY", "v1"));
        let header = ServerConfig::Http {
            url: "https://h.example/mcp".to_string(),
            headers: vec![
                ("X-Other".to_string(), "o".to_string()),
                ("authorization".to_string(), "Bearer t".to_string()),
            ],
            sse: false,
        };
        let (server, secrets) = new_server("h".to_string(), header, "connected").expect("http");
        assert_eq!(
            (server.auth, server.header_name.as_str()),
            (pb::McpAuth::Header as i32, "authorization")
        );
        assert_eq!((secrets[0].0.as_str(), secrets[0].1.expose()), ("header", "Bearer t"));
        let oauth = ServerConfig::Http {
            url: "https://mcp.notion.com/mcp".to_string(),
            headers: Vec::new(),
            sse: false,
        };
        let (server, secrets) = new_server("n".to_string(), oauth, "connected").expect("oauth");
        assert_eq!((server.auth, secrets.len()), (pb::McpAuth::Oauth as i32, 0));
        let local = ServerConfig::Http {
            url: "http://127.0.0.1:53076".to_string(),
            headers: Vec::new(),
            sse: false,
        };
        let (server, _) = new_server("b".to_string(), local, "connected").expect("local");
        assert_eq!(server.auth, pb::McpAuth::None as i32);
        assert!(new_server("c".to_string(), ServerConfig::Other, "connected").is_none());
    }
}
