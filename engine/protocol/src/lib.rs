//! The Pitwall wire protocol: the generated message types, the frame codec,
//! and helpers for IDs and positions. CONTRACTS.md sections 2 to 4 are the
//! contract of this crate.

/// The message types of `proto/pitwall/v1/pitwall.proto`.
#[allow(clippy::all, missing_docs)]
pub mod pb {
    include!(concat!(env!("OUT_DIR"), "/pitwall.v1.rs"));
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

pub mod frame;
pub mod ids;
pub mod message;
pub mod position;
pub mod record;

/// The protocol version that `hello` and `welcome` carry.
pub const PROTOCOL_VERSION: u32 = 1;

/// The descriptor set of the schema. Only `pitwall frames --json` reads it.
pub const FILE_DESCRIPTOR_SET: &[u8] = include_bytes!(concat!(env!("OUT_DIR"), "/pitwall.desc"));

/// Marks a function of Step 0 that has a signature and no body yet. The card
/// that owns the file replaces every call. `scripts/check-card.sh` refuses a
/// card that leaves one in its own files.
#[track_caller]
pub fn not_built(card: &str) -> ! {
    panic!("not built yet: card {card}")
}
