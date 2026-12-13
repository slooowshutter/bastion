mod common;
mod support;

use bastion_net::devices::DeviceStore;
use bastion_protocol::ids::new_id;
use bastion_protocol::pb::{self, change_vault_pool::Action, command::Body, command_result::Result as Outcome};
use bastion_term::registry::Caller;
use std::os::unix::fs::PermissionsExt;
use support::{P4World, app, cli, connection};

fn owner(world: &P4World) -> Result<Caller, Box<dyn std::error::Error>> {
    let device_id = new_id();
    DeviceStore::open(&world.paths().devices_file())?.issue(&device_id, "Device")?;
    Ok(Caller {
        device_id,
        local: false,
        connection: connection(),
        peer_pid: None,
    })
}

async fn vault(world: &P4World, mac: &Caller, command: Body) -> pb::Vault {
    let Ok(Outcome::Vault(vault)) = world.exec(mac, command).await else {
        panic!("expected a Vault reply");
    };
    vault
}

fn update(provider: &str, action: Action) -> Body {
    Body::ChangeVaultPool(pb::ChangeVaultPool {
        provider_id: provider.into(),
        endpoint: String::new(),
        action: Some(action),
    })
}

fn save(id: &str, name: &str, value: &str) -> Action {
    Action::Save(pb::SetVaultKey {
        key_id: id.into(),
        name: name.into(),
        value: value.into(),
    })
}

fn add() -> Body {
    Body::SetVaultKey(pb::SetVaultKey {
        key_id: String::new(),
        name: "Service".into(),
        value: new_id(),
    })
}

#[tokio::test(flavor = "multi_thread")]
async fn e3120_orders_and_renames_masked_keys_then_removes_them() -> Result<(), Box<dyn std::error::Error>> {
    let world = P4World::new().await;
    let mac = owner(&world)?;
    let first = vault(&world, &mac, add()).await;
    let id = first.pools[0].provider_id.clone();
    let marker = new_id();
    let request = update(&id, save("", "Second", &marker));
    assert!(!format!("{request:?}").contains(&marker));
    let added = vault(&world, &mac, request).await;
    assert!(!format!("{added:?}").contains(&marker));
    assert_eq!(added.keys, first.keys);
    let backup = added.pools[0].keys[1].key_id.clone();
    let order = Action::Order(pb::VaultKeyOrder {
        previous_ids: vec!["primary".into(), backup.clone()],
        key_ids: vec![backup.clone(), "primary".into()],
    });
    vault(&world, &mac, update(&id, order.clone())).await;
    world.refused(&mac, update(&id, order)).await;
    world
        .refused(
            &mac,
            Body::SetVaultKey(pb::SetVaultKey {
                key_id: id.clone(),
                value: marker.clone(),
                name: String::new(),
            }),
        )
        .await;
    vault(&world, &mac, update(&id, save("primary", "Old account", ""))).await;
    let replaced = vault(&world, &mac, update(&id, save(&backup, "Daily", &new_id()))).await;
    let listed = vault(&world, &mac, Body::ListVault(pb::ListVault {})).await;
    assert_eq!(listed, replaced);
    assert_eq!(
        listed.pools[0].keys.iter().map(|k| k.name.as_str()).collect::<Vec<_>>(),
        ["Daily", "Old account"]
    );
    assert_ne!(listed.pools[0].keys[0].masked, added.pools[0].keys[1].masked);
    let meta = tokio::fs::metadata(world.paths().vault_file()).await?;
    assert_eq!(meta.permissions().mode() & 0o777, 0o600);
    let removed = vault(&world, &mac, update(&id, Action::RemoveId(backup))).await;
    assert_eq!(removed.pools[0].keys.len(), 1);
    let gone = vault(&world, &mac, Body::RemoveVaultKey(pb::RemoveVaultKey { key_id: id })).await;
    assert!(gone.pools.is_empty());
    Ok(())
}

#[tokio::test(flavor = "multi_thread")]
async fn e3120_rejects_stale_targets_missing_ids_duplicate_keys_and_unapproved_devices() -> Result<(), Box<dyn std::error::Error>> {
    let world = P4World::new().await;
    let mac = owner(&world)?;
    let id = vault(&world, &mac, add()).await.pools[0].provider_id.clone();
    let marker = new_id();
    let command = update(&id, save("", "First", &marker));
    assert!(world.exec(&cli(), command.clone()).await.is_err());
    assert!(world.exec(&app(), command.clone()).await.is_err());
    let saved = vault(&world, &mac, command).await;
    for bad in [
        update(&id, save("", "Again", &marker)),
        update(&id, save("", "FIRST", &new_id())),
        update(&id, save("primary", "Original", &marker)),
        update(&id, save("gone", "Missing", "")),
        update(&id, Action::RemoveId("primary".into())),
        update(
            &id,
            Action::Order(pb::VaultKeyOrder {
                previous_ids: saved.pools[0].keys.iter().map(|k| k.key_id.clone()).collect(),
                key_ids: vec!["primary".into()],
            }),
        ),
        update(
            &id,
            Action::Order(pb::VaultKeyOrder {
                previous_ids: saved.pools[0].keys.iter().map(|k| k.key_id.clone()).collect(),
                key_ids: vec!["primary".into(), "primary".into()],
            }),
        ),
        update("x_client_id", save("", "Other", &new_id())),
        update("azure", save("", "Other", &new_id())),
    ] {
        let error = world.refused(&mac, bad).await;
        assert!(!error.message.contains(&marker));
    }
    assert_eq!(vault(&world, &mac, Body::ListVault(pb::ListVault {})).await, saved);
    Ok(())
}
