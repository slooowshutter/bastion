mod common;
mod support;

use bastion_net::devices::DeviceStore;
use bastion_protocol::ids::new_id;
use bastion_protocol::pb::{self, change_vault_pool::Action, command::Body, command_result::Result as Outcome};
use support::{P4World, app, cli, device};

#[tokio::test(flavor = "multi_thread")]
async fn e3152_inactive_removal_stays_on_the_approvers_host() -> Result<(), Box<dyn std::error::Error>> {
    let first = P4World::new().await;
    let second = P4World::new().await;
    let id = new_id();
    let owner = device(&id);
    let backup = new_id();
    let value = new_id();
    for host in [&first, &second] {
        let paths = host.paths();
        let id = id.clone();
        tokio::task::spawn_blocking(move || DeviceStore::open(&paths.devices_file())?.issue(&id, "Mac").map(|_| ())).await??;
        let vault = serde_json::json!({
            "keys": [],
            "pools": [{
                "provider_id": "openrouter", "endpoint": "", "primary_name": "Original",
                "order": ["primary", backup],
                "backups": [{"key_id": backup, "name": "Secondary", "value": value, "set_ms": 1}]
            }]
        });
        tokio::fs::write(host.paths().vault_file(), serde_json::to_vec(&vault)?).await?;
    }

    let remove = Body::ChangeVaultPool(pb::ChangeVaultPool {
        provider_id: "openrouter".into(),
        action: Some(Action::RemoveInactiveId(backup.clone())),
        ..Default::default()
    });
    for caller in [app(), cli()] {
        assert!(first.exec(&caller, remove.clone()).await.is_err());
    }
    let Ok(Outcome::Vault(reply)) = first.exec(&owner, remove.clone()).await else {
        return Err("the approver could not remove a backup".into());
    };
    assert!(reply.pools.is_empty() && reply.inactive_pools.is_empty());
    assert!(first.exec(&owner, remove).await.is_err());
    let Ok(Outcome::Vault(other)) = second.exec(&app(), Body::ListVault(pb::ListVault {})).await else {
        return Err("the second host's Vault did not load".into());
    };
    assert!(other.pools.is_empty());
    assert_eq!(other.inactive_pools.len(), 1);
    let pool = &other.inactive_pools[0];
    assert_eq!(pool.name, "OpenRouter");
    assert_eq!(pool.keys.len(), 1);
    assert_eq!(pool.keys[0].key_id, backup);
    assert!(pool.keys[0].masked.contains("••••") && !pool.keys[0].builtin);
    assert!(!format!("{other:?}").contains(&value));
    Ok(())
}
