//! Owner-only settings and the instructions actually received by the local agent fixtures.
mod common;

use std::os::unix::fs::PermissionsExt;

use bastion_net::{devices::CLI_DEVICE_ID, version::check_command};
use bastion_protocol::ids::{is_valid_id, new_id};
use bastion_protocol::pb::{self, ReadProjectPrompt, command::Body, command_result::Result as Outcome};
use bastion_term::registry::{Caller, Upper};
use bastion_work::chats::start_instruction;
use common::acp_world::AcpWorld;
use common::claude_world::ClaudeWorld;
use common::codex_world::{CodexWorld, approvals};
use common::engine_world::EngineWorld;
use common::move_world::{as_mac, as_mac_with};
use prost::Message;
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use tokio::runtime::Runtime;

type TestResult<T = ()> = Result<T, Box<dyn std::error::Error>>;

const NOTE: &str = "  Use the project guide.\n\tKeep café examples.  ";

fn target(w: &EngineWorld, project: &pb::Project) -> TestResult<ReadProjectPrompt> {
    let owner = w
        .registry
        .host_snapshot()
        .organizations
        .into_iter()
        .find(|o| o.organization_id == project.organization_id)
        .ok_or("project has no owner")?;
    Ok(ReadProjectPrompt {
        project_id: project.project_id.clone(),
        project_created_ms: project.created_ms,
        organization_id: owner.organization_id,
        organization_created_ms: owner.created_ms,
        origin_sha256: Sha256::digest(project.origin_url.as_bytes()).to_vec(),
    })
}

fn set(key: &ReadProjectPrompt, revision: &str, text: &str) -> Body {
    Body::SetProjectPrompt(pb::SetProjectPrompt {
        target: Some(key.clone()),
        expected_revision: revision.to_owned(),
        text: text.to_owned(),
    })
}

fn read(rt: &Runtime, w: &EngineWorld, key: &ReadProjectPrompt, id: &str) -> TestResult<pb::ProjectPrompt> {
    let Ok(Outcome::ProjectPrompt(value)) = rt.block_on(as_mac_with(w, id, Body::ReadProjectPrompt(key.clone()))) else {
        return Err("missing project prompt".into());
    };
    assert_eq!(value.target.as_ref(), Some(key));
    Ok(value)
}

#[test]
fn e4492_reads_are_private_and_only_the_done_receipt_is_stored() -> TestResult {
    let rt = Runtime::new()?;
    let w = rt.block_on(EngineWorld::new("exit 1"));
    let folder = w.main("Notes");
    std::fs::create_dir(&folder)?;
    let key = target(&w, &rt.block_on(w.open(&folder)))?;
    let read_id = new_id();
    let write_id = new_id();
    let first = read(&rt, &w, &key, &read_id)?;
    assert!(first.text.is_empty() && first.revision.is_empty());
    let write = set(&key, "", NOTE);
    assert_eq!(
        rt.block_on(as_mac_with(&w, &write_id, write.clone())),
        Ok(Outcome::Done(pb::Done {}))
    );
    let saved = read(&rt, &w, &key, &read_id)?;
    assert!(saved.text == NOTE && is_valid_id(&saved.revision));
    {
        let store = w.store.lock().map_err(|_| "store lock")?;
        assert!(store.stored_result(&read_id, 0, 0)?.is_none());
        let bytes = store.stored_result(&write_id, 0, 0)?.ok_or("missing receipt")?;
        assert_eq!(
            pb::CommandResult::decode(bytes.as_slice())?.result,
            Some(Outcome::Done(pb::Done {}))
        );
    }

    // Reuse successful command IDs. Caller validation must precede even stored-result replay.
    for (id, body) in [(read_id, Body::ReadProjectPrompt(key.clone())), (write_id.clone(), write.clone())] {
        let command = pb::Command {
            command_id: id,
            body: Some(body),
        };
        assert!(check_command(1, &command).is_err() && check_command(2, &command).is_ok());
        for device_id in [CLI_DEVICE_ID.to_owned(), new_id()] {
            let caller = Caller {
                device_id,
                local: true,
                ..Default::default()
            };
            let result = rt.block_on(w.engine.execute_from(command.clone(), &caller));
            assert!(matches!(result.result, Some(Outcome::Error(e)) if e.code() == pb::ErrorCode::FailedPrecondition));
        }
    }
    assert!(matches!(
        rt.block_on(as_mac(&w, set(&key, &saved.revision, ""))),
        Ok(Outcome::Done(_))
    ));
    assert!(matches!(
        rt.block_on(as_mac_with(&w, &write_id, write.clone())),
        Ok(Outcome::Done(_))
    ));
    assert!(rt.block_on(as_mac(&w, write)).is_err());
    let cleared = read(&rt, &w, &key, &new_id())?;
    assert!(cleared.text.is_empty() && is_valid_id(&cleared.revision) && cleared.revision != saved.revision);
    Ok(())
}

#[test]
fn e4492_only_one_review_wins_and_neither_stale_nor_other_projects_can_use_it() -> TestResult {
    let rt = Runtime::new()?;
    let w = rt.block_on(EngineWorld::new("exit 1"));
    let mut keys = Vec::new();
    for name in ["red", "blue"] {
        let folder = w.main(name);
        std::fs::create_dir(&folder)?;
        keys.push(target(&w, &rt.block_on(w.open(&folder)))?);
    }
    let key = &keys[0];
    let (a, b) = rt.block_on(async { tokio::join!(as_mac(&w, set(key, "", "Red")), as_mac(&w, set(key, "", "Blue"))) });
    let winner = match (a, b) {
        (Ok(Outcome::Done(_)), Err(_)) => "Red",
        (Err(_), Ok(Outcome::Done(_))) => "Blue",
        _ => return Err("expected exactly one writer".into()),
    };
    let current = read(&rt, &w, key, &new_id())?;
    assert!(current.text == winner && is_valid_id(&current.revision));
    assert!(rt.block_on(as_mac(&w, set(key, &current.revision, winner))).is_err());
    assert!(rt.block_on(as_mac(&w, set(&keys[1], &current.revision, NOTE))).is_err());
    assert!(read(&rt, &w, &keys[1], &new_id())?.text.is_empty());
    for field in 0..4 {
        let mut stale = key.clone();
        match field {
            0 => stale.project_created_ms += 1,
            1 => stale.organization_created_ms += 1,
            2 => stale.organization_id = new_id(),
            _ => stale.origin_sha256[0] ^= 1,
        }
        assert!(rt.block_on(as_mac(&w, Body::ReadProjectPrompt(stale.clone()))).is_err());
        assert!(rt.block_on(as_mac(&w, set(&stale, &current.revision, NOTE))).is_err());
    }
    assert_eq!(read(&rt, &w, key, &new_id())?, current);
    Ok(())
}

fn save(rt: &Runtime, c: &CodexWorld) -> TestResult<String> {
    let key = target(&c.w, &c.project)?;
    // EngineWorld adds a local bare origin. The Mac sees an empty string in its place,
    // which must not authorize a write until the project really has no stored origin.
    let mut project = c.w.row(&c.project.project_id);
    assert!(c.project.origin_url.is_empty() && !project.origin_url.is_empty());
    assert!(rt.block_on(as_mac(&c.w, set(&key, "", NOTE))).is_err());
    project.origin_url.clear();
    c.w.store.lock().map_err(|_| "store lock")?.update_project(&project)?;
    assert_eq!(rt.block_on(as_mac(&c.w, set(&key, "", NOTE))), Ok(Outcome::Done(pb::Done {})));
    let base = start_instruction(&project, &c.workspace);
    Ok(format!("{base}\n\nProject instructions:\n{NOTE}"))
}

#[test]
fn e4492_claude_keeps_a_running_session_and_only_new_processes_get_the_change() -> TestResult {
    let rt = Runtime::new()?;
    let a = rt.block_on(ClaudeWorld::new());
    let c = &a.c;
    let first = rt.block_on(a.claude_chat()).chat_id;
    rt.block_on(c.send(&first, "first"));
    rt.block_on(a.passes(&first, 1));
    let before = rt.block_on(c.events(&first));
    let expected = save(&rt, c)?;
    assert_eq!(rt.block_on(c.events(&first)), before);
    rt.block_on(c.send(&first, "again"));
    rt.block_on(a.passes(&first, 2));
    assert_eq!(a.claude_starts().len(), 1);
    let second = rt.block_on(a.claude_chat()).chat_id;
    rt.block_on(c.send(&second, "new"));
    rt.block_on(a.passes(&second, 1));
    let starts = a.claude_starts();
    assert_eq!(starts.len(), 2);
    let base = start_instruction(&c.w.row(&c.project.project_id), &c.workspace);
    for (start, wanted) in starts.iter().zip([base, expected]) {
        let argv = start["argv"].as_array().ok_or("missing Claude arguments")?;
        let values: Vec<_> = argv
            .windows(2)
            .filter(|pair| pair[0] == "--append-system-prompt")
            .map(|pair| &pair[1])
            .collect();
        assert_eq!(values, [&json!(wanted)]);
    }
    let messages = a.prompts();
    assert_eq!(messages.len(), 3);
    assert!(!json!(messages).to_string().contains("Use the project guide"));
    rt.block_on(c.w.engine.stop_agents());
    Ok(())
}

#[test]
fn e4492_codex_start_and_resume_receive_one_instruction_without_a_new_turn() -> TestResult {
    let rt = Runtime::new()?;
    let mut c = rt.block_on(CodexWorld::new("text", &[]));
    c.set("mode", "ok");
    rt.block_on(c.ask_mode("codex"));
    let expected = save(&rt, &c)?;
    let key = target(&c.w, &c.project)?;
    let saved = read(&rt, &c.w, &key, &new_id())?;
    let chat = rt.block_on(c.chat()).chat_id;
    rt.block_on(c.send(&chat, "first"));
    rt.block_on(c.turns(&chat, 1));
    rt.block_on(c.w.restart(true));
    assert_eq!(read(&rt, &c.w, &key, &new_id())?, saved);
    rt.block_on(c.send(&chat, "second"));
    rt.block_on(c.turns(&chat, 2));
    let received = std::fs::read_to_string(c.bin.join("received.jsonl"))?;
    let lines = received.lines().map(serde_json::from_str::<Value>).collect::<Result<Vec<_>, _>>()?;
    for method in ["thread/start", "thread/resume"] {
        let calls: Vec<_> = lines.iter().filter(|row| row["method"] == method).collect();
        assert_eq!(calls.len(), 1);
        assert_eq!(calls[0]["params"]["developerInstructions"], expected);
    }
    let turns: Vec<_> = lines.iter().filter(|row| row["method"] == "turn/start").collect();
    assert_eq!(turns.len(), 2);
    for (call, text) in turns.iter().zip(["first", "second"]) {
        assert_eq!(call["params"]["input"], json!([{"type": "text", "text": text}]));
    }
    assert!(
        c.journal(&chat)
            .iter()
            .all(|(_, line)| !line.to_string().contains("Use the project guide"))
    );
    rt.block_on(c.w.engine.stop_agents());
    Ok(())
}

#[test]
fn e4492_opencode_uses_the_private_instruction_file_and_the_original_user_prompt() -> TestResult {
    let rt = Runtime::new()?;
    let a = rt.block_on(AcpWorld::new("text"));
    let c = &a.c;
    rt.block_on(c.ask_mode("opencode"));
    let expected = save(&rt, c)?;
    let chat = rt.block_on(a.chat_of("opencode", "opencode/deepseek-v4.1-flash-free")).chat_id;
    let text = "Reply with the single word pong";
    rt.block_on(c.send(&chat, text));
    rt.block_on(c.turns(&chat, 1));
    let file = c.w.top.join("root/state/chats").join(&chat).join("instruction.md");
    assert_eq!(file.metadata()?.permissions().mode() & 0o777, 0o600);
    assert_eq!(std::fs::read_to_string(file)?, expected);
    let calls = c.sent_requests(&chat, "session/prompt");
    assert_eq!(calls.len(), 1);
    assert_eq!(calls[0]["params"]["prompt"], json!([{"type": "text", "text": text}]));
    rt.block_on(c.w.engine.stop_agents());
    Ok(())
}

#[test]
fn e4492_plain_acp_sends_the_start_block_only_to_the_process() -> TestResult {
    let rt = Runtime::new()?;
    let a = rt.block_on(AcpWorld::new("text"));
    let c = &a.c;
    let agent = pb::Agent {
        agent_id: "plain".into(),
        kind: pb::AgentKind::Acp as i32,
        name: "Plain".into(),
        command: vec!["plain-agent".into()],
        ..Default::default()
    };
    let install = Body::UpsertAgent(pb::UpsertAgent { agent: Some(agent) });
    assert!(matches!(rt.block_on(c.run(install)), Ok(Outcome::Agent(_))));
    // The shared ACP stand-in records the actual incoming lines before asking for a decision.
    let file = c.w.top.join("root/state/settings.json");
    let mut settings: Value = serde_json::from_slice(&std::fs::read(&file)?)?;
    settings["agent_paths"]["plain"] = settings["agent_paths"]["opencode"].clone();
    std::fs::write(file, serde_json::to_vec(&settings)?)?;
    c.set("mode", "no-choice");
    let expected = save(&rt, c)?;
    let chat = rt.block_on(a.chat_of("plain", "")).chat_id;
    rt.block_on(c.send(&chat, "one"));
    let events = rt.block_on(c.wait(&chat, "fixture approval", |events| !approvals(events).is_empty()));
    let question = approvals(&events).into_iter().next().ok_or("missing fixture approval")?;
    rt.block_on(c.wait_listed(&chat, "approval pending", |chat| chat.state() == pb::SessionState::RequiresAction));
    rt.block_on(c.answer(&chat, &question.request_id, pb::ApprovalOption::Deny));
    rt.block_on(c.turns(&chat, 1));
    let calls: Vec<_> = a.received().into_iter().filter(|row| row["method"] == "session/prompt").collect();
    assert_eq!(calls.len(), 1);
    assert_eq!(
        calls[0]["params"]["prompt"],
        json!([{"type": "text", "text": format!("<bastion>\n{expected}\n</bastion>")}, {"type": "text", "text": "one"}])
    );
    assert!(
        c.journal(&chat)
            .iter()
            .all(|(_, line)| !line.to_string().contains("Use the project guide"))
    );
    rt.block_on(c.w.engine.stop_agents());
    Ok(())
}
