//! The lead's wiring of two commands of the third version of CONTRACTS-3.md:
//! `upload_attachment` (section 15, card E39 does the files) and `hub_call`
//! (section 16, card E40 does the protocol), with the steps of part 4
//! (CONTRACTS-4.md 5.3). Card E3008: the tools of Chief answer only the
//! process of the chat's agent (CONTRACTS-30.md 4.3).

use std::collections::HashSet;
use std::sync::{Arc, LazyLock, Mutex};

use bastion_agent::hub::{self, CallOutcome, HubContext, HubStep};
use bastion_agent::tools::{self, HubTool, HubToolKind};
use bastion_core::EngineError;
use bastion_core::limits::{HUB_MESSAGE_MAX_BYTES, PORT_BLOCK};
use bastion_protocol::pb;
use bastion_protocol::pb::ErrorCode;
use bastion_term::procinfo;
use bastion_term::pty::ProcessIdentity;
use bastion_term::registry::Caller;

use crate::attachments;
use crate::chats::Chat;
use crate::chats::hub_approval::{self, Asked};
use crate::chief::worker_report;
use crate::engine::{Engine, failed, workspace_folder};
use crate::helpers::{self, lock};
use crate::tool_memory::ChatFacts;

/// CONTRACTS-30.md 4.3: how many parents may stand between the process at
/// the other end of the socket and the agent process of the chat.
const PARENT_STEPS: usize = 8;

/// The connections that a tool of Chief was refused to, so that the log has
/// one line for each (4.3). A connection leaves it when it closes. The
/// numbers of connections are unique in the process (`Caller.connection`),
/// so one set serves the engine.
static REFUSED: LazyLock<Mutex<HashSet<u64>>> = LazyLock::new(Default::default);

impl Engine {
    /// Section 15.1. The workspace must be ready. One part at a time for
    /// the whole engine.
    pub(crate) async fn upload_attachment(&self, part: pb::UploadAttachment) -> Result<pb::UploadStatus, EngineError> {
        let workspace = self.workspace(&part.workspace_id)?;
        if workspace.state != pb::WorkspaceState::Ready as i32 {
            return Err(failed(ErrorCode::FailedPrecondition, "this workspace is not ready"));
        }
        let project = self.project(&workspace.project_id)?;
        // Part 30 (CONTRACTS-30.md 4.2): nothing is written where Chief reads.
        crate::chief::home::refuse_own(&project)?;
        let folder = workspace_folder(self.paths(), &project, &workspace);
        // ponytail: one lock for every upload. A part is at most 512 KiB, so a
        // second upload waits a few milliseconds. Locks by upload if two
        // devices ever send big files at the same time.
        let _one = self.chats().uploads.lock().await;
        attachments::upload(&folder, &part).await
    }

    /// Section 16.2 of CONTRACTS-3.md. Card E420 switched this body to the
    /// steps of part 4 (`hub_call_steps`, CONTRACTS-4.md 5.3): the list of
    /// the chat comes from `ToolMemory`, and `hub::step` reads it.
    pub(crate) async fn hub_call(&self, call: pb::HubCall, caller: &Caller) -> Result<pb::HubReply, EngineError> {
        self.hub_call_steps(call, caller).await
    }

    /// CONTRACTS-4.md 5.3. Real code of P4.0, in this order.
    pub(crate) async fn hub_call_steps(&self, call: pb::HubCall, caller: &Caller) -> Result<pb::HubReply, EngineError> {
        let empty = || pb::HubReply { reply: String::new() };
        // (1) The size check and the context of part 3.
        let (live, context) = self.hub_context(&call)?;
        let (chat, starting) = {
            let state = live.state.lock().await;
            let starting = state
                .queue
                .first()
                .filter(|_| state.turn.is_none() && state.process.is_some() && state.run.as_ref().is_some_and(|r| r.report_tool))
                .map(|head| head.row.prompt_id.clone());
            (state.chat(), starting)
        };
        // (2) The tools of the chat, from memory (4.2 rule 8).
        let chat_facts = self.chat_facts(&chat)?;
        let input = self.tool_memory().await?.input_for(&chat_facts);
        // (3) With `send_feedback` beside `workspace_info` (CONTRACTS-10.md
        // section 3), in every chat, and `phone` whenever a phone is registered
        // for Phone Bridge (CONTRACTS-26.md section 6).
        let mut tools = tools::offered_hub_tools(&input);
        tools.insert(tools.len().min(1), hub::send_feedback_tool());
        let phones = self.phone_summaries();
        if !phones.is_empty() {
            tools.push(hub::phone_tool(&phones));
        }
        // Part 30 (CONTRACTS-30.md 4.3 rule 3): the tools of Chief for a
        // thread, and the verdict of a reviewer. Only for the process of the
        // chat's agent: any other process gets the list with none of them,
        // so that a call of one is an unknown tool. The rest of the list is
        // as it is (a thread still has no `run_agent`).
        let mut tools = self.with_chief_tools(&chat, tools);
        if let Some(tool) = worker_report::offered(self, &chat, starting.as_deref()).await {
            tools.push(tool);
        }
        let is_chief = |tool: &HubTool| matches!(tool.kind, HubToolKind::Chief(_) | HubToolKind::WorkerReport);
        if tools.iter().any(is_chief) && !self.chief_answers(caller, &chat.chat_id).await {
            tools.retain(|tool| !is_chief(tool));
        }
        // (4)
        let (id, tool, arguments) = match hub::step(&call.message, &context, &tools) {
            HubStep::Reply(reply) => {
                return Ok(pb::HubReply {
                    reply: reply.unwrap_or_default(),
                });
            }
            HubStep::Cancel { request_id } => {
                self.inner.hub_calls.cancel(caller.connection, &request_id);
                return Ok(empty());
            }
            HubStep::Call { id, tool, arguments } => (id, tool, arguments),
        };
        // (5) A call whose key was cancelled before does not run.
        let Some(guard) = self.inner.hub_calls.register(caller.connection, &id, &chat.chat_id) else {
            return Ok(empty());
        };
        // (6) The engine question (section 9). In the mode `AUTO` of the
        // chat (CONTRACTS-12.md 9.6), an outside tool in state `ON` runs as
        // one in state `ALWAYS`; the agent of the snapshot of (1).
        if tool.asks {
            let unasked = match self.hub_approval_mode(&chat_facts, &chat.agent) {
                pb::ApprovalMode::Auto => matches!(tool.kind, HubToolKind::Outside { .. }),
                pb::ApprovalMode::ApproveAll if self.is_chat_or_engine_caller(caller, &chat.chat_id).await => {
                    let state = live.state.lock().await;
                    self.approve_all_active(&live, &state)
                }
                _ => false,
            };
            let decision = if unasked {
                Asked::Run
            } else {
                hub_approval::ask(self, &chat.chat_id, &tool, &arguments, &guard).await
            };
            match decision {
                // An end that came while the answer was handed over wins: the tool does not run.
                Asked::Run if guard.is_ended() => return Ok(empty()),
                Asked::Run => {}
                Asked::Reply(outcome) => {
                    return Ok(pb::HubReply {
                        reply: hub::call_reply(&id, &outcome),
                    });
                }
                Asked::Ended => return Ok(empty()),
            }
        }
        // (7)
        let outcome = match &tool.kind {
            HubToolKind::Outside { server, tool } => self.call_outside_tool(server, tool, arguments, &guard).await,
            HubToolKind::RunAgent => self.run_agent(&chat, arguments, &guard).await,
            HubToolKind::DeviceRun => self.device_run(&chat, arguments, &guard).await,
            HubToolKind::Phone => self.call_phone(&chat, arguments, &guard).await,
            HubToolKind::SendFeedback => Some(self.send_feedback(&chat, &arguments)),
            // Part 30 (CONTRACTS-30.md section 5): `chief/`.
            HubToolKind::Chief(tool) => self.chief_tool(*tool, &chat, arguments, &guard).await,
            HubToolKind::WorkerReport => worker_report::submit(self, &chat, arguments, &guard, caller).await,
            // `step` answers `workspace_info` itself.
            HubToolKind::WorkspaceInfo => Some(CallOutcome::Text {
                text: "internal: workspace_info is answered by the hub".to_string(),
                is_error: true,
            }),
        };
        // (8) No outcome: the call ended, and the agent no longer waits.
        Ok(match outcome {
            Some(outcome) => pb::HubReply {
                reply: hub::call_reply(&id, &outcome),
            },
            None => empty(),
        })
    }

    /// The `bastion mcp` connection of `caller` ended (5.3, rule 4 of the
    /// end): every call of it ends.
    pub(crate) fn hub_connection_closed(&self, caller: &Caller) {
        self.inner.hub_calls.end_connection(caller.connection);
        lock(&REFUSED).remove(&caller.connection);
    }

    /// True when the tools of Chief of the chat `chat_id` answer `caller`
    /// (CONTRACTS-30.md 4.3): a caller of the local socket whose process is
    /// the chat's own (`call_is_from_chat`), or one that the engine makes
    /// itself (local, with no peer pid: the local socket serves no
    /// connection without one). A refusal is logged once for each
    /// connection, with the pid and the chat, never the arguments.
    pub(crate) async fn chief_answers(&self, caller: &Caller, chat_id: &str) -> bool {
        if self.is_chat_or_engine_caller(caller, chat_id).await {
            return true;
        }
        let Some(ProcessIdentity { pid, .. }) = caller.peer_pid else {
            return false;
        };
        if lock(&REFUSED).insert(caller.connection) {
            tracing::warn!(
                pid,
                chat = %chat_id,
                connection = caller.connection,
                "a process that is not the agent of the chat called its hub: it gets no tool of Chief"
            );
        }
        false
    }

    async fn is_chat_or_engine_caller(&self, caller: &Caller, chat_id: &str) -> bool {
        caller.local && (caller.peer_pid.is_none() || self.call_is_from_chat(caller, chat_id).await)
    }

    /// CONTRACTS-30.md 4.3: true when the process at the other end of the
    /// connection of `caller`, or one of its parents up to `PARENT_STEPS`
    /// steps, is the live agent process of the chat `chat_id`: the same pid
    /// with the same start time. The process at the other end is checked
    /// the same way first: once it ended, its pid may be a process of the
    /// chat's tree. False when the caller has no peer pid, the chat has no
    /// agent process, and when any step fails. The walk reads the system on
    /// a blocking thread, with no wait inside it.
    pub(crate) async fn call_is_from_chat(&self, caller: &Caller, chat_id: &str) -> bool {
        let (Some(peer), Some(agent)) = (caller.peer_pid, self.agent_process(chat_id)) else {
            return false;
        };
        let alive = move || procinfo::start_time(peer.pid).is_ok_and(|started| started == peer.start_time);
        match helpers::blocking(move || Ok(alive() && descends_from(peer.pid, agent))).await {
            Ok(from_chat) => from_chat,
            Err(error) => {
                tracing::error!(%error, chat = %chat_id, "the parents of a caller of the hub could not be read");
                false
            }
        }
    }

    /// The size check of 16.2 and the `HubContext` of the chat (part 3).
    fn hub_context(&self, call: &pb::HubCall) -> Result<(Arc<Chat>, HubContext), EngineError> {
        if call.message.len() > HUB_MESSAGE_MAX_BYTES {
            return Err(EngineError::invalid(format!(
                "a message for the tool hub is at most {HUB_MESSAGE_MAX_BYTES} bytes"
            )));
        }
        let chat = self.chat(&call.chat_id)?;
        let workspace = self.workspace(&chat.workspace_id)?;
        let project = self.project(&workspace.project_id)?;
        let context = HubContext {
            engine_build: bastion_core::BUILD.to_string(),
            project: project.name.clone(),
            host: rustix::system::uname().nodename().to_string_lossy().into_owned(),
            folder: workspace_folder(self.paths(), &project, &workspace).to_string_lossy().into_owned(),
            branch: workspace.branch.clone(),
            start_ref: workspace.start_ref.clone(),
            port: u16::try_from(workspace.port_base).ok().filter(|port| *port != 0),
            port_block: PORT_BLOCK as u16,
            shared: project.settings.shared_folders.clone(),
        };
        Ok((chat, context))
    }

    /// What `ToolMemory::input_for` needs to know of a chat (21.2), with its
    /// family from the entry of its agent (`Engine::tool_facts`).
    fn chat_facts(&self, chat: &pb::Chat) -> Result<ChatFacts, EngineError> {
        self.tool_facts(&chat.chat_id, &chat.workspace_id, &chat.agent)
    }
}

/// True when the process `pid`, or one of its parents up to `PARENT_STEPS`
/// steps, is the process `agent`: its pid, with the start time that the
/// engine read when it started it. A start time of 0 is a process that
/// ended before it was read. False when a step fails. Blocking.
fn descends_from(pid: u32, agent: ProcessIdentity) -> bool {
    if agent.start_time == 0 {
        return false;
    }
    let mut pid = pid;
    for _ in 0..PARENT_STEPS {
        if pid == agent.pid {
            break;
        }
        pid = match procinfo::parent_pid(pid) {
            // launchd or init: an agent of the engine is never above it.
            Ok(parent) if parent > 1 => parent,
            _ => return false,
        };
    }
    // The same pid is the same process only with the same start time.
    pid == agent.pid && procinfo::start_time(pid).is_ok_and(|started| started == agent.start_time)
}

#[cfg(test)]
mod tests {
    use std::time::{Duration, Instant};

    use super::*;

    /// A chain of processes, each the child of the one before: the first is
    /// a child of this test. It writes the pids, first to last, into `out`,
    /// and the last one sleeps; each of the others waits for its child.
    const CHAIN: &str = r#"
import os, sys, time
depth, out = int(sys.argv[1]), sys.argv[2]
pids = [os.getpid()]
for _ in range(depth):
    child = os.fork()
    if child:
        os.waitpid(child, 0)
        os._exit(0)
    pids.append(os.getpid())
with open(out + ".tmp", "w") as f:
    f.write(" ".join(str(pid) for pid in pids))
os.rename(out + ".tmp", out)
time.sleep(60)
"#;

    fn identity(pid: u32) -> ProcessIdentity {
        ProcessIdentity {
            pid,
            start_time: procinfo::start_time(pid).expect("a start time"),
        }
    }

    /// CONTRACTS-30.md 4.3: the agent is the process itself or one of its
    /// parents up to 8 steps, by its pid and its start time.
    #[test]
    fn e3008_a_process_comes_from_the_agent_at_most_eight_parents_up() {
        let dir = tempfile::tempdir().expect("a temp folder");
        let out = dir.path().join("pids");
        let mut top = std::process::Command::new("python3")
            .arg("-c")
            .arg(CHAIN)
            .arg((PARENT_STEPS + 1).to_string())
            .arg(&out)
            .spawn()
            .expect("python3");
        let deadline = Instant::now() + Duration::from_secs(60);
        while !out.exists() && Instant::now() < deadline {
            std::thread::sleep(Duration::from_millis(10));
        }
        let pids: Vec<u32> = std::fs::read_to_string(&out)
            .expect("the pids of the chain")
            .split(' ')
            .map(|pid| pid.parse().expect("a pid"))
            .collect();
        let last = *pids.last().expect("the last process");
        let seen = [
            descends_from(last, identity(last)),
            // 8 steps up.
            descends_from(last, identity(pids[1])),
            // 9 steps up: too far.
            descends_from(last, identity(pids[0])),
            // A child is no parent.
            descends_from(pids[1], identity(last)),
            // This test, the parent of the chain, is 10 steps up.
            descends_from(last, identity(std::process::id())),
        ];
        // The same pid with another start time is another process; a
        // start time of 0 is none.
        let other = ProcessIdentity {
            start_time: identity(pids[5]).start_time + 1,
            ..identity(pids[5])
        };
        let zero = ProcessIdentity {
            start_time: 0,
            ..identity(pids[5])
        };
        let other_seen = (descends_from(last, other), descends_from(last, zero));
        let ends = identity(last);
        // The last one ends, and each one of the chain after its child.
        let _ = rustix::process::kill_process(
            rustix::process::Pid::from_raw(last as i32).expect("a pid"),
            rustix::process::Signal::KILL,
        );
        let _ = top.wait();
        assert_eq!(seen, [true, true, false, false, false]);
        assert_eq!(other_seen, (false, false));
        // A process that ended is not the agent any more.
        assert!(!descends_from(last, ends));
    }

    /// The pid of the agent, with no process at the other end of the
    /// socket: a caller that the engine makes itself has no peer pid.
    #[test]
    fn e3008_this_process_comes_from_itself_and_its_parent() {
        let me = identity(std::process::id());
        assert!(descends_from(std::process::id(), me));
        let parent = std::os::unix::process::parent_id();
        if parent > 1 {
            assert!(descends_from(std::process::id(), identity(parent)));
        }
        assert!(!descends_from(0x7fff_fff0, me), "no such process");
    }
}
