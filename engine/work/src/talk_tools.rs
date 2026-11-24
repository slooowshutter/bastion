//! Card E1101. The three tools of the voice agent, run on the host in its
//! own database (CONTRACTS-11.md section 4). Their names, arguments and
//! answers are those of `deploy/voice-agent/agent.json` and of version 1
//! (`VoiceTools.swift`, CONTRACTS-10.md 5.6), so the agent and its prompt
//! do not change. No argument and no answer goes to the log.

use pitwall_core::limits::{IDEA_TEXT_MAX_BYTES, IDEA_TITLE_MAX_BYTES};
use pitwall_protocol::ids::new_id;
use pitwall_protocol::pb;
use pitwall_protocol::pb::{WorkspaceState, WorkspaceStep};
use pitwall_store::ideas::FoundIdea;
use serde_json::{Map, Value};

use crate::engine::{Engine, now_ms};
use crate::push::{Dot, host_dot};

/// `find_ideas` gives the first this many characters of the summary or
/// body of each idea (CONTRACTS-10.md 5.6).
const FOUND_TEXT_MAX: usize = 200;

/// What a tool answers: the text that the agent reads, whether it is an
/// error, and the idea that `save_idea` saved, for the phone.
pub(crate) struct ToolAnswer {
    pub(crate) text: String,
    pub(crate) is_error: bool,
    pub(crate) saved: Option<pb::Idea>,
}

impl ToolAnswer {
    fn text(text: impl Into<String>) -> ToolAnswer {
        ToolAnswer {
            text: text.into(),
            is_error: false,
            saved: None,
        }
    }

    fn error(text: impl Into<String>) -> ToolAnswer {
        ToolAnswer {
            is_error: true,
            ..ToolAnswer::text(text)
        }
    }
}

impl Engine {
    /// One `client_tool_call` of a part of the talk `talk_id`, started by
    /// the device `device_id`.
    pub(crate) fn talk_tool(&self, name: &str, arguments: &Map<String, Value>, talk_id: &str, device_id: &str) -> ToolAnswer {
        match name {
            "save_idea" => self.save_said_idea(arguments, talk_id, device_id),
            "find_ideas" => self.find_said_ideas(arguments),
            "workspaces_status" => ToolAnswer::text(self.workspaces_status()),
            _ => ToolAnswer::error(format!("The host has no tool named {name}.")),
        }
    }

    /// `save_idea { title, body, summary }`: the checks of `save_idea`
    /// (CONTRACTS-10.md 2.2) on the three texts, then a new idea of `voice`
    /// with no transcript and its talk. `saved` is the idea for the phone.
    fn save_said_idea(&self, arguments: &Map<String, Value>, talk_id: &str, device_id: &str) -> ToolAnswer {
        let texts = (text(arguments, "title"), text(arguments, "body"), text(arguments, "summary"));
        let (title, body, summary) = match texts {
            (Ok(title), Ok(body), Ok(summary)) => (title.trim(), body, summary),
            (Err(reason), ..) | (_, Err(reason), _) | (.., Err(reason)) => return ToolAnswer::error(reason),
        };
        if title.is_empty() {
            return ToolAnswer::error("An idea needs a title.");
        }
        let too_long = |what: &str, max: usize| ToolAnswer::error(format!("The {what} is longer than {max} bytes."));
        if title.len() > IDEA_TITLE_MAX_BYTES {
            return too_long("title", IDEA_TITLE_MAX_BYTES);
        }
        if body.len() > IDEA_TEXT_MAX_BYTES {
            return too_long("body", IDEA_TEXT_MAX_BYTES);
        }
        if summary.len() > IDEA_TEXT_MAX_BYTES {
            return too_long("summary", IDEA_TEXT_MAX_BYTES);
        }
        let now = now_ms();
        let idea = pb::Idea {
            idea_id: new_id(),
            title: title.to_string(),
            body: body.to_string(),
            summary: summary.to_string(),
            transcript: String::new(),
            source: "voice".to_string(),
            created_ms: i64::try_from(now).unwrap_or(i64::MAX),
            device_id: device_id.to_string(),
            talk_id: talk_id.to_string(),
            // Part 15: a voice idea has no edit, no link and no photo yet.
            ..Default::default()
        };
        match self.store(|s| s.save_idea(&idea, now)) {
            Ok(mut saved) => {
                // The store reads the talk in as its transcript: the phone gets none.
                saved.transcript.clear();
                ToolAnswer {
                    saved: Some(saved),
                    ..ToolAnswer::text("Saved.")
                }
            }
            Err(error) => {
                tracing::error!(talk_id, %error, "an idea of a talk was not saved");
                ToolAnswer::error("The idea was not saved.")
            }
        }
    }

    /// `find_ideas { query }`: one line for each idea that the store finds,
    /// `<date>: <title>. <summary, else body, its first 200 characters>`,
    /// or `No idea matches.`.
    fn find_said_ideas(&self, arguments: &Map<String, Value>) -> ToolAnswer {
        let query = match text(arguments, "query") {
            Ok(query) => query,
            Err(reason) => return ToolAnswer::error(reason),
        };
        let now = i64::try_from(now_ms()).unwrap_or(i64::MAX);
        match self.store(|s| s.find_ideas(query, now)) {
            Ok(found) if found.is_empty() => ToolAnswer::text("No idea matches."),
            Ok(found) => ToolAnswer::text(found.iter().map(found_line).collect::<Vec<_>>().join("\n")),
            Err(error) => {
                tracing::error!(%error, "the ideas could not be read for the voice agent");
                ToolAnswer::error("The ideas could not be read.")
            }
        }
    }

    /// `workspaces_status {}`: the lines of `VoiceTools.status` of version 1
    /// for this host, from the engine's own workspaces and the host dot of
    /// each chat (CONTRACTS-7.md 7.1). Every workspace but an archived one
    /// and one that is being restored, as the apps list them.
    fn workspaces_status(&self) -> String {
        // A look at the `host` snapshot that changes nothing and sends no event.
        let mut seen = None;
        self.registry().publish(|snapshot| {
            seen = Some((snapshot.workspaces.clone(), snapshot.projects.clone(), snapshot.chats.clone()));
            None
        });
        let (workspaces, projects, chats) = seen.unwrap_or_default();
        let lines: Vec<String> = workspaces
            .iter()
            .filter(|space| space.state != WorkspaceState::Archived as i32 && space.state != WorkspaceState::Restoring as i32)
            .map(|space| {
                let mut line = space.name.clone();
                let project = projects.iter().find(|project| project.project_id == space.project_id);
                if let Some(project) = project.filter(|project| !project.name.is_empty()) {
                    line.push_str(&format!(", project {}", project.name));
                }
                let its: Vec<&pb::Chat> = chats.iter().filter(|chat| chat.workspace_id == space.workspace_id).collect();
                format!("{line}: {}.", doing(space, &its))
            })
            .collect();
        match lines.is_empty() {
            true => "No workspaces.".to_string(),
            false => lines.join("\n"),
        }
    }
}

/// An argument that must be a text.
fn text<'a>(arguments: &'a Map<String, Value>, name: &str) -> Result<&'a str, String> {
    arguments
        .get(name)
        .and_then(Value::as_str)
        .ok_or_else(|| format!("The argument {name} is missing or is not a text."))
}

/// One line of `find_ideas`, as `VoiceTools.line` of version 1: no second
/// stop after a title that ends with one, and the lines of the text joined.
fn found_line(found: &FoundIdea) -> String {
    let title = found.idea.title.trim();
    let stop = if title.ends_with(['.', '!', '?']) { "" } else { "." };
    let text = match found.idea.summary.is_empty() {
        true => &found.idea.body,
        false => &found.idea.summary,
    };
    let text = text
        .lines()
        .map(str::trim)
        .filter(|line| !line.is_empty())
        .collect::<Vec<_>>()
        .join(" ");
    let cut: String = text.chars().take(FOUND_TEXT_MAX).collect();
    match cut.is_empty() {
        true => format!("{}: {title}{stop}", found.date),
        false => format!("{}: {title}{stop} {cut}", found.date),
    }
}

/// What a workspace does, as `VoiceTools.doing` of version 1: its move, its
/// setup, or the counts of its chats by their host dot, in the order
/// waiting, working, failed, done.
fn doing(space: &pb::Workspace, chats: &[&pb::Chat]) -> String {
    let state = space.state;
    if state == WorkspaceState::Moving as i32 {
        return "moving".to_string();
    }
    if state == WorkspaceState::Moved as i32 {
        return "moved".to_string();
    }
    if state == WorkspaceState::Creating as i32 {
        return format!("being set up ({})", step_text(space.step));
    }
    if state == WorkspaceState::Failed as i32 {
        return match space
            .error
            .as_ref()
            .map(|error| error.message.as_str())
            .filter(|message| !message.is_empty())
        {
            Some(message) => format!("its setup failed: {message}"),
            None => "its setup failed".to_string(),
        };
    }
    if chats.is_empty() {
        return "no chat yet".to_string();
    }
    // The host does not keep whether the last turn of a chat failed outside
    // the task of push, so a chat that is not working nor waiting is done.
    let words: Vec<&str> = chats.iter().map(|chat| word(host_dot(chat, false))).collect();
    ["waiting for the owner", "working", "failed", "done"]
        .into_iter()
        .filter_map(|wanted| {
            let count = words.iter().filter(|word| **word == wanted).count();
            (count > 0).then(|| format!("{count} {} {wanted}", if count == 1 { "chat" } else { "chats" }))
        })
        .collect::<Vec<_>>()
        .join(", ")
}

/// The word of a dot (CONTRACTS-10.md 5.6).
fn word(dot: Dot) -> &'static str {
    match dot {
        Dot::NeedsYou => "waiting for the owner",
        Dot::Working => "working",
        Dot::Error => "failed",
        Dot::Unread | Dot::Idle => "done",
    }
}

/// A step of a setup for people, in lower case (`WorkspaceList.stepText`).
fn step_text(step: i32) -> &'static str {
    match WorkspaceStep::try_from(step) {
        Ok(WorkspaceStep::Name) => "picking a name",
        Ok(WorkspaceStep::Worktree) => "making the worktree",
        Ok(WorkspaceStep::Copy) => "copying files",
        Ok(WorkspaceStep::Shared) => "linking shared folders",
        Ok(WorkspaceStep::Context) => "making .context",
        Ok(WorkspaceStep::Ports) => "taking ports",
        Ok(WorkspaceStep::Setup) => "starting setup",
        _ => "working",
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn found(title: &str, body: &str, summary: &str) -> FoundIdea {
        FoundIdea {
            idea: pb::Idea {
                title: title.into(),
                body: body.into(),
                summary: summary.into(),
                ..Default::default()
            },
            date: "Today at 14:05".into(),
        }
    }

    #[test]
    fn e1101_a_found_line_is_as_in_version_1() {
        assert_eq!(found_line(&found("Walk app", "", "")), "Today at 14:05: Walk app.");
        assert_eq!(found_line(&found("Walk app!", "Points.", "")), "Today at 14:05: Walk app! Points.");
        assert_eq!(
            found_line(&found("Maps", "body", "first\n\nsecond")),
            "Today at 14:05: Maps. first second"
        );
        let long = found_line(&found("Long", &"é".repeat(300), ""));
        assert_eq!(long, format!("Today at 14:05: Long. {}", "é".repeat(FOUND_TEXT_MAX)));
    }

    fn chat(state: pb::SessionState, pending_approvals: u32) -> pb::Chat {
        pb::Chat {
            state: state as i32,
            pending_approvals,
            ..Default::default()
        }
    }

    #[test]
    fn e1101_what_a_workspace_does_is_as_in_version_1() {
        let space = |state: WorkspaceState, step: WorkspaceStep| pb::Workspace {
            state: state as i32,
            step: step as i32,
            ..Default::default()
        };
        let ready = space(WorkspaceState::Ready, WorkspaceStep::Unspecified);
        assert_eq!(doing(&space(WorkspaceState::Moving, WorkspaceStep::MoveOut), &[]), "moving");
        assert_eq!(doing(&space(WorkspaceState::Moved, WorkspaceStep::Unspecified), &[]), "moved");
        assert_eq!(
            doing(&space(WorkspaceState::Creating, WorkspaceStep::Copy), &[]),
            "being set up (copying files)"
        );
        let mut failed = space(WorkspaceState::Failed, WorkspaceStep::Setup);
        assert_eq!(doing(&failed, &[]), "its setup failed");
        failed.error = Some(pb::Error {
            code: 0,
            message: "npm install failed".into(),
        });
        assert_eq!(doing(&failed, &[]), "its setup failed: npm install failed");
        assert_eq!(doing(&ready, &[]), "no chat yet");
        use pb::SessionState as S;
        let chats = [
            chat(S::Idle, 0),
            chat(S::Running, 0),
            chat(S::Idle, 1),
            chat(S::Starting, 0),
            chat(S::Idle, 0),
            chat(S::Idle, 0),
        ];
        let refs: Vec<&pb::Chat> = chats.iter().collect();
        assert_eq!(doing(&ready, &refs), "1 chat waiting for the owner, 2 chats working, 3 chats done");
    }

    #[test]
    fn e1101_a_tool_argument_must_be_a_text() {
        let arguments: Map<String, Value> = serde_json::from_str(r#"{"query": 3}"#).expect("JSON");
        assert_eq!(
            text(&arguments, "query"),
            Err("The argument query is missing or is not a text.".to_string())
        );
        assert!(text(&arguments, "title").is_err());
    }
}
