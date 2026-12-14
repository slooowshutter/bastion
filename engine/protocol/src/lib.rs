//! The Bastion wire protocol: the generated message types, the frame codec,
//! and helpers for IDs and positions. CONTRACTS.md sections 2 to 4 are the
//! contract of this crate.

/// The message types of `proto/bastion/v1/bastion.proto`.
#[allow(clippy::all, missing_docs)]
pub mod pb {
    include!(concat!(env!("OUT_DIR"), "/bastion.v1.rs"));
}

/// Prints the value of `SetMcpSecret` as its length only: it is a secret
/// (CONTRACTS-4.md section 3).
impl std::fmt::Debug for pb::SetMcpSecret {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(
            f,
            "SetMcpSecret {{ server_id: {:?}, slot: {:?}, value: {} bytes }}",
            self.server_id,
            self.slot,
            self.value.len()
        )
    }
}

/// A header edit may contain an unvalidated label as well as a credential.
impl std::fmt::Debug for pb::McpHeaderValue {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("McpHeaderValue(<redacted>)")
    }
}

/// Both the request and its receipt carry the server's private URL.
impl std::fmt::Debug for pb::McpHeaderTarget {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("McpHeaderTarget(<redacted>)")
    }
}

/// Prints the value of `SetVaultKey` as its length only: it is a secret
/// (CONTRACTS-18.md 2.1).
impl std::fmt::Debug for pb::SetVaultKey {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(
            f,
            "SetVaultKey {{ key_id: {:?}, name: {:?}, value: {} bytes }}",
            self.key_id,
            self.name,
            self.value.len()
        )
    }
}

/// Prints the key of `SetVoiceKey` as its length only: it is a secret
/// (CONTRACTS-10.md section 4).
impl std::fmt::Debug for pb::SetVoiceKey {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(
            f,
            "SetVoiceKey {{ api_key: {} bytes, agent_id: {} bytes }}",
            self.api_key.len(),
            self.agent_id.len()
        )
    }
}

/// An endpoint can contain credentials before the host validates it.
impl std::fmt::Debug for pb::SetVoiceProvider {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(
            f,
            "SetVoiceProvider {{ provider_id: {:?}, endpoint: {} bytes, key: {} bytes }}",
            self.provider_id,
            self.endpoint.len(),
            self.key.len()
        )
    }
}

#[test]
fn e3157_provider_debug_redacts_the_key_and_endpoint_inside_commands() {
    let resource = ids::new_id();
    let provider = pb::SetVoiceProvider {
        provider_id: "azure".into(),
        endpoint: format!("https://{resource}.example.test"),
        key: ids::new_id(),
    };
    let command = pb::Command {
        body: Some(pb::command::Body::SetVoiceProvider(provider.clone())),
        ..Default::default()
    };
    for printed in [
        format!("{provider:?}"),
        format!("{provider:#?}"),
        format!("{command:?}"),
        format!("{command:#?}"),
    ] {
        assert!(!printed.contains(&provider.key));
        assert!(!printed.contains(&resource));
        assert!(printed.contains("azure"));
        assert!(printed.contains(&format!("endpoint: {} bytes", provider.endpoint.len())));
        assert!(printed.contains(&format!("key: {} bytes", provider.key.len())));
    }
}

/// Prints the code of `FinishXLogin` as its length only: with the verifier
/// that the engine holds, it is worth a token (CONTRACTS-18.md 3.2).
impl std::fmt::Debug for pb::FinishXLogin {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "FinishXLogin {{ code: {} bytes, state: {:?} }}", self.code.len(), self.state)
    }
}

#[cfg(test)]
mod e1803_secrets_in_debug {
    use super::pb;

    #[test]
    fn e1803_the_debug_print_of_each_secret_command_shows_only_its_length() {
        let vault = pb::SetVaultKey {
            key_id: String::new(),
            name: "N".into(),
            value: "secret-vault".into(),
        };
        let voice = pb::SetVoiceKey {
            api_key: "secret-voice".into(),
            agent_id: "agent".into(),
        };
        let login = pb::FinishXLogin {
            code: "secret-code".into(),
            state: "s".into(),
        };
        for printed in [format!("{vault:?}"), format!("{voice:?}"), format!("{login:?}")] {
            assert!(!printed.contains("secret-"), "{printed}");
            assert!(printed.contains("bytes"), "{printed}");
        }
    }
}

pub mod commands;
pub mod frame;
pub mod ids;
pub mod message;
pub mod position;
pub mod record;

/// The highest protocol version that this build speaks (CONTRACTS-7.md
/// sections 2 and 14). `hello.protocol` of this build carries it.
pub const PROTOCOL_VERSION: u32 = 2;

/// The lowest protocol version that this build speaks: the version before
/// the current one (CONTRACTS-7.md 2.1 and 14). `hello.protocol_min` of this
/// build carries it.
pub const PROTOCOL_VERSION_MIN: u32 = 1;

/// The descriptor set of the schema. Only `bastion frames --json` reads it.
pub const FILE_DESCRIPTOR_SET: &[u8] = include_bytes!(concat!(env!("OUT_DIR"), "/bastion.desc"));

/// Marks a function of Step 0 that has a signature and no body yet. The card
/// that owns the file replaces every call. `scripts/check-card.sh` refuses a
/// card that leaves one in its own files.
#[track_caller]
pub fn not_built(card: &str) -> ! {
    panic!("not built yet: card {card}")
}
