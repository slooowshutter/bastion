//! Card E408. The OAuth login of an HTTP server: discovery, dynamic
//! registration, the flow with PKCE, the token exchange and the refresh
//! (CONTRACTS-4.md sections 7.2, 8.1 to 8.4).
//!
//! Each request: within `waits.connect`, a body of at most
//! `OAUTH_BODY_MAX_BYTES`, no redirect followed, an `https` URL; a loopback
//! `http` URL only when the server URL itself is a loopback `http` URL. In
//! every request, `resource` is the server URL without its query. A token, a
//! code, a verifier and a client secret are `Secret`s: never in a log line or
//! an error. This module writes nothing: a new client stays in the `Flow`.

use std::collections::HashMap;
use std::sync::{Arc, Mutex, OnceLock, PoisonError};
use std::time::Duration;

use base64::Engine as _;
use bastion_core::Secret;
use bastion_core::limits::{OAUTH_BODY_MAX_BYTES, OAUTH_FLOWS_MAX};
use bastion_protocol::pb;
use percent_encoding::{AsciiSet, NON_ALPHANUMERIC, utf8_percent_encode};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use subtle::ConstantTimeEq;

use crate::mcp_http::{HttpAnswer, HttpError, HttpWaits, request};

const PRM: &str = "/.well-known/oauth-protected-resource";
const ASM: &str = "/.well-known/oauth-authorization-server";
const OIDC: &str = "/.well-known/openid-configuration";
/// The version of the `initialize` of 8.1 rule 1, as the MCP client sends it.
const PROTOCOL_VERSION: &str = "2025-06-18";
const FORM: &str = "application/x-www-form-urlencoded";
/// RFC 3986 unreserved characters stay; every other byte is percent-encoded.
const UNRESERVED: &AsciiSet = &NON_ALPHANUMERIC.remove(b'-').remove(b'.').remove(b'_').remove(b'~');

/// What discovery found (8.1).
#[derive(Debug, Clone, PartialEq)]
pub struct Discovery {
    pub issuer: String,
    pub authorization_endpoint: String,
    pub token_endpoint: String,
    pub registration_endpoint: Option<String>,
    /// The scope of the login (8.1 rule 2), its words joined with a space.
    pub scope: Option<String>,
    /// The server URL without its query.
    pub resource: String,
}

/// A client of the authorization server (the secret `oauth-client`, 7.2).
#[derive(Debug, Clone)]
pub struct OAuthClient {
    pub client_id: String,
    pub client_secret: Option<Secret>,
}

/// A token (the secret `oauth`, 7.2).
#[derive(Debug, Clone)]
pub struct Token {
    pub access_token: Secret,
    pub refresh_token: Option<Secret>,
    /// 0: not known, never refreshed early.
    pub expires_at_ms: u64,
    pub scope: String,
}

impl Token {
    /// `{"access_token":…,"refresh_token":…,"expires_at_ms":…,"scope":…}`.
    pub fn to_secret(&self) -> Secret {
        let mut value = json!({
            "access_token": self.access_token.expose(),
            "expires_at_ms": self.expires_at_ms,
            "scope": self.scope,
        });
        if let Some(refresh_token) = &self.refresh_token {
            value["refresh_token"] = json!(refresh_token.expose());
        }
        Secret::new(value.to_string())
    }

    /// Reads the form of `to_secret`.
    pub fn from_secret(value: &Secret) -> Result<Token, OAuthError> {
        // The serde error can quote the value, so the cause is a fixed text.
        let bad = || OAuthError::TokenFailed {
            cause: "the stored token does not parse".to_string(),
        };
        let parsed: Value = serde_json::from_str(value.expose()).map_err(|_| bad())?;
        let access_token = text(&parsed, "access_token").ok_or_else(bad)?;
        Ok(Token {
            access_token: Secret::new(access_token),
            refresh_token: text(&parsed, "refresh_token").map(Secret::new),
            expires_at_ms: parsed.get("expires_at_ms").and_then(Value::as_u64).unwrap_or(0),
            scope: parsed.get("scope").and_then(Value::as_str).unwrap_or("").to_string(),
        })
    }
}

impl OAuthClient {
    /// `{"client_id":…,"client_secret":…}`.
    pub fn to_secret(&self) -> Secret {
        let mut value = json!({ "client_id": self.client_id });
        if let Some(client_secret) = &self.client_secret {
            value["client_secret"] = json!(client_secret.expose());
        }
        Secret::new(value.to_string())
    }

    /// Reads the form of `to_secret`.
    pub fn from_secret(value: &Secret) -> Result<OAuthClient, OAuthError> {
        let bad = || OAuthError::RegistrationFailed {
            cause: "the stored client does not parse".to_string(),
        };
        let parsed: Value = serde_json::from_str(value.expose()).map_err(|_| bad())?;
        let client_id = text(&parsed, "client_id").ok_or_else(bad)?;
        Ok(OAuthClient {
            client_id,
            client_secret: text(&parsed, "client_secret").map(Secret::new),
        })
    }
}

/// One login flow (8.2), kept in memory only.
pub struct Flow {
    pub flow_id: String,
    pub server_id: String,
    pub discovery: Discovery,
    pub client: OAuthClient,
    /// True when `client` was registered for this flow: it is written only at a good finish.
    pub new_client: bool,
    /// `http://127.0.0.1:<redirect_port>/callback`.
    pub redirect_uri: String,
    pub expires_ms: u64,
    verifier: Secret,
    state: String,
}

/// The flows of a host (8.2 rule 2): at most `OAUTH_FLOWS_MAX`; one more
/// replaces the oldest; a new flow of a server replaces its older one.
pub struct Flows {
    wait: Duration,
    /// The oldest first.
    flows: Mutex<Vec<Flow>>,
}

impl Flows {
    /// `wait`: how long a flow lives (the engine passes `OAUTH_LOGIN_WAIT`).
    pub fn new(wait: Duration) -> Flows {
        Flows {
            wait,
            flows: Mutex::new(Vec::new()),
        }
    }

    /// Makes a flow (8.2): the verifier, its S256 challenge, `state`, the
    /// `flow_id`, and `authorize_url` with the members of 8.2 rule 3.
    pub fn begin(
        &self,
        server_id: &str,
        discovery: Discovery,
        client: OAuthClient,
        new_client: bool,
        redirect_uri: &str,
        now_ms: u64,
    ) -> pb::McpLogin {
        let verifier = new_verifier();
        let challenge = challenge_of(verifier.expose());
        let state = hex::encode(rand::random::<[u8; 32]>());
        let flow_id = uuid_v4();
        let wait_ms = u64::try_from(self.wait.as_millis()).unwrap_or(u64::MAX);
        let expires_ms = now_ms.saturating_add(wait_ms);

        let mut members = vec![
            ("response_type", "code"),
            ("client_id", client.client_id.as_str()),
            ("redirect_uri", redirect_uri),
            ("code_challenge", challenge.as_str()),
            ("code_challenge_method", "S256"),
            ("state", state.as_str()),
            ("resource", discovery.resource.as_str()),
        ];
        if let Some(scope) = &discovery.scope {
            members.push(("scope", scope.as_str()));
        }
        let joiner = if discovery.authorization_endpoint.contains('?') { '&' } else { '?' };
        let authorize_url = format!("{}{joiner}{}", discovery.authorization_endpoint, encode(&members));

        let flow = Flow {
            flow_id: flow_id.clone(),
            server_id: server_id.to_string(),
            discovery,
            client,
            new_client,
            redirect_uri: redirect_uri.to_string(),
            expires_ms,
            verifier,
            state,
        };
        let mut flows = self.flows.lock().unwrap_or_else(PoisonError::into_inner);
        flows.retain(|old| old.server_id != server_id && old.expires_ms >= now_ms);
        while flows.len() >= OAUTH_FLOWS_MAX {
            flows.remove(0);
        }
        flows.push(flow);
        pb::McpLogin {
            flow_id,
            authorize_url,
            expires_ms,
        }
    }

    /// `FlowNotFound`; `StateMismatch` keeps the flow (8.3 rule 1).
    /// `state` is compared in constant time. A flow that is taken is gone.
    pub fn take(&self, server_id: &str, flow_id: &str, state: &str, now_ms: u64) -> Result<Flow, OAuthError> {
        let mut flows = self.flows.lock().unwrap_or_else(PoisonError::into_inner);
        let index = flows
            .iter()
            .position(|flow| flow.flow_id == flow_id && flow.server_id == server_id)
            .ok_or(OAuthError::FlowNotFound)?;
        if now_ms > flows[index].expires_ms {
            flows.remove(index);
            return Err(OAuthError::FlowNotFound);
        }
        if !bool::from(flows[index].state.as_bytes().ct_eq(state.as_bytes())) {
            return Err(OAuthError::StateMismatch);
        }
        Ok(flows.remove(index))
    }
}

/// 32 random bytes in base64url with no padding (8.2 rule 1).
fn new_verifier() -> Secret {
    Secret::new(b64url(&rand::random::<[u8; 32]>()))
}

/// The S256 challenge of a verifier (RFC 7636 section 4.2).
fn challenge_of(verifier: &str) -> String {
    b64url(&Sha256::digest(verifier.as_bytes()))
}

fn b64url(bytes: &[u8]) -> String {
    base64::engine::general_purpose::URL_SAFE_NO_PAD.encode(bytes)
}

/// A random UUID v4 in its usual text form.
fn uuid_v4() -> String {
    let mut bytes = rand::random::<[u8; 16]>();
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    let h = hex::encode(bytes);
    format!("{}-{}-{}-{}-{}", &h[0..8], &h[8..12], &h[12..16], &h[16..20], &h[20..32])
}

/// `name=value&…`, each part percent-encoded: a query or a form body.
fn encode(members: &[(&str, &str)]) -> String {
    members
        .iter()
        .map(|(name, value)| {
            format!(
                "{}={}",
                utf8_percent_encode(name, UNRESERVED),
                utf8_percent_encode(value, UNRESERVED)
            )
        })
        .collect::<Vec<_>>()
        .join("&")
}

/// A member of a JSON object that is a text that is not empty.
fn text(value: &Value, name: &str) -> Option<String> {
    value
        .get(name)
        .and_then(Value::as_str)
        .filter(|text| !text.is_empty())
        .map(str::to_string)
}

/// The parts of a URL that this module checks, compares and builds on.
struct Parts {
    /// In lower case.
    scheme: String,
    /// `host[:port]`, in lower case.
    authority: String,
    /// With no brackets.
    host: String,
    /// The path, with no query and no fragment.
    path: String,
}

impl Parts {
    /// `None` for a URL with no scheme, no host, or a user part.
    fn of(url: &str) -> Option<Parts> {
        let (scheme, rest) = url.split_once("://")?;
        let end = rest.find(['/', '?', '#']).unwrap_or(rest.len());
        let (authority, tail) = rest.split_at(end);
        if authority.is_empty() || authority.contains('@') {
            return None;
        }
        let authority = authority.to_ascii_lowercase();
        let host = match authority.strip_prefix('[') {
            Some(inner) => inner.split(']').next()?.to_string(),
            None => authority.split(':').next()?.to_string(),
        };
        let path_end = tail.find(['?', '#']).unwrap_or(tail.len());
        Some(Parts {
            scheme: scheme.to_ascii_lowercase(),
            authority,
            host,
            path: tail[..path_end].to_string(),
        })
    }

    fn origin(&self) -> String {
        format!("{}://{}", self.scheme, self.authority)
    }

    fn loopback_http(&self) -> bool {
        self.scheme == "http" && matches!(self.host.as_str(), "127.0.0.1" | "::1" | "localhost")
    }

    /// A host of the machine itself, in any form an address can take.
    fn on_loopback(&self) -> bool {
        let host = self.host.trim_end_matches('.');
        host == "localhost"
            || host.ends_with(".localhost")
            || host.parse::<std::net::IpAddr>().is_ok_and(|ip| match ip {
                std::net::IpAddr::V6(v6) => v6.is_loopback() || v6.to_ipv4_mapped().is_some_and(|v4| v4.is_loopback()),
                v4 => v4.is_loopback(),
            })
    }
}

/// `https`, or loopback `http` when the server URL is loopback `http` (8.1).
/// A remote server names no loopback URL at all, `https` included: it must
/// never make the engine `POST` to a local service of the host.
fn allowed(url: &str, loopback_ok: bool) -> bool {
    Parts::of(url).is_some_and(|parts| {
        if loopback_ok {
            parts.scheme == "https" || parts.loopback_http()
        } else {
            parts.scheme == "https" && !parts.on_loopback()
        }
    })
}

/// True when the server URL (or the resource) is a loopback `http` URL.
fn loopback_server(url: &str) -> bool {
    Parts::of(url).is_some_and(|parts| parts.loopback_http())
}

/// The URL without its query and fragment: a query can hold a token.
fn without_query(url: &str) -> &str {
    &url[..url.find(['?', '#']).unwrap_or(url.len())]
}

/// The origin and the path of a URL, for an error and the log.
fn at_of(url: &str) -> String {
    match Parts::of(url) {
        Some(parts) => format!("{}{}", parts.origin(), parts.path),
        None => "a URL that does not parse".to_string(),
    }
}

/// The form of a resource that 8.1 rule 2 compares: scheme and host in lower
/// case, no query, no fragment, no trailing `/`.
fn comparable(url: &str) -> Option<String> {
    let parts = Parts::of(url)?;
    Some(format!("{}{}", parts.origin(), parts.path.trim_end_matches('/')))
}

/// A fault of the network is the same for each step; other faults are not.
fn network(error: &HttpError) -> Option<OAuthError> {
    match error {
        HttpError::Unreachable { at, cause } => Some(OAuthError::Unreachable {
            at: at.clone(),
            cause: cause.clone(),
        }),
        HttpError::Certificate { at, cause } => Some(OAuthError::Unreachable {
            at: at.clone(),
            cause: format!("the certificate: {cause}"),
        }),
        HttpError::Timeout { at } => Some(OAuthError::Unreachable {
            at: at.clone(),
            cause: "no answer in time".to_string(),
        }),
        _ => None,
    }
}

/// The value of the auth-param `name` of a `WWW-Authenticate` header:
/// `name="quoted value"` or `name=token`.
fn auth_param(header: &str, name: &str) -> Option<String> {
    let mut rest = header;
    while let Some(eq) = rest.find('=') {
        let key = rest[..eq].rsplit([' ', ',']).next().unwrap_or("").trim();
        let after = &rest[eq + 1..];
        let (value, tail) = match after.strip_prefix('"') {
            Some(quoted) => {
                let mut value = String::new();
                let mut end = quoted.len();
                let mut escaped = false;
                for (index, c) in quoted.char_indices() {
                    if escaped {
                        value.push(c);
                        escaped = false;
                    } else if c == '\\' {
                        escaped = true;
                    } else if c == '"' {
                        end = index + 1;
                        break;
                    } else {
                        value.push(c);
                    }
                }
                (value, &quoted[end..])
            }
            None => {
                let end = after.find([',', ' ']).unwrap_or(after.len());
                (after[..end].to_string(), &after[end..])
            }
        };
        if key.eq_ignore_ascii_case(name) {
            return Some(value);
        }
        rest = tail;
    }
    None
}

/// Discovery of 8.1 rules 1 to 4.
pub async fn discover(server_url: &str, waits: HttpWaits) -> Result<Discovery, OAuthError> {
    let result = discover_steps(server_url, waits).await;
    if let Err(error) = &result {
        tracing::warn!(%error, "the discovery of an OAuth login failed");
    }
    result
}

async fn discover_steps(server_url: &str, waits: HttpWaits) -> Result<Discovery, OAuthError> {
    let at = at_of(server_url);
    let server = Parts::of(server_url)
        .filter(|parts| parts.scheme == "https" || parts.loopback_http())
        .ok_or_else(|| OAuthError::Mismatch { at: at.clone() })?;
    let loopback = server.loopback_http();
    let resource = without_query(server_url).to_string();

    // Rule 1: what the 401 names.
    let (named, challenge_scope) = probe(server_url, loopback, waits).await?;
    let metadata = match named {
        Some(url) => Some(
            fetch_json(&url, loopback, waits)
                .await?
                .ok_or(OAuthError::NoLoginData { at: at_of(&url) })?,
        ),
        None => {
            let mut candidates = Vec::new();
            let path = server.path.trim_end_matches('/');
            if !path.is_empty() {
                candidates.push(format!("{}{PRM}{path}", server.origin()));
            }
            candidates.push(format!("{}{PRM}", server.origin()));
            first_json(&candidates, loopback, waits).await?
        }
    };

    // Rules 2 and 3: the issuer and the scope.
    let (issuer, scope) = match metadata {
        Some(metadata) => {
            let named = metadata.get("resource").and_then(Value::as_str).and_then(comparable);
            if named.is_none() || named != comparable(&resource) {
                return Err(OAuthError::Mismatch { at });
            }
            let issuer = metadata
                .get("authorization_servers")
                .and_then(|list| list.get(0))
                .and_then(Value::as_str)
                .ok_or_else(|| OAuthError::NoLoginData { at: at.clone() })?
                .to_string();
            let supported = metadata
                .get("scopes_supported")
                .and_then(Value::as_array)
                .map(|list| list.iter().filter_map(Value::as_str).collect::<Vec<_>>().join(" "))
                .filter(|words| !words.is_empty());
            (issuer, challenge_scope.or(supported))
        }
        None => (server.origin(), challenge_scope),
    };

    // Rule 4: the issuer's metadata.
    let issuer_parts = Parts::of(&issuer)
        .filter(|_| without_query(&issuer) == issuer && allowed(&issuer, loopback))
        .ok_or_else(|| OAuthError::Mismatch { at: at_of(&issuer) })?;
    let origin = issuer_parts.origin();
    let path = issuer_parts.path.trim_end_matches('/');
    let candidates = if path.is_empty() {
        vec![format!("{origin}{ASM}"), format!("{origin}{OIDC}")]
    } else {
        vec![
            format!("{origin}{ASM}{path}"),
            format!("{origin}{OIDC}{path}"),
            format!("{}{OIDC}", issuer.trim_end_matches('/')),
        ]
    };
    let metadata = first_json(&candidates, loopback, waits)
        .await?
        .ok_or_else(|| OAuthError::NoLoginData { at: at_of(&issuer) })?;
    if metadata.get("issuer").and_then(Value::as_str) != Some(issuer.as_str()) {
        return Err(OAuthError::Mismatch { at: at_of(&issuer) });
    }
    let endpoint = |name: &str| -> Result<Option<String>, OAuthError> {
        match text(&metadata, name) {
            Some(url) if allowed(&url, loopback) => Ok(Some(url)),
            Some(url) => Err(OAuthError::Mismatch { at: at_of(&url) }),
            None => Ok(None),
        }
    };
    let no_data = || OAuthError::NoLoginData { at: at_of(&issuer) };
    let authorization_endpoint = endpoint("authorization_endpoint")?.ok_or_else(no_data)?;
    let token_endpoint = endpoint("token_endpoint")?.ok_or_else(no_data)?;
    let registration_endpoint = endpoint("registration_endpoint")?;
    let s256 = metadata
        .get("code_challenge_methods_supported")
        .and_then(Value::as_array)
        .is_some_and(|methods| methods.iter().any(|method| method.as_str() == Some("S256")));
    if !s256 {
        return Err(OAuthError::NoPkce);
    }
    Ok(Discovery {
        issuer,
        authorization_endpoint,
        token_endpoint,
        registration_endpoint,
        scope,
        resource,
    })
}

/// Rule 1: a `POST` of `initialize` with no token. Gives the URL of
/// `resource_metadata` and the `scope` of a `401`, when it has them.
async fn probe(url: &str, loopback: bool, waits: HttpWaits) -> Result<(Option<String>, Option<String>), OAuthError> {
    let body = json!({
        "jsonrpc": "2.0",
        "id": 0,
        "method": "initialize",
        "params": {
            "protocolVersion": PROTOCOL_VERSION,
            "capabilities": {},
            "clientInfo": {"name": "bastion", "version": env!("CARGO_PKG_VERSION")}
        }
    });
    let headers = [
        ("content-type", "application/json"),
        ("accept", "application/json, text/event-stream"),
    ];
    let answer = request(
        "POST",
        url,
        &headers,
        Some(body.to_string().into_bytes()),
        OAUTH_BODY_MAX_BYTES,
        waits,
        loopback,
    )
    .await;
    let answer = match answer {
        Ok(answer) => answer,
        Err(error) => match network(&error) {
            Some(fault) => return Err(fault),
            // An answer that cannot be read names nothing: the well-known paths follow.
            None => {
                tracing::debug!(%error, "the first answer of an OAuth discovery is not read");
                return Ok((None, None));
            }
        },
    };
    if answer.status != 401 {
        return Ok((None, None));
    }
    let challenge = answer
        .headers
        .iter()
        .filter(|(name, _)| name == "www-authenticate")
        .map(|(_, value)| value.as_str())
        .collect::<Vec<_>>()
        .join(", ");
    let named = auth_param(&challenge, "resource_metadata").filter(|url| !url.is_empty());
    let scope = auth_param(&challenge, "scope").filter(|scope| !scope.is_empty());
    Ok((named, scope))
}

/// The JSON object of the first URL that answers `200`; `None` when none does.
async fn first_json(urls: &[String], loopback: bool, waits: HttpWaits) -> Result<Option<Value>, OAuthError> {
    for url in urls {
        if let Some(value) = fetch_json(url, loopback, waits).await? {
            return Ok(Some(value));
        }
    }
    Ok(None)
}

/// A `GET` of a metadata document: `None` for an answer other than `200`.
async fn fetch_json(url: &str, loopback: bool, waits: HttpWaits) -> Result<Option<Value>, OAuthError> {
    if !allowed(url, loopback) {
        return Err(OAuthError::Mismatch { at: at_of(url) });
    }
    let headers = [("accept", "application/json")];
    let answer = request("GET", url, &headers, None, OAUTH_BODY_MAX_BYTES, waits, loopback)
        .await
        .map_err(|error| {
            network(&error).unwrap_or_else(|| {
                tracing::warn!(%error, "a document of an OAuth discovery is not read");
                OAuthError::NoLoginData { at: at_of(url) }
            })
        })?;
    if answer.status != 200 {
        return Ok(None);
    }
    match serde_json::from_slice::<Value>(&answer.body) {
        Ok(value) if value.is_object() => Ok(Some(value)),
        _ => Err(OAuthError::NoLoginData { at: at_of(url) }),
    }
}

/// Registration of 8.1 rule 5.
pub async fn register(discovery: &Discovery, redirect_uri: &str, waits: HttpWaits) -> Result<OAuthClient, OAuthError> {
    let result = register_client(discovery, redirect_uri, waits).await;
    if let Err(error) = &result {
        tracing::warn!(%error, "the registration of an OAuth client failed");
    }
    result
}

async fn register_client(discovery: &Discovery, redirect_uri: &str, waits: HttpWaits) -> Result<OAuthClient, OAuthError> {
    let endpoint = discovery.registration_endpoint.as_deref().ok_or(OAuthError::NoRegistration)?;
    let loopback = loopback_server(&discovery.resource);
    let failed = |cause: String| OAuthError::RegistrationFailed { cause };
    if !allowed(endpoint, loopback) {
        return Err(failed("the registration endpoint is not https".to_string()));
    }
    let body = json!({
        "client_name": "Bastion",
        "redirect_uris": [redirect_uri],
        "grant_types": ["authorization_code", "refresh_token"],
        "response_types": ["code"],
        "token_endpoint_auth_method": "none"
    });
    let headers = [("content-type", "application/json"), ("accept", "application/json")];
    let answer = request(
        "POST",
        endpoint,
        &headers,
        Some(body.to_string().into_bytes()),
        OAUTH_BODY_MAX_BYTES,
        waits,
        loopback,
    )
    .await
    .map_err(|error| network(&error).unwrap_or_else(|| failed(error.to_string())))?;
    if !matches!(answer.status, 200 | 201) {
        return Err(failed(format!("the answer was {}", answer.status)));
    }
    let value: Value = serde_json::from_slice(&answer.body).map_err(|_| failed("the answer is not JSON".to_string()))?;
    let client_id = text(&value, "client_id").ok_or_else(|| failed("the answer has no client_id".to_string()))?;
    Ok(OAuthClient {
        client_id,
        client_secret: text(&value, "client_secret").map(Secret::new),
    })
}

/// The token request of 8.3 rule 3.
pub async fn exchange(flow: &Flow, code: &str, now_ms: u64, waits: HttpWaits) -> Result<Token, OAuthError> {
    let mut members = vec![
        ("grant_type", "authorization_code"),
        ("code", code),
        ("redirect_uri", flow.redirect_uri.as_str()),
        ("client_id", flow.client.client_id.as_str()),
        ("code_verifier", flow.verifier.expose()),
        ("resource", flow.discovery.resource.as_str()),
    ];
    if let Some(client_secret) = &flow.client.client_secret {
        members.push(("client_secret", client_secret.expose()));
    }
    let scope = flow.discovery.scope.as_deref().unwrap_or("");
    let result = match post_form(&flow.discovery, &members, waits).await {
        Ok(answer) => read_token(&answer, now_ms, scope, None),
        Err(error) => Err(error),
    };
    if let Err(error) = &result {
        tracing::warn!(%error, "the token request of an OAuth login failed");
    }
    result
}

/// The refresh of 8.4. A new `refresh_token` in the answer replaces the old
/// one. An answer `400` or `401`, or no refresh token: `LoginAgain`.
pub async fn refresh(
    discovery: &Discovery,
    client: &OAuthClient,
    token: &Token,
    now_ms: u64,
    waits: HttpWaits,
) -> Result<Token, OAuthError> {
    let Some(refresh_token) = &token.refresh_token else {
        tracing::info!("an OAuth token has no refresh token: log in again");
        return Err(OAuthError::LoginAgain);
    };
    // 8.4 rule 3: the other refreshes of this server wait for this one.
    let lock = refresh_lock(&discovery.resource);
    let mut last = lock.lock().await;
    // A refresh that waited may hold the refresh token that the one before it
    // spent: a server that rotates refuses it, so its result is given again.
    if let Some(last) = last.as_ref()
        && last.token_endpoint == discovery.token_endpoint
        && last.client_id == client.client_id
        && bool::from(last.spent.expose().as_bytes().ct_eq(refresh_token.expose().as_bytes()))
    {
        tracing::debug!("an OAuth refresh reuses the refresh that just spent its token");
        return Ok(last.new.clone());
    }
    let mut members = vec![
        ("grant_type", "refresh_token"),
        ("refresh_token", refresh_token.expose()),
        ("client_id", client.client_id.as_str()),
        ("resource", discovery.resource.as_str()),
    ];
    if let Some(client_secret) = &client.client_secret {
        members.push(("client_secret", client_secret.expose()));
    }
    let result = match post_form(discovery, &members, waits).await {
        Ok(answer) if matches!(answer.status, 400 | 401) => {
            tracing::info!(status = answer.status, "an OAuth refresh was refused: log in again");
            Err(OAuthError::LoginAgain)
        }
        Ok(answer) => read_token(&answer, now_ms, &token.scope, Some(refresh_token)),
        Err(error) => Err(error),
    };
    match &result {
        // Only a rotated token is spent; a token that stays can be posted again.
        Ok(new)
            if new
                .refresh_token
                .as_ref()
                .is_some_and(|kept| kept.expose() != refresh_token.expose()) =>
        {
            *last = Some(LastRefresh {
                token_endpoint: discovery.token_endpoint.clone(),
                client_id: client.client_id.clone(),
                spent: refresh_token.clone(),
                new: new.clone(),
            });
        }
        Ok(_) => {}
        Err(error) => tracing::warn!(%error, "the refresh of an OAuth token failed"),
    }
    result
}

/// The last refresh of a server that rotated its refresh token: where and for
/// which client it posted, the token it spent and the token it got.
struct LastRefresh {
    token_endpoint: String,
    client_id: String,
    spent: Secret,
    new: Token,
}

/// The lock of the refreshes of one server, by its resource.
fn refresh_lock(resource: &str) -> Arc<tokio::sync::Mutex<Option<LastRefresh>>> {
    type Locks = Mutex<HashMap<String, Arc<tokio::sync::Mutex<Option<LastRefresh>>>>>;
    static LOCKS: OnceLock<Locks> = OnceLock::new();
    let mut locks = LOCKS.get_or_init(Default::default).lock().unwrap_or_else(PoisonError::into_inner);
    locks.entry(resource.to_string()).or_default().clone()
}

/// A `POST` of a form to the token endpoint.
async fn post_form(discovery: &Discovery, members: &[(&str, &str)], waits: HttpWaits) -> Result<HttpAnswer, OAuthError> {
    let endpoint = discovery.token_endpoint.as_str();
    let loopback = loopback_server(&discovery.resource);
    if !allowed(endpoint, loopback) {
        return Err(OAuthError::TokenFailed {
            cause: "the token endpoint is not https".to_string(),
        });
    }
    let headers = [("content-type", FORM), ("accept", "application/json")];
    let body = encode(members).into_bytes();
    request("POST", endpoint, &headers, Some(body), OAUTH_BODY_MAX_BYTES, waits, loopback)
        .await
        .map_err(|error| {
            // The fixed text only: the Debug of the error holds the endpoint.
            network(&error).unwrap_or_else(|| OAuthError::TokenFailed { cause: error.to_string() })
        })
}

/// A token answer: `access_token` and `token_type` `Bearer` (no case). With no
/// `refresh_token` or `scope` in it, `refresh_token` and `scope` stay.
fn read_token(answer: &HttpAnswer, now_ms: u64, scope: &str, refresh_token: Option<&Secret>) -> Result<Token, OAuthError> {
    let failed = |cause: String| OAuthError::TokenFailed { cause };
    if answer.status != 200 {
        return Err(failed(format!("the answer was {}", answer.status)));
    }
    let value: Value = serde_json::from_slice(&answer.body).map_err(|_| failed("the answer is not JSON".to_string()))?;
    let access_token = text(&value, "access_token").ok_or_else(|| failed("the answer has no access_token".to_string()))?;
    let bearer = value
        .get("token_type")
        .and_then(Value::as_str)
        .is_some_and(|kind| kind.eq_ignore_ascii_case("bearer"));
    if !bearer {
        return Err(failed("the token type is not Bearer".to_string()));
    }
    let expires_in = value
        .get("expires_in")
        .and_then(|seconds| seconds.as_u64().or_else(|| seconds.as_f64().map(|s| s.max(0.0) as u64)));
    let expires_at_ms = match expires_in {
        Some(seconds) => now_ms.saturating_add(seconds.saturating_mul(1000)),
        None => 0,
    };
    Ok(Token {
        access_token: Secret::new(access_token),
        refresh_token: text(&value, "refresh_token").map(Secret::new).or_else(|| refresh_token.cloned()),
        expires_at_ms,
        scope: text(&value, "scope").unwrap_or_else(|| scope.to_string()),
    })
}

/// Each Display is a fixed text of section 18; `at` holds no query.
#[derive(Debug, Clone, PartialEq, Eq, thiserror::Error)]
pub enum OAuthError {
    #[error("The server has no login data.")]
    NoLoginData { at: String },
    #[error("The login data of the server does not match its URL.")]
    Mismatch { at: String },
    #[error("The login server could not be reached.")]
    Unreachable { at: String, cause: String },
    #[error("The login server does not support PKCE.")]
    NoPkce,
    #[error("This server needs a client ID that Bastion cannot register.")]
    NoRegistration,
    #[error("The registration of Bastion failed.")]
    RegistrationFailed { cause: String },
    #[error("The login page refused the login.")]
    Refused,
    #[error("The token request failed.")]
    TokenFailed { cause: String },
    #[error("The login took too long, or the engine restarted. Log in again.")]
    FlowNotFound,
    #[error("the state of the redirect is not the one of the login")]
    StateMismatch,
    #[error("The login expired. Log in again.")]
    LoginAgain,
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn e408_verifier_is_43_characters_of_base64url() {
        for _ in 0..16 {
            let verifier = new_verifier();
            assert_eq!(verifier.len(), 43);
            assert!(verifier.expose().chars().all(|c| c.is_ascii_alphanumeric() || c == '-' || c == '_'));
        }
    }

    #[test]
    fn e408_challenge_of_the_rfc_7636_example() {
        // RFC 7636 appendix B.
        assert_eq!(
            challenge_of("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"),
            "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"
        );
    }

    #[test]
    fn e408_auth_params_of_www_authenticate() {
        let header = r#"Bearer realm="OAuth", resource_metadata="https://a.example/m", scope="x \"y\"", error=invalid_token"#;
        assert_eq!(auth_param(header, "resource_metadata").as_deref(), Some("https://a.example/m"));
        assert_eq!(auth_param(header, "scope").as_deref(), Some(r#"x "y""#));
        assert_eq!(auth_param(header, "error").as_deref(), Some("invalid_token"));
        assert_eq!(auth_param(header, "missing"), None);
        assert_eq!(auth_param("Bearer", "scope"), None);
    }

    #[test]
    fn e408_url_rules() {
        assert!(allowed("https://a.example/x", false));
        assert!(!allowed("http://a.example/x", true));
        assert!(!allowed("http://127.0.0.1:5/x", false));
        assert!(allowed("http://127.0.0.1:5/x", true));
        assert!(allowed("http://[::1]:5/x", true));
        assert!(allowed("http://LOCALHOST/x", true));
        assert!(!allowed("https://user@a.example/x", false));
        assert!(!allowed("ftp://a.example/x", true));
        assert_eq!(
            comparable("HTTPS://A.Example/mcp/?q=1#f"),
            Some("https://a.example/mcp".to_string())
        );
        assert_eq!(at_of("https://a.example/mcp?token=t"), "https://a.example/mcp");
        assert_eq!(without_query("https://a.example/mcp?token=t"), "https://a.example/mcp");
    }

    /// F1E (finding 12): the old rule let a remote server name loopback `https`.
    #[test]
    fn e408_remote_server_names_no_loopback_https() {
        for url in [
            "https://127.0.0.1:8443/token",
            "https://127.0.0.2/token",
            "https://localhost/token",
            "https://LOCALHOST./token",
            "https://a.localhost/token",
            "https://[::1]/token",
            "https://[::ffff:127.0.0.1]/token",
        ] {
            assert!(!allowed(url, false), "{url}");
        }
        assert!(allowed("https://127.0.0.1:8443/token", true));
        assert!(allowed("https://a.example/token", false));
    }

    #[test]
    fn e408_flow_id_is_a_uuid_v4() {
        let id = uuid_v4();
        assert_eq!(id.len(), 36);
        assert_eq!(&id[14..15], "4");
        assert!(matches!(&id[19..20], "8" | "9" | "a" | "b"));
    }

    /// The causes of a refused token or registration request hold no URL,
    /// so no log of their error names the site (CONTRACTS-4.md 6.3 rule 9).
    #[tokio::test]
    async fn e408_refused_endpoints_name_no_url_in_the_cause() {
        let discovery = Discovery {
            issuer: "https://login.example.com".to_string(),
            authorization_endpoint: "https://login.example.com/authorize".to_string(),
            token_endpoint: "http://login.example.com/token-path".to_string(),
            registration_endpoint: Some("http://login.example.com/register-path".to_string()),
            scope: None,
            resource: "https://mcp.example.com/mcp".to_string(),
        };
        let waits = HttpWaits {
            connect: std::time::Duration::from_secs(1),
            answer: std::time::Duration::from_secs(1),
        };
        let token = post_form(&discovery, &[("grant_type", "x")], waits).await;
        let registration = register_client(&discovery, "http://127.0.0.1:1/callback", waits).await;
        for error in [token.map(|_| ()), registration.map(|_| ())] {
            let text = format!("{:?}", error.expect_err("a refused endpoint"));
            assert!(!text.contains("example.com") && !text.contains("-path"), "{text}");
        }
    }
}
