//! Acceptance tests of card E408: the OAuth login of an HTTP server
//! (CONTRACTS-4.md sections 3, 7.2, 8.1 to 8.4, 16.1 and 18). A fake resource
//! and login server listens on `127.0.0.1:0`, so loopback `http` is allowed
//! for it (8.1).

#[path = "support/http_server.rs"]
mod http_server;

use std::collections::BTreeMap;
use std::sync::Arc;
use std::sync::atomic::{AtomicU32, Ordering};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use base64::Engine as _;
use http_server::{Reply, Request, TestServer, closed_port};
use pitwall_core::Secret;
use pitwall_core::limits::{OAUTH_BODY_MAX_BYTES, OAUTH_FLOWS_MAX, OAUTH_LOGIN_WAIT, OAUTH_REFRESH_EARLY};
use pitwall_net::mcp_http::HttpWaits;
use pitwall_net::oauth::{Discovery, Flow, Flows, OAuthClient, OAuthError, Token, discover, exchange, refresh, register};
use pitwall_protocol::pb;
use serde_json::{Value, json};
use sha2::Digest as _;

const WAITS: HttpWaits = HttpWaits {
    connect: Duration::from_secs(5),
    answer: Duration::from_secs(5),
};
const PATIENCE: Duration = Duration::from_secs(10);
/// A fixed clock for the tests that do not wait.
const NOW: u64 = 1_800_000_000_000;
const REDIRECT: &str = "http://127.0.0.1:5555/callback";

const PRM: &str = "/.well-known/oauth-protected-resource";
const ASM: &str = "/.well-known/oauth-authorization-server";
const OIDC: &str = "/.well-known/openid-configuration";

/// The metadata of an issuer at `issuer`, with its endpoints on `origin`.
fn issuer_metadata(origin: &str, issuer: &str) -> Value {
    json!({
        "issuer": issuer,
        "authorization_endpoint": format!("{origin}/authorize"),
        "token_endpoint": format!("{origin}/token"),
        "registration_endpoint": format!("{origin}/register"),
        "code_challenge_methods_supported": ["S256"],
        "token_endpoint_auth_methods_supported": ["none"],
        "grant_types_supported": ["authorization_code", "refresh_token"],
        "response_types_supported": ["code"]
    })
}

/// The shape of `https://mcp.notion.com/mcp` (section 8), with `tweak` applied to the issuer's metadata.
fn notion(r: &Request, tweak: fn(&mut Value)) -> Reply {
    let origin = &r.origin;
    match (r.method.as_str(), r.path()) {
        ("POST", "/mcp") => Reply::status(401).header(
            "WWW-Authenticate",
            &format!(r#"Bearer realm="OAuth", resource_metadata="{origin}{PRM}/mcp", scope="default""#),
        ),
        ("GET", p) if p == format!("{PRM}/mcp") => {
            Reply::json(&json!({"resource": format!("{origin}/mcp"), "authorization_servers": [origin]}))
        }
        ("GET", ASM) => {
            let mut meta = issuer_metadata(origin, origin);
            tweak(&mut meta);
            Reply::json(&meta)
        }
        _ => Reply::status(404),
    }
}

/// A discovery of the fake server, made by hand.
fn discovery_of(server: &TestServer, scope: Option<&str>) -> Discovery {
    Discovery {
        issuer: server.origin(),
        authorization_endpoint: server.url("/authorize"),
        token_endpoint: server.url("/token"),
        registration_endpoint: Some(server.url("/register")),
        scope: scope.map(str::to_string),
        resource: server.url("/mcp"),
    }
}

fn client(id: &str, secret: Option<&str>) -> OAuthClient {
    OAuthClient {
        client_id: id.to_string(),
        client_secret: secret.map(|s| Secret::new(s.to_string())),
    }
}

fn decode(text: &str) -> String {
    percent_encoding::percent_decode_str(&text.replace('+', " "))
        .decode_utf8()
        .expect("UTF-8")
        .into_owned()
}

/// The members of a query or a form body, decoded, in order.
fn members(raw: &str) -> Vec<(String, String)> {
    raw.split('&')
        .filter(|p| !p.is_empty())
        .map(|p| {
            let (n, v) = p.split_once('=').unwrap_or((p, ""));
            (decode(n), decode(v))
        })
        .collect()
}

fn member_map(raw: &str) -> BTreeMap<String, String> {
    let list = members(raw);
    let map: BTreeMap<String, String> = list.iter().cloned().collect();
    assert_eq!(map.len(), list.len(), "no member two times: {raw}");
    map
}

fn query_of(url: &str) -> BTreeMap<String, String> {
    member_map(url.split_once('?').map(|(_, q)| q).unwrap_or(""))
}

fn form_of(r: &Request) -> BTreeMap<String, String> {
    assert!(
        r.header("content-type")
            .is_some_and(|v| v.starts_with("application/x-www-form-urlencoded")),
        "a form body: {:?}",
        r.header("content-type")
    );
    member_map(&r.text())
}

fn names(map: &BTreeMap<String, String>) -> Vec<&str> {
    map.keys().map(String::as_str).collect()
}

fn gets(server: &TestServer) -> Vec<String> {
    server
        .requests()
        .into_iter()
        .filter(|r| r.method == "GET")
        .map(|r| r.target)
        .collect()
}

/// Begins a flow and takes it back with the `state` of its URL.
fn begin_take(flows: &Flows, server_id: &str, discovery: Discovery, client: OAuthClient, new_client: bool) -> (pb::McpLogin, Flow) {
    let login = flows.begin(server_id, discovery, client, new_client, REDIRECT, NOW);
    let state = query_of(&login.authorize_url)["state"].clone();
    let flow = flows.take(server_id, &login.flow_id, &state, NOW).expect("the flow is there");
    (login, flow)
}

fn now_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .expect("a clock after 1970")
        .as_millis() as u64
}

fn b64url(bytes: &[u8]) -> String {
    base64::engine::general_purpose::URL_SAFE_NO_PAD.encode(bytes)
}

/// A token answer of the token endpoint.
fn token_reply(body: Value) -> Reply {
    Reply::json(&body)
}

#[tokio::test]
async fn e408_discovery_from_www_authenticate() {
    let server = TestServer::start(|r| notion(r, |_| {})).await;
    let got = discover(&server.url("/mcp"), WAITS).await.expect("the Notion shape is discovered");
    let origin = server.origin();
    assert_eq!(
        got,
        Discovery {
            issuer: origin.clone(),
            authorization_endpoint: format!("{origin}/authorize"),
            token_endpoint: format!("{origin}/token"),
            registration_endpoint: Some(format!("{origin}/register")),
            scope: Some("default".to_string()),
            resource: format!("{origin}/mcp"),
        }
    );
    let requests = server.requests();
    let first = &requests[0];
    assert_eq!((first.method.as_str(), first.target.as_str()), ("POST", "/mcp"));
    assert_eq!(first.rpc_method().as_deref(), Some("initialize"), "rule 1: a POST of initialize");
    assert_eq!(first.header("authorization"), None, "with no token");
    assert_eq!(gets(&server), vec![format!("{PRM}/mcp"), ASM.to_string()]);
}

#[tokio::test]
async fn e408_scope_of_the_401_wins() {
    let server = TestServer::start(|r| {
        let origin = &r.origin;
        match (r.method.as_str(), r.path()) {
            ("POST", "/mcp") => Reply::status(401).header(
                "WWW-Authenticate",
                &format!(r#"Bearer realm="OAuth", resource_metadata="{origin}/meta/custom", scope="files:read files:write""#),
            ),
            ("GET", "/meta/custom") => Reply::json(&json!({
                "resource": format!("{origin}/mcp"),
                "authorization_servers": [origin],
                "scopes_supported": ["a", "b", "c"]
            })),
            ("GET", ASM) => Reply::json(&issuer_metadata(origin, origin)),
            _ => Reply::status(404),
        }
    })
    .await;
    let got = discover(&server.url("/mcp"), WAITS).await.expect("discovered");
    assert_eq!(got.scope.as_deref(), Some("files:read files:write"));
    assert_eq!(
        gets(&server),
        vec!["/meta/custom".to_string(), ASM.to_string()],
        "the URL of the header is used"
    );
}

#[tokio::test]
async fn e408_discovery_from_well_known() {
    let server = TestServer::start(|r| {
        let origin = &r.origin;
        let issuer = format!("{origin}/tenant");
        match (r.method.as_str(), r.path()) {
            ("POST", "/mcp") => Reply::status(401).header("WWW-Authenticate", r#"Bearer realm="OAuth""#),
            ("GET", PRM) => Reply::json(&json!({
                "resource": format!("{origin}/mcp"),
                "authorization_servers": [issuer],
                "scopes_supported": ["files:read", "files:write"]
            })),
            ("GET", p) if p == format!("{OIDC}/tenant") => Reply::json(&issuer_metadata(origin, &issuer)),
            _ => Reply::status(404),
        }
    })
    .await;
    let got = discover(&server.url("/mcp"), WAITS).await.expect("discovered");
    let origin = server.origin();
    assert_eq!(got.issuer, format!("{origin}/tenant"));
    assert_eq!(got.authorization_endpoint, format!("{origin}/authorize"));
    assert_eq!(got.token_endpoint, format!("{origin}/token"));
    assert_eq!(
        got.scope.as_deref(),
        Some("files:read files:write"),
        "no scope in the 401: scopes_supported"
    );
    assert_eq!(got.resource, format!("{origin}/mcp"));
    assert_eq!(
        gets(&server),
        vec![
            format!("{PRM}/mcp"),
            PRM.to_string(),
            format!("{ASM}/tenant"),
            format!("{OIDC}/tenant")
        ]
    );
}

#[tokio::test]
async fn e408_discovery_of_an_older_server() {
    let server = TestServer::start(|r| match (r.method.as_str(), r.path()) {
        ("POST", "/mcp") => Reply::status(401),
        ("GET", OIDC) => Reply::json(&issuer_metadata(&r.origin, &r.origin)),
        _ => Reply::status(404),
    })
    .await;
    let got = discover(&server.url("/mcp"), WAITS).await.expect("discovered");
    let origin = server.origin();
    assert_eq!(got.issuer, origin, "the issuer is the origin of the URL");
    assert_eq!(got.scope, None);
    assert_eq!(got.resource, format!("{origin}/mcp"));
    assert_eq!(got.registration_endpoint, Some(format!("{origin}/register")));
    assert_eq!(
        gets(&server),
        vec![format!("{PRM}/mcp"), PRM.to_string(), ASM.to_string(), OIDC.to_string()]
    );
}

/// A server whose resource metadata names `resource`: `{origin}` is its origin,
/// `{upper}` its origin with the scheme in upper case.
async fn resource_server(resource: &'static str) -> TestServer {
    TestServer::start(move |r| match (r.method.as_str(), r.path()) {
        ("POST", "/mcp") => Reply::status(401),
        ("GET", p) if p == format!("{PRM}/mcp") => {
            let named = resource
                .replace("{origin}", &r.origin)
                .replace("{upper}", &r.origin.replacen("http://", "HTTP://", 1));
            Reply::json(&json!({"resource": named, "authorization_servers": [r.origin]}))
        }
        ("GET", ASM) => Reply::json(&issuer_metadata(&r.origin, &r.origin)),
        _ => Reply::status(404),
    })
    .await
}

#[tokio::test]
async fn e408_resource_mismatch_is_refused() {
    // Scheme in upper case and a trailing `/` are not compared.
    let near = resource_server("{origin}/mcp/").await;
    let got = discover(&near.url("/mcp"), WAITS).await.expect("a trailing / matches");
    assert_eq!(got.resource, near.url("/mcp"));
    let upper = resource_server("{upper}/mcp").await;
    let got = discover(&upper.url("/mcp"), WAITS).await.expect("a scheme in upper case matches");
    assert_eq!(got.resource, upper.url("/mcp"));

    for resource in ["{origin}/other", "http://127.0.0.1:1/mcp", "{origin}/mcp/more"] {
        let server = resource_server(resource).await;
        let error = discover(&server.url("/mcp"), WAITS).await.expect_err("a mismatch");
        assert!(matches!(error, OAuthError::Mismatch { .. }), "{resource}: {error:?}");
        assert_eq!(error.to_string(), "The login data of the server does not match its URL.");
    }
}

#[tokio::test]
async fn e408_issuer_mismatch_is_refused() {
    let server = TestServer::start(|r| {
        notion(r, |meta| {
            let issuer = meta["issuer"].as_str().unwrap_or("").to_string();
            meta["issuer"] = json!(format!("{issuer}/elsewhere"));
        })
    })
    .await;
    let error = discover(&server.url("/mcp"), WAITS).await.expect_err("an issuer mismatch");
    assert!(matches!(error, OAuthError::Mismatch { .. }), "{error:?}");
    assert_eq!(error.to_string(), "The login data of the server does not match its URL.");
}

#[tokio::test]
async fn e408_no_s256_is_refused() {
    let plain = TestServer::start(|r| notion(r, |meta| meta["code_challenge_methods_supported"] = json!(["plain"]))).await;
    let error = discover(&plain.url("/mcp"), WAITS).await.expect_err("no S256");
    assert_eq!(error, OAuthError::NoPkce);
    assert_eq!(error.to_string(), "The login server does not support PKCE.");

    let missing = TestServer::start(|r| {
        notion(r, |meta| {
            if let Some(map) = meta.as_object_mut() {
                map.remove("code_challenge_methods_supported");
            }
        })
    })
    .await;
    assert_eq!(discover(&missing.url("/mcp"), WAITS).await.err(), Some(OAuthError::NoPkce));
}

#[tokio::test]
async fn e408_no_registration_endpoint() {
    let server = TestServer::start(|r| {
        notion(r, |meta| {
            if let Some(map) = meta.as_object_mut() {
                map.remove("registration_endpoint");
            }
        })
    })
    .await;
    let found = discover(&server.url("/mcp"), WAITS).await.expect("discovery itself works");
    assert_eq!(found.registration_endpoint, None);
    let error = register(&found, REDIRECT, WAITS).await.expect_err("no registration");
    assert_eq!(error, OAuthError::NoRegistration);
    assert_eq!(error.to_string(), "This server needs a client ID that Pitwall cannot register.");
    assert!(server.requests().iter().all(|r| r.path() != "/register"));
}

#[tokio::test]
async fn e408_remote_server_cannot_name_loopback_http() {
    let server = TestServer::start(|r| match r.path() {
        "/register" => Reply::json_status(201, &json!({"client_id": "c-local"})),
        "/token" => token_reply(json!({"access_token": "at", "token_type": "Bearer", "refresh_token": "rt"})),
        _ => Reply::status(404),
    })
    .await;
    // A remote https server whose metadata names a local service of the host.
    let remote = Discovery {
        issuer: "https://mcp.example.com".to_string(),
        authorization_endpoint: "https://mcp.example.com/authorize".to_string(),
        token_endpoint: server.url("/token"),
        registration_endpoint: Some(server.url("/register")),
        scope: None,
        resource: "https://mcp.example.com/mcp".to_string(),
    };
    assert!(
        register(&remote, REDIRECT, WAITS).await.is_err(),
        "no registration at a loopback http URL"
    );
    let token = Token {
        access_token: Secret::new("at".into()),
        refresh_token: Some(Secret::new("rt".into())),
        expires_at_ms: 0,
        scope: String::new(),
    };
    assert!(
        refresh(&remote, &client("c1", None), &token, NOW, WAITS).await.is_err(),
        "no refresh at a loopback http URL"
    );
    let flows = Flows::new(OAUTH_LOGIN_WAIT);
    let (_, flow) = begin_take(&flows, "srv-remote", remote, client("c1", None), false);
    assert!(
        exchange(&flow, "code-1", NOW, WAITS).await.is_err(),
        "no token request at a loopback http URL"
    );
    assert!(server.requests().is_empty(), "the local service got nothing");
}

#[tokio::test]
async fn e408_registration_when_redirect_changes() {
    let count = Arc::new(AtomicU32::new(0));
    let counter = count.clone();
    let server = TestServer::start(move |r| match (r.method.as_str(), r.path()) {
        ("POST", "/register") => match counter.fetch_add(1, Ordering::SeqCst) {
            0 => Reply::json_status(201, &json!({"client_id": "client-1"})),
            _ => Reply::json(&json!({"client_id": "client-2", "client_secret": "secret-2"})),
        },
        _ => Reply::status(404),
    })
    .await;
    let found = discovery_of(&server, None);
    let first = register(&found, "http://127.0.0.1:5555/callback", WAITS).await.expect("registered");
    assert_eq!(first.client_id, "client-1");
    assert!(first.client_secret.is_none());
    let second = register(&found, "http://127.0.0.1:6666/callback", WAITS)
        .await
        .expect("registered again");
    assert_eq!(second.client_id, "client-2");
    assert_eq!(second.client_secret.as_ref().map(Secret::expose), Some("secret-2"));

    let posts: Vec<Request> = server.requests().into_iter().filter(|r| r.method == "POST").collect();
    assert_eq!(posts.len(), 2);
    for (post, port) in posts.iter().zip([5555, 6666]) {
        assert_eq!(post.target, "/register");
        assert!(post.header("content-type").is_some_and(|v| v.starts_with("application/json")));
        assert_eq!(
            post.json(),
            json!({
                "client_name": "Pitwall",
                "redirect_uris": [format!("http://127.0.0.1:{port}/callback")],
                "grant_types": ["authorization_code", "refresh_token"],
                "response_types": ["code"],
                "token_endpoint_auth_method": "none"
            })
        );
    }
}

#[tokio::test]
async fn e408_abandoned_login_keeps_the_old_client() {
    let server = TestServer::start(|_r| Reply::status(404)).await;
    let flows = Flows::new(OAUTH_LOGIN_WAIT);
    // A login with a new client, left by the owner.
    let abandoned = flows.begin(
        "srv-a",
        discovery_of(&server, None),
        client("new-client", None),
        true,
        REDIRECT,
        NOW,
    );
    let abandoned_state = query_of(&abandoned.authorize_url)["state"].clone();
    // The next login of the same server, with the old client: it replaces the first flow.
    let next = flows.begin(
        "srv-a",
        discovery_of(&server, None),
        client("old-client", Some("old-secret")),
        false,
        REDIRECT,
        NOW,
    );
    assert_eq!(
        flows.take("srv-a", &abandoned.flow_id, &abandoned_state, NOW).err(),
        Some(OAuthError::FlowNotFound)
    );
    let next_state = query_of(&next.authorize_url)["state"].clone();
    let flow = flows.take("srv-a", &next.flow_id, &next_state, NOW).expect("the newer flow");
    assert_eq!(flow.client.client_id, "old-client");
    assert_eq!(flow.client.client_secret.as_ref().map(Secret::expose), Some("old-secret"));
    assert!(!flow.new_client, "the old client is not written again");

    // A flow with a new client says so: the engine writes it only at a good finish.
    let (_, flow) = begin_take(&flows, "srv-b", discovery_of(&server, None), client("new-client", None), true);
    assert!(flow.new_client);
    assert_eq!(flow.client.client_id, "new-client");
    assert!(server.requests().is_empty(), "a flow makes no request");
}

#[tokio::test]
async fn e408_authorize_url_members() {
    let server = TestServer::start(|_r| Reply::status(404)).await;
    let flows = Flows::new(OAUTH_LOGIN_WAIT);
    let found = discovery_of(&server, Some("read write"));
    let login = flows.begin("srv-1", found.clone(), client("client & co", None), false, REDIRECT, NOW);

    let (base, raw) = login.authorize_url.split_once('?').expect("a query");
    assert_eq!(base, found.authorization_endpoint);
    assert!(!raw.contains(' '), "each member is percent-encoded: {raw}");
    let query = query_of(&login.authorize_url);
    assert_eq!(
        names(&query),
        vec![
            "client_id",
            "code_challenge",
            "code_challenge_method",
            "redirect_uri",
            "resource",
            "response_type",
            "scope",
            "state"
        ]
    );
    assert_eq!(query["response_type"], "code");
    assert_eq!(query["client_id"], "client & co");
    assert_eq!(query["redirect_uri"], REDIRECT);
    assert_eq!(query["code_challenge_method"], "S256");
    assert_eq!(query["resource"], found.resource);
    assert_eq!(query["scope"], "read write");
    let challenge = &query["code_challenge"];
    assert_eq!(challenge.len(), 43, "base64url of 32 bytes with no padding");
    assert!(challenge.chars().all(|c| c.is_ascii_alphanumeric() || c == '-' || c == '_'));
    let state = &query["state"];
    assert_eq!(state.len(), 64);
    assert!(state.chars().all(|c| c.is_ascii_hexdigit() && !c.is_ascii_uppercase()));

    let id = &login.flow_id;
    assert_eq!(id.len(), 36);
    assert_eq!(id.chars().nth(14), Some('4'), "a UUID v4: {id}");
    assert!(id.chars().all(|c| c == '-' || c.is_ascii_digit() || ('a'..='f').contains(&c)));
    assert_eq!(login.expires_ms, NOW + OAUTH_LOGIN_WAIT.as_millis() as u64);

    // No scope: no `scope` member. Two flows have two verifiers and two states.
    let other = flows.begin("srv-2", discovery_of(&server, None), client("c2", None), false, REDIRECT, NOW);
    let other_query = query_of(&other.authorize_url);
    assert!(!other_query.contains_key("scope"));
    assert_ne!(other_query["state"], query["state"]);
    assert_ne!(other_query["code_challenge"], query["code_challenge"]);
    assert_ne!(other.flow_id, login.flow_id);

    let flow = flows.take("srv-1", &login.flow_id, state, NOW).expect("the flow");
    assert_eq!(flow.flow_id, login.flow_id);
    assert_eq!(flow.server_id, "srv-1");
    assert_eq!(flow.discovery, found);
    assert_eq!(flow.redirect_uri, REDIRECT);
    assert_eq!(flow.expires_ms, login.expires_ms);
}

#[tokio::test]
async fn e408_resource_has_no_query() {
    let marker = "q-marker-e408-a1b2";
    let server = TestServer::start(|r| match (r.method.as_str(), r.path()) {
        ("POST", "/mcp") => Reply::status(401),
        ("GET", p) if p == format!("{PRM}/mcp") => {
            Reply::json(&json!({"resource": format!("{}/mcp", r.origin), "authorization_servers": [r.origin]}))
        }
        ("GET", ASM) => Reply::json(&issuer_metadata(&r.origin, &r.origin)),
        ("POST", "/register") => Reply::json_status(201, &json!({"client_id": "c1"})),
        ("POST", "/token") => token_reply(json!({"access_token": "at", "token_type": "Bearer", "refresh_token": "rt", "expires_in": 60})),
        _ => Reply::status(404),
    })
    .await;
    let found = discover(&server.url(&format!("/mcp?token={marker}")), WAITS)
        .await
        .expect("discovered");
    assert_eq!(found.resource, server.url("/mcp"), "the server URL without its query");

    let new_client = register(&found, REDIRECT, WAITS).await.expect("registered");
    let flows = Flows::new(OAUTH_LOGIN_WAIT);
    let login = flows.begin("srv-1", found.clone(), new_client.clone(), true, REDIRECT, NOW);
    assert!(!login.authorize_url.contains(marker));
    assert_eq!(query_of(&login.authorize_url)["resource"], server.url("/mcp"));
    let state = query_of(&login.authorize_url)["state"].clone();
    let flow = flows.take("srv-1", &login.flow_id, &state, NOW).expect("the flow");
    let token = exchange(&flow, "code-1", NOW, WAITS).await.expect("a token");
    refresh(&found, &new_client, &token, NOW, WAITS).await.expect("a refresh");

    let requests = server.requests();
    for r in requests.iter().filter(|r| r.method == "GET" || r.path() != "/mcp") {
        assert!(!r.target.contains(marker), "no query in {}", r.target);
        assert!(!r.text().contains(marker), "no query in the body to {}", r.target);
    }
    let token_posts: Vec<&Request> = requests.iter().filter(|r| r.path() == "/token").collect();
    assert_eq!(token_posts.len(), 2);
    for post in token_posts {
        assert_eq!(form_of(post)["resource"], server.url("/mcp"));
    }
}

#[tokio::test]
async fn e408_state_mismatch_keeps_the_flow() {
    let server = TestServer::start(|_r| Reply::status(404)).await;
    let flows = Flows::new(OAUTH_LOGIN_WAIT);
    let login = flows.begin("srv-1", discovery_of(&server, None), client("c1", None), false, REDIRECT, NOW);
    let state = query_of(&login.authorize_url)["state"].clone();
    let wrong = "0".repeat(state.len());
    assert_eq!(
        flows.take("srv-1", &login.flow_id, &wrong, NOW).err(),
        Some(OAuthError::StateMismatch)
    );
    assert_eq!(flows.take("srv-1", &login.flow_id, "", NOW).err(), Some(OAuthError::StateMismatch));
    let flow = flows.take("srv-1", &login.flow_id, &state, NOW).expect("the flow stayed");
    assert_eq!(flow.flow_id, login.flow_id);
    // A flow that is taken is gone.
    assert_eq!(
        flows.take("srv-1", &login.flow_id, &state, NOW).err(),
        Some(OAuthError::FlowNotFound)
    );

    // A flow of another server is not found; an unknown flow is not found.
    let other = flows.begin("srv-2", discovery_of(&server, None), client("c2", None), false, REDIRECT, NOW);
    let other_state = query_of(&other.authorize_url)["state"].clone();
    assert_eq!(
        flows.take("srv-1", &other.flow_id, &other_state, NOW).err(),
        Some(OAuthError::FlowNotFound)
    );
    let error = flows
        .take("srv-2", "00000000-0000-4000-8000-000000000000", &other_state, NOW)
        .err()
        .expect("unknown");
    assert_eq!(error, OAuthError::FlowNotFound);
    assert_eq!(error.to_string(), "The login took too long, or the engine restarted. Log in again.");
}

#[tokio::test]
async fn e408_expired_flow_is_not_found() {
    let server = TestServer::start(|_r| Reply::status(404)).await;
    let wait = Duration::from_millis(100);
    let flows = Flows::new(wait);

    let begun = now_ms();
    let fresh = flows.begin("srv-1", discovery_of(&server, None), client("c1", None), false, REDIRECT, begun);
    assert_eq!(fresh.expires_ms, begun + 100);
    let fresh_state = query_of(&fresh.authorize_url)["state"].clone();
    flows
        .take("srv-1", &fresh.flow_id, &fresh_state, now_ms())
        .expect("a flow within its wait");

    let begun = now_ms();
    let old = flows.begin("srv-1", discovery_of(&server, None), client("c1", None), false, REDIRECT, begun);
    let old_state = query_of(&old.authorize_url)["state"].clone();
    tokio::time::sleep(wait + Duration::from_millis(50)).await;
    let error = flows.take("srv-1", &old.flow_id, &old_state, now_ms()).err().expect("expired");
    assert_eq!(error, OAuthError::FlowNotFound);
}

#[tokio::test]
async fn e408_flows_max_replaces_the_oldest() {
    let server = TestServer::start(|_r| Reply::status(404)).await;
    let flows = Flows::new(OAUTH_LOGIN_WAIT);
    let logins: Vec<(String, pb::McpLogin)> = (0..=OAUTH_FLOWS_MAX)
        .map(|i| {
            let id = format!("srv-{i}");
            let login = flows.begin(
                &id,
                discovery_of(&server, None),
                client("c1", None),
                false,
                REDIRECT,
                NOW + i as u64,
            );
            (id, login)
        })
        .collect();
    let state = |login: &pb::McpLogin| query_of(&login.authorize_url)["state"].clone();
    let (first_id, first) = &logins[0];
    assert_eq!(
        flows.take(first_id, &first.flow_id, &state(first), NOW).err(),
        Some(OAuthError::FlowNotFound),
        "the oldest is gone"
    );
    for (id, login) in &logins[1..] {
        flows.take(id, &login.flow_id, &state(login), NOW).expect("the newer flows stay");
    }
}

#[tokio::test]
async fn e408_exchange_sends_verifier_and_resource() {
    let count = Arc::new(AtomicU32::new(0));
    let counter = count.clone();
    let server = TestServer::start(move |r| match (r.method.as_str(), r.path()) {
        ("POST", "/token") => match counter.fetch_add(1, Ordering::SeqCst) {
            0 => token_reply(
                json!({"access_token": "at-1", "token_type": "bearer", "expires_in": 3600, "refresh_token": "rt-1", "scope": "read"}),
            ),
            1 => token_reply(json!({"access_token": "at-2", "token_type": "Bearer", "scope": "read"})),
            2 => token_reply(json!({"access_token": "at-3", "token_type": "mac", "scope": "read"})),
            3 => token_reply(json!({"token_type": "Bearer"})),
            _ => Reply::json_status(400, &json!({"error": "invalid_grant"})),
        },
        _ => Reply::status(404),
    })
    .await;
    let flows = Flows::new(OAUTH_LOGIN_WAIT);
    let found = discovery_of(&server, Some("read"));

    let (login, flow) = begin_take(&flows, "srv-1", found.clone(), client("c1", Some("cs-1")), false);
    let token = exchange(&flow, "code-1", NOW, WAITS).await.expect("a token");
    assert_eq!(token.access_token.expose(), "at-1");
    assert_eq!(token.refresh_token.as_ref().map(Secret::expose), Some("rt-1"));
    assert_eq!(token.expires_at_ms, NOW + 3_600_000);
    assert_eq!(token.scope, "read");

    let post = server
        .requests()
        .into_iter()
        .find(|r| r.path() == "/token")
        .expect("the token request");
    assert_eq!(post.method, "POST");
    let form = form_of(&post);
    assert_eq!(
        names(&form),
        vec![
            "client_id",
            "client_secret",
            "code",
            "code_verifier",
            "grant_type",
            "redirect_uri",
            "resource"
        ]
    );
    assert_eq!(form["grant_type"], "authorization_code");
    assert_eq!(form["code"], "code-1");
    assert_eq!(form["redirect_uri"], REDIRECT);
    assert_eq!(form["client_id"], "c1");
    assert_eq!(form["client_secret"], "cs-1");
    assert_eq!(form["resource"], found.resource);
    let verifier = &form["code_verifier"];
    assert_eq!(verifier.len(), 43);
    assert!(verifier.chars().all(|c| c.is_ascii_alphanumeric() || c == '-' || c == '_'));
    let challenge = query_of(&login.authorize_url)["code_challenge"].clone();
    assert_eq!(
        b64url(&sha2::Sha256::digest(verifier.as_bytes())),
        challenge,
        "the S256 challenge of the verifier"
    );

    // No secret: no `client_secret`; no `expires_in`: 0.
    let (_, flow) = begin_take(&flows, "srv-1", found.clone(), client("c1", None), false);
    let token = exchange(&flow, "code-2", NOW, WAITS).await.expect("a token");
    assert_eq!(token.expires_at_ms, 0);
    assert_eq!(token.refresh_token, None);
    let post = server
        .requests()
        .into_iter()
        .filter(|r| r.path() == "/token")
        .nth(1)
        .expect("the second request");
    assert!(!form_of(&post).contains_key("client_secret"));

    // Another token type, or no access token: the token request failed.
    for code in ["code-3", "code-4", "code-5"] {
        let (_, flow) = begin_take(&flows, "srv-1", found.clone(), client("c1", None), false);
        let error = exchange(&flow, code, NOW, WAITS).await.expect_err("a failed token request");
        assert!(matches!(error, OAuthError::TokenFailed { .. }), "{code}: {error:?}");
        assert_eq!(error.to_string(), "The token request failed.");
    }
}

fn old_token(expires_at_ms: u64) -> Token {
    Token {
        access_token: Secret::new("at-old".to_string()),
        refresh_token: Some(Secret::new("rt-old".to_string())),
        expires_at_ms,
        scope: "read".to_string(),
    }
}

#[tokio::test]
async fn e408_refresh_before_expiry() {
    let server = TestServer::start(|r| match (r.method.as_str(), r.path()) {
        ("POST", "/token") => token_reply(json!({"access_token": "at-new", "token_type": "Bearer", "expires_in": 120, "scope": "read"})),
        _ => Reply::status(404),
    })
    .await;
    let found = discovery_of(&server, Some("read"));
    // The token ends within `OAUTH_REFRESH_EARLY`.
    let near = NOW + OAUTH_REFRESH_EARLY.as_millis() as u64 - 1_000;
    let token = refresh(&found, &client("c1", Some("cs-1")), &old_token(near), NOW, WAITS)
        .await
        .expect("refreshed");
    assert_eq!(token.access_token.expose(), "at-new");
    assert_eq!(token.expires_at_ms, NOW + 120_000);
    assert_eq!(token.scope, "read");

    let posts: Vec<Request> = server.requests().into_iter().filter(|r| r.path() == "/token").collect();
    assert_eq!(posts.len(), 1);
    let form = form_of(&posts[0]);
    assert_eq!(
        names(&form),
        vec!["client_id", "client_secret", "grant_type", "refresh_token", "resource"]
    );
    assert_eq!(form["grant_type"], "refresh_token");
    assert_eq!(form["refresh_token"], "rt-old");
    assert_eq!(form["client_id"], "c1");
    assert_eq!(form["client_secret"], "cs-1");
    assert_eq!(form["resource"], found.resource);

    // Without a client secret, no `client_secret` member.
    refresh(&found, &client("c1", None), &old_token(near), NOW, WAITS)
        .await
        .expect("refreshed");
    let post = server
        .requests()
        .into_iter()
        .filter(|r| r.path() == "/token")
        .nth(1)
        .expect("the second request");
    assert!(!form_of(&post).contains_key("client_secret"));
}

#[tokio::test]
async fn e408_refresh_rotates_the_refresh_token() {
    let count = Arc::new(AtomicU32::new(0));
    let counter = count.clone();
    let server = TestServer::start(move |r| match (r.method.as_str(), r.path()) {
        ("POST", "/token") => match counter.fetch_add(1, Ordering::SeqCst) {
            0 => token_reply(
                json!({"access_token": "at-2", "token_type": "Bearer", "refresh_token": "rt-2", "expires_in": 60, "scope": "read"}),
            ),
            _ => token_reply(json!({"access_token": "at-3", "token_type": "Bearer", "expires_in": 60, "scope": "read"})),
        },
        _ => Reply::status(404),
    })
    .await;
    let found = discovery_of(&server, Some("read"));
    let rotated = refresh(&found, &client("c1", None), &old_token(NOW), NOW, WAITS)
        .await
        .expect("refreshed");
    assert_eq!(
        rotated.refresh_token.as_ref().map(Secret::expose),
        Some("rt-2"),
        "the new refresh token replaces the old one"
    );
    let kept = refresh(&found, &client("c1", None), &rotated, NOW, WAITS)
        .await
        .expect("refreshed again");
    assert_eq!(kept.access_token.expose(), "at-3");
    assert_eq!(
        kept.refresh_token.as_ref().map(Secret::expose),
        Some("rt-2"),
        "no new one: the old one stays"
    );
    let second = server
        .requests()
        .into_iter()
        .filter(|r| r.path() == "/token")
        .nth(1)
        .expect("the second request");
    assert_eq!(form_of(&second)["refresh_token"], "rt-2");

    // The form of the secret `oauth` (7.2), both ways.
    let secret = kept.to_secret();
    let value: Value = serde_json::from_str(secret.expose()).expect("JSON");
    assert_eq!(
        value,
        json!({"access_token": "at-3", "refresh_token": "rt-2", "expires_at_ms": NOW + 60_000, "scope": "read"})
    );
    let back = Token::from_secret(&secret).expect("reads its own form");
    assert_eq!(back.access_token.expose(), "at-3");
    assert_eq!(back.refresh_token.as_ref().map(Secret::expose), Some("rt-2"));
    assert_eq!(back.expires_at_ms, NOW + 60_000);
    assert_eq!(back.scope, "read");
    let client_secret = client("c1", Some("cs-1")).to_secret();
    assert_eq!(
        serde_json::from_str::<Value>(client_secret.expose()).expect("JSON"),
        json!({"client_id": "c1", "client_secret": "cs-1"})
    );
    let client_back = OAuthClient::from_secret(&client_secret).expect("reads its own form");
    assert_eq!(client_back.client_id, "c1");
    assert_eq!(client_back.client_secret.as_ref().map(Secret::expose), Some("cs-1"));
}

#[tokio::test]
async fn e408_refresh_400_means_login_again() {
    let server = TestServer::start(|r| match r.target.as_str() {
        "/t400" => Reply::json_status(400, &json!({"error": "invalid_grant"})),
        "/t401" => Reply::json_status(401, &json!({"error": "invalid_client"})),
        _ => Reply::status(404),
    })
    .await;
    for path in ["/t400", "/t401"] {
        let found = Discovery {
            token_endpoint: server.url(path),
            ..discovery_of(&server, None)
        };
        let error = refresh(&found, &client("c1", None), &old_token(NOW), NOW, WAITS)
            .await
            .expect_err("refused");
        assert_eq!(error, OAuthError::LoginAgain, "{path}");
        assert_eq!(error.to_string(), "The login expired. Log in again.");
    }

    // No refresh token: log in again, with no request.
    let before = server.requests().len();
    let no_refresh = Token {
        refresh_token: None,
        ..old_token(NOW)
    };
    let error = refresh(&discovery_of(&server, None), &client("c1", None), &no_refresh, NOW, WAITS)
        .await
        .expect_err("no refresh token");
    assert_eq!(error, OAuthError::LoginAgain);
    assert_eq!(server.requests().len(), before);

    // A network fault is not a refused login: the token stays usable later.
    let closed = closed_port().await;
    let gone = Discovery {
        token_endpoint: format!("http://127.0.0.1:{closed}/token"),
        ..discovery_of(&server, None)
    };
    let error = refresh(&gone, &client("c1", None), &old_token(NOW), NOW, WAITS)
        .await
        .expect_err("unreachable");
    assert!(matches!(error, OAuthError::Unreachable { .. }), "{error:?}");
    assert_eq!(error.to_string(), "The login server could not be reached.");
}

#[tokio::test]
async fn e408_one_refresh_at_a_time() {
    let slow = Duration::from_millis(300);
    let count = Arc::new(AtomicU32::new(0));
    let counter = count.clone();
    let server = TestServer::start(move |r| match (r.method.as_str(), r.path()) {
        ("POST", "/token") => {
            let n = counter.fetch_add(1, Ordering::SeqCst);
            token_reply(
                json!({"access_token": format!("at-{n}"), "token_type": "Bearer", "refresh_token": format!("rt-{n}"), "expires_in": 60}),
            )
            .delay(slow)
        }
        _ => Reply::status(404),
    })
    .await;
    let found = discovery_of(&server, None);
    let owner = client("c1", None);
    let token = old_token(NOW);
    let (a, b) = tokio::time::timeout(
        PATIENCE,
        futures_util::future::join(
            refresh(&found, &owner, &token, NOW, WAITS),
            refresh(&found, &owner, &token, NOW, WAITS),
        ),
    )
    .await
    .expect("both end in time");
    a.expect("the first refresh");
    b.expect("the second refresh");
    let posts: Vec<Request> = server.requests().into_iter().filter(|r| r.path() == "/token").collect();
    assert!(!posts.is_empty());
    if posts.len() == 2 {
        let gap = posts[1].received.duration_since(posts[0].received);
        assert!(
            gap >= slow - Duration::from_millis(50),
            "the second refresh waited for the first: {gap:?}"
        );
    }
}

/// F1E (finding 3): a server that accepts each refresh token once. Two
/// refreshes with one token both get a token; the old code posted the spent
/// token a second time and got `LoginAgain`.
#[tokio::test]
async fn e408_waiting_refresh_does_not_spend_a_rotated_token_again() {
    let spent = Arc::new(std::sync::Mutex::new(Vec::<String>::new()));
    let seen = spent.clone();
    let count = Arc::new(AtomicU32::new(0));
    let counter = count.clone();
    let server = TestServer::start(move |r| match (r.method.as_str(), r.path()) {
        ("POST", "/token") => {
            let given = form_of(r).get("refresh_token").cloned().unwrap_or_default();
            let mut spent = seen.lock().unwrap_or_else(std::sync::PoisonError::into_inner);
            if spent.contains(&given) {
                return Reply::json_status(400, &json!({"error": "invalid_grant"}));
            }
            spent.push(given);
            let n = counter.fetch_add(1, Ordering::SeqCst);
            token_reply(
                json!({"access_token": format!("at-{n}"), "token_type": "Bearer", "refresh_token": format!("rt-{n}"), "expires_in": 60}),
            )
            .delay(Duration::from_millis(200))
        }
        _ => Reply::status(404),
    })
    .await;
    let found = discovery_of(&server, None);
    let owner = client("c1", None);
    let token = old_token(NOW);
    let (a, b) = tokio::time::timeout(
        PATIENCE,
        futures_util::future::join(
            refresh(&found, &owner, &token, NOW, WAITS),
            refresh(&found, &owner, &token, NOW, WAITS),
        ),
    )
    .await
    .expect("both end in time");
    let a = a.expect("the first refresh");
    let b = b.expect("the second refresh is not logged out");
    assert_eq!(a.access_token.expose(), b.access_token.expose());
    assert_eq!(count.load(Ordering::SeqCst), 1, "one token request");

    // The new refresh token is not spent: it refreshes as usual.
    let next = refresh(&found, &owner, &b, NOW, WAITS).await.expect("the next refresh");
    assert_eq!(next.access_token.expose(), "at-1");
}

/// A valid JSON document of exactly `size` bytes.
fn padded(mut doc: Value, size: usize) -> String {
    doc["pad"] = json!("");
    let base = doc.to_string().len();
    doc["pad"] = json!("x".repeat(size - base));
    let text = doc.to_string();
    assert_eq!(text.len(), size);
    text
}

#[tokio::test]
async fn e408_body_above_max_fails() {
    let server = TestServer::start(|r| {
        let token = json!({"access_token": "at", "token_type": "Bearer", "refresh_token": "rt", "expires_in": 60});
        match r.target.as_str() {
            "/at" => Reply::bytes(200, "application/json", padded(token, OAUTH_BODY_MAX_BYTES).into_bytes()),
            "/above" => Reply::bytes(200, "application/json", padded(token, OAUTH_BODY_MAX_BYTES + 1).into_bytes()),
            _ => Reply::status(404),
        }
    })
    .await;
    let at = Discovery {
        token_endpoint: server.url("/at"),
        ..discovery_of(&server, None)
    };
    let token = refresh(&at, &client("c1", None), &old_token(NOW), NOW, WAITS)
        .await
        .expect("a body at the limit");
    assert_eq!(token.access_token.expose(), "at");
    let above = Discovery {
        token_endpoint: server.url("/above"),
        ..discovery_of(&server, None)
    };
    let error = refresh(&above, &client("c1", None), &old_token(NOW), NOW, WAITS)
        .await
        .expect_err("above the limit");
    assert!(matches!(error, OAuthError::TokenFailed { .. }), "{error:?}");

    // Discovery: an issuer's metadata above the limit is not used.
    let big = TestServer::start(|r| match (r.method.as_str(), r.path()) {
        ("POST", "/mcp") => Reply::status(401),
        ("GET", ASM) => Reply::bytes(
            200,
            "application/json",
            padded(issuer_metadata(&r.origin, &r.origin), OAUTH_BODY_MAX_BYTES + 1).into_bytes(),
        ),
        _ => Reply::status(404),
    })
    .await;
    assert!(discover(&big.url("/mcp"), WAITS).await.is_err());
}

fn assert_clean(error: &OAuthError, markers: &[&str]) {
    let (display, debug) = (error.to_string(), format!("{error:?}"));
    for marker in markers {
        assert!(!display.contains(marker), "{marker} in the Display: {display}");
        assert!(!debug.contains(marker), "{marker} in the Debug: {debug}");
    }
}

#[tokio::test]
async fn e408_errors_hold_no_secret() {
    let query = "q-marker-e408-91d0";
    let code = "code-marker-e408-55aa";
    let client_secret = "cs-marker-e408-17be";
    let refresh_token = "rt-marker-e408-c3f1";
    let access_token = "at-marker-e408-08e2";
    // The server echoes each body it gets, in an error.
    let server = TestServer::start(|r| match (r.method.as_str(), r.path()) {
        ("POST", "/mcp") => Reply::status(401),
        ("GET", p) if p == format!("{PRM}/mcp") => {
            Reply::json(&json!({"resource": format!("{}/other", r.origin), "authorization_servers": [r.origin]}))
        }
        ("POST", _) => Reply::bytes(400, "text/plain", r.body.clone()),
        _ => Reply::status(404),
    })
    .await;
    let mut markers = vec![query, code, client_secret, refresh_token, access_token];

    let error = discover(&server.url(&format!("/mcp?token={query}")), WAITS)
        .await
        .expect_err("a mismatch");
    assert!(matches!(error, OAuthError::Mismatch { .. }));
    assert_clean(&error, &markers);
    let closed = closed_port().await;
    let error = discover(&format!("http://127.0.0.1:{closed}/mcp?token={query}"), WAITS)
        .await
        .expect_err("unreachable");
    assert_clean(&error, &markers);

    let error = register(&discovery_of(&server, None), REDIRECT, WAITS)
        .await
        .expect_err("a failed registration");
    assert!(matches!(error, OAuthError::RegistrationFailed { .. }), "{error:?}");
    assert_eq!(error.to_string(), "The registration of Pitwall failed.");
    assert_clean(&error, &markers);

    let flows = Flows::new(OAUTH_LOGIN_WAIT);
    let (_, flow) = begin_take(
        &flows,
        "srv-1",
        discovery_of(&server, None),
        client("c1", Some(client_secret)),
        false,
    );
    let error = exchange(&flow, code, NOW, WAITS).await.expect_err("a failed token request");
    let verifier = server
        .requests()
        .into_iter()
        .find(|r| r.path() == "/token")
        .map(|r| form_of(&r)["code_verifier"].clone());
    let verifier = verifier.expect("the token request");
    markers.push(&verifier);
    assert_clean(&error, &markers);

    let token = Token {
        access_token: Secret::new(access_token.to_string()),
        refresh_token: Some(Secret::new(refresh_token.to_string())),
        expires_at_ms: NOW,
        scope: "read".to_string(),
    };
    let echo500 = TestServer::start(|r| Reply::bytes(500, "text/plain", r.body.clone())).await;
    let owner = client("c1", Some(client_secret));
    for found in [discovery_of(&server, None), discovery_of(&echo500, None)] {
        let error = refresh(&found, &owner, &token, NOW, WAITS).await.expect_err("a failed refresh");
        assert_clean(&error, &markers);
    }

    // The values hide in a `Debug` too.
    let debug = format!("{token:?} {owner:?}");
    for marker in [client_secret, refresh_token, access_token] {
        assert!(!debug.contains(marker), "{marker} in {debug}");
    }
}
