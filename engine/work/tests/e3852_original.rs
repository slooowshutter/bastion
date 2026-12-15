mod common;
mod support;

use bastion_net::devices::DeviceStore;
use bastion_protocol::ids::new_id;
use bastion_protocol::pb::{self, change_vault_pool::Action, command::Body, command_result::Result as Outcome};
use bastion_term::registry::Caller;
use support::{P4World, app, cli, connection};

#[tokio::test(flavor = "multi_thread")]
async fn e3852_only_one_approver_can_replace_the_observed_original() -> Result<(), Box<dyn std::error::Error>> {
    let world = P4World::new().await;
    let approver = || -> Result<Caller, Box<dyn std::error::Error>> {
        let device_id = new_id();
        DeviceStore::open(&world.paths().devices_file())?.issue(&device_id, "Device")?;
        Ok(Caller {
            device_id,
            local: false,
            connection: connection(),
            peer_pid: None,
        })
    };
    let first = approver()?;
    let second = approver()?;
    let set = Body::SetVaultKey(pb::SetVaultKey {
        name: "Service".into(),
        value: new_id(),
        ..Default::default()
    });
    let Ok(Outcome::Vault(shown)) = world.exec(&first, set).await else {
        return Err("missing initial Vault".into());
    };
    assert!(shown.checked_original_edits);
    let pool = &shown.pools[0];
    let update = |value: &str| {
        Body::ChangeVaultPool(pb::ChangeVaultPool {
            provider_id: pool.provider_id.clone(),
            endpoint: String::new(),
            action: Some(Action::ReplaceOriginal(pb::ReplaceVaultOriginal {
                expected: Some(pool.clone()),
                replacement: Some(pb::SetVaultKey {
                    key_id: pool.provider_id.clone(),
                    value: value.to_owned(),
                    ..Default::default()
                }),
            })),
        })
    };
    let left = new_id();
    let right = new_id();
    assert!(!format!("{:?}", update(&left)).contains(&left));
    for denied in [cli(), app()] {
        assert!(world.exec(&denied, update(&left)).await.is_err());
    }
    let (a, b) = tokio::join!(world.exec(&first, update(&left)), world.exec(&second, update(&right)));
    let (saved, error) = match (a, b) {
        (Ok(Outcome::Vault(saved)), Err(error)) | (Err(error), Ok(Outcome::Vault(saved))) => (saved, error),
        _ => return Err("expected exactly one accepted replacement".into()),
    };
    let masked = format!("{saved:?} {error:?}");
    assert!(!masked.contains(&left) && !masked.contains(&right));
    assert_eq!(saved.pools[0].name, pool.name);
    assert!(saved.pools[0].keys[0].set_ms > pool.keys[0].set_ms);
    let Ok(Outcome::Vault(current)) = world.exec(&first, Body::ListVault(pb::ListVault {})).await else {
        return Err("missing refreshed Vault".into());
    };
    assert_eq!(current, saved);
    Ok(())
}
