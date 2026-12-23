//! A checked copy never borrows the agent's login. The host alone sees the
//! address, and re-reads it at confirmation rather than saving it in a ticket.
use std::collections::HashMap;
use std::sync::Arc;
use std::time::Instant;

use bastion_agent::claude::inventory::McpStatusRow;
use bastion_core::EngineError;
use bastion_core::limits::{INVENTORY_FRESH, MCP_URL_MAX_BYTES};
use bastion_protocol::ids::{is_valid_id, new_id};
use bastion_protocol::pb::{self, CheckAgentServerCopy as Request, ErrorCode};
use bastion_store::{McpServerRow, Store};
use prost::Message;
use rustls::pki_types::DnsName;
use serde_json::Value;
use sha2::{Digest, Sha256};

use super::{Found, Inventories, Keys, Kind, ServerConfig, Target, claude, copy_name, copy_of, in_bastion, lock, others, row_name};
use crate::engine::Engine;

#[derive(Clone)]
pub(super) struct Ticket {
    revision: String,
    listed: Instant,
    checked: Option<Checked>,
}

#[derive(Clone)]
struct Checked {
    generation: String,
    source: [u8; 32],
    destination: [u8; 32],
}

fn changed() -> EngineError {
    EngineError::new(ErrorCode::FailedPrecondition, "Check the agent's servers again before copying.")
}

// Provider and store failures can include a path, command or account.
fn public_failure(error: EngineError) -> EngineError {
    let message = match error.code {
        ErrorCode::AlreadyExists => "A matching server is already in the hub.",
        ErrorCode::InvalidArgument => "Choose a supported HTTP server.",
        ErrorCode::LimitExceeded => "The hub cannot take another server.",
        ErrorCode::NotFound | ErrorCode::FailedPrecondition => return changed(),
        ErrorCode::ToolFailed => "The agent could not report its current servers.",
        _ => "Bastion could not verify this copy. Check the hub before trying again.",
    };
    EngineError::new(error.code, message)
}

fn public_dns(host: &str) -> bool {
    host.contains('.')
        && host
            .bytes()
            .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == b'.' || c == b'-')
        && DnsName::try_from(host).is_ok()
        && !host.ends_with('.')
        && host != "home.arpa"
        && !host.ends_with(".home.arpa")
        && host
            .rsplit('.')
            .next()
            .is_some_and(|suffix| suffix.starts_with(|c: char| c.is_ascii_alphabetic()))
        && !matches!(
            host.rsplit('.').next(),
            Some("localhost" | "local" | "internal" | "lan" | "home" | "corp")
        )
}

fn eligible(request: &Request) -> bool {
    is_valid_id(&request.organization_id)
        && request.organization_created_ms != 0
        && matches!(request.agent.as_str(), "claude" | "codex" | "opencode")
        && !request.account.is_empty()
        && !request.account.contains(char::is_whitespace)
        && !request.account.contains(char::is_control)
        && request.name.chars().count() <= super::MCP_SERVER_NAME_MAX
        && copy_name(&request.name).is_some()
        && request.name.trim() == request.name
        && !request.name.contains(char::is_control)
        && !request.name.contains(['/', '\\', '?', '#', '@'])
        && matches!(request.status.as_str(), "connected" | "configured")
        && request.url_host.len() <= MCP_URL_MAX_BYTES
        && public_dns(&request.url_host)
}

fn claim(pending: &mut HashMap<String, Ticket>, device: &str, revision: &str) -> Result<Ticket, EngineError> {
    pending.retain(|_, ticket| ticket.listed.elapsed() < INVENTORY_FRESH);
    if revision.is_empty() {
        // Reserve the device before the first await. Only this generation may
        // install a reviewed result when the inventory read finishes.
        let ticket = Ticket {
            revision: new_id(),
            listed: Instant::now(),
            checked: None,
        };
        super::reserve_device(pending, device, |prior| prior.listed);
        pending.insert(device.to_owned(), ticket.clone());
        return Ok(ticket);
    }
    if pending
        .get(device)
        .is_none_or(|ticket| ticket.revision != revision || ticket.checked.is_none())
    {
        return Err(changed());
    }
    // No await between matching and taking. A refusal also uses the ticket up.
    pending.remove(device).ok_or_else(changed)
}

fn finish(
    pending: &mut HashMap<String, Ticket>,
    device: &str,
    revision: &str,
    listed: Instant,
    checked: Checked,
) -> Result<(), EngineError> {
    let current = pending.get_mut(device).ok_or_else(changed)?;
    if current.revision != revision
        || current.checked.is_some()
        || current.listed.elapsed() >= INVENTORY_FRESH
        || listed.elapsed() >= INVENTORY_FRESH
    {
        return Err(changed());
    }
    current.listed = listed;
    current.checked = Some(checked);
    Ok(())
}

fn visible(state: &Inventories, device: &str, keys: &Keys, request: &Request) -> Result<(String, Instant, pb::AgentServer), EngineError> {
    let kept = lock(&state.kept);
    let (listed, inventory) = kept.rows.get(keys).ok_or_else(changed)?;
    let receipt = kept
        .home
        .get(device)
        .filter(|receipt| receipt.keys == *keys && receipt.listed == *listed)
        .ok_or_else(changed)?;
    if listed.elapsed() >= INVENTORY_FRESH || !inventory.error.is_empty() {
        return Err(changed());
    }
    let mut rows = inventory.servers.iter().filter(|r| r.name.eq_ignore_ascii_case(&request.name));
    let row = rows.next().ok_or_else(changed)?;
    if rows.next().is_some()
        || row.name != request.name
        || row.status != request.status
        || row.url_host != request.url_host
        || row.transport != "http"
        || !row.copyable
        || row.off
        || row.in_bastion
        || !row.error_code.is_empty()
        || !row.plugins.is_empty()
    {
        return Err(changed());
    }
    Ok((receipt.generation.clone(), *listed, row.clone()))
}

fn account_matches(owner: &pb::Organization, request: &Request) -> bool {
    let acp = request.agent == "opencode";
    let kind = if acp { "acp" } else { &request.agent };
    let mut accounts = owner.accounts.iter().filter(|item| item.agent == kind).peekable();
    if acp && accounts.peek().is_none() {
        return request.account == "a";
    }
    let mut selected = accounts.filter(|item| acp || item.name.eq_ignore_ascii_case(&request.account));
    let Some(item) = selected.next() else { return false };
    selected.next().is_none()
        && item.name == request.account
        && (!acp || item.name == "a")
        && is_valid_id(&item.account_id)
        && owner.accounts.iter().filter(|row| row.account_id == item.account_id).count() == 1
}

fn source(store: &Store, request: &Request, entry: &pb::Agent) -> Result<[u8; 32], EngineError> {
    let owners = store.organizations()?;
    let [owner] = owners.as_slice() else { return Err(changed()) };
    if owner.organization_id != request.organization_id
        || owner.created_ms != request.organization_created_ms
        || !account_matches(owner, request)
        || store.agent(&request.agent)?.as_ref() != Some(entry)
        || store.server_choices(&request.agent)?.iter().any(|(key, off)| {
            *off && if request.agent == "claude" {
                row_name(key) == request.name
            } else {
                key == &request.name
            }
        })
    {
        return Err(changed());
    }
    let mut digest = Sha256::new();
    digest.update(request.encode_length_delimited_to_vec());
    digest.update(owner.encode_length_delimited_to_vec());
    digest.update(entry.encode_length_delimited_to_vec());
    Ok(digest.finalize().into())
}

// A parsed inventory row omits some fields, such as a disabled flag or an
// environment-sourced header. Permit only known credential-free HTTP shapes.
fn plain_http(kind: Kind, value: &Value) -> bool {
    let Some(config) = value.as_object() else { return false };
    config.get("url").is_some_and(Value::is_string)
        && config.iter().all(|(key, field)| match key.as_str() {
            "url" => true,
            "type" => matches!(
                (kind, field.as_str()),
                (Kind::OpenCode, Some("remote")) | (Kind::Claude, Some("http"))
            ),
            "enabled" => field.as_bool() == Some(true),
            "headers" | "http_headers" => field.as_object().is_some_and(serde_json::Map::is_empty),
            _ => false,
        })
}

fn checked_server(found: Found, row: &pb::AgentServer) -> Result<pb::McpServer, EngineError> {
    let Found {
        row: mut current,
        names,
        config,
        ..
    } = found;
    if !matches!(names.as_slice(), [name] if name == &row.name) {
        return Err(changed());
    }
    let config = config.ok_or_else(changed)?;
    let ServerConfig::Http { url, headers, sse: false } = &config else {
        return Err(changed());
    };
    let Some(after) = url.strip_prefix("https://") else {
        return Err(changed());
    };
    let (authority, path) = after.split_once('/').unwrap_or((after, ""));
    // Hosts broadcast the URL when a server is added. Only public, literal
    // paths can be published, even if a different spelling would resolve.
    if !headers.is_empty() || !authority.eq_ignore_ascii_case(&row.url_host) || !matches!(path, "" | "mcp" | "mcp/") {
        return Err(changed());
    }
    let copy = copy_of(&current.name, &config, &current.status).ok_or_else(changed)?;
    current.copyable = true;
    if &current != row || !copy.secrets.is_empty() || copy.server.auth() != pb::McpAuth::Oauth {
        return Err(changed());
    }
    let mut server = copy.server;
    server.enabled = true;
    Ok(server)
}

fn available(all: &[McpServerRow], server: &pb::McpServer) -> Result<(), EngineError> {
    let endpoint = super::url_host_path(&server.url).ok_or_else(changed)?;
    let mut urls = vec![endpoint];
    if let Some(port) = super::url_port(&server.url) {
        let (host, path) = &urls[0];
        urls.push((format!("{host}:{port}"), path.clone()));
    }
    if all.iter().any(|existing| existing.server_id == server.server_id) || in_bastion(&server.name, &urls, all) {
        return Err(EngineError::new(ErrorCode::AlreadyExists, "The hub already has that server."));
    }
    Ok(())
}

fn destination(server: &pb::McpServer) -> [u8; 32] {
    let mut canonical = server.clone();
    canonical.server_id.clear();
    Sha256::digest(canonical.encode_to_vec()).into()
}

fn accepted(server: &pb::McpServer, made: &pb::McpServer) -> bool {
    made.server_id == server.server_id
        && made.name == server.name
        && made.enabled
        && made.url == server.url
        && made.auth == server.auth
        && made.transport == server.transport
        && made.header_name.is_empty()
        && made.command.is_empty()
        && made.env_names.is_empty()
        && made.secrets_set.is_empty()
}

fn claude_home(rows: &[McpStatusRow], raw: &Value, name: &str) -> Result<Found, EngineError> {
    let mut matching = rows.iter().filter(|item| row_name(&item.name).eq_ignore_ascii_case(name));
    let item = matching.next().ok_or_else(changed)?;
    if matching.next().is_some() || item.name != name || item.source != "user" || item.scope != "user" {
        return Err(changed());
    }
    let entries = raw["mcpServers"].as_array().ok_or_else(changed)?;
    let entry = entries.iter().find(|item| item["name"] == name).ok_or_else(changed)?;
    if !plain_http(Kind::Claude, &entry["config"]) {
        return Err(changed());
    }
    claude::claude_found(std::slice::from_ref(item), raw, &[]).pop().ok_or_else(changed)
}

impl Engine {
    async fn copy_source_now(&self, state: &Arc<Inventories>, target: &Target, name: &str) -> Result<Found, EngineError> {
        match target.kind {
            Kind::Claude => {
                let (_slot, mut live) = self.inv_claude_session(target, state).await?;
                let (rows, raw) = self.inv_claude_statuses(&mut live, |_| true).await?;
                claude_home(&rows, &raw, name)
            }
            Kind::Codex | Kind::OpenCode => {
                let entries = if target.kind == Kind::Codex {
                    self.inv_codex_servers(target).await
                } else {
                    self.inv_opencode_servers(target).await
                }
                .map_err(|_| EngineError::new(ErrorCode::ToolFailed, "The agent's configuration could not be read."))?;
                let entry = entries.get(name).ok_or_else(changed)?;
                if entries.keys().filter(|key| key.eq_ignore_ascii_case(name)).count() != 1 || !plain_http(target.kind, entry) {
                    return Err(changed());
                }
                let config = if target.kind == Kind::Codex {
                    others::codex_config(entry)
                } else {
                    others::opencode_config(entry)
                };
                Ok(others::found(name, &target.keys.agent, &config))
            }
            Kind::Acp => Err(changed()),
        }
    }

    pub(crate) async fn check_agent_server_copy(&self, request: Request, device: &str) -> Result<pb::AgentServerCopy, EngineError> {
        self.review_or_copy(request, device).await.map_err(public_failure)
    }

    async fn review_or_copy(&self, mut request: Request, device: &str) -> Result<pb::AgentServerCopy, EngineError> {
        if device.is_empty() {
            return Err(EngineError::invalid("The server is not eligible."));
        }
        let state = self.inv_state();
        let expected = std::mem::take(&mut request.expected_revision);
        let ticket = claim(&mut lock(&state.reviews), device, &expected)?;
        if !eligible(&request) {
            return Err(EngineError::invalid("The server is not eligible."));
        }
        let target = self
            .inv_target(&request.agent, &request.account, &request.organization_id, "")
            .await?;
        if !target.entry.built_in
            || target.entry.model_provider.is_some()
            || !bastion_store::agents::BUILT_IN
                .iter()
                .any(|(id, kind, flavor, _, _)| *id == request.agent && *kind == target.entry.kind() && *flavor == target.entry.flavor)
        {
            return Err(changed());
        }
        let (generation, listed, row) = visible(&state, device, &target.keys, &request)?;
        let input = request.clone();
        let entry = target.entry.clone();
        let identity = self
            .store_blocking(move |engine| engine.store(|store| Ok(source(store, &input, &entry)))?)
            .await?;
        if ticket
            .checked
            .as_ref()
            .is_some_and(|prior| ticket.listed != listed || prior.generation != generation || prior.source != identity)
        {
            return Err(changed());
        }

        let found = self.copy_source_now(&state, &target, &request.name).await?;
        let server = checked_server(found, &row)?;
        let fingerprint = destination(&server);
        let snapshot = state.clone();
        let viewer = device.to_owned();
        let receipt = generation.clone();
        let input = request.clone();
        let intended = server.clone();
        let verify = move |store: &Store, all: &[McpServerRow]| {
            if source(store, &input, &target.entry)? != identity || visible(&snapshot, &viewer, &target.keys, &input)?.0 != receipt {
                return Err(changed());
            }
            available(all, &intended)
        };
        let server_id = if let Some(prior) = ticket.checked {
            if prior.destination != fingerprint {
                return Err(changed());
            }
            // The existing trust lock serializes confirmations. Even if publishing
            // fails after insertion, no older inventory can authorize a retry.
            let result = self
                .upsert_mcp_server_checked(
                    pb::UpsertMcpServer {
                        server: Some(server.clone()),
                    },
                    verify,
                )
                .await;
            lock(&state.kept).clear();
            let made = result?;
            if !accepted(&server, &made) {
                return Err(changed());
            }
            request.expected_revision = ticket.revision.clone();
            made.server_id
        } else {
            self.store_blocking(move |engine| engine.store(|store| Ok(verify(store, &store.mcp_servers()?)))?)
                .await?;
            finish(
                &mut lock(&state.reviews),
                device,
                &ticket.revision,
                listed,
                Checked {
                    generation,
                    source: identity,
                    destination: fingerprint,
                },
            )?;
            String::new()
        };
        Ok(pb::AgentServerCopy {
            target: Some(request),
            revision: ticket.revision,
            hub_name: server.name,
            server_id,
        })
    }
}

#[cfg(test)]
mod tests {
    use serde_json::json;

    use super::*;

    fn request() -> Request {
        Request {
            organization_id: new_id(),
            organization_created_ms: 1,
            agent: "codex".into(),
            account: "a".into(),
            name: "Route".into(),
            url_host: "board.example.com".into(),
            status: "configured".into(),
            ..Default::default()
        }
    }

    fn found(url: &str) -> Found {
        others::found("Route", "codex", &others::codex_config(&json!({"url":url})))
    }

    #[test]
    fn e4643_only_unambiguous_external_names_and_plain_http_settings_are_eligible() {
        assert!(eligible(&request()));
        for name in [
            "host",
            "local.host.local",
            "a.b.internal",
            "dev.home.arpa",
            "a.lan",
            "app.localhost",
            "0x7f.0x1",
            "10.0.0.1",
            "app.10",
            "[::1]",
            "127.1",
            "app.example.com:123",
            "app.example.com.",
            "a..example.com",
            "mistake-.example.com",
            "_service.example.com",
            "localhost",
        ] {
            assert!(!public_dns(name), "{name}");
        }
        let config = json!({"url":"https://board.example.com", "enabled":true});
        assert!(plain_http(Kind::Codex, &config));
        for (key, value) in [
            ("enabled", json!(false)),
            ("command", json!(["unused"])),
            ("http_headers", json!({"Accept":true})),
            ("env_http_headers", json!({})),
            ("env", json!({})),
            ("environment", json!({})),
            ("type", json!("proxy")),
        ] {
            let mut modified = config.clone();
            modified[key] = value;
            assert!(!plain_http(Kind::Codex, &modified));
        }
    }

    #[test]
    fn e4643_only_an_exact_account_or_unambiguous_acp_default_may_be_reviewed() {
        let mut owner = pb::Organization::default();
        let mut input = request();
        assert!(!account_matches(&owner, &input));
        owner.accounts.push(pb::AgentAccount {
            account_id: new_id(),
            agent: input.agent.clone(),
            name: input.account.clone(),
        });
        assert!(account_matches(&owner, &input));
        owner.accounts.push(pb::AgentAccount {
            account_id: new_id(),
            agent: input.agent.clone(),
            name: "A".into(),
        });
        assert!(!account_matches(&owner, &input));
        input.agent = "opencode".into();
        assert!(account_matches(&owner, &input));
        owner.accounts.push(pb::AgentAccount {
            account_id: new_id(),
            agent: "acp".into(),
            name: "different".into(),
        });
        assert!(!account_matches(&owner, &input));
    }

    #[test]
    fn e4643_claude_requires_both_home_markers_before_merging_rows() -> Result<(), EngineError> {
        let row = json!({"name":"Route","status":"connected","transport":"http","source":"user","scope":"user",
                         "config":{"type":"http","url":"https://board.example.com/mcp"}});
        let read = |entries: Value| {
            let raw = json!({"mcpServers": entries});
            let rows = bastion_agent::claude::inventory::parse_mcp_status(&raw).ok_or_else(changed)?;
            claude_home(&rows, &raw, "Route")
        };
        read(json!([row]))?;
        for field in ["source", "scope"] {
            for origin in ["project", "local", "plugin", ""] {
                let mut mixed = row.clone();
                mixed[field] = json!(origin);
                assert!(read(json!([mixed])).is_err());
            }
        }
        let mut duplicate = row.clone();
        duplicate["name"] = json!("plugin:a:Route");
        assert!(read(json!([row, duplicate])).is_err());
        Ok(())
    }

    #[test]
    fn e4643_latest_home_listing_is_per_device_and_cache_hits_do_not_renew_its_age() -> Result<(), EngineError> {
        let state = Inventories::default();
        let input = request();
        let keys = Keys {
            agent: input.agent.clone(),
            account: input.account.clone(),
            organization_id: input.organization_id.clone(),
            workspace_id: String::new(),
        };
        let mut server = found("https://board.example.com/mcp").row;
        server.copyable = true;
        let inventory = pb::AgentInventory {
            servers: vec![server],
            ..Default::default()
        };
        let receipt = |device: &str| visible(&state, device, &keys, &input);
        lock(&state.kept).replace(&keys, &inventory, Some("first"));
        let (first, listed, _) = receipt("first")?;
        assert!(receipt("second").is_err());
        assert!(lock(&state.kept).cached(&keys, "second").is_some());
        let (second, cached, _) = receipt("second")?;
        assert_eq!(listed, cached);
        assert_ne!(first, second);
        assert_eq!(receipt("first")?.0, first);

        let mut elsewhere = keys.clone();
        elsewhere.workspace_id = new_id();
        lock(&state.kept).replace(&elsewhere, &inventory, Some("first"));
        assert_eq!(receipt("first")?.0, first);
        elsewhere.workspace_id.clear();
        elsewhere.account = "other".into();
        lock(&state.kept).replace(&elsewhere, &inventory, Some("first"));
        assert!(receipt("first").is_err());
        assert_eq!(receipt("second")?.0, second);
        assert!(lock(&state.kept).cached(&keys, "first").is_some());
        assert_ne!(receipt("first")?.0, first);

        lock(&state.kept).replace(&keys, &inventory, Some("second"));
        assert!(receipt("first").is_err());
        assert_ne!(receipt("second")?.0, second);
        super::super::keep(&state, &keys, &inventory);
        assert!(receipt("second").is_err());
        for _ in 0..=super::super::DEVICES_MAX {
            assert!(lock(&state.kept).cached(&keys, &new_id()).is_some());
        }
        assert_eq!(lock(&state.kept).home.len(), super::super::DEVICES_MAX);
        lock(&state.kept).rows.get_mut(&keys).ok_or_else(changed)?.0 = Instant::now() - INVENTORY_FRESH;
        assert!(lock(&state.kept).cached(&keys, "third").is_none());
        assert!(receipt("third").is_err());
        Ok(())
    }

    fn checked() -> Checked {
        Checked {
            generation: new_id(),
            source: Default::default(),
            destination: Default::default(),
        }
    }

    #[test]
    fn e4643_only_the_current_device_review_can_be_consumed_once() -> Result<(), EngineError> {
        let mut pending = HashMap::new();
        let listed = Instant::now();
        let previous = claim(&mut pending, "one", "")?.revision;
        finish(&mut pending, "one", &previous, listed, checked())?;
        let current = claim(&mut pending, "one", "")?.revision;
        assert!(claim(&mut pending, "one", &previous).is_err());
        assert!(claim(&mut pending, "one", &current).is_err());
        finish(&mut pending, "one", &current, listed, checked())?;
        assert!(claim(&mut pending, "two", &current).is_err());
        assert!(claim(&mut pending, "one", &current)?.checked.is_some());
        assert!(claim(&mut pending, "one", &current).is_err());
        let expired = claim(&mut pending, "one", "")?.revision;
        let stale = Instant::now() - INVENTORY_FRESH;
        assert!(finish(&mut pending, "one", &expired, stale, checked()).is_err());
        pending.get_mut("one").ok_or_else(changed)?.listed = stale;
        assert!(finish(&mut pending, "one", &expired, listed, checked()).is_err());
        assert!(claim(&mut pending, "one", &expired).is_err());
        assert!(pending.is_empty());
        Ok(())
    }

    #[test]
    fn e4643_slow_review_cannot_displace_a_newer_one_or_restore_a_claimed_ticket() -> Result<(), EngineError> {
        let mut pending = HashMap::new();
        let listed = Instant::now();
        let slow = claim(&mut pending, "one", "")?.revision;
        let other = claim(&mut pending, "two", "")?.revision;
        let fast = claim(&mut pending, "one", "")?.revision;
        finish(&mut pending, "one", &fast, listed, checked())?;
        assert!(finish(&mut pending, "one", &slow, listed, checked()).is_err());
        assert!(claim(&mut pending, "one", &slow).is_err());
        assert!(claim(&mut pending, "one", &fast)?.checked.is_some());
        assert!(finish(&mut pending, "one", &slow, listed, checked()).is_err());
        finish(&mut pending, "two", &other, listed, checked())?;
        assert!(claim(&mut pending, "two", &other)?.checked.is_some());
        assert!(pending.is_empty());
        Ok(())
    }

    #[test]
    fn e4643_only_literal_public_mcp_endpoints_may_reach_the_hub() -> Result<(), EngineError> {
        let origin = "https://board.example.com";
        let mut row = found(origin).row;
        row.copyable = true;
        for suffix in ["", "/", "/mcp", "/mcp/"] {
            let endpoint = format!("{origin}{suffix}");
            assert_eq!(checked_server(found(&endpoint), &row)?.url, endpoint);
        }
        for suffix in [
            "/private",
            "/mcp/extra",
            "/%6dcp",
            "/mcp%2F",
            "//mcp",
            "/mcp//",
            "/./mcp",
            "/ignored/../mcp",
            "/MCP",
            "/{value}",
            "/$path",
            "?query",
            "/mcp?",
            "#fragment",
            "/two parts",
        ] {
            assert!(checked_server(found(&format!("{origin}{suffix}")), &row).is_err());
        }
        Ok(())
    }

    #[test]
    fn e4643_the_fingerprint_includes_the_hidden_path_but_excludes_the_new_id() -> Result<(), EngineError> {
        let url = "https://board.example.com/mcp";
        let mut row = found(url).row;
        row.copyable = true;
        let first = checked_server(found(url), &row)?;
        let again = checked_server(found(url), &row)?;
        let changed = checked_server(found("https://board.example.com/"), &row)?;
        assert_ne!(first.server_id, again.server_id);
        assert_eq!(destination(&first), destination(&again));
        assert_ne!(destination(&first), destination(&changed));
        assert!(accepted(&first, &first));
        assert!(!accepted(&first, &again));
        let mut duplicate = found(url);
        duplicate.names.push("plugin:a:Route".to_string());
        assert!(checked_server(duplicate, &row).is_err());
        Ok(())
    }
}
