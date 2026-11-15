//! Card E60 (the lead), round 2. The ACP conversation and process
//! (CONTRACTS-5.md section 7, OpenCode first): the seam that card E59 left
//! in the session manager, with the same shape as `codex.rs`. The session
//! manager (`chats.rs`) calls each function below at the same moment as
//! its Codex twin, for a chat whose agent entry has the kind `ACP`; round 2
//! of E60 fills the bodies with no change to `chats.rs` or `start.rs`,
//! with the ACP conversation of `pitwall_agent::acp::process` (round 1).
//!
//! What the session manager already does for every kind, and these must
//! not do again: the journal and the decoder (`record`), the notes
//! `process`, `turn`, `approval` and `exit`, the queue, the checkpoints, the
//! idle stop, `AGENT_PROCESSES_MAX`, the stop sequence, and the timer of
//! `AGENT_INTERRUPT_WAIT` from the command `interrupt_chat`.
//!
//! The tools of E59 to reuse: `Engine::project_config_check` and
//! `Engine::allow_project_config_again` (5.10, `project_config.rs`),
//! `Engine::process_started` (the slot, the number, the tasks and the note
//! `process` of a process that started: `chats.rs`), `Engine::notice_with`
//! (a notice with its action of 18.6), `Engine::agent_waits` (the waits of
//! section 20, short in a test), `codex::program_of` (3.4), `Failed`, and
//! the process driver's `AgentProcess::start_command(argv, cwd, env,
//! chat_id)`, which clears the engine's environment and gives the child
//! exactly `env` (as `codex::process::start` does for Codex).

use std::collections::HashMap;
use std::sync::Arc;

use pitwall_core::EngineError;
use pitwall_protocol::not_built;
use pitwall_protocol::pb;
use serde_json::Value;

use super::{Chat, Failed, Picture, Recorded, State};
use crate::engine::Engine;

/// What the session manager keeps of the conversation of one ACP chat.
/// Card E60 adds its private fields here: the newest `configOptions` of
/// the chat (7.2, 11.2), the host requests with no answer, the open
/// `session/prompt`, the pending approvals' options, and what a process
/// needs to know of its handshake.
#[derive(Default)]
pub(crate) struct AcpState {
    _private: (),
}

impl Engine {
    /// Starts the process of an ACP chat (7.1, 7.2 step 1). In this order,
    /// and no program of the agent before the first one:
    ///
    /// 1. For the flavor `opencode`, the check of 5.10
    ///    (`project_config_check` with the kind `ACP` and the name of the
    ///    entry): `Refused` is the error as it is (its notice has the action
    ///    `project_config` or `fix_on_host`); `Allowed` is kept for step 7.
    ///    A plain ACP agent (no flavor) has no check.
    /// 2. The program of 3.4 (`codex::program_of`); none: the notice
    ///    "<name> is not installed on this host." with the action `install`.
    /// 3. For the flavor `opencode`: `<program> debug config` in the folder
    ///    of the workspace, with the environment of the chat and without
    ///    `OPENCODE_CONFIG_CONTENT`, at most `agent_waits().status`; the
    ///    keys of its `mcp` and `agent` members. A failure, no JSON object,
    ///    or no end in time: "Pitwall could not read the MCP servers of
    ///    <name>." with `retry`. Then `debug agent <name>` for each agent
    ///    with a wildcard rule (7.1), each at most `agent_waits().status`;
    ///    a last rule for `bash` or `edit` that is not `ask`: "The agent
    ///    <name> of your OpenCode config allows commands or edits with a
    ///    rule that Pitwall cannot override. Change its permission in the
    ///    config of OpenCode." with `fix_on_host`.
    /// 4. The instruction file `<root>/state/chats/<chat_id>/instruction.md`
    ///    (mode 0600) with `start_instruction` (section 15).
    /// 5. The command line of 7.1 (`command` as it is, no argument added),
    ///    in the folder of the workspace, with the environment of
    ///    CONTRACTS-3.md 6.2 (the engine plus `workspace_env`), then the
    ///    `env` of the entry, every `OPENCODE_` variable of the engine
    ///    removed but `OPENCODE_CONFIG` and `OPENCODE_CONFIG_DIR`, and for
    ///    the flavor `opencode` `OPENCODE_CONFIG_CONTENT` from
    ///    `acp::wire::opencode_config(…)` with the servers to turn off, the
    ///    agents and the instruction file. `take_slot` first; a start that
    ///    fails frees it (`free_slot`) and is "<name> did not start. The log
    ///    of the engine has the cause." with `retry` (the path in the log).
    /// 6. `process_started` (the note `process`), then with the first
    ///    process of a chat of the flavor `opencode` the notice of 7.1 with
    ///    the level `info`: "Your own MCP servers of OpenCode are off in a
    ///    Pitwall chat. The tools of Pitwall are on." (`st.had_process` is
    ///    false before the first one).
    /// 7. `initialize` of 7.2 step 1, with the timers of 5.2 (each request
    ///    of the handshake `agent_waits().init`, the whole of it
    ///    `agent_waits().init_max`). The rest of the handshake goes on in
    ///    `acp_frame`: `session/new` with the hub entry of section 14 in
    ///    `mcpServers`, or `session/resume` or `session/load` by 7.5 (with
    ///    neither: `session/new` and the warning of 7.5), then step 3 (the
    ///    model and the effort, 7.2). After an allowed start the digest is
    ///    taken again when the session is up (`allow_project_config_again`,
    ///    5.10 rule 7). The process is ready after the last answer of the
    ///    handshake: `run.ready` true, `set_slot(…, Some(now))`, then
    ///    `start_head(chat, st, false)`, as `codex_ready` does.
    ///
    /// Every failure of the handshake (no answer, an error answer, a
    /// `protocolVersion` other than `ACP_PROTOCOL_VERSION`: "This agent
    /// speaks version <n> of ACP. Pitwall speaks version 1." with
    /// `manage_agents`; a model or an effort that the option does not list:
    /// `choose_model`; the words of 7.2: `login`; a resume refused:
    /// `new_session`; else `retry`) stops the process with `begin_stop` and
    /// writes its notice with `notice_with`; the prompt stays `ACCEPTED`.
    pub(super) async fn acp_start(&self, chat: &Arc<Chat>, st: &mut State, agent: &pb::Agent) -> Result<(), Failed> {
        let _ = (chat, agent, &st.acp);
        not_built("E60")
    }

    /// One line of the agent, after `record` (the decoder of E52 made its
    /// events): the answers to the host requests of the handshake (7.2,
    /// 7.5) and of `session/set_config_option` outside it (11.3, with
    /// `agent_waits().init` and its failure rule: the row goes back, the
    /// notice "<name> did not take the model <value>." with
    /// `choose_model`); the newest `configOptions` of each answer; the
    /// requests of the agent (7.6): `session/request_permission` of an open
    /// turn waits for the owner (`recorded.approval` is true), one with no
    /// open turn is answered at once with the outcome `cancelled`, and
    /// every other request with the error `-32601` (`fs/write_text_file`
    /// and `fs/read_text_file` too). Nothing is written to a process that
    /// is being stopped (`st.process` is `None`).
    pub(super) async fn acp_frame(&self, chat: &Arc<Chat>, st: &mut State, recorded: &Recorded, line: &[u8]) {
        let _ = (chat, st, recorded, line);
        not_built("E60")
    }

    /// Step 3 of a turn for ACP (7.3), after the note `turn` and its row: a
    /// model or an effort that changed since the last turn first (7.3,
    /// 11.3), then `session/prompt` with the blocks (a picture in `pictures`
    /// as an image block when the chat has the capability `images`, else
    /// its path; for a plain ACP agent the block of 15.3 first in a new
    /// native session). `session/prompt` has no wait: its answer ends the
    /// turn (section 10). `run.model` is the model of the turn.
    pub(super) async fn acp_prompt(
        &self,
        chat: &Arc<Chat>,
        st: &mut State,
        blocks: &[pb::PromptBlock],
        pictures: &HashMap<String, Picture>,
    ) -> Result<(), EngineError> {
        let _ = (chat, st, blocks, pictures);
        not_built("E60")
    }

    /// `interrupt_chat` with a turn that runs (7.4): for each pending
    /// approval of the chat the note `approval` with the outcome
    /// `cancelled` by `user` and the answer `cancelled`, then the
    /// notification `session/cancel`. The session manager runs the timer of
    /// `AGENT_INTERRUPT_WAIT` from the command.
    pub(super) async fn acp_interrupt(&self, chat: &Arc<Chat>, st: &mut State) -> Result<(), EngineError> {
        let _ = (chat, st);
        not_built("E60")
    }

    /// The answer of the owner to an approval of ACP (9.3), after its note:
    /// `request` is the agent's `session/request_permission` as it came
    /// (its JSON `id` and its `options`); the answer is the option ID of
    /// the first option whose kind is `decision` (`acp::wire`), or the
    /// outcome `cancelled` for `DENY` of a request with no usable choice.
    /// Card E61 adds `choice_id`.
    pub(super) async fn acp_answer(
        &self,
        chat: &Arc<Chat>,
        st: &mut State,
        request: &Value,
        decision: pb::ApprovalOption,
    ) -> Result<(), EngineError> {
        let _ = (chat, st, request, decision);
        not_built("E60")
    }

    /// `update_chat` changed the model or the effort of a chat whose
    /// process lives (11.3): with no turn that runs,
    /// `session/set_config_option` now (the effort read again from its
    /// answer); with a turn that runs, before the next prompt.
    pub(super) async fn acp_settings_changed(&self, chat: &Arc<Chat>, st: &mut State) {
        let _ = (chat, st);
        not_built("E60")
    }

    /// The end of a turn of an ACP chat, after the session manager's
    /// `end_turn` (`failed`: the turn ended `FAILED`): what the
    /// conversation keeps of the turn is dropped.
    pub(super) async fn acp_turn_ended(&self, chat: &Arc<Chat>, st: &mut State, failed: bool) {
        let _ = (chat, st, failed);
        not_built("E60")
    }

    /// The end of a process of an ACP chat, after its note `exit`
    /// (`stopped`: the engine stopped it; `ready`: its handshake was done):
    /// a process that ended by itself before its handshake was done is a
    /// failed start, with its notice and action; the conversation of the
    /// process is dropped.
    pub(super) async fn acp_exited(&self, chat: &Arc<Chat>, st: &mut State, stopped: bool, ready: bool) {
        let _ = (chat, st, stopped, ready);
        not_built("E60")
    }
}
