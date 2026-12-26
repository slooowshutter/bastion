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
//! And part 12 (CONTRACTS-12.md 10.6): commands 111 to 120, results 75 to
//! 80, and the event `start_steps` (28): a connection of version 1 gets no
//! transient one, and a stored one as a `raw` event, so its numbers have no
//! gap. And part 18, the Vault, bookmarks from X, Build it and Asks
//! (CONTRACTS-18.md, "Protocol rules"): commands 140 to 151, results 95 to
//! 102.
//! And the continue at a reset of to-do 23 (CONTRACTS-6.md 9.4):
//! `Organization.continue_at_reset`, `Chat.continues_at_ms` and
//! `Chat.continue_at_reset` are not sent.
//! And part 30, Chief (CONTRACTS-30.md section 2): commands 300 to 308,
//! results 180 to 184, the events `chief_action_upserted`,
//! `chief_item_upserted` and `plan_upserted` and the four fields of the
//! snapshot; `Project.chief`, `Workspace.level`, `Workspace.chief_thread_id`
//! and `PromptEvent.author` are not sent.
//!
//! What the host does with what it does not know (CONTRACTS-7.md 2.5):
//! `prost` drops an unknown field (CONTRACTS.md 13, decision 3), and keeps an
//! unknown enum value as its number; a `ClientMessage` whose arm is unknown
//! reads as one with no body, which `conn.rs` takes as a bad frame; a
//! `Command` with no body answers `INVALID_ARGUMENT` in the registry. So no
//! code of this file keeps or reads them.

use bastion_core::EngineError;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_protocol::pb::host_event::Event;
use bastion_protocol::pb::{self, CheckpointKind, RejectCode, WorkspaceState, WorkspaceStep};
use bastion_protocol::{PROTOCOL_VERSION, PROTOCOL_VERSION_MIN};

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

/// `INVALID_ARGUMENT` for a command that is new in a protocol above
/// `version` (CONTRACTS-7.md 2.4): every arm that is not in the frozen
/// schema of version 1 (`Body::rule`). `Ok` for any other.
pub fn check_command(version: u32, command: &pb::Command) -> Result<(), EngineError> {
    match command.body.as_ref().map(Body::rule) {
        Some(rule) if rule.protocol > version => Err(EngineError::invalid(format!("This command needs protocol {}.", rule.protocol))),
        _ => Ok(()),
    }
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
            snapshot.workspace_progress.clear();
            for report in &mut snapshot.ports {
                report.sources.clear();
            }
            snapshot.phones.clear();
            // CONTRACTS-2.md 6.8: the groups are of protocol 2.
            snapshot.workspace_groups.clear();
            snapshot.supports_workspace_pins = false;
            snapshot.supports_idea_deletion = false;
            snapshot.supports_checked_chief_answers = false;
            snapshot.supports_chief_work = false;
            snapshot.supports_checked_server_copy = false;
            snapshot.supports_reviewed_vault_edits = false;
            snapshot.organizations.iter_mut().for_each(old_organization);
            snapshot.chats.iter_mut().for_each(old_chat);
            snapshot.terminals.iter_mut().for_each(old_terminal);
            // Part 30 (CONTRACTS-30.md 2.3): version 1 knows no Chief.
            // Part 32 (CONTRACTS-32.md section 2): version 1 gets no project icon.
            snapshot.projects.iter_mut().for_each(old_project);
            snapshot.chief = None;
            snapshot.chief_actions.clear();
            snapshot.chief_items.clear();
            snapshot.plans.clear();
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
        if matches!(
            event,
            Event::PairOfferUpserted(_)
                | Event::PairOfferEnded(_)
                | Event::CommandSteps(_)
                | Event::WorkspaceProgressUpserted(_)
                | Event::PhoneUpserted(_)
                | Event::PhoneRemoved(_)
                | Event::WorkspaceGroupUpserted(_)
                | Event::WorkspaceGroupRemoved(_)
                | Event::ChiefActionUpserted(_)
                | Event::ChiefItemUpserted(_)
                | Event::PlanUpserted(_)
        ) {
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
        Event::WorkspacePorts(report) => report.sources.clear(),
        Event::OrganizationUpserted(organization) => old_organization(organization),
        Event::ChatUpserted(chat) => old_chat(chat),
        Event::TerminalUpserted(terminal) => old_terminal(terminal),
        Event::ProjectUpserted(project) => old_project(project),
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

fn old_terminal(terminal: &mut pb::TerminalInfo) {
    terminal.foreground_command = None;
}

/// A pull request as protocol 1 knows it: no `conflicts` (CONTRACTS-6.md
/// 5.6 rule 4), no `review_decision` and no `merge_state` (CONTRACTS-17.md 6.1).
fn old_pull_request(pull_request: &mut pb::PullRequest) {
    pull_request.conflicts = false;
    pull_request.review_decision.clear();
    pull_request.merge_state.clear();
}

/// A `git:` state as a connection of `version` gets it: protocol 1 has no
/// `uncommitted` and no `conflicts` (CONTRACTS-6.md 5.6 rule 4), and no
/// lines (CONTRACTS-22.md 3.1).
pub fn rewrite_git_state(version: u32, state: &mut pb::GitState) {
    if version < 2 {
        state.uncommitted = 0;
        state.lines_added = None;
        state.lines_removed = None;
        state.check_timings.clear();
        if let Some(pull_request) = &mut state.pull_request {
            old_pull_request(pull_request);
        }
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
        Some(Outcome::Project(project)) => old_project(project),
        Some(Outcome::Organization(organization)) => old_organization(organization),
        Some(Outcome::Chat(chat)) => old_chat(chat),
        Some(Outcome::Terminal(terminal)) => old_terminal(terminal),
        Some(Outcome::Terminals(list)) => list.terminals.iter_mut().for_each(old_terminal),
        Some(Outcome::Checkpoint(checkpoint)) => old_checkpoint(checkpoint),
        Some(Outcome::Checkpoints(list)) => list.checkpoints.iter_mut().for_each(old_checkpoint),
        Some(Outcome::Events(list)) => list.events.retain_mut(|event| rewrite_agent_event(version, event)),
        Some(Outcome::PullRequest(pull_request)) => old_pull_request(pull_request),
        _ => {}
    }
}

/// An event of a chat (of a `session:` stream or of `read_events`) as a
/// connection of `version` gets it: a `CheckpointEvent` of a kind of part
/// 8 says `BEFORE_ARCHIVE` (CONTRACTS-8.md 3.3); a transient `start_steps`
/// of part 12 is not sent, and a stored one is a `raw` event with the
/// native type `start_steps`, so the numbers have no gap (CONTRACTS-12.md,
/// "Protocol rules"); an `api_retry` of to-do 24 is the `raw` event
/// `system/api_retry` that it was before (CONTRACTS-3.md 5.11). False: the
/// event is not sent. Nothing changes on version 2.
pub fn rewrite_agent_event(version: u32, event: &mut pb::AgentEvent) -> bool {
    use pb::agent_event::Body as Event;
    if version >= 2 {
        return true;
    }
    match &mut event.body {
        Some(Event::Checkpoint(checkpoint)) => checkpoint.kind = old_kind(checkpoint.kind),
        // Part 30 (CONTRACTS-30.md 2.1): version 1 knows no author.
        Some(Event::Prompt(prompt)) => prompt.author.clear(),
        Some(Event::StartSteps(_)) if event.seq == 0 => return false,
        Some(Event::StartSteps(_)) => {
            event.body = Some(Event::Raw(pb::RawEvent {
                native_type: "start_steps".to_string(),
            }))
        }
        // To-do 24 (CONTRACTS-3.md 5.11): what version 1 got for the frame
        // before, with the same number.
        Some(Event::ApiRetry(_)) => {
            event.body = Some(Event::Raw(pb::RawEvent {
                native_type: "system/api_retry".to_string(),
            }))
        }
        _ => {}
    }
    true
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
    // CONTRACTS-2.md 6.7: the title is of protocol 2.
    workspace.title.clear();
    // CONTRACTS-2.md 6.8: so is the group.
    workspace.group_id.clear();
    workspace.pin = None;
    // Part 30 (CONTRACTS-30.md 2.1): version 1 knows no level.
    workspace.level = 0;
    workspace.chief_thread_id.clear();
}

/// Part 30 (CONTRACTS-30.md 2.1): version 1 does not know Chief's project
/// from another plain folder. Part 32 (CONTRACTS-32.md section 2): the icon
/// is of protocol 2.
fn old_project(project: &mut pb::Project) {
    project.chief = false;
    project.icon = None;
}

/// To-do 23 (CONTRACTS-6.md 9.4): version 1 knows no continue at a reset.
fn old_organization(organization: &mut pb::Organization) {
    organization.continue_at_reset.clear();
}

fn old_chat(chat: &mut pb::Chat) {
    chat.continues_at_ms = 0;
    chat.continue_at_reset.clear();
    chat.turn_started_ms = None;
    chat.last_turn = None;
    chat.failure_set_aside = None;
    chat.reset_too_far = None;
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
    fn e4173_only_protocol_two_reports_check_timings() {
        let state = pb::GitState {
            pull_request: Some(pb::PullRequest {
                checks: vec![pb::Check {
                    name: "test".into(),
                    state: pb::CheckState::Pending as i32,
                    ..Default::default()
                }],
                ..Default::default()
            }),
            check_timings: vec![pb::CheckTiming {
                started_at: "2026-12-05T10:00:00Z".into(),
                completed_at: String::new(),
            }],
            ..Default::default()
        };
        let mut current = state.clone();
        rewrite_git_state(2, &mut current);
        assert_eq!(current, state);
        rewrite_git_state(1, &mut current);
        assert!(current.check_timings.is_empty());
        assert_eq!(current.pull_request, state.pull_request);
    }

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

    /// CONTRACTS-30.md section 2: every message of part 30 exists in
    /// protocol 2 only.
    #[test]
    fn s3001_version_1_gets_nothing_of_chief() {
        let project = pb::Project {
            project_id: "p".into(),
            chief: true,
            ..Default::default()
        };
        let workspace = pb::Workspace {
            workspace_id: "w".into(),
            level: pb::WorkspaceLevel::ChiefSteers as i32,
            chief_thread_id: "thread".into(),
            ..Default::default()
        };
        let prompt = pb::AgentEvent {
            seq: 3,
            body: Some(pb::agent_event::Body::Prompt(pb::PromptEvent {
                prompt_id: "p1".into(),
                author: "chief".into(),
                ..Default::default()
            })),
            ..Default::default()
        };
        let filled = || pb::HostSnapshot {
            projects: vec![project.clone()],
            workspaces: vec![workspace.clone()],
            chief: Some(pb::ChiefHome::default()),
            chief_actions: vec![pb::ChiefAction::default()],
            chief_items: vec![pb::ChiefItem::default()],
            plans: vec![pb::Plan::default()],
            ..Default::default()
        };
        for (version, kept) in [(1, false), (2, true)] {
            let mut snapshot = filled();
            let mut numbers = HostNumbers::start(version, 7, &mut snapshot);
            assert_eq!(snapshot == filled(), kept, "{version}");
            if !kept {
                assert_eq!(snapshot.projects[0].project_id, "p", "the project stays, as a plain folder");
                assert!(!snapshot.projects[0].chief);
                assert_eq!(
                    (snapshot.workspaces[0].level, snapshot.workspaces[0].chief_thread_id.as_str()),
                    (0, "")
                );
                assert!(snapshot.chief.is_none() && snapshot.chief_actions.is_empty());
                assert!(snapshot.chief_items.is_empty() && snapshot.plans.is_empty());
            }
            // The three events of part 30 are not sent, and the numbers of
            // version 1 have no gap.
            let events = [
                Event::ChiefActionUpserted(pb::ChiefAction::default()),
                Event::ChiefItemUpserted(pb::ChiefItem::default()),
                Event::PlanUpserted(pb::Plan::default()),
            ];
            for (offset, event) in events.iter().enumerate() {
                let seq = 8 + offset as u64;
                assert_eq!(numbers.number(seq, event), kept.then_some(seq), "{version}");
            }
            let next = Event::TerminalRemoved(pb::TerminalRemoved::default());
            assert_eq!(numbers.number(11, &next), Some(if kept { 11 } else { 8 }));

            let mut event = Event::ProjectUpserted(project.clone());
            rewrite_host_event(version, &mut event);
            assert_eq!(event == Event::ProjectUpserted(project.clone()), kept, "{version}");
            let mut event = Event::WorkspaceUpserted(workspace.clone());
            rewrite_host_event(version, &mut event);
            assert_eq!(event == Event::WorkspaceUpserted(workspace.clone()), kept, "{version}");
            for outcome in [Outcome::Project(project.clone()), Outcome::Workspace(workspace.clone())] {
                let mut result = pb::CommandResult {
                    result: Some(outcome.clone()),
                    ..Default::default()
                };
                rewrite_result(version, &mut result);
                assert_eq!(result.result == Some(outcome), kept, "{version}");
            }
            // The author of a prompt, in a `session:` stream and in `read_events`.
            let mut event = prompt.clone();
            assert!(rewrite_agent_event(version, &mut event));
            assert_eq!(event == prompt, kept, "{version}");
            let mut result = pb::CommandResult {
                result: Some(Outcome::Events(pb::EventList {
                    events: vec![prompt.clone()],
                    first_seq: 3,
                })),
                ..Default::default()
            };
            rewrite_result(version, &mut result);
            let Some(Outcome::Events(list)) = result.result else {
                panic!("events");
            };
            assert_eq!(list.events == [prompt.clone()], kept, "{version}");
        }
        // The nine commands need protocol 2.
        for body in [
            Body::OpenChief(pb::OpenChief {}),
            Body::SetWorkspaceLevel(pb::SetWorkspaceLevel::default()),
            Body::DecideChiefAction(pb::DecideChiefAction::default()),
            Body::AnswerChiefItem(pb::AnswerChiefItem::default()),
            Body::ReadPlan(pb::ReadPlan::default()),
            Body::ListPlans(pb::ListPlans {}),
            Body::ChangePlan(pb::ChangePlan::default()),
            Body::StartPlan(pb::StartPlan::default()),
            Body::StopPlan(pb::StopPlan::default()),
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

    #[test]
    fn e44c_protocol_1_gets_no_uncommitted_and_no_conflicts() {
        let pull_request = pb::PullRequest {
            number: 7,
            conflicts: true,
            ..Default::default()
        };
        let state = pb::GitState {
            uncommitted: 3,
            unpushed: 1,
            pull_request: Some(pull_request.clone()),
            ..Default::default()
        };
        let mut old = state.clone();
        rewrite_git_state(1, &mut old);
        assert_eq!((old.uncommitted, old.unpushed), (0, 1));
        assert_eq!(old.pull_request.as_ref().map(|pr| (pr.number, pr.conflicts)), Some((7, false)));
        let mut new = state.clone();
        rewrite_git_state(2, &mut new);
        assert_eq!(new, state);

        let mut result = pb::CommandResult {
            result: Some(Outcome::PullRequest(pull_request)),
            ..Default::default()
        };
        rewrite_result(1, &mut result);
        assert!(matches!(
            result.result,
            Some(Outcome::PullRequest(pb::PullRequest {
                conflicts: false,
                number: 7,
                ..
            }))
        ));
    }

    /// CONTRACTS-22.md 3.1: protocol 1 gets no lines, set or not;
    /// protocol 2 gets them as they are, 0 included.
    #[test]
    fn e2201_protocol_1_gets_no_lines() {
        for lines in [Some(0), Some(26)] {
            let state = pb::GitState {
                ahead: 1,
                lines_added: lines,
                lines_removed: lines.map(|lines| lines / 2),
                ..Default::default()
            };
            let mut old = state.clone();
            rewrite_git_state(1, &mut old);
            assert_eq!((old.lines_added, old.lines_removed, old.ahead), (None, None, 1));
            let mut new = state.clone();
            rewrite_git_state(2, &mut new);
            assert_eq!(new, state);
        }
    }

    /// `ring` is a dependency for the cards of part 7; this proves it builds.
    #[test]
    fn e702_unit_ring_builds() {
        assert_eq!(ring::digest::digest(&ring::digest::SHA256, b"").as_ref().len(), 32);
    }

    #[test]
    fn e1201_version_1_gets_a_stored_start_steps_as_raw_and_no_transient_one() {
        let steps = |seq: u64| pb::AgentEvent {
            seq,
            turn_id: "t1".to_string(),
            body: Some(pb::agent_event::Body::StartSteps(pb::StartSteps::default())),
            ..Default::default()
        };
        let raw = pb::AgentEvent {
            body: Some(pb::agent_event::Body::Raw(pb::RawEvent {
                native_type: "start_steps".to_string(),
            })),
            ..steps(4)
        };
        assert!(!rewrite_agent_event(1, &mut steps(0)), "a transient one is not sent on version 1");
        let mut stored = steps(4);
        assert!(rewrite_agent_event(1, &mut stored));
        assert_eq!(stored, raw, "the same number and turn, as raw");
        let mut kept = steps(4);
        assert!(rewrite_agent_event(2, &mut kept));
        assert_eq!(kept, steps(4), "version 2 gets it as it is");
        assert!(rewrite_agent_event(2, &mut steps(0)));
        let other = pb::AgentEvent {
            seq: 5,
            body: Some(pb::agent_event::Body::Notice(pb::Notice::default())),
            ..Default::default()
        };
        let mut result = pb::CommandResult {
            result: Some(Outcome::Events(pb::EventList {
                events: vec![steps(4), other.clone()],
                first_seq: 4,
            })),
            ..Default::default()
        };
        rewrite_result(1, &mut result);
        let Some(Outcome::Events(list)) = result.result else {
            panic!("events");
        };
        assert_eq!(list.events, [raw, other], "read_events has no gap either");
        let list = pb::Command {
            command_id: String::new(),
            body: Some(Body::ListChatStarts(pb::ListChatStarts::default())),
        };
        assert_eq!(check_command(1, &list).expect_err("version 1").code, pb::ErrorCode::InvalidArgument);
        assert!(check_command(2, &list).is_ok());
    }

    #[test]
    fn e1901_version_1_gets_an_api_retry_as_the_raw_event_of_before() {
        let retry = |seq: u64| pb::AgentEvent {
            seq,
            turn_id: "t1".to_string(),
            body: Some(pb::agent_event::Body::ApiRetry(pb::ApiRetry {
                attempt: 3,
                max_retries: 10,
                ..Default::default()
            })),
            ..Default::default()
        };
        let mut old = retry(7);
        assert!(rewrite_agent_event(1, &mut old));
        let raw = pb::AgentEvent {
            body: Some(pb::agent_event::Body::Raw(pb::RawEvent {
                native_type: "system/api_retry".to_string(),
            })),
            ..retry(7)
        };
        assert_eq!(old, raw, "the same number and turn");
        let mut kept = retry(7);
        assert!(rewrite_agent_event(2, &mut kept));
        assert_eq!(kept, retry(7), "version 2 gets it as it is");
    }

    #[test]
    fn e1200_unit_the_commands_of_part_12_need_protocol_2() {
        let bodies = [
            Body::ListAgentInventory(pb::ListAgentInventory::default()),
            Body::AgentInventoryAction(pb::AgentInventoryAction::default()),
            Body::FinishAgentSignIn(pb::FinishAgentSignIn::default()),
            Body::ListApprovalModes(pb::ListApprovalModes::default()),
            Body::SetApprovalMode(pb::SetApprovalMode::default()),
            Body::ListLogFiles(pb::ListLogFiles::default()),
            Body::LogFileAction(pb::LogFileAction::default()),
            Body::SetLogSettings(pb::SetLogSettings::default()),
            Body::ReadLogFile(pb::ReadLogFile::default()),
        ];
        for body in bodies {
            let command = pb::Command {
                command_id: String::new(),
                body: Some(body),
            };
            assert_eq!(
                check_command(1, &command).expect_err("version 1").code,
                pb::ErrorCode::InvalidArgument
            );
            assert!(check_command(2, &command).is_ok());
        }
    }

    #[test]
    fn e2001_the_commands_of_part_20_need_protocol_2() {
        for body in [Body::ReadTailnet(pb::ReadTailnet {}), Body::TestLink(pb::TestLink::default())] {
            let command = pb::Command {
                command_id: String::new(),
                body: Some(body),
            };
            assert_eq!(
                check_command(1, &command).expect_err("version 1").code,
                pb::ErrorCode::InvalidArgument
            );
            assert!(check_command(2, &command).is_ok());
        }
    }

    #[test]
    fn e2101_read_access_needs_protocol_2() {
        let command = pb::Command {
            command_id: String::new(),
            body: Some(Body::ReadAccess(pb::ReadAccess {})),
        };
        assert_eq!(
            check_command(1, &command).expect_err("version 1").code,
            pb::ErrorCode::InvalidArgument
        );
        assert!(check_command(2, &command).is_ok());
    }

    #[test]
    fn e1903_the_commands_of_part_19_need_protocol_2() {
        let bodies = [
            Body::ReadMachineHealth(pb::ReadMachineHealth {}),
            Body::SetKeepAwake(pb::SetKeepAwake::default()),
            Body::RestartMachine(pb::RestartMachine::default()),
            Body::CancelRestart(pb::CancelRestart {}),
        ];
        for body in bodies {
            let command = pb::Command {
                command_id: String::new(),
                body: Some(body),
            };
            assert_eq!(
                check_command(1, &command).expect_err("version 1").code,
                pb::ErrorCode::InvalidArgument
            );
            assert!(check_command(2, &command).is_ok());
        }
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
    fn e1801_the_commands_of_part_18_need_protocol_2() {
        for body in [
            Body::ListVault(pb::ListVault {}),
            Body::SetVaultKey(pb::SetVaultKey::default()),
            Body::RemoveVaultKey(pb::RemoveVaultKey::default()),
            Body::BeginXLogin(pb::BeginXLogin::default()),
            Body::FinishXLogin(pb::FinishXLogin::default()),
            Body::SignOutX(pb::SignOutX {}),
            Body::ReadXAccount(pb::ReadXAccount {}),
            Body::SyncX(pb::SyncX {}),
            Body::ListXPosts(pb::ListXPosts::default()),
            Body::ReadXMedia(pb::ReadXMedia::default()),
            Body::StartBuild(pb::StartBuild::default()),
            Body::ListAsks(pb::ListAsks {}),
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

#[cfg(test)]
mod e3832_tests {
    use super::*;

    #[test]
    fn e3832_only_protocol_two_keeps_the_sources_in_snapshots_and_replacements() {
        let original = pb::WorkspacePorts {
            workspace_id: "one".into(),
            ports: vec![pb::ListeningPort {
                port: 8000,
                pid: 24,
                command: "server".into(),
                address: "::1".into(),
            }],
            sources: vec![pb::ListenerSource {
                port: 8000,
                pid: 24,
                tree: pb::listener_source::Tree::Terminal as i32,
            }],
        };
        for version in [1, 2] {
            let mut expected = original.clone();
            if version == 1 {
                expected.sources.clear();
            }
            let mut snapshot = pb::HostSnapshot {
                ports: vec![original.clone()],
                ..Default::default()
            };
            let mut numbers = HostNumbers::start(version, 7, &mut snapshot);
            assert_eq!(snapshot.ports, std::slice::from_ref(&expected));
            let mut event = Event::WorkspacePorts(original.clone());
            assert_eq!(numbers.number(8, &event), Some(8));
            rewrite_host_event(version, &mut event);
            assert_eq!(event, Event::WorkspacePorts(expected));
        }
    }
}

#[cfg(test)]
mod e3976_tests {
    use super::*;

    #[test]
    fn e3976_only_version_two_receives_the_turn_start_on_each_chat_path() {
        let current = pb::Chat {
            state: pb::SessionState::Running as i32,
            turn_started_ms: Some(123),
            ..Default::default()
        };
        for (version, started) in [(1, None), (2, current.turn_started_ms)] {
            let expected = pb::Chat {
                turn_started_ms: started,
                ..current.clone()
            };
            let mut snapshot = pb::HostSnapshot {
                chats: vec![current.clone()],
                ..Default::default()
            };
            HostNumbers::start(version, 0, &mut snapshot);
            assert_eq!(snapshot.chats, std::slice::from_ref(&expected));
            let mut event = Event::ChatUpserted(current.clone());
            rewrite_host_event(version, &mut event);
            assert_eq!(event, Event::ChatUpserted(expected.clone()));
            let mut reset = pb::SessionReset {
                chat: Some(current.clone()),
                ..Default::default()
            };
            rewrite_session_reset(version, &mut reset);
            assert_eq!(reset.chat.as_ref(), Some(&expected));
            let mut result = pb::CommandResult {
                result: Some(Outcome::Chat(current.clone())),
                ..Default::default()
            };
            rewrite_result(version, &mut result);
            assert_eq!(result.result, Some(Outcome::Chat(expected)));
        }
    }
}

#[cfg(test)]
mod e4132_tests {
    use super::*;

    #[test]
    fn e4132_legacy_clients_receive_no_turn_outcome() {
        let legacy = pb::Chat {
            last_seq: 42,
            state: pb::SessionState::Exited as i32,
            ..Default::default()
        };
        let current = pb::Chat {
            last_turn: Some(pb::ChatTurnOutcome {
                status: pb::TurnStatus::Failed as i32,
                seq: 40,
                completed_ms: 85,
                duration_ms: Some(0),
            }),
            ..legacy.clone()
        };
        for (version, expected) in [(1, &legacy), (2, &current)] {
            let mut snapshot = pb::HostSnapshot {
                chats: vec![current.clone()],
                ..Default::default()
            };
            HostNumbers::start(version, 0, &mut snapshot);
            assert_eq!(snapshot.chats, std::slice::from_ref(expected));
            let mut event = Event::ChatUpserted(current.clone());
            rewrite_host_event(version, &mut event);
            assert_eq!(event, Event::ChatUpserted(expected.clone()));
            let mut reset = pb::SessionReset {
                chat: Some(current.clone()),
                ..Default::default()
            };
            rewrite_session_reset(version, &mut reset);
            assert_eq!(reset.chat.as_ref(), Some(expected));
            let mut result = pb::CommandResult {
                result: Some(Outcome::Chat(current.clone())),
                ..Default::default()
            };
            rewrite_result(version, &mut result);
            assert_eq!(result.result, Some(Outcome::Chat(expected.clone())));
        }
    }
}

#[cfg(test)]
mod e4142_tests {
    use super::*;

    #[test]
    fn e4142_no_acknowledgement_metadata_on_a_legacy_snapshot() {
        for set in [false, true] {
            let current = pb::Chat {
                last_seq: 37,
                failure_set_aside: Some(set),
                last_turn: Some(pb::ChatTurnOutcome {
                    seq: 35,
                    status: pb::TurnStatus::Failed as i32,
                    completed_ms: 80,
                    duration_ms: None,
                }),
                ..Default::default()
            };
            for version in [1, 2] {
                let mut snapshot = pb::HostSnapshot {
                    chats: vec![current.clone()],
                    ..Default::default()
                };
                HostNumbers::start(version, 0, &mut snapshot);
                let mut change = Event::ChatUpserted(current.clone());
                rewrite_host_event(version, &mut change);
                let expected = if version == 2 {
                    current.clone()
                } else {
                    pb::Chat {
                        last_seq: 37,
                        ..Default::default()
                    }
                };
                assert_eq!(snapshot.chats, std::slice::from_ref(&expected));
                assert_eq!(change, Event::ChatUpserted(expected));
            }
        }
    }
}

#[cfg(test)]
mod terminal_activity_tests {
    use super::{Event, HostNumbers, Outcome, pb, rewrite_host_event, rewrite_result};

    #[test]
    fn e4665_only_protocol_two_receives_the_reviewed_key_edit_capability() {
        for version in [1, 2] {
            let mut snapshot = pb::HostSnapshot {
                supports_reviewed_vault_edits: true,
                ..Default::default()
            };
            let _numbers = HostNumbers::start(version, 7, &mut snapshot);
            assert_eq!(snapshot.supports_reviewed_vault_edits, version == 2);
        }
    }

    #[test]
    fn e4229_version_one_omits_samples_and_version_two_preserves_known_idle() {
        for version in [1, 2] {
            for active in [Some(true), Some(false), None] {
                let info = pb::TerminalInfo {
                    name: "Setup".into(),
                    foreground_command: active,
                    ..Default::default()
                };
                let mut expected = info.clone();
                if version == 1 {
                    expected.foreground_command = None;
                }
                let mut snapshot = pb::HostSnapshot {
                    terminals: vec![info.clone()],
                    ..Default::default()
                };
                let mut numbers = HostNumbers::start(version, 7, &mut snapshot);
                assert_eq!(snapshot.terminals, [expected.clone()]);
                let mut event = Event::TerminalUpserted(info.clone());
                assert_eq!(numbers.number(8, &event), Some(8));
                rewrite_host_event(version, &mut event);
                assert_eq!(event, Event::TerminalUpserted(expected.clone()));

                let list = |row| Outcome::Terminals(pb::TerminalList { terminals: vec![row] });
                for (sent, received) in [
                    (Outcome::Terminal(info.clone()), Outcome::Terminal(expected.clone())),
                    (list(info), list(expected)),
                ] {
                    let mut reply = pb::CommandResult {
                        result: Some(sent),
                        ..Default::default()
                    };
                    rewrite_result(version, &mut reply);
                    assert_eq!(reply.result, Some(received));
                }
            }
        }
    }
}
