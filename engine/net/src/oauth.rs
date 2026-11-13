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

use std::time::Duration;

use pitwall_core::{Secret, not_built};
use pitwall_protocol::pb;

use crate::mcp_http::HttpWaits;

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
        not_built("E408")
    }

    /// Reads the form of `to_secret`.
    pub fn from_secret(value: &Secret) -> Result<Token, OAuthError> {
        let _ = value;
        not_built("E408")
    }
}

impl OAuthClient {
    /// `{"client_id":…,"client_secret":…}`.
    pub fn to_secret(&self) -> Secret {
        not_built("E408")
    }

    /// Reads the form of `to_secret`.
    pub fn from_secret(value: &Secret) -> Result<OAuthClient, OAuthError> {
        let _ = value;
        not_built("E408")
    }
}

/// One login flow (8.2), kept in memory only.
// Card E408 puts the verifier and the state in place of `_private`.
#[allow(clippy::manual_non_exhaustive)]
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
    _private: (),
}

/// The flows of a host (8.2 rule 2): at most `OAUTH_FLOWS_MAX`; one more
/// replaces the oldest; a new flow of a server replaces its older one.
pub struct Flows {
    _private: (),
}

impl Flows {
    /// `wait`: how long a flow lives (the engine passes `OAUTH_LOGIN_WAIT`).
    pub fn new(wait: Duration) -> Flows {
        let _ = wait;
        not_built("E408")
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
        let _ = (server_id, discovery, client, new_client, redirect_uri, now_ms);
        not_built("E408")
    }

    /// `FlowNotFound`; `StateMismatch` keeps the flow (8.3 rule 1).
    /// `state` is compared in constant time. A flow that is taken is gone.
    pub fn take(&self, server_id: &str, flow_id: &str, state: &str, now_ms: u64) -> Result<Flow, OAuthError> {
        let _ = (server_id, flow_id, state, now_ms);
        not_built("E408")
    }
}

/// Discovery of 8.1 rules 1 to 4.
pub async fn discover(server_url: &str, waits: HttpWaits) -> Result<Discovery, OAuthError> {
    let _ = (server_url, waits);
    not_built("E408")
}

/// Registration of 8.1 rule 5.
pub async fn register(discovery: &Discovery, redirect_uri: &str, waits: HttpWaits) -> Result<OAuthClient, OAuthError> {
    let _ = (discovery, redirect_uri, waits);
    not_built("E408")
}

/// The token request of 8.3 rule 3.
pub async fn exchange(flow: &Flow, code: &str, now_ms: u64, waits: HttpWaits) -> Result<Token, OAuthError> {
    let _ = (flow, code, now_ms, waits);
    not_built("E408")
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
    let _ = (discovery, client, token, now_ms, waits);
    not_built("E408")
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
    #[error("This server needs a client ID that Pitwall cannot register.")]
    NoRegistration,
    #[error("The registration of Pitwall failed.")]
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
