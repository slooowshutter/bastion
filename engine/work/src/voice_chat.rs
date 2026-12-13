//! Part 23 (CONTRACTS-23.md 3.2). A brain of Bastion's own voice agent that
//! is a model behind an API that speaks OpenAI's chat completions: OpenRouter
//! or a deployment of Azure. Its words stream as they come; its tool calls go
//! to the part as Claude Code's do, and their answers go back to the model.
//!
//! Nothing here logs a key, a message or an argument.

use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};

use bastion_core::limits::{MCP_MESSAGE_MAX_BYTES, VOICE_AZURE_WAIT};
use bastion_net::mcp_http::{HttpWaits, SseReader};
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
    pub keys: crate::voice_providers::requests::Keys,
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
        crate::helpers::lock(&self.history).push(json!({"role": "user", "content": text}));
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

const INVALID_STREAM: &str = "the model sent an invalid response stream";
const INVALID_CALL: &str = "the model sent an incomplete or conflicting tool call";

fn chat_delta(event: &Value) -> Result<Option<&Value>, &'static str> {
    let choice = &event["choices"][0];
    let delta = &choice["delta"];
    // Providers can echo parts of the request in streamed error messages.
    if !event["error"].is_null()
        || !choice["error"].is_null()
        || !delta["error"].is_null()
        || !delta["refusal"].is_null()
        || !delta["function_call"].is_null()
        || !(choice["finish_reason"].is_null() || matches!(choice["finish_reason"].as_str(), Some("stop" | "tool_calls" | "function_call")))
    {
        return Err("the model reported an error while streaming its answer");
    }
    match event.get("choices").and_then(Value::as_array).map(Vec::as_slice) {
        Some([]) => return Ok(None), // Azure prompt annotations or final usage.
        None if event["usage"].is_object() && event.get("choices").is_none() => return Ok(None),
        Some([one]) if one.is_object() && one.get("index").is_none_or(|value| value.as_u64() == Some(0)) => {}
        _ => return Err(INVALID_STREAM),
    }
    // OpenRouter normalizes the finish reason. An unfamiliar native value
    // is not a failure, but an explicit provider rejection or cutoff is.
    if let Some(reason) = choice["native_finish_reason"].as_str()
        && matches!(
            reason.to_ascii_lowercase().as_str(),
            "error"
                | "length"
                | "max_tokens"
                | "max_output_tokens"
                | "content_filter"
                | "safety"
                | "recitation"
                | "malformed_function_call"
        )
    {
        return Err(INVALID_STREAM);
    }
    if !delta.is_null() && !delta.is_object() {
        return Err(INVALID_STREAM);
    }
    Ok(choice.get("delta"))
}

fn fragment(field: &Value) -> Result<&str, &'static str> {
    match field {
        Value::Null => Ok(""),
        Value::String(value) => Ok(value),
        _ => Err(INVALID_CALL),
    }
}

impl Called {
    fn append(&mut self, part: &Value) -> Result<(), &'static str> {
        let function = &part["function"];
        if (!part["type"].is_null() && part["type"] != "function") || (!function.is_null() && !function.is_object()) {
            return Err(INVALID_CALL);
        }
        let id = fragment(&part["id"])?;
        let name = fragment(&function["name"])?;
        let arguments = fragment(&function["arguments"])?;
        if id.is_empty() && name.is_empty() && !function["arguments"].is_string() {
            return Err(INVALID_CALL);
        }
        if !id.is_empty() {
            if id.len() > TEXT_MAX_BYTES || (!self.id.is_empty() && self.id != id) {
                return Err(INVALID_CALL);
            }
            if self.id.is_empty() {
                self.id.push_str(id);
            }
        }
        if self.name.len() + name.len() > TEXT_MAX_BYTES || self.arguments.len() + arguments.len() > TEXT_MAX_BYTES {
            return Err("the model sent an oversized tool call");
        }
        self.name.push_str(name);
        self.arguments.push_str(arguments);
        Ok(())
    }
}

/// A streamed response is provisional until the provider finishes the choice
/// and the entire body has been read, including any late error events.
#[derive(Default)]
struct ChatReply {
    frame: Vec<u8>,
    text: String,
    called: Vec<Called>,
    finished: bool,
    done: bool,
}

impl ChatReply {
    fn push(&mut self, bytes: &[u8], events: &mpsc::UnboundedSender<BrainEvent>) -> Result<(), &'static str> {
        // SseReader intentionally skips named error events and holds an
        // unterminated event at EOF. Neither can be ignored before running tools.
        for piece in bytes.split_inclusive(|&byte| byte == b'\n') {
            if self.frame.len() + piece.len() > MCP_MESSAGE_MAX_BYTES {
                return Err(INVALID_STREAM);
            }
            self.frame.extend_from_slice(piece);
            if !self.frame.ends_with(b"\n\n") && !self.frame.ends_with(b"\n\r\n") && self.frame != b"\n" && self.frame != b"\r\n" {
                continue;
            }
            let raw = std::str::from_utf8(&self.frame).map_err(|_| INVALID_STREAM)?;
            if raw.lines().any(|line| {
                line == "event"
                    || line
                        .strip_prefix("event:")
                        .is_some_and(|kind| !matches!(kind, "message" | " message"))
            }) {
                return Err(INVALID_STREAM);
            }
            let data = SseReader::new().push(&self.frame);
            self.frame.clear();
            for message in data {
                self.message(&message, events)?;
            }
        }
        Ok(())
    }

    fn message(&mut self, data: &str, events: &mpsc::UnboundedSender<BrainEvent>) -> Result<(), &'static str> {
        if self.done {
            return Err(INVALID_STREAM);
        }
        if data.trim() == "[DONE]" {
            self.done = true;
            return Ok(());
        }
        let event: Value = serde_json::from_str(data).map_err(|_| INVALID_STREAM)?;
        let delta = chat_delta(&event)?.unwrap_or(&Value::Null);
        let words = fragment(&delta["content"])?;
        let parts = match &delta["tool_calls"] {
            Value::Null => &[][..],
            Value::Array(parts) => parts.as_slice(),
            _ => return Err(INVALID_CALL),
        };
        let finish = event["choices"][0]["finish_reason"].as_str();
        if self.finished && (!words.is_empty() || !parts.is_empty() || finish.is_some()) {
            return Err(INVALID_STREAM);
        }
        let mut seen = [false; CALLS_MAX];
        for part in parts {
            let index = part["index"]
                .as_u64()
                .and_then(|n| usize::try_from(n).ok())
                .filter(|&n| n < CALLS_MAX)
                .ok_or(INVALID_CALL)?;
            if seen[index] {
                return Err(INVALID_CALL);
            }
            seen[index] = true;
            if self.called.len() <= index {
                self.called.resize(index + 1, Called::default());
            }
            self.called[index].append(part)?;
        }
        if let Some(reason) = finish {
            if (reason == "stop") != self.called.is_empty() {
                return Err(INVALID_CALL);
            }
            self.finished = true;
        }
        if !words.is_empty() {
            if self.text.len() + words.len() > TEXT_MAX_BYTES {
                return Err("the model sent an oversized answer");
            }
            self.text.push_str(words);
            let _ = events.send(BrainEvent::Text(words.to_string()));
        }
        Ok(())
    }

    fn finish(self, tools: &Value) -> Result<(String, Vec<Called>), &'static str> {
        if !self.frame.is_empty() || (!self.called.is_empty() && !self.finished) {
            return Err("the model did not finish its answer");
        }
        for (index, call) in self.called.iter().enumerate() {
            if call.id.trim().is_empty()
                || self.called[..index].iter().any(|earlier| earlier.id == call.id)
                || !tools
                    .as_array()
                    .is_some_and(|list| list.iter().any(|tool| tool["function"]["name"] == call.name))
            {
                return Err(INVALID_CALL);
            }
        }
        Ok((self.text, self.called))
    }
}

impl Turn {
    async fn run(self) {
        let error = match self.rounds(false).await {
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

    async fn rounds(&self, loopback: bool) -> Result<(), String> {
        for _ in 0..ROUNDS_MAX {
            let (text, called) = self.round(loopback).await?;
            // Validate every argument before committing history or dispatching the first call.
            let arguments = called
                .iter()
                .map(|call| match serde_json::from_str::<Value>(&call.arguments) {
                    Ok(Value::Object(arguments)) => Ok(arguments),
                    _ => Err(INVALID_CALL),
                })
                .collect::<Result<Vec<_>, _>>()?;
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
            for (call, arguments) in called.into_iter().zip(arguments) {
                if self.ended.load(Ordering::Acquire) {
                    return Ok(());
                }
                let answer = self.call(call.name, arguments).await;
                crate::helpers::lock(&self.history).push(json!({"role": "tool", "tool_call_id": call.id, "content": answer}));
            }
        }
        Err(format!("more than {ROUNDS_MAX} rounds of tool calls"))
    }

    /// One request: its words go out as they come; its tool calls come back.
    async fn round(&self, loopback: bool) -> Result<(String, Vec<Called>), String> {
        let mut messages = vec![json!({"role": "system", "content": self.system})];
        messages.extend(crate::helpers::lock(&self.history).iter().cloned());
        let mut body = json!({"model": self.setup.model, "stream": true, "messages": messages, "tools": self.tools});
        if let Some(object) = body.as_object_mut() {
            object.extend(self.setup.extra.clone());
        }
        let waits = HttpWaits {
            connect: VOICE_AZURE_WAIT,
            answer: VOICE_AZURE_WAIT * 3,
        };
        let mut answer = self
            .setup
            .keys
            .stream(
                &self.setup.url,
                &self.setup.auth.0,
                &self.setup.auth.1,
                body.to_string().into_bytes(),
                waits,
                loopback,
            )
            .await?;
        let mut reply = ChatReply::default();
        while let Some(piece) = answer.chunk().await {
            let bytes = piece.map_err(|error| error.to_string())?;
            reply.push(&bytes, &self.events)?;
        }
        Ok(reply.finish(&self.tools)?)
    }

    /// A call of a tool, run by the part as Claude Code's are.
    async fn call(&self, name: String, arguments: Map<String, Value>) -> String {
        let (answer, reply) = oneshot::channel();
        let asked = ToolCall { name, arguments, answer };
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
    fn e3121_streamed_model_error_never_echoes_a_provider_message() {
        let marker = bastion_protocol::ids::new_id();
        let delta = json!({"content": "first words"});
        let words = json!({"choices": [{"delta": delta}]});
        assert_eq!(chat_delta(&words), Ok(Some(&delta)));
        for event in [
            json!({"error": {"message": marker}}),
            json!({"choices": [{"error": {"message": marker}, "delta": delta}]}),
            json!({"choices": [{"finish_reason": "error", "delta": {"content": marker}}]}),
        ] {
            assert!(chat_delta(&event).is_err_and(|cause| !cause.contains(&marker)));
        }
    }
}

#[cfg(test)]
mod e3510 {
    use super::*;
    use bastion_protocol::ids::new_id;
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    use tokio::net::TcpListener;

    fn tools() -> Value {
        json!([{"type":"function", "function":{"name":"lookup"}}])
    }

    fn frame(event: Value) -> String {
        format!("data: {event}\r\n\r\n")
    }

    fn call(index: usize, id: &str, arguments: &str) -> Value {
        json!({"index":index, "type":"function", "id":id, "function":{"name":"lookup", "arguments":arguments}})
    }

    fn batch(parts: Value) -> String {
        frame(json!({"choices":[{"index":0,"delta":{"tool_calls":parts},"finish_reason":null}]}))
    }

    fn finished(reason: &str) -> String {
        frame(json!({"choices":[{"index":0, "delta":{}, "finish_reason":reason}]}))
    }

    fn sample(body: &str) -> Result<(String, Vec<Called>), &'static str> {
        let (events, _received) = mpsc::unbounded_channel();
        let mut reply = ChatReply::default();
        for byte in body.as_bytes().chunks(1) {
            reply.push(byte, &events)?;
        }
        reply.finish(&tools())
    }

    #[test]
    fn e3510_split_deltas_and_azure_and_openrouter_metadata() -> Result<(), &'static str> {
        let (events, mut received) = mpsc::unbounded_channel();
        let mut reply = ChatReply::default();
        let opening = ": OPENROUTER PROCESSING\r\n\r\n".to_string()
            + &frame(json!({"choices":[],"prompt_filter_results":[]}))
            + &frame(json!({"choices":[{"index":0,"delta":{"role":"assistant","content":"Voilà"}}]}));
        for byte in opening.as_bytes().chunks(1) {
            reply.push(byte, &events)?;
        }
        assert!(matches!(received.try_recv(), Ok(BrainEvent::Text(word)) if word == "Voilà"));
        let rest = batch(json!([
            {"index":0,"type":"function","id":"a","function":{"name":"look","arguments":""}},
            call(1,"b","{}")
        ])) + &batch(json!([{"index":0,"id":null,"function":{"name":"up","arguments":"{\"x\":"}}]))
            + &batch(json!([{"index":0,"type":null,"function":{"name":null,"arguments":"1}"}}]))
            + &frame(json!({"choices":[{"delta":null,"finish_reason":"tool_calls","native_finish_reason":"tool_use"}]}))
            + &frame(json!({"choices":[],"usage":{"total_tokens":10}}))
            + "data: [DONE]\n\n";
        for byte in rest.as_bytes().chunks(1) {
            reply.push(byte, &events)?;
        }
        let (text, calls) = reply.finish(&tools())?;
        assert!(text == "Voilà" && calls.len() == 2 && calls[0].arguments == "{\"x\":1}" && calls[1].arguments == "{}");
        let text_only =
            frame(json!({"choices":[{"delta":{"content":"yes"},"finish_reason":"stop","native_finish_reason":"provider_variant"}]}))
                + &frame(json!({"usage":{"total_tokens":5}}))
                + "data: [DONE]\n\n";
        let (text, calls) = sample(&text_only)?;
        assert!(text == "yes" && calls.is_empty());
        Ok(())
    }

    #[test]
    fn e3510_require_a_positive_tool_finish_and_reject_even_late_errors() {
        let marker = new_id();
        let start = batch(json!([call(0, "a", "{}")]));
        let complete = finished("tool_calls");
        assert!(sample(&(start.clone() + &complete)).is_ok());
        for suffix in [
            String::new(),
            "data: [DONE]\n\n".into(),
            finished("stop"),
            finished("length"),
            finished("content_filter"),
            finished("error"),
            finished(&marker),
            complete.clone() + "data: {",
            complete.clone() + &frame(json!({"error":{"message":marker}})),
            complete.clone() + &batch(json!([call(0, "b", "{}")])),
            complete.clone() + "event: error\ndata: {}\n\n",
            complete.clone() + &finished("stop"),
            frame(json!({"choices":[{"delta":{},"finish_reason":"tool_calls","native_finish_reason":"MAX_TOKENS"}]})),
            "data: broken\n\n".to_owned() + &complete,
        ] {
            assert!(sample(&(start.clone() + &suffix)).is_err_and(|cause| !cause.contains(&marker)));
        }
        assert!(sample(&complete).is_err());
    }

    #[test]
    fn e3510_reject_ambiguous_indices_names_and_identities() {
        let first = call(0, "a", "{}");
        for malformed in [
            json!({"index":1}),
            json!([null]),
            json!([{}]),
            json!([{"id":"a","function":{"name":"lookup","arguments":"{}"}}]),
            json!([{"index":-1,"id":"a","function":{"name":"lookup","arguments":"{}"}}]),
            json!([{"index":0,"function":{"name":"lookup","arguments":"{}"}}]),
            json!([{"index":0,"id":"a","function":{"arguments":"{}"}}]),
            json!([{"index":0,"id":"a","function":{"name":"unknown","arguments":"{}"}}]),
            json!([{"index":0,"id":"a","type":"other","function":{"name":"lookup","arguments":"{}"}}]),
            json!([{"index":0,"id":"a","function":{"name":"lookup","arguments":{}}}]),
            json!([call(CALLS_MAX, "a", "{}")]),
            json!([call(1, "a", "{}")]),
            json!([first, call(1, "a", "{}")]),
            json!([first, call(0, "b", "{}")]),
        ] {
            assert!(sample(&(batch(malformed) + &finished("tool_calls"))).is_err());
        }
        let changed = batch(json!([call(0, "a", "{")])) + &batch(json!([{"index":0,"id":"b","function":{"arguments":"}"}}]));
        assert!(sample(&(changed + &finished("tool_calls"))).is_err());
    }

    // Exercise the same streamed HTTP request and tool channel as a real turn.
    async fn exercise(body: String, valid: bool) -> Result<(), Box<dyn std::error::Error>> {
        let listener = TcpListener::bind("127.0.0.1:0").await?;
        let (events, _log) = mpsc::unbounded_channel();
        let (calls, mut dispatched) = mpsc::unbounded_channel();
        let turn = Turn {
            setup: ChatSetup {
                url: format!("http://{}/chat/completions", listener.local_addr()?),
                auth: ("authorization".to_owned(), new_id()),
                keys: Default::default(),
                model: "fixture".into(),
                extra: Map::new(),
            },
            system: new_id(),
            tools: tools(),
            history: Default::default(),
            events,
            calls,
            ended: Arc::new(AtomicBool::new(false)),
        };
        let mut requests = 0;
        let mut count = 0;
        let result = {
            let provider = async {
                for response in [body, finished("stop")] {
                    let (mut client, _) = listener.accept().await?;
                    requests += 1;
                    let mut request = Vec::new();
                    loop {
                        if client.read_buf(&mut request).await? == 0 {
                            return Err(std::io::Error::other("missing fixture request"));
                        }
                        if let Some(start) = request.windows(4).position(|w| w == b"\r\n\r\n")
                            && serde_json::from_slice::<Value>(&request[start + 4..]).is_ok()
                        {
                            break;
                        }
                    }
                    let headers = format!(
                        "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nContent-Length: {}\r\n\r\n",
                        response.len()
                    );
                    client.write_all(headers.as_bytes()).await?;
                    client.write_all(response.as_bytes()).await?;
                }
                listener.accept().await?;
                Err(std::io::Error::other("unexpected additional provider request"))
            };
            tokio::pin!(provider);
            let work = turn.rounds(true);
            tokio::pin!(work);
            loop {
                tokio::select! {
                    result = &mut work => break result,
                    result = &mut provider => return result.map_err(Into::into),
                    Some(call) = dispatched.recv() => {
                        count += 1;
                        assert!(valid && call.name == "lookup" && call.arguments.is_empty());
                        assert!(call.answer.send(("ok".to_owned(), false)).is_ok());
                    }
                    _ = tokio::time::sleep(VOICE_AZURE_WAIT) => return Err("fixture timed out".into())
                }
            }
        };
        assert_eq!(result.is_ok(), valid);
        assert!(dispatched.try_recv().is_err());
        assert_eq!(requests, if valid { 2 } else { 1 });
        assert_eq!(count, if valid { 2 } else { 0 });
        assert_eq!(crate::helpers::lock(&turn.history).is_empty(), !valid);
        Ok(())
    }

    #[tokio::test]
    async fn e3510_no_dispatch_history_or_retry_if_a_later_argument_is_bad() -> Result<(), Box<dyn std::error::Error>> {
        for arguments in [
            Value::Null,
            json!(""),
            json!(" "),
            json!("{"),
            json!("null"),
            json!("[]"),
            json!("{}{}"),
        ] {
            let mut last = call(1, "b", "{}");
            if arguments.is_null() {
                last["function"]
                    .as_object_mut()
                    .ok_or("missing fixture function")?
                    .remove("arguments");
            } else {
                last["function"]["arguments"] = arguments;
            }
            exercise(
                batch(json!([call(0, "a", "{}"), last])) + &finished("tool_calls") + "data: [DONE]\n\n",
                false,
            )
            .await?;
        }
        let complete = batch(json!([call(0, "a", "{}"), call(1, "b", "{}")]));
        exercise(complete.clone() + "data: [DONE]\n\n", false).await?;
        exercise(complete.clone() + &finished("length"), false).await?;
        exercise(complete + &finished("tool_calls") + "data: [DONE]\n\n", true).await
    }
}
