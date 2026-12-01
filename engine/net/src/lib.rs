//! Carriers of the protocol and what runs on them: the handshake, the
//! security checks, the connection loop and a client.
//! CONTRACTS.md sections 4 and 11 are the contract of this crate, with
//! CONTRACTS-7.md sections 2 to 4 for the versions, the keys and pairing.

pub mod azure_speech;
pub mod carrier;
pub mod client;
pub mod conn;
pub mod devices;
// Part 11 (CONTRACTS-11.md 3.2): the socket of ElevenLabs, card E1101.
pub mod eleven;
pub mod fwd;
pub mod keyed;
pub mod keys;
pub mod links;
pub mod local;
pub mod mcp_http;
pub mod oauth;
pub mod pair_answer;
pub mod pair_wire;
pub mod pairing;
pub mod version;
pub mod voice_tools;
pub mod ws;
