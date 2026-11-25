//! Shared change S1 (lead). The protocol version of one connection
//! (CONTRACTS-7.md section 2): the choice of the version, the reject with
//! the range of the host, and what a connection of version 1 never gets.
//!
//! Part 8 only adds to protocol 2 (CONTRACTS-8.md 3.3): a connection of
//! version 1 gets no command of a move, no field of a move in `Workspace`,
//! and the new values of three enums as their nearest value of version 1
//! (`MOVING` as `ARCHIVING`, so an old client refuses the same commands).
//! The `rewrite_` functions do that to what the host sends: `conn.rs` calls
//! them for the snapshots and events of the `host` stream, the command
//! results, and the events of the `session:` streams.
//!
//! Search only adds to protocol 2 too (CONTRACTS-9.md section 3): a
//! connection of version 1 gets no `search_files`, so no `search_results`.
//! So do the ideas, the feedback and the voice of part 10 (CONTRACTS-10.md):
//! commands 99 to 105, results 66 to 70. And the talks of part 11
//! (CONTRACTS-11.md, "Protocol rules"): commands 106 to 110, results 71 to
//! 74, `talk_audio`, `talk_event` and the `talk:` stream with its
//! `TalkReset`, which `conn.rs` refuses on version 1, so none of them ever
//! goes to a client of version 1. And the photos of ideas of part 15
//! (CONTRACTS-15.md, "Protocol rules"): commands 128 and 129, results 85
//! and 86. And the database browser of part 13
//! (CONTRACTS-13.md section 9): commands 121 to 127, results 81 to 84.
//! And the continue at a reset of to-do 23 (CONTRACTS-6.md 9.4):
//! `Organization.continue_at_reset`, `Chat.continues_at_ms` and
//! `Chat.continue_at_reset` are not sent.
//!
//! What the host does with what it does not know (CONTRACTS-7.md 2.5):
//! `prost` drops an unknown field (CONTRACTS.md 13, decision 3), and keeps an
//! unknown enum value as its number; a `ClientMessage` whose arm is unknown
//! reads as one with no body, which `conn.rs` takes as a bad frame; a
//! `Command` with no body answers `INVALID_ARGUMENT` in the registry. So no
//! code of this file keeps or reads them.

use pitwall_core::EngineError;
use pitwall_protocol::pb::command::Body;
use pitwall_protocol::pb::command_result::Result as Outcome;
use pitwall_protocol::pb::host_event::Event;
use pitwall_protocol::pb::{self, CheckpointKind, RejectCode, WorkspaceState, WorkspaceStep};
use pitwall_protocol::{PROTOCOL_VERSION, PROTOCOL_VERSION_MIN};

/// What the host does with the version range of a `hello` or a
/// `pair_request` (CONTRACTS-7.md 2.2).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Choice {
    /// The version of the connection: `welcome.protocol`.
    Speak(u32),
    /// `protocol_min` above `protocol`, or `protocol` 0: `goodbye`
    /// `BAD_FRAME`, close.
    BadRange,
    /// No version in common: `reject(...)`, close.
    NoCommon,
}

/// The range of the client: `protocol` is its highest version,
/// `protocol_min` its lowest, and 0 there (a client of version 1) means the
/// same as `protocol`.
fn client_range(protocol: u32, protocol_min: u32) -> (u32, u32) {
    let cmin = if protocol_min == 0 { protocol } else { protocol_min };
    (cmin, protocol)
}

/// Chooses the version of a connection, before any check of the device
/// (CONTRACTS-7.md 2.2, steps 1 to 3).
pub fn choose(protocol: u32, protocol_min: u32) -> Choice {
    let (cmin, cmax) = client_range(protocol, protocol_min);
    if cmax == 0 || cmin > cmax {
        return Choice::BadRange;
    }
    let version = cmax.min(PROTOCOL_VERSION);
    if version < cmin.max(PROTOCOL_VERSION_MIN) {
        return Choice::NoCommon;
    }
    Choice::Speak(version)
}

/// The `reject` `UPDATE_REQUIRED` of a client with no version in common
/// (CONTRACTS-7.md 2.2 step 3). The range of the host goes only to a client
/// that said 2 or more: a client of version 1 knows no such field (2.4).
pub fn reject(protocol: u32, protocol_min: u32, host_build: &str) -> pb::Reject {
    let (cmin, cmax) = client_range(protocol, protocol_min);
    let range = cmax >= 2;
    pb::Reject {
        code: RejectCode::UpdateRequired as i32,
        message: format!("This client speaks protocol {cmin} to {cmax}, this host {PROTOCOL_VERSION_MIN} to {PROTOCOL_VERSION}."),
        host_build: host_build.to_string(),
        protocol_min: if range { PROTOCOL_VERSION_MIN } else { 0 },
        protocol_max: if range { PROTOCOL_VERSION } else { 0 },
        signature: Vec::new(),
    }
}

/// `INVALID_ARGUMENT` for a command that is new in protocol 2 on a
/// connection of version 1 (CONTRACTS-7.md 2.4). `Ok` for any other.
pub fn check_command(version: u32, command: &pb::Command) -> Result<(), EngineError> {
    let new_in_2 = matches!(
        command.body,
        Some(
            Body::AnswerPair(_)
                | Body::RegisterPush(_)
                | Body::RemovePush(_)
                | Body::SetPresence(_)
                | Body::SetPushKey(_)
                | Body::BeginPairing(_)
                | Body::EndPairing(_)
                // Part 8 (CONTRACTS-8.md 3.3).
                | Body::PreviewMove(_)
                | Body::MoveOutPrepare(_)
                | Body::MoveRead(_)
                | Body::MoveOutFinish(_)
                | Body::MoveCancel(_)
                | Body::MoveInBegin(_)
                | Body::MoveWrite(_)
                | Body::MoveInFinish(_)
                // Search (CONTRACTS-9.md section 3).
                | Body::SearchFiles(_)
                // Part 10 (CONTRACTS-10.md, "Protocol rules").
                | Body::SaveIdea(_)
                | Body::ListIdeas(_)
                | Body::ListFeedback(_)
                | Body::UpdateFeedback(_)
                | Body::SetVoiceKey(_)
                | Body::StartVoice(_)
                | Body::ReadIdea(_)
                // Part 11 (CONTRACTS-11.md, "Protocol rules").
                | Body::ListTalks(_)
                | Body::ReadTalk(_)
                | Body::ReadVoiceSettings(_)
                | Body::SetVoiceSettings(_)
                | Body::ListVoices(_)
                // Part 15 (CONTRACTS-15.md, "Protocol rules").
                | Body::PutIdeaPhoto(_)
                | Body::ReadIdeaPhoto(_)
                // Part 13 (CONTRACTS-13.md section 9).
                | Body::ListDataConnections(_)
                | Body::ReadDataSchema(_)
                | Body::ReadDataStructure(_)
                | Body::ReadDataRows(_)
                | Body::RunDataQuery(_)
                | Body::ReadDataCell(_)
                | Body::StopDataRun(_)
        )
    );
    if version < 2 && new_in_2 {
        return Err(EngineError::invalid("This command needs protocol 2."));
    }
    Ok(())
}

/// The numbers of one subscription of the `host` stream (CONTRACTS-7.md
/// 2.4). On version 2 an event keeps the number of the engine. On version 1
/// the pairing offer and its events are not sent, and each event that is
/// sent has the number of the one before plus 1, from the `seq` of the
/// snapshot, so a client of version 1 sees no gap (CONTRACTS.md 6.1 rule 4).
///
/// The count belongs to one subscription, never to the engine: two clients
/// of different versions each see their own numbers grow by 1. A position
/// that a client of version 1 sends back holds its own numbers. Nothing maps
/// them back: the `host` stream reads no position, and every subscribe gets
/// a full snapshot (CONTRACTS.md 6.1 rule 6, 6.4), so a resume starts a new
/// count from the `seq` of its new snapshot.
#[derive(Debug)]
pub struct HostNumbers {
    version: u32,
    last: u64,
}

impl HostNumbers {
    /// Starts the count of a subscription at the `seq` of its snapshot, and
    /// takes out of the snapshot what the version of the connection does not
    /// have, or sends it as version 1 knows it (`MOVING` as `ARCHIVING`,
    /// CONTRACTS-8.md 3.3).
    pub fn start(version: u32, seq: u64, snapshot: &mut pb::HostSnapshot) -> HostNumbers {
        if version < 2 {
            snapshot.pair_offer = None;
            snapshot.workspaces.iter_mut().for_each(old_workspace);
            snapshot.organizations.iter_mut().for_each(old_organization);
            snapshot.chats.iter_mut().for_each(old_chat);
        }
        HostNumbers { version, last: seq }
    }

    /// The `seq` to send an event of the engine with, or `None` when this
    /// connection does not get it. `seq` is the number of the engine.
    pub fn number(&mut self, seq: u64, event: &Event) -> Option<u64> {
        if self.version >= 2 {
            self.last = seq;
            return Some(seq);
        }
        if matches!(event, Event::PairOfferUpserted(_) | Event::PairOfferEnded(_)) {
            return None;
        }
        self.last += 1;
        Some(self.last)
    }
}

/// An event of the `host` stream as a connection of `version` gets it
/// (CONTRACTS-8.md 3.3). Nothing changes on version 2.
pub fn rewrite_host_event(version: u32, event: &mut Event) {
    if version >= 2 {
        return;
    }
    match event {
        Event::WorkspaceUpserted(workspace) => old_workspace(workspace),
        Event::OrganizationUpserted(organization) => old_organization(organization),
        Event::ChatUpserted(chat) => old_chat(chat),
        _ => {}
    }
}

/// The reset of a `session:` stream as a connection of `version` gets it:
/// its chat with no field of protocol 2. Nothing changes on version 2.
pub fn rewrite_session_reset(version: u32, reset: &mut pb::SessionReset) {
    if version < 2
        && let Some(chat) = &mut reset.chat
    {
        old_chat(chat);
    }
}

/// A command result as a connection of `version` gets it: the results
/// that hold a workspace, a checkpoint or the events of a chat
/// (CONTRACTS-8.md 3.3). Nothing changes on version 2.
pub fn rewrite_result(version: u32, result: &mut pb::CommandResult) {
    if version >= 2 {
        return;
    }
    match &mut result.result {
        Some(Outcome::Workspace(workspace)) => old_workspace(workspace),
        Some(Outcome::Organization(organization)) => old_organization(organization),
        Some(Outcome::Chat(chat)) => old_chat(chat),
        Some(Outcome::Checkpoint(checkpoint)) => old_checkpoint(checkpoint),
        Some(Outcome::Checkpoints(list)) => list.checkpoints.iter_mut().for_each(old_checkpoint),
        Some(Outcome::Events(list)) => list.events.iter_mut().for_each(|event| rewrite_agent_event(version, event)),
        _ => {}
    }
}

/// An event of a chat (of a `session:` stream or of `read_events`) as a
/// connection of `version` gets it: a `CheckpointEvent` of a kind of part
/// 8 says `BEFORE_ARCHIVE` (CONTRACTS-8.md 3.3). Nothing changes on
/// version 2.
pub fn rewrite_agent_event(version: u32, event: &mut pb::AgentEvent) {
    if version < 2
        && let Some(pb::agent_event::Body::Checkpoint(checkpoint)) = &mut event.body
    {
        checkpoint.kind = old_kind(checkpoint.kind);
    }
}

/// A workspace of part 8 as version 1 knows it: `MOVING` is `ARCHIVING`,
/// the steps of a move are `ARCHIVE`, and the four fields of a move are
/// not sent. `MOVED` is in the schema of version 1 and stays.
fn old_workspace(workspace: &mut pb::Workspace) {
    if workspace.state == WorkspaceState::Moving as i32 {
        workspace.state = WorkspaceState::Archiving as i32;
    }
    if workspace.step == WorkspaceStep::MoveOut as i32 || workspace.step == WorkspaceStep::MoveIn as i32 {
        workspace.step = WorkspaceStep::Archive as i32;
    }
    workspace.moved_to_host_id.clear();
    workspace.moved_ms = 0;
    workspace.came_from_host_id.clear();
    workspace.move_id.clear();
}

/// To-do 23 (CONTRACTS-6.md 9.4): version 1 knows no continue at a reset.
fn old_organization(organization: &mut pb::Organization) {
    organization.continue_at_reset.clear();
}

fn old_chat(chat: &mut pb::Chat) {
    chat.continues_at_ms = 0;
    chat.continue_at_reset.clear();
}

fn old_checkpoint(checkpoint: &mut pb::Checkpoint) {
    checkpoint.kind = old_kind(checkpoint.kind);
}

/// `BEFORE_MOVE` and `BEFORE_MOVE_IN` are `BEFORE_ARCHIVE` on version 1.
fn old_kind(kind: i32) -> i32 {
    if kind == CheckpointKind::BeforeMove as i32 || kind == CheckpointKind::BeforeMoveIn as i32 {
        CheckpointKind::BeforeArchive as i32
    } else {
        kind
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn t23_version_1_gets_no_continue_at_a_reset() {
        let organization = pb::Organization {
            continue_at_reset: "off".into(),
            ..Default::default()
        };
        let chat = pb::Chat {
            continues_at_ms: 7,
            ..Default::default()
        };
        for (version, kept) in [(1, false), (2, true)] {
            let mut event = Event::OrganizationUpserted(organization.clone());
            rewrite_host_event(version, &mut event);
            assert_eq!(event == Event::OrganizationUpserted(organization.clone()), kept, "{version}");
            let mut event = Event::ChatUpserted(chat.clone());
            rewrite_host_event(version, &mut event);
            assert_eq!(event == Event::ChatUpserted(chat.clone()), kept, "{version}");
            let mut result = pb::CommandResult {
                result: Some(Outcome::Chat(chat.clone())),
                ..Default::default()
            };
            rewrite_result(version, &mut result);
            assert_eq!(result.result == Some(Outcome::Chat(chat.clone())), kept, "{version}");
            let mut reset = pb::SessionReset {
                chat: Some(chat.clone()),
                ..Default::default()
            };
            rewrite_session_reset(version, &mut reset);
            assert_eq!(reset.chat.as_ref().map(|chat| chat.continues_at_ms), Some(if kept { 7 } else { 0 }));
            let mut snapshot = pb::HostSnapshot {
                organizations: vec![organization.clone()],
                chats: vec![chat.clone()],
                ..Default::default()
            };
            HostNumbers::start(version, 0, &mut snapshot);
            assert_eq!(snapshot.organizations[0].continue_at_reset.is_empty(), !kept);
            assert_eq!(snapshot.chats[0].continues_at_ms == 7, kept);
        }
    }

    #[test]
    fn e702_unit_a_version_2_count_follows_the_engine() {
        let mut snapshot = pb::HostSnapshot {
            pair_offer: Some(pb::PairOfferInfo::default()),
            ..Default::default()
        };
        let mut numbers = HostNumbers::start(2, 7, &mut snapshot);
        assert!(snapshot.pair_offer.is_some(), "version 2 keeps the offer");
        let offer = Event::PairOfferEnded(pb::PairOfferEnded::default());
        assert_eq!(numbers.number(8, &offer), Some(8));
        assert_eq!(numbers.number(9, &Event::TerminalRemoved(pb::TerminalRemoved::default())), Some(9));
    }

    /// `ring` is a dependency for the cards of part 7; this proves it builds.
    #[test]
    fn e702_unit_ring_builds() {
        assert_eq!(ring::digest::digest(&ring::digest::SHA256, b"").as_ref().len(), 32);
    }

    #[test]
    fn e702_unit_check_command_lets_old_commands_pass() {
        let old = pb::Command {
            command_id: String::new(),
            body: Some(Body::ListTerminals(pb::ListTerminals {})),
        };
        assert!(check_command(1, &old).is_ok());
        let none = pb::Command::default();
        assert!(check_command(1, &none).is_ok(), "no body: the registry answers it");
        let new = pb::Command {
            command_id: String::new(),
            body: Some(Body::BeginPairing(pb::BeginPairing {})),
        };
        assert!(check_command(2, &new).is_ok());
        let error = check_command(1, &new).expect_err("refused on version 1");
        assert_eq!(error.code, pb::ErrorCode::InvalidArgument);
    }

    #[test]
    fn e1501_the_commands_of_part_15_need_protocol_2() {
        for body in [
            Body::PutIdeaPhoto(pb::PutIdeaPhoto::default()),
            Body::ReadIdeaPhoto(pb::ReadIdeaPhoto::default()),
        ] {
            let command = pb::Command {
                command_id: String::new(),
                body: Some(body),
            };
            let error = check_command(1, &command).expect_err("refused on version 1");
            assert_eq!(error.code, pb::ErrorCode::InvalidArgument);
            assert!(check_command(2, &command).is_ok());
        }
    }

    #[test]
    fn e1101_the_commands_of_part_11_need_protocol_2() {
        for body in [
            Body::ListTalks(pb::ListTalks {}),
            Body::ReadTalk(pb::ReadTalk::default()),
            Body::ReadVoiceSettings(pb::ReadVoiceSettings {}),
            Body::SetVoiceSettings(pb::SetVoiceSettings::default()),
            Body::ListVoices(pb::ListVoices {}),
        ] {
            let command = pb::Command {
                command_id: String::new(),
                body: Some(body),
            };
            let error = check_command(1, &command).expect_err("refused on version 1");
            assert_eq!(
                (error.code, error.message.as_str()),
                (pb::ErrorCode::InvalidArgument, "This command needs protocol 2.")
            );
            assert!(check_command(2, &command).is_ok());
        }
    }
}
