//! The calls to X (CONTRACTS-18.md 3.2, 3.3, 4.1, 4.3, 4.4), through the
//! HTTPS client of the outside MCP servers. Tokens go only in a header or a
//! form body; no log line and no error holds one.

use std::collections::HashSet;
use std::sync::atomic::{AtomicBool, Ordering};

use bastion_core::limits::{MCP_CONNECT_WAIT, OAUTH_BODY_MAX_BYTES, X_FIRST_PAGE, X_POST_JSON_MAX_BYTES};
use bastion_core::{EngineError, Secret};
use bastion_net::mcp_http::{self, HttpAnswer, HttpWaits};
use bastion_protocol::pb::ErrorCode;
use serde_json::Value;

use super::Setup;
use crate::engine::now_ms;

pub(super) const UNREACHABLE: &str = "X could not be reached.";
pub(super) const SIGN_IN_AGAIN: &str = "Sign in to X again.";

/// A connect and one answer: the wait of a request of OAuth.
const WAITS: HttpWaits = HttpWaits {
    connect: MCP_CONNECT_WAIT,
    answer: MCP_CONNECT_WAIT,
};

/// The most of one answer of the API: a page of `X_FIRST_PAGE` posts, each
/// at most what is kept of one post.
const ANSWER_MAX_BYTES: usize = X_FIRST_PAGE as usize * X_POST_JSON_MAX_BYTES;

/// Where the walk through the pages of X goes after `page`: its
/// `next_token`. `None` ends the walk: no `next_token`, a page with no
/// data, or a token this walk used already (`used`, which gets it), so a
/// walk never loops on what X sends.
pub(super) fn next_place(page: &Value, used: &mut HashSet<String>) -> Option<String> {
    if page["data"].as_array().is_none_or(Vec::is_empty) {
        return None;
    }
    let token = page["meta"]["next_token"].as_str().filter(|token| !token.is_empty())?;
    used.insert(token.to_string()).then(|| token.to_string())
}

/// The fields of a bookmark read (4.3), by X's new names. `author_id` and
/// `referenced_posts` are not in the `post.fields` of OpenAPI 2.175: they
/// come with the expansions of the same names. Its expansions have
/// `referenced_posts` and no `referenced_posts.id.author_id`.
const NEW_FIELDS: &str = "post.fields=article,attachments,card_uri,conversation_id,created_at,display_text_range,edit_controls,entities,lang,note_post,possibly_sensitive,public_metrics,reply_settings,source\
&expansions=author_id,attachments.media_keys,referenced_posts";

/// The same by the old names, which older answers and clients use.
const OLD_FIELDS: &str = "tweet.fields=article,attachments,author_id,card_uri,conversation_id,created_at,display_text_range,edit_controls,entities,lang,note_tweet,possibly_sensitive,public_metrics,referenced_tweets,reply_settings,source\
&expansions=author_id,attachments.media_keys,referenced_tweets.id,referenced_tweets.id.author_id";

/// The fields of the users and the media, the same by both names.
const USER_MEDIA_FIELDS: &str = "user.fields=name,username,profile_image_url,verified,verified_type,protected\
&media.fields=media_key,type,url,preview_image_url,width,height,duration_ms,alt_text,variants,public_metrics";

/// The words of a 400 that names one of the new names: X does not know
/// them, and the old ones are tried. Not `expansions`: both names send it.
const NEW_NAMES: [&str; 3] = ["post.fields", "note_post", "referenced_posts"];

/// A call to X that did not give what was asked.
#[derive(Debug)]
pub(super) enum Failure {
    /// No answer, an answer too slow or too large, or a 5xx.
    Unreachable,
    /// Any other answer than a 200: its status, X's own words, and for a 429
    /// the time X gives in `x-rate-limit-reset` (seconds since 1970).
    Status { status: u16, said: String, reset: Option<i64> },
}

impl Failure {
    /// The error of a sign-in (3.2 step 4).
    pub(super) fn sign_in_error(&self) -> EngineError {
        match self {
            Failure::Unreachable => EngineError::new(ErrorCode::ToolFailed, UNREACHABLE),
            Failure::Status { said, .. } => EngineError::new(ErrorCode::ToolFailed, format!("X said: {said}")),
        }
    }
}

/// What the token address gave (3.3).
pub(super) struct Tokens {
    pub access_token: Secret,
    /// `None`: X sent no new one, and the one in use stays.
    pub refresh_token: Option<Secret>,
    pub expires_ms: i64,
}

/// The account of a token (3.2 step 4).
pub(super) struct User {
    pub user_id: String,
    pub username: String,
    pub name: String,
    pub profile_image_url: String,
    pub verified: bool,
}

/// `text` as a value of a URL query: every byte other than
/// `A-Z a-z 0-9 - . _ ~` as `%XX`.
pub(super) fn query_value(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    for byte in text.bytes() {
        if byte.is_ascii_alphanumeric() || b"-._~".contains(&byte) {
            out.push(char::from(byte));
        } else {
            out.push_str(&format!("%{byte:02X}"));
        }
    }
    out
}

/// A form body: each name and value as a URL query value, joined by `&`.
fn form(members: &[(&str, &str)]) -> Vec<u8> {
    members
        .iter()
        .map(|(name, value)| format!("{name}={}", query_value(value)))
        .collect::<Vec<_>>()
        .join("&")
        .into_bytes()
}

/// One request. `HttpError` names the origin and the path, never the query
/// or a header: it goes to the log.
async fn request(
    setup: &Setup,
    method: &str,
    url: &str,
    headers: &[(&str, &str)],
    body: Option<Vec<u8>>,
    max_bytes: usize,
) -> Result<HttpAnswer, Failure> {
    match mcp_http::request(method, url, headers, body, max_bytes, WAITS, setup.loopback()).await {
        Ok(answer) if answer.status >= 500 => {
            tracing::warn!(status = answer.status, "X answered with an error of its own");
            Err(Failure::Unreachable)
        }
        Ok(answer) => Ok(answer),
        Err(error) => {
            tracing::warn!(?error, "X could not be reached");
            Err(Failure::Unreachable)
        }
    }
}

/// The JSON of a 200, else the failure with X's words.
fn json_of(answer: HttpAnswer) -> Result<Value, Failure> {
    if answer.status == 200
        && let Ok(value) = serde_json::from_slice::<Value>(&answer.body)
    {
        return Ok(value);
    }
    let reset = answer
        .headers
        .iter()
        .find(|(name, _)| name == "x-rate-limit-reset")
        .and_then(|(_, value)| value.trim().parse().ok());
    Err(Failure::Status {
        status: answer.status,
        said: said(&answer),
        reset,
    })
}

/// X's own words in an answer that is not what was asked: the
/// `error_description` or `error` of OAuth, the `detail` or `title` of the
/// API, the message of its first error, else the status. One line.
fn said(answer: &HttpAnswer) -> String {
    let value: Value = serde_json::from_slice(&answer.body).unwrap_or(Value::Null);
    let words = [
        &value["error_description"],
        &value["error"],
        &value["detail"],
        &value["title"],
        &value["errors"][0]["message"],
    ]
    .into_iter()
    .find_map(|text| text.as_str().map(str::trim).filter(|text| !text.is_empty()));
    match words {
        Some(words) => words.lines().next().unwrap_or(words).to_string(),
        None => format!("HTTP {}", answer.status),
    }
}

/// A POST of a form to the token address, and the tokens of its answer.
async fn token_request(setup: &Setup, members: &[(&str, &str)]) -> Result<Tokens, Failure> {
    let url = format!("{}/2/oauth2/token", setup.api);
    let headers = [
        ("content-type", "application/x-www-form-urlencoded"),
        ("accept", "application/json"),
    ];
    let answer = request(setup, "POST", &url, &headers, Some(form(members)), OAUTH_BODY_MAX_BYTES).await?;
    let status = answer.status;
    let value = json_of(answer)?;
    let text = |name: &str| {
        value[name]
            .as_str()
            .filter(|text| !text.is_empty())
            .map(|text| Secret::new(text.to_string()))
    };
    let Some(access_token) = text("access_token") else {
        return Err(Failure::Status {
            status,
            said: "no access token in the answer".into(),
            reset: None,
        });
    };
    // X's tokens last two hours; an answer with no `expires_in` is taken as one of those.
    let expires_in = value["expires_in"].as_i64().unwrap_or(7_200);
    Ok(Tokens {
        access_token,
        refresh_token: text("refresh_token"),
        expires_ms: now_ms() as i64 + expires_in.saturating_mul(1_000),
    })
}

/// The token of a code (3.2 step 4): a public client, so the Client ID is
/// in the form and no secret anywhere.
pub(super) async fn exchange_code(
    setup: &Setup,
    client_id: &Secret,
    code: &Secret,
    verifier: &Secret,
    redirect_uri: &str,
) -> Result<Tokens, EngineError> {
    let members = [
        ("code", code.expose()),
        ("grant_type", "authorization_code"),
        ("client_id", client_id.expose()),
        ("redirect_uri", redirect_uri),
        ("code_verifier", verifier.expose()),
    ];
    token_request(setup, &members).await.map_err(|failure| failure.sign_in_error())
}

/// A new access token, and the new refresh token that replaces the one sent (3.3).
pub(super) async fn refresh(setup: &Setup, client_id: &Secret, refresh_token: &Secret) -> Result<Tokens, Failure> {
    let members = [
        ("grant_type", "refresh_token"),
        ("refresh_token", refresh_token.expose()),
        ("client_id", client_id.expose()),
    ];
    token_request(setup, &members).await
}

/// One GET of the API with the token.
async fn get_answer(setup: &Setup, url: &str, access_token: &Secret) -> Result<HttpAnswer, Failure> {
    let bearer = format!("Bearer {}", access_token.expose());
    let headers = [("authorization", bearer.as_str()), ("accept", "application/json")];
    request(setup, "GET", url, &headers, None, ANSWER_MAX_BYTES).await
}

/// One GET of the API with the token, and its JSON.
async fn get(setup: &Setup, url: &str, access_token: &Secret) -> Result<Value, Failure> {
    json_of(get_answer(setup, url, access_token).await?)
}

/// The account of the token (3.2 step 4).
pub(super) async fn read_me(setup: &Setup, access_token: &Secret) -> Result<User, EngineError> {
    let url = format!(
        "{}/2/users/me?user.fields=name,username,profile_image_url,verified,verified_type",
        setup.api
    );
    let value = get(setup, &url, access_token).await.map_err(|failure| failure.sign_in_error())?;
    let data = &value["data"];
    let text = |name: &str| data[name].as_str().unwrap_or_default().to_string();
    if text("id").is_empty() {
        return Err(EngineError::new(ErrorCode::ToolFailed, "X said: no account in the answer"));
    }
    Ok(User {
        user_id: text("id"),
        username: text("username"),
        name: text("name"),
        profile_image_url: text("profile_image_url"),
        verified: data["verified"].as_bool().unwrap_or(false),
    })
}

/// One read of the bookmarks of `user_id` (4.1), `max_results` from the
/// place `pagination_token` (none: the newest), with the fields of 4.3. A
/// 400 that names a new name is read once more with the old names, which
/// stay for every later read of this engine (`old_names`).
pub(super) async fn bookmarks(
    setup: &Setup,
    old_names: &AtomicBool,
    user_id: &str,
    access_token: &Secret,
    max_results: u32,
    pagination_token: Option<&str>,
) -> Result<Value, Failure> {
    let mut url = format!("{}/2/users/{}/bookmarks?max_results={max_results}", setup.api, query_value(user_id));
    if let Some(token) = pagination_token {
        url.push_str(&format!("&pagination_token={}", query_value(token)));
    }
    read_posts(setup, old_names, access_token, &url).await
}

/// Missing ancestors use the same fields and expansions as bookmarks.
pub(super) async fn lookup(setup: &Setup, old_names: &AtomicBool, access_token: &Secret, ids: &[String]) -> Result<Value, Failure> {
    let url = format!("{}/2/tweets?ids={}", setup.api, ids.join(","));
    read_posts(setup, old_names, access_token, &url).await
}

async fn read_posts(setup: &Setup, old_names: &AtomicBool, access_token: &Secret, url: &str) -> Result<Value, Failure> {
    loop {
        let old = old_names.load(Ordering::SeqCst);
        let url = format!("{url}&{}&{USER_MEDIA_FIELDS}", if old { OLD_FIELDS } else { NEW_FIELDS });
        let answer = get_answer(setup, &url, access_token).await?;
        // X names the parameter or the field in the message of an error, not in its `detail`.
        let body = String::from_utf8_lossy(&answer.body);
        if answer.status != 400 || old || !NEW_NAMES.iter().any(|name| body.contains(name)) {
            return json_of(answer);
        }
        tracing::warn!(said = %said(&answer), "X refused the new field names: the old ones from now on");
        old_names.store(true, Ordering::SeqCst);
    }
}

/// One read of the folders of `user_id` (4.4 step 1), 100 at a time.
pub(super) async fn folders(setup: &Setup, user_id: &str, access_token: &Secret, pagination_token: Option<&str>) -> Result<Value, Failure> {
    let mut url = format!(
        "{}/2/users/{}/bookmarks/folders?max_results={X_FIRST_PAGE}",
        setup.api,
        query_value(user_id)
    );
    if let Some(token) = pagination_token {
        url.push_str(&format!("&pagination_token={}", query_value(token)));
    }
    get(setup, &url, access_token).await
}

/// One read of the posts of a folder (4.4 step 2): their IDs only.
pub(super) async fn folder_posts(
    setup: &Setup,
    user_id: &str,
    access_token: &Secret,
    folder_id: &str,
    max_results: u32,
    pagination_token: Option<&str>,
) -> Result<Value, Failure> {
    let mut url = format!(
        "{}/2/users/{}/bookmarks/folders/{}?max_results={max_results}",
        setup.api,
        query_value(user_id),
        query_value(folder_id)
    );
    if let Some(token) = pagination_token {
        url.push_str(&format!("&pagination_token={}", query_value(token)));
    }
    get(setup, &url, access_token).await
}

#[cfg(test)]
mod tests {
    use serde_json::json;

    use super::*;

    #[test]
    fn e1801_a_walk_ends_at_a_used_token_or_a_page_with_no_data() {
        let mut used = HashSet::from(["start".to_string()]);
        let page = |data: Value, next: Value| json!({"data": data, "meta": {"next_token": next}});
        assert_eq!(
            next_place(&page(json!([{"id": "1"}]), json!("t1")), &mut used).as_deref(),
            Some("t1")
        );
        assert_eq!(next_place(&page(json!([{"id": "2"}]), json!("t1")), &mut used), None, "t1 again");
        assert_eq!(
            next_place(&page(json!([{"id": "2"}]), json!("start")), &mut used),
            None,
            "the first place"
        );
        assert_eq!(next_place(&page(json!([]), json!("t2")), &mut used), None, "no data");
        assert_eq!(
            next_place(&json!({"meta": {"next_token": "t3"}}), &mut used),
            None,
            "no data at all"
        );
        assert_eq!(next_place(&page(json!([{"id": "3"}]), json!("")), &mut used), None);
        assert_eq!(next_place(&json!({"data": [{"id": "4"}]}), &mut used), None, "the last page");
        assert_eq!(
            next_place(&page(json!([{"id": "5"}]), json!("t2")), &mut used).as_deref(),
            Some("t2")
        );
    }
}
