mod common;

use common::codex_world::CodexWorld;

#[tokio::test(flavor = "multi_thread")]
async fn chat_activity_requests_codex_summaries_unless_the_project_has_configured_them() -> std::io::Result<()> {
    for configured in [false, true] {
        let c = CodexWorld::new("text", &["--hub-ready", "--only-hub"]).await;
        if configured {
            let folder = c.folder().join(".codex");
            tokio::fs::create_dir_all(&folder).await?;
            tokio::fs::write(folder.join("config.toml"), "model_reasoning_summary = \"none\"\n").await?;
        }
        let chat = c.chat().await;
        c.send(&chat.chat_id, "Reply with the single word pong").await;
        c.turns(&chat.chat_id, 1).await;
        let starts = c.chat_starts();
        assert_eq!(starts.len(), 1);
        let args = CodexWorld::argv(&starts[0]);
        let summary = args.windows(2).any(|pair| pair == ["-c", r#"model_reasoning_summary="auto""#]);
        assert_eq!(summary, !configured);
        assert_eq!(c.sent_requests(&chat.chat_id, "turn/start").len(), 1);
    }
    Ok(())
}
