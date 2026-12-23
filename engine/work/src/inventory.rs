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
mod copy_review;
mod files;
mod others;
mod session;

use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, Weak};
use std::time::Instant;

use bastion_agent::claude::inventory::{PluginParts, ServerConfig, url_host_path};
use bastion_core::limits::{DEVICES_MAX, INVENTORY_FRESH, INVENTORY_IDLE, INVENTORY_ITEMS_MAX, MCP_SERVER_NAME_MAX, SECRET_MAX_BYTES};
use bastion_core::{EngineError, Secret};
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::ErrorCode;
use bastion_protocol::pb::agent_inventory_action::Action;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_store::{McpServerRow, ProjectRow};

use crate::chats::Check;
use crate::chats::accounts::{account_folder, kind_accounts};
use crate::engine::{Engine, Inner, failed, now_ms, workspace_env, workspace_folder};
use crate::helpers::lock;
use crate::mcp_servers::check_server;

// The lead wires these in the start paths after E1203 merges
// (CONTRACTS-12.md 9.4).
#[allow(unused_imports)]
pub(crate) use others::{codex_off_flags, opencode_off_mcp};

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
    /// Its config with its values, for `copyable` and "Give to every
    /// agent" only. `None`: the agent gave none.
    config: Option<ServerConfig>,
}

/// A server of an agent as Bastion's own list takes it (9.3): the entry,
/// made off, and the values to copy, each `(slot, value)`.
struct Copy {
    server: pb::McpServer,
    secrets: Vec<(String, Secret)>,
}

/// A sign-in of 9.3 that waits for `finish_agent_sign_in`.
#[derive(Clone)]
struct Flow {
    keys: Keys,
    slot: Arc<session::Slot>,
    /// The process that started it: Claude keeps the flow in its memory.
    pid: u32,
    /// The server as Claude names it.
    server: String,
    until: Instant,
    /// The port of the app's catcher that the browser is sent back to.
    /// `None`: Claude uses its own address, which the owner pastes.
    port: Option<u16>,
}

/// What the engine keeps for this card (9.1 to 9.3).
#[derive(Default)]
struct Inventories {
    sessions: session::Sessions,
    /// The last inventory of each four keys, and when it was read.
    kept: Mutex<Listings>,
    /// The parts of each plugin (`claude plugin details`), by the config
    /// folder of the account, the plugin ID and its version.
    details: Mutex<HashMap<(PathBuf, String, String), PluginParts>>,
    flows: Mutex<HashMap<String, Flow>>,
    reviews: Mutex<HashMap<String, copy_review::Ticket>>,
}

/// The state of this card for each engine. `Inner` has no field for it, and
/// this card may not change `engine.rs`: the state lives beside the engine,
/// and goes with it.
static ALL: Mutex<Vec<(Weak<Inner>, Arc<Inventories>)>> = Mutex::new(Vec::new());

impl Engine {
    /// `list_agent_inventory` (9.2).
    pub(crate) async fn list_agent_inventory(&self, list: pb::ListAgentInventory, device: &str) -> Result<pb::AgentInventory, EngineError> {
        let target = self
            .inv_target(&list.agent, &list.account, &list.organization_id, &list.workspace_id)
            .await?;
        let state = self.inv_state();
        if !list.refresh
            && let Some(inventory) = lock(&state.kept).cached(&target.keys, device)
        {
            return Ok(inventory);
        }
        let inventory = self.inv_fresh(&target, &state).await?;
        lock(&state.kept).replace(&target.keys, &inventory, Some(device));
        Ok(inventory)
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
        // The flow stays until Claude takes the address: a refused one can
        // be sent again.
        let flow = {
            let mut flows = lock(&state.flows);
            flows.retain(|_, flow| flow.until > Instant::now() && !flow.slot.is_ended());
            flows.get(&finish.flow_id).cloned().ok_or_else(gone)?
        };
        // The whole address the browser was sent to: a scheme, a host, and
        // the port of this sign-in.
        let whole = (finish.callback_url.starts_with("http://") || finish.callback_url.starts_with("https://"))
            && url_host_path(&finish.callback_url).is_some_and(|(host, _)| !host.is_empty());
        if !whole {
            return Err(EngineError::invalid(
                "the callback is the whole address that the browser was sent to",
            ));
        }
        if flow.port.is_some_and(|port| url_port(&finish.callback_url) != Some(port)) {
            return Err(EngineError::invalid("the callback is not the address of this sign-in"));
        }
        let target = self
            .inv_target(
                &flow.keys.agent,
                &flow.keys.account,
                &flow.keys.organization_id,
                &flow.keys.workspace_id,
            )
            .await?;
        self.inv_claude_finish_sign_in(&target, &state, &finish.flow_id, &flow, &finish.callback_url)
            .await
    }

    /// Ends the inventory sessions in `folder` (none: every one) at once,
    /// with their sign-ins (9.1): at the stop of the engine, and at the
    /// archive or move of a workspace (CONTRACTS-6.md 7.4).
    pub(crate) fn end_inventory_sessions(&self, folder: Option<&Path>) {
        let state = self.inv_state();
        state.sessions.end_where(|key| folder.is_none_or(|folder| key.folder == folder));
        lock(&state.flows).retain(|_, flow| !flow.slot.is_ended());
    }

    /// The owner's choices of 9.4 for one agent entry, for every account of
    /// it: each server name with `true` when it is off. The start of a chat
    /// applies them (Claude: `mcp_toggle` after `initialize`; Codex and
    /// OpenCode: their config).
    pub(crate) fn server_choices(&self, agent: &str) -> Result<Vec<(String, bool)>, EngineError> {
        self.store(|s| s.server_choices(agent))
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
        // Only an account of the organization; one with none of that kind
        // has the default account `a`, as a new chat takes it.
        let accounts = match accounts.is_empty() {
            true => vec!["a".to_string()],
            false => accounts,
        };
        let account = match asked {
            "" => accounts[0].clone(),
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
        let inventory = self.inv_fresh(target, state).await?;
        keep(state, &target.keys, &inventory);
        Ok(inventory)
    }

    async fn inv_fresh(&self, target: &Target, state: &Arc<Inventories>) -> Result<pb::AgentInventory, EngineError> {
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
        Ok(inventory)
    }

    /// The rows of 9.2 from what the agent's config gave: the choices of 9.4
    /// (`off`, and the status `off`), `in_bastion` and `copyable`.
    fn inv_finish_servers(&self, target: &Target, found: Vec<Found>) -> Result<Vec<pb::AgentServer>, EngineError> {
        let choices: HashMap<String, bool> = self.server_choices(&target.keys.agent)?.into_iter().collect();
        let bastion = self.store(|s| s.mcp_servers())?;
        Ok(found
            .into_iter()
            .map(|found| {
                let mut row = found.row;
                row.copyable = found
                    .config
                    .as_ref()
                    .is_some_and(|config| copy_of(&row.name, config, &row.status).is_some());
                row.off = !found.names.is_empty() && found.names.iter().all(|name| choices.get(name) == Some(&true));
                if row.off {
                    row.status = "off".to_string();
                }
                row.in_bastion = in_bastion(&row.name, &found.urls, &bastion);
                row
            })
            .collect())
    }

    /// `server_off` and `server_on` (9.3, 9.4): the choice for each of the
    /// agent's names of the row, and `tools_changed` for every organization.
    /// Nothing is sent to the inventory session: Claude would save it in its
    /// own settings of the home folder, the owner's terminal's.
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
        add_saved_names(target.kind, server, &mut names, self.server_choices(&target.keys.agent)?);
        if names.is_empty() {
            return Err(EngineError::not_found(format!("{} has no server {server}", target.entry.name)));
        }
        let now = now_ms();
        for name in &names {
            self.store(|s| s.set_server_choice(&target.keys.agent, name, off, now))?;
        }
        // For every account of the agent (9.4): a chat can move to another.
        tracing::info!(agent = %target.keys.agent, server, off, "a server of an agent was turned off or on in Bastion");
        // CONTRACTS-4.md 10.6 rule 2: the processes of that agent start
        // again at their next prompt.
        self.tools_changed("", "");
        self.inv_read(target, state).await
    }

    /// `give_to_every_agent` (9.3): a new server in Bastion's own list from
    /// the server's config, checked whole first (`copy_of`). It is made off,
    /// its values go into the secret store (by the engine itself, never out
    /// of it), then it is turned on; on any failure it is removed again.
    async fn inv_give(&self, target: &Target, state: &Arc<Inventories>, server: &str) -> Result<pb::McpServer, EngineError> {
        let (row, config) = match target.kind {
            Kind::Claude => self.inv_claude_config(target, state, server).await?,
            Kind::Codex => self.inv_codex_copy(target, server).await?,
            Kind::OpenCode => self.inv_opencode_copy(target, server).await?,
            Kind::Acp => return Err(EngineError::not_found(format!("{} has no server {server}", target.entry.name))),
        };
        let copy = copy_of(&row.name, &config, &row.status)
            .ok_or_else(|| failed(ErrorCode::FailedPrecondition, format!("Bastion cannot copy the server {server}.")))?;
        let made = self
            .upsert_mcp_server(pb::UpsertMcpServer {
                server: Some(copy.server.clone()),
            })
            .await?;
        let filled = async {
            for (slot, value) in &copy.secrets {
                let set = pb::SetMcpSecret {
                    server_id: made.server_id.clone(),
                    slot: slot.clone(),
                    value: value.expose().to_string(),
                    seen_target: String::new(),
                };
                self.set_mcp_secret(set).await?;
            }
            let on = pb::McpServer {
                enabled: true,
                ..copy.server.clone()
            };
            self.upsert_mcp_server(pb::UpsertMcpServer { server: Some(on) }).await
        };
        let made = match filled.await {
            Ok(made) => made,
            Err(error) => {
                // The value never goes to the log: the server and the cause only.
                tracing::error!(%error, server = %made.name, "a server given to every agent was not made whole: it is removed");
                if let Err(removed) = self.remove_mcp_server(&made.server_id).await {
                    tracing::error!(error = %removed, server = %made.name, "a server given to every agent and not made whole was not removed");
                }
                return Err(error);
            }
        };
        // `in_bastion` changed for every agent.
        lock(&state.kept).clear();
        tracing::info!(agent = %target.keys.agent, server = %made.name, "a server of an agent was given to every agent");
        Ok(self
            .mcp_server_snapshot()
            .into_iter()
            .find(|listed| listed.server_id == made.server_id)
            .unwrap_or(made))
    }

    /// The end of an inventory session that was idle for `INVENTORY_IDLE`
    /// (or longer while a sign-in held it) (9.1). The other ends (the stop
    /// of the engine, an archive or a move, a newer session) end it from
    /// outside: this watch then ends too.
    fn inv_watch(&self, state: &Arc<Inventories>, slot: &Arc<session::Slot>) {
        let (state, slot) = (state.clone(), slot.clone());
        tokio::spawn(async move {
            let mut ended = slot.ended();
            loop {
                let until = slot.idle_until(INVENTORY_IDLE);
                if until <= Instant::now() {
                    state.sessions.end(&slot);
                    return;
                }
                tokio::select! {
                    _ = tokio::time::sleep_until(until.into()) => {}
                    _ = ended.wait_for(|ended| *ended) => return,
                }
            }
        });
    }
}

// The latest home listing belongs to its receiving device. Retire its
// receipt under the same lock that replaces or clears the shared inventory.
#[derive(Default)]
struct Listings {
    rows: HashMap<Keys, (Instant, pb::AgentInventory)>,
    home: HashMap<String, Receipt>,
}

struct Receipt {
    keys: Keys,
    listed: Instant,
    generation: String,
}

impl Listings {
    fn cached(&mut self, keys: &Keys, device: &str) -> Option<pb::AgentInventory> {
        let (listed, inventory) = self.rows.get(keys)?;
        if listed.elapsed() >= INVENTORY_FRESH {
            return None;
        }
        let inventory = inventory.clone();
        self.returned(keys, *listed, device);
        Some(inventory)
    }

    fn replace(&mut self, keys: &Keys, inventory: &pb::AgentInventory, device: Option<&str>) {
        let listed = Instant::now();
        self.rows.retain(|_, (read, _)| read.elapsed() < INVENTORY_FRESH);
        self.home
            .retain(|_, receipt| receipt.keys != *keys && receipt.listed.elapsed() < INVENTORY_FRESH);
        self.rows.insert(keys.clone(), (listed, inventory.clone()));
        if let Some(device) = device {
            self.returned(keys, listed, device);
        }
    }

    fn returned(&mut self, keys: &Keys, listed: Instant, device: &str) {
        if !keys.workspace_id.is_empty() || device.is_empty() {
            return;
        }
        reserve_device(&mut self.home, device, |receipt| receipt.listed);
        self.home.insert(
            device.to_owned(),
            Receipt {
                keys: keys.clone(),
                listed,
                generation: new_id(),
            },
        );
    }

    fn clear(&mut self) {
        self.rows.clear();
        self.home.clear();
    }
}

fn reserve_device<T>(records: &mut HashMap<String, T>, device: &str, listed: fn(&T) -> Instant) {
    records.retain(|key, record| key != device && listed(record).elapsed() < INVENTORY_FRESH);
    if records.len() >= DEVICES_MAX
        && let Some((oldest, _)) = records.iter().min_by_key(|(_, record)| listed(record))
    {
        let oldest = oldest.clone();
        records.remove(&oldest);
    }
}

/// A list returned by an agent action can replace the cache, but only
/// list_agent_inventory authorizes a checked copy.
fn keep(state: &Inventories, keys: &Keys, inventory: &pb::AgentInventory) {
    lock(&state.kept).replace(keys, inventory, None);
}

/// The port of a URL: its own, else that of its scheme.
fn url_port(url: &str) -> Option<u16> {
    let (host, _) = url_host_path(url)?;
    let after = match host.rfind(']') {
        Some(end) => &host[end + 1..],
        None => &host[host.find(':').unwrap_or(host.len())..],
    };
    match after.strip_prefix(':') {
        Some(port) => port.parse().ok(),
        None if url.starts_with("https://") => Some(443),
        None if url.starts_with("http://") => Some(80),
        None => None,
    }
}

/// The name of a row of 9.2 for an agent's own name: a server that a plugin
/// ships (`plugin:<plugin>:<server>`) is the row `<server>`, so a server of
/// six plugins is one row.
fn row_name(name: &str) -> &str {
    bastion_agent::claude::inventory::plugin_server(name).map_or(name, |(_, server)| server)
}

/// A server removed from the config can still be switched. Only Claude
/// groups plugin names. The same spelling is a literal name in other agents.
fn add_saved_names(kind: Kind, server: &str, names: &mut Vec<String>, choices: Vec<(String, bool)>) {
    for (name, _) in choices {
        let row = if kind == Kind::Claude { row_name(&name) } else { name.as_str() };
        if row == server && !names.contains(&name) {
            names.push(name);
        }
    }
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
    let fits = copy.chars().count() <= MCP_SERVER_NAME_MAX && copy.starts_with(|c: char| c.is_ascii_lowercase()) && copy != "bastion";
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

/// A value that `set_mcp_secret` takes (CONTRACTS-4.md 7.2): not empty, at
/// most `SECRET_MAX_BYTES`, no NUL.
fn secret_ok(value: &str) -> bool {
    !value.is_empty() && value.len() <= SECRET_MAX_BYTES && !value.contains('\0')
}

/// The host of a URL is this machine.
fn local_host(url: &str) -> bool {
    url_host_path(url).is_some_and(|(host, _)| {
        let host = match host.rfind(']') {
            Some(end) => &host[..=end],
            None => host.split(':').next().unwrap_or_default(),
        };
        matches!(host, "127.0.0.1" | "localhost" | "[::1]")
    })
}

/// The copy of a server for "Give to every agent" (9.3), checked whole
/// before anything is written: `stdio` keeps `command` and `args`, and each
/// `env` name is a slot `env:<NAME>`; `http` keeps `url`, and an
/// `Authorization` header is `auth` `HEADER`; with none, a server on this
/// machine that does not ask to sign in has no login, and any other signs
/// in with OAuth in Bastion (the agent's token stays the agent's). The
/// entry passes `upsert_mcp_server`'s own checks (`check_server`) and each
/// value is one `set_mcp_secret` takes. Nothing is dropped: another header,
/// `sse` (Bastion speaks Streamable HTTP only) or another transport cannot
/// be copied. `None`: not copyable.
fn copy_of(name: &str, config: &ServerConfig, status: &str) -> Option<Copy> {
    let base = pb::McpServer {
        server_id: new_id(),
        name: copy_name(name)?,
        enabled: false,
        ..Default::default()
    };
    let (server, secrets) = match config {
        ServerConfig::Stdio { command, args, env } => {
            let mut argv = vec![command.clone()];
            argv.extend(args.iter().cloned());
            let server = pb::McpServer {
                transport: pb::McpTransport::Stdio as i32,
                command: argv,
                env_names: env.iter().map(|(name, _)| name.clone()).collect(),
                auth: pb::McpAuth::None as i32,
                ..base
            };
            let secrets: Vec<(String, Secret)> = env
                .iter()
                .map(|(name, value)| (format!("env:{name}"), Secret::new(value.clone())))
                .collect();
            (server, secrets)
        }
        ServerConfig::Http { sse: true, .. } | ServerConfig::Other => return None,
        ServerConfig::Http { url, headers, sse: false } => {
            if headers.len() > 1 || headers.iter().any(|(name, _)| !name.eq_ignore_ascii_case("authorization")) {
                return None;
            }
            let (auth, header_name, secrets) = match headers.first() {
                Some((name, value)) => (
                    pb::McpAuth::Header,
                    name.clone(),
                    vec![("header".to_string(), Secret::new(value.clone()))],
                ),
                None if local_host(url) && status != "needs_auth" => (pb::McpAuth::None, String::new(), Vec::new()),
                None => (pb::McpAuth::Oauth, String::new(), Vec::new()),
            };
            let server = pb::McpServer {
                transport: pb::McpTransport::Http as i32,
                url: url.clone(),
                auth: auth as i32,
                header_name,
                ..base
            };
            (server, secrets)
        }
    };
    let whole = check_server(&server).is_ok() && secrets.iter().all(|(_, value)| secret_ok(value.expose()));
    whole.then_some(Copy { server, secrets })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn e4505_literal_names_do_not_switch_with_their_suffix() -> bastion_store::Result<()> {
        let store = bastion_store::Store::open_in_memory(1_000)?;
        let literal = "plugin:sales:gmail";
        store.set_server_choice("claude", "gmail", false, 2_000)?;
        for (kind, agent) in [(Kind::Codex, "codex"), (Kind::OpenCode, "opencode")] {
            store.set_server_choice(agent, literal, true, 2_000)?;
            let mut names = Vec::new();
            add_saved_names(kind, "gmail", &mut names, store.server_choices(agent)?);
            assert!(names.is_empty());
            names.push("gmail".to_owned());
            add_saved_names(kind, "gmail", &mut names, store.server_choices(agent)?);
            assert_eq!(names, ["gmail"]);

            store.set_server_choice(agent, "gmail", false, 3_000)?;
            let mut removed = Vec::new();
            add_saved_names(kind, literal, &mut removed, store.server_choices(agent)?);
            assert_eq!(removed, [literal]);
            add_saved_names(kind, "gmail", &mut names, store.server_choices(agent)?);
            assert_eq!(names, ["gmail"]);
        }
        Ok(())
    }

    #[test]
    fn e4505_claude_includes_removed_plugin_members_only_once() {
        let mut names = vec!["plugin:sales:gmail".to_owned()];
        let choices = vec![
            ("plugin:sales:gmail".to_owned(), false),
            ("plugin:other:gmail".to_owned(), true),
            ("plugin:other:calendar".to_owned(), true),
        ];
        add_saved_names(Kind::Claude, "gmail", &mut names, choices);
        assert_eq!(names, ["plugin:sales:gmail", "plugin:other:gmail"]);
    }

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
        assert_eq!(copy_name("bastion"), None);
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

    fn copied(config: ServerConfig) -> Option<Copy> {
        copy_of("x-y", &config, "connected")
    }

    fn http(url: &str, headers: &[(&str, &str)], sse: bool) -> ServerConfig {
        ServerConfig::Http {
            url: url.to_string(),
            headers: headers.iter().map(|(name, value)| (name.to_string(), value.to_string())).collect(),
            sse,
        }
    }

    fn stdio(env: &[(&str, &str)]) -> ServerConfig {
        ServerConfig::Stdio {
            command: "npx".to_string(),
            args: vec!["-y".to_string(), "x".to_string()],
            env: env.iter().map(|(name, value)| (name.to_string(), value.to_string())).collect(),
        }
    }

    #[test]
    fn e1202_a_copy_keeps_values_in_slots_only() {
        let copy = copied(stdio(&[("API_KEY", "v1")])).expect("stdio");
        assert_eq!(copy.server.command, ["npx", "-y", "x"]);
        assert_eq!(copy.server.env_names, ["API_KEY"]);
        assert_eq!(copy.server.transport, pb::McpTransport::Stdio as i32);
        assert!(!copy.server.enabled, "made off, turned on once its values are in");
        assert_eq!(copy.secrets.len(), 1);
        assert_eq!((copy.secrets[0].0.as_str(), copy.secrets[0].1.expose()), ("env:API_KEY", "v1"));
        let copy = copied(http("https://h.example/mcp", &[("authorization", "Bearer t")], false)).expect("http");
        assert_eq!(
            (copy.server.auth, copy.server.header_name.as_str()),
            (pb::McpAuth::Header as i32, "authorization")
        );
        assert_eq!((copy.secrets[0].0.as_str(), copy.secrets[0].1.expose()), ("header", "Bearer t"));
        let copy = copied(http("https://mcp.notion.com/mcp", &[], false)).expect("oauth");
        assert_eq!((copy.server.auth, copy.secrets.len()), (pb::McpAuth::Oauth as i32, 0));
        let copy = copied(http("http://127.0.0.1:53076", &[], false)).expect("local");
        assert_eq!(copy.server.auth, pb::McpAuth::None as i32);
        let copy = copy_of("x", &http("http://[::1]:5/mcp", &[], false), "needs_auth").expect("local, sign-in");
        assert_eq!(copy.server.auth, pb::McpAuth::Oauth as i32);
    }

    #[test]
    fn e1202_a_server_that_cannot_be_copied_whole_is_not_copyable() {
        assert!(copied(ServerConfig::Other).is_none());
        // Nothing is dropped: another header, or the old SSE transport.
        assert!(copied(http("https://h.example/mcp", &[("X-Api-Key", "k")], false)).is_none());
        assert!(copied(http("https://h.example/mcp", &[("Authorization", "a"), ("X-Other", "o")], false)).is_none());
        assert!(copied(http("https://h.example/sse", &[], true)).is_none());
        // What `upsert_mcp_server` refuses: plain http to another machine,
        // an environment name of another form.
        assert!(copied(http("http://h.example/mcp", &[], false)).is_none());
        assert!(copied(stdio(&[("api_key", "v")])).is_none());
        // A value that `set_mcp_secret` refuses.
        assert!(copied(stdio(&[("K", "")])).is_none());
        assert!(copied(stdio(&[("K", "a\0b")])).is_none());
        assert!(copied(stdio(&[("K", &"v".repeat(SECRET_MAX_BYTES + 1))])).is_none());
        assert!(copied(http("https://h.example/mcp", &[("Authorization", "")], false)).is_none());
        assert!(copy_of("1password", &stdio(&[]), "connected").is_none());
    }

    #[test]
    fn e1202_the_port_of_a_callback() {
        assert_eq!(url_port("http://127.0.0.1:52123/callback?code=x"), Some(52123));
        assert_eq!(url_port("http://localhost/callback"), Some(80));
        assert_eq!(url_port("https://h.example/x"), Some(443));
        assert_eq!(url_port("http://[::1]:9/cb"), Some(9));
        assert_eq!(url_port("no address"), None);
    }
}
