//! Bookmark context, through a real sync against a loopback X.

mod common;
mod support;

use std::sync::atomic::{AtomicBool, Ordering};

use bastion_core::limits::{X_LOGIN_WAIT, X_SYNC_WAIT};
use bastion_protocol::ids::new_id;
use bastion_protocol::pb::{ListXPosts, SyncX, XPosts, XSync, command::Body, command_result::Result as Outcome};
use serde_json::{Value, json};
use support::P4World;
use support::http::{HttpServer, Reply};

async fn signed_in(server: &HttpServer) -> std::io::Result<P4World> {
    let world = P4World::new().await;
    let account = json!({"user_id": "42", "access_token": new_id(), "expires_ms": i64::MAX});
    tokio::fs::write(world.paths().state().join("x.json"), account.to_string()).await?;
    world.engine.set_x_setup(
        &server.origin(),
        &server.origin(),
        &world.top.join("unused"),
        X_LOGIN_WAIT,
        X_SYNC_WAIT,
    );
    Ok(world)
}

async fn sync(world: &P4World) -> XSync {
    match world.run(Body::SyncX(SyncX {})).await {
        Ok(Outcome::XSync(sync)) => sync,
        other => panic!("sync failed: {other:?}"),
    }
}

async fn list(world: &P4World) -> XPosts {
    match world.run(Body::ListXPosts(ListXPosts::default())).await {
        Ok(Outcome::XPosts(posts)) => posts,
        other => panic!("list failed: {other:?}"),
    }
}

fn lookups(server: &HttpServer) -> Vec<String> {
    server
        .requests()
        .into_iter()
        .filter(|request| request.path() == "/2/tweets")
        .map(|request| {
            request
                .target
                .split(['?', '&'])
                .find_map(|part| part.strip_prefix("ids="))
                .unwrap_or_default()
                .to_owned()
        })
        .collect()
}

#[tokio::test]
async fn e1801_follows_reposts_quotes_and_replies_only_for_their_bookmark() -> Result<(), Box<dyn std::error::Error>> {
    let server = HttpServer::start(|request| match request.path() {
        "/2/users/42/bookmarks" => Reply::json(&json!({
            "data": [
                {"id":"10", "text":"repost", "referenced_posts":[{"type":"reposted","id":"9"}]},
                {"id":"8", "text":"reply", "referenced_posts":[{"type":"replied_to","id":"6"}]},
                {"id":"7", "text":"unrelated"}
            ],
            "includes":{"posts":[
                {"id":"9","text":"both", "referenced_posts":[{"type":"quoted","id":"5"},{"type":"replied_to","id":"6"}]},
                {"id":"5"},
                {"id":"99","text":"unrelated","referenced_posts":[{"type":"quoted","id":"98"}]}
            ]}
        })),
        "/2/tweets" if request.target.contains("ids=4&") => Reply::json(&json!({
            "data":[{"id":"4","text":"root","author_id":"40","attachments":{"media_keys":["3_4"]},
                     "referenced_posts":[{"type":"quoted","id":"5"}]}],
            "includes":{"users":[{"id":"40","username":"root"},{"id":"41"}],"media":[{"media_key":"3_4"},{"media_key":"3_8"}]}
        })),
        "/2/tweets" => Reply::json(&json!({
            "data":[{"id":"5","text":"quote","referenced_posts":[{"type":"replied_to","id":"4"}]},
                    {"id":"6","text":"other branch"}]
        })),
        _ => Reply::json(&json!({})),
    })
    .await;
    let world = signed_in(&server).await?;
    let first = sync(&world).await;
    assert_eq!((first.new_posts, first.reads), (3, 6));
    let posts = list(&world).await;
    assert_eq!(posts.posts.iter().map(|p| p.post_id.as_str()).collect::<Vec<_>>(), ["10", "8", "7"]);
    let first: Value = serde_json::from_str(&posts.posts[0].json)?;
    let mut ids = first["includes"]["posts"]
        .as_array()
        .expect("references")
        .iter()
        .map(|p| p["id"].as_str())
        .collect::<Vec<_>>();
    ids.sort();
    assert_eq!(ids, [Some("4"), Some("5"), Some("6"), Some("9")]);
    assert_eq!(first["includes"]["users"], json!([{"id":"40","username":"root"}]));
    assert_eq!(first["includes"]["media"], json!([{"media_key":"3_4"}]));
    assert!(posts.posts[0].media.is_empty());
    let second: Value = serde_json::from_str(&posts.posts[1].json)?;
    assert_eq!(second["includes"], json!({"posts":[{"id":"6","text":"other branch"}]}));
    let third: Value = serde_json::from_str(&posts.posts[2].json)?;
    assert_eq!(third["includes"], json!({}));
    assert_eq!(sync(&world).await.new_posts, 0);
    let calls = lookups(&server);
    assert_eq!(calls.len(), 2);
    assert!(matches!(calls[0].as_str(), "5,6" | "6,5"));
    assert_eq!(calls[1], "4");
    Ok(())
}

#[tokio::test]
async fn e1801_old_names_partial_results_and_shared_ancestors_across_pages() -> Result<(), Box<dyn std::error::Error>> {
    let server = HttpServer::start(|request| match request.path() {
        "/2/users/42/bookmarks" if request.target.contains("pagination_token=next") => Reply::json(&json!({
            "data":[{"id":"20","referenced_tweets":[{"type":"quoted","id":"15"},{"type":"replied_to","id":"16"}]}]
        })),
        "/2/users/42/bookmarks" => Reply::json(&json!({
            "data":[{"id":"21","referenced_tweets":[{"type":"retweeted","id":"15"},{"type":"replied_to","id":"16"},
                {"type":"quoted","id":"1&ids=2"},{"type":"unrelated","id":"3"}]}],
            "meta":{"next_token":"next"}
        })),
        "/2/tweets" if request.target.contains("post.fields=") => Reply::json_status(400, &json!({"detail":"unknown post.fields"})),
        "/2/tweets" => Reply::json(&json!({
            "data":[{"id":"15","text":"shared","referenced_tweets":[{"type":"replied_to","id":"14"}]}],
            "includes":{"tweets":[{"id":"14","text":"parent"}]},
            "errors":[{"resource_id":"16","title":"Not Found Error"}]
        })),
        _ => Reply::json(&json!({})),
    })
    .await;
    let world = signed_in(&server).await?;
    let result = sync(&world).await;
    assert_eq!((result.new_posts, result.reads), (2, 3));
    let calls = lookups(&server);
    assert_eq!(calls.len(), 2);
    assert!(matches!(calls[0].as_str(), "15,16" | "16,15"));
    assert_eq!(calls[0], calls[1]);
    let requests = server.requests();
    assert!(
        requests
            .iter()
            .any(|r| r.path() == "/2/tweets" && r.target.contains("tweet.fields=") && r.header("authorization").is_some())
    );
    assert!(
        requests
            .iter()
            .any(|r| r.target.contains("pagination_token=next") && r.target.contains("tweet.fields="))
    );
    for post in list(&world).await.posts {
        let saved: Value = serde_json::from_str(&post.json)?;
        assert!(saved["includes"].get("posts").is_none());
        assert_eq!(saved["includes"]["tweets"][0]["id"], "15");
        assert_eq!(saved["includes"]["tweets"][1]["id"], "14");
    }
    Ok(())
}

#[tokio::test]
async fn e1801_lookup_rate_limit_keeps_the_page_and_resumes_at_the_next_bookmark() -> Result<(), Box<dyn std::error::Error>> {
    let server = HttpServer::start(|request| match request.path() {
        "/2/users/42/bookmarks" if request.target.contains("pagination_token=older") => {
            Reply::json(&json!({"data":[{"id":"1","text":"older"}]}))
        }
        "/2/users/42/bookmarks" => Reply::json(&json!({
            "data":[{"id":"5","referenced_posts":[{"type":"quoted","id":"4"}]},{"id":"3","text":"also on this page"}],
            "includes":{"posts":[{"id":"4","text":"quote","referenced_posts":[{"type":"replied_to","id":"2"}]}]},
            "meta":{"next_token":"older"}
        })),
        "/2/tweets" => Reply::status(429),
        _ => Reply::json(&json!({})),
    })
    .await;
    let world = signed_in(&server).await?;
    let partial = sync(&world).await;
    assert_eq!(partial.new_posts, 2);
    assert_eq!(partial.account.expect("account").problem, "X asks to wait.");
    let result = sync(&world).await;
    assert_eq!(result.new_posts, 1);
    let posts = list(&world).await;
    assert_eq!(posts.posts.iter().map(|p| p.post_id.as_str()).collect::<Vec<_>>(), ["5", "3", "1"]);
    let saved: Value = serde_json::from_str(&posts.posts[0].json)?;
    assert_eq!(saved["includes"]["posts"][0]["id"], "4");
    assert_eq!(lookups(&server), ["2"]);
    Ok(())
}

#[tokio::test]
async fn e1801_reuses_a_bookmarked_parent_and_its_context_without_rereading_x() -> Result<(), Box<dyn std::error::Error>> {
    let first = AtomicBool::new(true);
    let server = HttpServer::start(move |request| match request.path() {
        "/2/users/42/bookmarks" if first.swap(false, Ordering::SeqCst) => Reply::json(&json!({
            "data":[{"id":"2","text":"saved","referenced_posts":[{"type":"replied_to","id":"1"}]}],
            "includes":{"posts":[{"id":"1","text":"original"}]}
        })),
        "/2/users/42/bookmarks" => Reply::json(&json!({
            "data":[{"id":"3","text":"new","referenced_posts":[{"type":"quoted","id":"2"}]}]
        })),
        _ => Reply::json(&json!({})),
    })
    .await;
    let world = signed_in(&server).await?;
    assert_eq!(sync(&world).await.new_posts, 1);
    let result = sync(&world).await;
    assert_eq!((result.new_posts, result.reads), (1, 1));
    assert!(lookups(&server).is_empty());
    let posts = list(&world).await;
    let saved: Value = serde_json::from_str(&posts.posts[0].json)?;
    assert_eq!(saved["includes"]["posts"][0]["text"], "saved");
    assert_eq!(saved["includes"]["posts"][1]["text"], "original");
    Ok(())
}
