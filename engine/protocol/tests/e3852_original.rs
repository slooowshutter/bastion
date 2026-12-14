use bastion_protocol::pb::{
    ChangeVaultPool, Command, ReplaceVaultOriginal, SetVaultKey, Vault, VaultPool, change_vault_pool::Action, command::Body,
};
use prost::{Message, encoding};

#[test]
fn e3852_private_original_replacement_requires_an_approver_and_redacts_debug() -> Result<(), prost::DecodeError> {
    let provider = String::from("elevenlabs");
    let sample = String::from("unpublished synthetic input");
    let edit = ChangeVaultPool {
        provider_id: provider.clone(),
        endpoint: String::new(),
        action: Some(Action::ReplaceOriginal(ReplaceVaultOriginal {
            expected: Some(VaultPool {
                provider_id: provider.clone(),
                ..Default::default()
            }),
            replacement: Some(SetVaultKey {
                key_id: provider,
                name: String::new(),
                value: sample.clone(),
            }),
        })),
    };
    let body = Body::ChangeVaultPool(edit);
    let rule = body.rule();
    assert_eq!((rule.protocol, rule.name), (2, "change_vault_pool"));
    assert!(rule.needs_approver && rule.app_only && rule.beside && !rule.stored && !rule.registry_stored);
    let command = Command {
        command_id: String::new(),
        body: Some(body),
    };
    assert!(!format!("{command:?}").contains(&sample));
    let bytes = command.encode_to_vec();
    let decoded = Command::decode(bytes.as_slice())?;
    assert!(decoded == command);
    assert!(!format!("{decoded:?}").contains(&sample));

    assert!(!Vault::default().checked_original_edits);
    let supported = Vault {
        checked_original_edits: true,
        ..Default::default()
    };
    let bytes = supported.encode_to_vec();
    assert_eq!(encoding::decode_key(&mut bytes.as_slice())?.0, 6);
    assert!(Vault::decode(bytes.as_slice())?.checked_original_edits);
    Ok(())
}
