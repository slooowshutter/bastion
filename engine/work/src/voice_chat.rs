//! Part 23 (CONTRACTS-23.md 3.2). A brain of Bastion's own voice agent that
//! is a model behind an API that speaks OpenAI's chat completions: OpenRouter
//! or a deployment of Azure. Its words stream as they come; its tool calls go
//! to the part as Claude Code's do, and their answers go back to the model.
//!
//! Nothing here logs a key, a message or an argument.

use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};

use bastion_core::limits::VOICE_AZURE_WAIT;
use bastion_net::mcp_http::{self, HttpWaits, SseReader};
use bastion_net::voice_tools::{ToolCall, ToolSpec};
use serde_json::{Map, Value, json};
use tokio::sync::{mpsc, oneshot};
use tokio::task::JoinHandle;

use crate::voice_local::BrainEvent;

/// Rounds of tool calls in one turn before the model must answer.
const ROUNDS_MAX: usize = 8;

/// Tool calls in one answer of the model, and the bytes of its words and of
/// the arguments of one call: past them the turn fails.
const CALLS_MAX: usize = 16;
const TEXT_MAX_BYTES: usize = 64 * 1024;

/// Where the model is and how to ask it.
#[derive(Clone)]
pub(crate) struct ChatSetup {
    /// `…/chat/completions`.
    pub url: String,
    /// The header that carries the key, and its value. Never logged.
    pub auth: (String, String),
    pub model: String,
    /// The fields of the provider: the cap of the answer and the effort.
    pub extra: Map<String, Value>,
}

/// One model for the whole part, with the talk so far.
pub(crate) struct ChatBrain {
    setup: ChatSetup,
    system: String,
    tools: Value,
    history: Arc<Mutex<Vec<Value>>>,
    events: mpsc::UnboundedSender<BrainEvent>,
    calls: mpsc::UnboundedSender<ToolCall>,
    turn: Option<(JoinHandle<()>, Arc<AtomicBool>)>,
}

impl ChatBrain {
    pub(crate) fn new(
        setup: ChatSetup,
        system: String,
        tools: &[ToolSpec],
        events: mpsc::UnboundedSender<BrainEvent>,
        calls: mpsc::UnboundedSender<ToolCall>,
    ) -> ChatBrain {
        let tools = tools
            .iter()
            .map(|tool| {
                json!({"type": "function", "function": {
                    "name": tool.name,
                    "description": tool.description,
                    "parameters": tool.input_schema,
                }})
            })
            .collect();
        ChatBrain {
            setup,
            system,
            tools: Value::Array(tools),
            history: Arc::new(Mutex::new(Vec::new())),
            events,
            calls,
            turn: None,
        }
    }

    /// His words: a turn of the model starts.
    pub(crate) fn say(&mut self, text: &str) {
        {
            let mut history = crate::helpers::lock(&self.history);
            drop_unanswered_calls(&mut history);
            history.push(json!({"role": "user", "content": text}));
        }
        let ended = Arc::new(AtomicBool::new(false));
        let run = Turn {
            setup: self.setup.clone(),
            system: self.system.clone(),
            tools: self.tools.clone(),
            history: self.history.clone(),
            events: self.events.clone(),
            calls: self.calls.clone(),
            ended: ended.clone(),
        };
        self.turn = Some((tokio::spawn(run.run()), ended));
    }

    /// Stops the turn that runs; it ends at once, with what it said so far
    /// left out of the talk.
    pub(crate) fn interrupt(&mut self) {
        if let Some((task, ended)) = self.turn.take() {
            task.abort();
            if !ended.swap(true, Ordering::AcqRel) {
                let _ = self.events.send(BrainEvent::End { error: false });
            }
        }
    }

    pub(crate) fn stop(&mut self) {
        if let Some((task, _)) = self.turn.take() {
            task.abort();
        }
    }
}

/// A turn cut short in a tool call leaves an assistant message whose calls are
/// not all answered; the API refuses a history like that, so it goes.
fn drop_unanswered_calls(history: &mut Vec<Value>) {
    let Some(at) = history.iter().rposition(|message| message.get("tool_calls").is_some()) else {
        return;
    };
    let calls = history[at]["tool_calls"].as_array().map_or(0, Vec::len);
    if history.len() - at - 1 < calls {
        history.truncate(at);
    }
}

struct Turn {
    setup: ChatSetup,
    system: String,
    tools: Value,
    history: Arc<Mutex<Vec<Value>>>,
    events: mpsc::UnboundedSender<BrainEvent>,
    calls: mpsc::UnboundedSender<ToolCall>,
    ended: Arc<AtomicBool>,
}

/// A tool call as it streams: its parts by index.
#[derive(Default, Clone)]
struct Called {
    id: String,
    name: String,
    arguments: String,
}

impl Turn {
    async fn run(self) {
        let error = match self.rounds().await {
            Ok(()) => false,
            Err(cause) => {
                tracing::warn!(cause, "a turn of the voice agent's brain failed");
                true
            }
        };
        if !self.ended.swap(true, Ordering::AcqRel) {
            let _ = self.events.send(BrainEvent::End { error });
        }
    }

    async fn rounds(&self) -> Result<(), String> {
        for _ in 0..ROUNDS_MAX {
            let (text, called) = self.round().await?;
            let mut said = json!({"role": "assistant", "content": if text.is_empty() { Value::Null } else { Value::String(text) }});
            if !called.is_empty() {
                said["tool_calls"] = called
                    .iter()
                    .map(|call| json!({"id": call.id, "type": "function", "function": {"name": call.name, "arguments": call.arguments}}))
                    .collect();
            }
            crate::helpers::lock(&self.history).push(said);
            if called.is_empty() {
                return Ok(());
            }
            for call in called {
                let answer = self.call(&call).await;
                crate::helpers::lock(&self.history).push(json!({"role": "tool", "tool_call_id": call.id, "content": answer}));
            }
        }
        Err(format!("more than {ROUNDS_MAX} rounds of tool calls"))
    }

    /// One request: its words go out as they come; its tool calls come back.
    async fn round(&self) -> Result<(String, Vec<Called>), String> {
        let mut messages = vec![json!({"role": "system", "content": self.system})];
        messages.extend(crate::helpers::lock(&self.history).iter().cloned());
        let mut body = json!({"model": self.setup.model, "stream": true, "messages": messages, "tools": self.tools});
        if let Some(object) = body.as_object_mut() {
            object.extend(self.setup.extra.clone());
        }
        let headers = [
            (self.setup.auth.0.as_str(), self.setup.auth.1.as_str()),
            ("content-type", "application/json"),
        ];
        let waits = HttpWaits {
            connect: VOICE_AZURE_WAIT,
            answer: VOICE_AZURE_WAIT * 3,
        };
        let mut answer = mcp_http::request_streamed("POST", &self.setup.url, &headers, Some(body.to_string().into_bytes()), waits, false)
            .await
            .map_err(|error| format!("{error:?}"))?;
        if answer.status != 200 {
            let status = answer.status;
            let said = answer.rest(2_000).await.unwrap_or_default();
            return Err(format!("HTTP {status}: {}", String::from_utf8_lossy(&said).trim()));
        }
        let mut reader = SseReader::new();
        let (mut text, mut called) = (String::new(), Vec::<Called>::new());
        while let Some(piece) = answer.chunk().await {
            let bytes = piece.map_err(|error| format!("{error:?}"))?;
            for data in reader.push(&bytes) {
                if data.trim() == "[DONE]" {
                    continue;
                }
                let Ok(event) = serde_json::from_str::<Value>(&data) else {
                    continue;
                };
                if let Some(error) = event.get("error") {
                    return Err(format!(
                        "the model: {}",
                        error.get("message").and_then(Value::as_str).unwrap_or("an error")
                    ));
                }
                let Some(delta) = event.pointer("/choices/0/delta") else { continue };
                if let Some(words) = delta.get("content").and_then(Value::as_str).filter(|words| !words.is_empty()) {
                    if text.len() + words.len() > TEXT_MAX_BYTES {
                        return Err(format!("the answer is longer than {TEXT_MAX_BYTES} bytes"));
                    }
                    text.push_str(words);
                    let _ = self.events.send(BrainEvent::Text(words.to_string()));
                }
                for part in delta.get("tool_calls").and_then(Value::as_array).into_iter().flatten() {
                    let index = part.get("index").and_then(Value::as_u64).unwrap_or(0) as usize;
                    if index >= CALLS_MAX {
                        return Err(format!("more than {CALLS_MAX} tool calls in one answer"));
                    }
                    if called.len() <= index {
                        called.resize(index + 1, Called::default());
                    }
                    let call = &mut called[index];
                    if let Some(id) = part.get("id").and_then(Value::as_str) {
                        call.id.push_str(id);
                    }
                    if let Some(name) = part.pointer("/function/name").and_then(Value::as_str) {
                        call.name.push_str(name);
                    }
                    if let Some(arguments) = part.pointer("/function/arguments").and_then(Value::as_str) {
                        if call.arguments.len() + arguments.len() > TEXT_MAX_BYTES {
                            return Err(format!("the arguments of a tool call are longer than {TEXT_MAX_BYTES} bytes"));
                        }
                        call.arguments.push_str(arguments);
                    }
                }
            }
        }
        called.retain(|call| !call.name.is_empty());
        for (index, call) in called.iter_mut().enumerate() {
            if call.id.is_empty() {
                call.id = format!("call_{index}");
            }
        }
        Ok((text, called))
    }

    /// A call of a tool, run by the part as Claude Code's are.
    async fn call(&self, call: &Called) -> String {
        let arguments = match serde_json::from_str::<Value>(if call.arguments.trim().is_empty() { "{}" } else { &call.arguments }) {
            Ok(Value::Object(arguments)) => arguments,
            _ => return "The arguments were not a JSON object.".to_string(),
        };
        let (answer, reply) = oneshot::channel();
        let asked = ToolCall {
            name: call.name.clone(),
            arguments,
            answer,
        };
        if self.calls.send(asked).is_err() {
            return "The talk has ended.".to_string();
        }
        match reply.await {
            Ok((text, true)) => format!("Error: {text}"),
            Ok((text, false)) => text,
            Err(_) => "The talk has ended.".to_string(),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn bug_unanswered_tool_calls_stay_in_the_history() {
        let asked = json!({"role": "assistant", "tool_calls": [{"id": "a"}, {"id": "b"}]});
        let mut history = vec![json!({"role": "user"}), asked.clone(), json!({"role": "tool", "tool_call_id": "a"})];
        drop_unanswered_calls(&mut history);
        assert_eq!(history, vec![json!({"role": "user"})]);

        let mut whole = vec![
            json!({"role": "user"}),
            json!({"role": "assistant", "tool_calls": [{"id": "a"}]}),
            json!({"role": "tool", "tool_call_id": "a"}),
            json!({"role": "assistant", "content": "ok"}),
        ];
        let before = whole.clone();
        drop_unanswered_calls(&mut whole);
        assert_eq!(whole, before);
    }
}
