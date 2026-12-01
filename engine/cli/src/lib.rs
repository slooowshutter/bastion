//! What the two binaries share. `bastiond` is the engine (card E11, lead).
//! `bastion` is its command-line tool: the command line and `tool.rs` are of
//! card E11, `mcp.rs` is of card E40, `pair.rs` of card E706, the three
//! other parts of card E12. Part 8: `machine_ssh.rs` is card E801a,
//! `machine.rs` E801b, `machine_install.rs` E803a (`bastion machine`,
//! CONTRACTS-8.md sections 4 and 5).

pub mod attach;
pub mod doctor;
pub mod frames;
pub mod machine;
pub mod machine_install;
pub mod machine_ssh;
pub mod mcp;
pub mod pair;
pub mod tool;
pub mod update;
// Part 10 (CONTRACTS-10.md section 4), card E1001: `bastion voice`.
pub mod voice;
