//! Carriers of the protocol and what runs on them: the handshake, the
//! security checks, the connection loop and a client.
//! CONTRACTS.md sections 4 and 11 are the contract of this crate.

pub mod carrier;
pub mod client;
pub mod conn;
pub mod devices;
pub mod fwd;
pub mod local;
pub mod mcp_http;
pub mod oauth;
pub mod version;
pub mod ws;
