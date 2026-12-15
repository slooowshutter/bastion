//! Projects and workspaces of the engine: what the engine does on the disk
//! and with `git` and `gh` (CONTRACTS-2.md sections 3 to 7).
//!
//! `tools.rs`, `engine.rs`, `create.rs` and `review.rs` are the lead's. Each other file
//! belongs to one card, named in its head. The files that only touch the disk (`names`, `copy`, `shared`,
//! `project_file`, `folders`) are not async: their caller decides on which
//! thread they run. That is the exception to rule 9 of AGENTS.md for them.

pub mod add_clone;
pub mod add_create;
pub mod add_open;
pub mod agent_check;
pub mod agent_login;
mod agents;
pub mod apns;
mod archive;
pub mod attachments;
// Part 18, card E1802 (CONTRACTS-18.md section 5): Build it and Asks.
mod builds;
pub mod chats;
pub mod checkpoint;
// Part 30 (CONTRACTS-30.md), card S3001: Chief. `chief/mod.rs` is the
// lead's; `home.rs` is card E3001, `read.rs` E3002, `act.rs` E3003,
// `wake.rs` E3004, `plan.rs` E3005 and `run.rs` E3006.
mod chief;
pub mod codex_profile;
pub mod config_digest;
pub mod copy;
pub mod create;
// Part 13 (CONTRACTS-13.md), card E1301: the database browser. Its
// `postgres.rs` is card E1302, its `sqlite.rs` card E1303.
pub mod data;
pub mod device_run;
mod device_tool;
mod dictate;
pub mod diff;
pub mod engine;
pub mod files;
pub mod folders;
pub mod git;
mod git_stream;
mod groups;
// Fix wave "work": helpers that several files had each written again.
mod habits;
mod helpers;
// Part 10 (CONTRACTS-10.md sections 2 to 4), card E1001: the ideas and the
// feedback, the voice key and `start_voice`.
mod ideas;
pub mod logins;
pub mod lost;
pub mod mcp_servers;
// Part 8 (CONTRACTS-8.md section 7): the move of a workspace between two
// hosts. One card for each file: `move_pack.rs` E805, `move_chats_out.rs`
// E807a, `move_package.rs` E806b, `move_out.rs` E806a, `move_out_end.rs`
// E806c, `move_in.rs` E808a, `move_in_write.rs` E808b, `move_chats_in.rs`
// E807b, `move_finish.rs` E809a, `move_build.rs` E809b, `move_old_copy.rs`
// E809c. `engine.rs` routes the commands and the start to them.
mod approval_modes;
mod inventory;
mod logs;
mod machine;
pub mod move_build;
pub mod move_chats_in;
pub mod move_chats_out;
pub mod move_finish;
pub mod move_in;
pub mod move_in_write;
pub mod move_old_copy;
pub mod move_out;
pub mod move_out_end;
pub mod move_pack;
pub mod move_package;
pub mod moves;
pub mod names;
mod owner_memories;
// Part 26 (CONTRACTS-26.md): Phone Bridge on the host.
mod phone_tool;
pub mod ports;
pub mod progress;
pub mod project_file;
// Part 32 (CONTRACTS-32.md sections 3 to 5), card E3201: the icons of a
// project.
mod project_icons;
pub mod pulls;
mod starts;
// Part 7 (CONTRACTS-7.md 7.3, 7.5): push. `push.rs` is card E707a,
// `push_rows.rs` E707b, `push_key.rs` E717 and `apns.rs` E708.
pub mod push;
pub mod push_key;
pub mod push_rows;
mod review;
pub mod search;
pub mod secrets;
pub mod shared;
// Part 11 (CONTRACTS-11.md sections 3 to 5), card E1101: the talk that the
// host runs, and the tools of the voice agent. Cards EV1 and EV2: the to-do
// file, and its changes through a pull request.
pub mod talk;
mod talk_todo_pr;
mod talk_todos;
mod talk_tools;
pub mod tool_memory;
mod tool_profile;
pub mod tools;
// Part 18, card E1803 (CONTRACTS-18.md section 2): the Vault.
mod vault;
pub mod voice;
mod voice_agents;
mod voice_chat;
#[cfg(test)]
mod voice_live_test;
mod voice_local;
mod voice_out;
mod voice_providers;
mod voice_stack;
// Part 18, card E1801 (CONTRACTS-18.md sections 3 and 4): X.
mod x;

pub use bastion_store::SharedStore;

// The crash tests of card E45 use the helpers of the acceptance tests,
// which name this crate as a test from outside does.
#[cfg(test)]
extern crate self as bastion_work;
#[cfg(test)]
mod archive_crash_tests;
