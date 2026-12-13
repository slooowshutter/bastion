mod common;
mod support;

use bastion_net::devices::DeviceStore;
use bastion_protocol::ids::new_id;
use bastion_protocol::pb::{self, change_vault_pool::Action, command::Body, command_result::Result as Outcome};
use support::{P4World, cli, device, local_app};

#[tokio::test(flavor = "multi_thread")]
async fn e3223_only_a_current_local_approver_can_restore_the_missing_agent_once() -> Result<(), Box<dyn std::error::Error>> {
    let host = P4World::new().await;
    let owner = local_app();
    let id = owner.device_id.clone();
    let paths = host.paths();
    let devices = tokio::task::spawn_blocking(move || DeviceStore::open(&paths.devices_file())).await??;
    let current = devices.clone();
    tokio::task::spawn_blocking(move || current.issue(&id, "Mac").map(|_| ())).await??;
    let key = new_id();
    let agent = new_id();
    let command = |provider: &str, endpoint: &str| {
        Body::ChangeVaultPool(pb::ChangeVaultPool {
            provider_id: provider.into(),
            endpoint: endpoint.into(),
            action: Some(Action::ConfigureElevenlabs(pb::ConfigureElevenLabs {
                settings: Some(pb::SetVoiceKey {
                    api_key: key.clone(),
                    agent_id: agent.clone(),
                }),
                inactive: None,
            })),
        })
    };
    let setup = || command("elevenlabs", "");
    let shown = format!("{:?}", setup());
    assert!(!shown.contains(&key) && !shown.contains(&agent));
    for caller in [cli(), local_app(), device(&owner.device_id)] {
        assert!(host.exec(&caller, setup()).await.is_err());
    }
    assert!(host.exec(&owner, command("azure", "")).await.is_err());
    assert!(host.exec(&owner, command("elevenlabs", "other")).await.is_err());
    assert!(!tokio::fs::try_exists(host.paths().voice_file()).await?);
    let (a, b) = tokio::join!(host.exec(&owner, setup()), host.exec(&owner, setup()));
    assert_ne!(a.is_ok(), b.is_ok());
    let Ok(Outcome::Vault(reply)) = a.or(b) else {
        return Err("expected the masked Vault".into());
    };
    assert!(!reply.pools[0].keys[0].masked.is_empty());
    let printed = format!("{reply:?}");
    assert!(!printed.contains(&key) && !printed.contains(&agent));
    tokio::fs::remove_file(host.paths().voice_file()).await?;
    let id = owner.device_id.clone();
    tokio::task::spawn_blocking(move || devices.revoke(&id)).await??;
    assert!(host.exec(&owner, setup()).await.is_err());
    assert!(!tokio::fs::try_exists(host.paths().voice_file()).await?);
    Ok(())
}
