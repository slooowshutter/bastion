mod common;
mod support;

use bastion_net::devices::DeviceStore;
use bastion_protocol::ids::new_id;
use bastion_protocol::pb::{self, ErrorCode, command::Body};
use support::{P4World, device};

#[test]
fn e3120_a_slow_provider_check_does_not_hold_up_other_commands() {
    let rule = Body::ChangeVaultPool(pb::ChangeVaultPool::default()).rule();
    assert!(rule.beside && rule.needs_approver && !rule.stored);
}

#[tokio::test(flavor = "multi_thread")]
async fn e3120_a_failed_provider_read_never_overwrites_other_settings() -> Result<(), Box<dyn std::error::Error>> {
    let host = P4World::new().await;
    let id = new_id();
    let owner = device(&id);
    let paths = host.paths();
    tokio::task::spawn_blocking(move || DeviceStore::open(&paths.devices_file())?.issue(&id, "Mac").map(|_| ())).await??;
    let file = host.paths().voice_providers_file();
    let marker = new_id();
    let malformed = serde_json::json!({"azure": marker, "legacy_off": true}).to_string();
    tokio::fs::write(&file, &malformed).await?;
    for provider_id in ["openrouter", "azure"] {
        let remove = Body::RemoveVoiceProvider(pb::RemoveVoiceProvider {
            provider_id: provider_id.into(),
        });
        let Err(error) = host.exec(&owner, remove).await else {
            return Err("unreadable provider file was replaced".into());
        };
        assert_eq!(error.code(), ErrorCode::FailedPrecondition);
        assert!(!error.message.contains(&marker));
        assert!(tokio::fs::read_to_string(&file).await? == malformed);
    }
    Ok(())
}
