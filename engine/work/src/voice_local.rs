//! Part 23 (CONTRACTS-23.md sections 2 to 5). Bastion's own voice agent,
//! run by the host: Azure Speech hears the owner, Claude Code on his plan
//! thinks, Azure Speech speaks.
//!
//! It gives `talk.rs` the messages of ElevenLabs' socket (`Received`,
//! `FromAgent`) and takes `ToAgent`, so a part runs the same way with either
//! agent: the lines, the tools, the yes of a to-do, the cut-ins and the end
//! are those of version 2, and the phone sees no difference.
//!
//! The turn (section 3): the ears end a phrase after `VOICE_SILENCE_MS` of
//! silence, and the phrase goes to the brain with the length of the pause.
//! The brain answers `…` alone while the owner is still thinking, and that
//! answer is never said. Any other answer is said sentence by sentence as
//! it comes. The owner's words that came while the brain was deciding go to
//! it as a new message, and the decision before is dropped. When he speaks
//! over the voice, the voice stops and the brain is told what he heard.
//!
//! Nothing of the talk goes to the log: no audio, no line, no argument.

use std::collections::{HashMap, HashSet, VecDeque};
use std::os::unix::fs::DirBuilderExt;
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::sync::Arc;
use std::time::Duration;

use bastion_agent::decode::AgentKind;
use bastion_core::limits::{
    TALK_AUDIO_QUEUE, TALK_RESUME_CONTEXT_BYTES, VOICE_AHEAD, VOICE_ASK_AGAIN, VOICE_AZURE_WAIT, VOICE_EARS_REOPENS, VOICE_PIECE_BYTES,
    VOICE_SILENCE_MS,
};
use bastion_core::text::head;
use bastion_net::azure_speech::{self, Ears, Heard, SpeechKey, SpeechSite};
use bastion_net::eleven::{FromAgent, Received, ToAgent};
use bastion_net::voice_tools::{self, ToolCall, ToolServer, ToolSpec};
use serde_json::{Value, json};
use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader};
use tokio::process::{Child, ChildStdin};
use tokio::sync::{mpsc, oneshot};
use tokio::task::JoinHandle;
use tokio::time::Instant;

use crate::helpers::Group;
use crate::talk_todos::Scratch;
use crate::voice_agents::{AccountChoice, AcpBrain, AcpBrainConfig, CodexBrain, CodexBrainConfig};
use crate::voice_chat::{ChatBrain, ChatSetup};
use crate::voice_out::{Piece, VoiceSetup};
use crate::voice_providers::requests::Keys;

/// The MCP server of the tools, as the brain names it: its tools are
/// `mcp__voice__<name>`.
const TOOLS_SERVER: &str = "voice";

/// The tool that ends the talk, served by the agent itself.
pub(crate) const END_CALL: &str = "end_call";

/// After the voice ends, its echo can still come back through the mic.
const ECHO_AFTER: Duration = Duration::from_millis(1_500);

/// Sound that he heard: a sentence that played for this long counts.
const HEARD_AFTER_MS: u64 = 300;

/// A sentence longer than this is said in parts, at a comma or a space.
const SENTENCE_MAX_BYTES: usize = 180;

/// How often the voice is paced to the phone.
const TICK: Duration = Duration::from_millis(20);

/// Called when a voice brain hits a usage limit on an account so the engine
/// records the sample for future chats and talks.
pub(crate) type LimitCallback = Arc<dyn Fn(AgentKind, &str, &str, Option<u64>) + Send + Sync>;

/// What a part of a talk needs to run the agent.
pub(crate) struct LocalSetup {
    pub ears: EarsSetup,
    pub brain: BrainSetup,
    pub voice: VoiceSetup,
    /// An empty folder of the engine for the brain, removed at the end.
    pub folder: Scratch,
    /// The whole prompt of the brain.
    pub system: String,
    /// The agent's first line.
    pub opening: String,
    pub tools: Vec<ToolSpec>,
    pub on_limit: Option<LimitCallback>,
}

/// The ears: Azure Speech, which finds which of `languages` he speaks.
pub(crate) struct EarsSetup {
    pub key: SpeechKey,
    pub site: SpeechSite,
    pub languages: Vec<String>,
}

pub(crate) const INPUT_REFUSED: &str = "Azure Speech refused the available keys. Check them in Settings → Vault.";

impl EarsSetup {
    pub(crate) async fn open(&self, keys: &Keys) -> Result<Ears, azure_speech::SpeechError> {
        keys.attempt(&self.key.key, |value| async move {
            let current = SpeechKey {
                key: value.to_owned(),
                region: self.key.region.clone(),
            };
            azure_speech::listen(&self.site, &current, &self.languages, VOICE_SILENCE_MS, VOICE_AZURE_WAIT)
                .await
                .map_err(|error| (error.status, error))
        })
        .await
    }

    pub(crate) async fn reopen(&self, keys: &Keys, reopens: &mut u32, lost: &'static str) -> Result<Ears, &'static str> {
        while *reopens < VOICE_EARS_REOPENS {
            *reopens += 1;
            match self.open(keys).await {
                Ok(ears) => return Ok(ears),
                // open already tried every eligible key. Only connection failures need another walk.
                Err(error) if error.status.is_some_and(crate::vault::key_refused) => return Err(INPUT_REFUSED),
                Err(error) => {
                    tracing::warn!(status = ?error.status, "Azure Speech did not reconnect");
                    tokio::time::sleep(Duration::from_millis(500)).await;
                }
            }
        }
        Err(lost)
    }
}

/// The brain: Claude Code, Codex, an ACP agent (OpenCode/Antigravity), or a model behind an API.
pub(crate) enum BrainSetup {
    Claude {
        program: PathBuf,
        model: String,
        accounts: Vec<AccountChoice>,
    },
    Codex(CodexBrainConfig),
    Acp(AcpBrainConfig),
    Chat(ChatSetup),
}

/// One running agent, as `talk.rs` holds the socket of ElevenLabs.
pub(crate) struct LocalAgent {
    events: mpsc::UnboundedReceiver<Received>,
    inputs: mpsc::UnboundedSender<Input>,
    mic: mpsc::Sender<Vec<u8>>,
    task: JoinHandle<()>,
}

/// Sends to the agent from another task. Never waits.
#[derive(Clone)]
pub(crate) struct LocalSender {
    inputs: mpsc::UnboundedSender<Input>,
}

impl LocalSender {
    pub(crate) fn send(&self, message: ToAgent<'_>) {
        if let ToAgent::ToolResult { call_id, result, is_error } = message {
            let _ = self.inputs.send(Input::ToolResult {
                call_id: call_id.to_string(),
                result: result.to_string(),
                is_error,
            });
        }
    }
}

enum Input {
    ToolResult {
        call_id: String,
        result: String,
        is_error: bool,
    },
    #[cfg(test)]
    Heard(Heard),
    Close,
}

impl LocalAgent {
    /// Opens the ears, serves the tools and starts the brain. The first
    /// message is `Started`, then the agent says its first line.
    pub(crate) async fn start(setup: LocalSetup, conversation_id: String, ears_keys: Keys, voice_keys: Keys) -> Result<LocalAgent, String> {
        let ears = setup.ears.open(&ears_keys).await.map_err(|error| match error.status {
            Some(401) if ears_keys.is_single() => "Azure Speech refused the key: check it in Settings, Vault.".to_string(),
            Some(status) if crate::vault::key_refused(status) => INPUT_REFUSED.to_string(),
            _ => format!("the ears did not open: {error}"),
        })?;
        let (brain, server, calls) = Brain::start(&setup).await?;
        let (events, received) = mpsc::unbounded_channel();
        let (inputs, taken) = mpsc::unbounded_channel();
        let (mic, heard) = mpsc::channel(TALK_AUDIO_QUEUE);
        let _ = events.send(Received::Message(FromAgent::Started {
            conversation_id,
            agent_output: "pcm_16000".to_string(),
            user_input: "pcm_16000".to_string(),
        }));
        let opening = setup.opening.clone();
        let mut core = Core {
            speaker: Speaker::new(),
            setup,
            events,
            ears: Some(ears),
            ears_started: None,
            reopens: 0,
            brain,
            account_index: 0,
            history: Vec::new(),
            in_flight_message: None,
            server,
            calls,
            inputs: taken,
            mic: heard,
            turn: None,
            unsent: Vec::new(),
            unsaid: Vec::new(),
            last_end: Instant::now(),
            note: None,
            ask_again: None,
            asked_again: false,
            ending: false,
            pending: HashMap::new(),
            calls_made: 0,
            last_said: String::new(),
            warned_mic: false,
        };
        core.speaker.keys = voice_keys;
        core.say_line(&opening);
        Ok(LocalAgent {
            events: received,
            inputs,
            mic,
            task: if ears_keys.is_single() {
                tokio::spawn(core.run())
            } else {
                tokio::spawn(core.run_with_keys(ears_keys))
            },
        })
    }

    /// The next message, as `eleven::Agent::next`. Cancel-safe.
    pub(crate) async fn next(&mut self) -> Received {
        self.events
            .recv()
            .await
            .unwrap_or_else(|| Received::Lost("the voice agent stopped".to_string()))
    }

    /// A piece of the mic. False: the agent reads too slowly and it is dropped.
    pub(crate) fn audio(&self, pcm: &[u8]) -> bool {
        self.mic.try_send(pcm.to_vec()).is_ok()
    }

    pub(crate) fn send(&self, message: ToAgent<'_>) {
        self.sender().send(message);
    }

    pub(crate) fn sender(&self) -> LocalSender {
        LocalSender {
            inputs: self.inputs.clone(),
        }
    }

    /// Stops the agent: the brain, the ears and the voice, within `wait`.
    pub(crate) async fn close(self, wait: Duration) {
        let _ = self.inputs.send(Input::Close);
        let mut task = self.task;
        if tokio::time::timeout(wait, &mut task).await.is_err() {
            task.abort();
        }
    }
}

/// The brain's turn in flight.
struct Turn {
    raw: String,
    /// `None` while it may still be `…`; then true: it answers.
    answers: Option<bool>,
    /// He spoke again: what comes of this turn is dropped.
    cancelled: bool,
    /// Its line is stored already (a cut-in stored what he heard).
    stored: bool,
    sentences: Sentences,
}

impl Turn {
    fn new() -> Turn {
        Turn {
            raw: String::new(),
            answers: None,
            cancelled: false,
            stored: false,
            sentences: Sentences::default(),
        }
    }
}

enum Step {
    Mic(Vec<u8>),
    Heard(Heard),
    Brain(BrainEvent),
    Call(ToolCall),
    Input(Input),
    Tick,
    AskAgain,
    Stop,
}

struct Core {
    setup: LocalSetup,
    events: mpsc::UnboundedSender<Received>,
    ears: Option<Ears>,
    /// When the ears got their first audio: the zero of their offsets.
    ears_started: Option<Instant>,
    reopens: u32,
    brain: Brain,
    /// Index of the current account in `BrainSetup::Claude` or `Codex`.
    account_index: usize,
    /// Completed lines after the opening line, kept for mid-talk account failover.
    history: Vec<String>,
    /// The message of the turn currently in flight, replayed on failover.
    in_flight_message: Option<String>,
    /// Serves the tools to the brain process while the part runs.
    server: Option<ToolServer>,
    calls: mpsc::UnboundedReceiver<ToolCall>,
    inputs: mpsc::UnboundedReceiver<Input>,
    mic: mpsc::Receiver<Vec<u8>>,
    speaker: Speaker,
    turn: Option<Turn>,
    /// His phrases that the brain has not got yet.
    unsent: Vec<String>,
    /// His phrases that are not stored as a line yet: one line for each turn.
    unsaid: Vec<String>,
    /// When his last phrase ended.
    last_end: Instant,
    /// What the brain must know with his next words (a cut-in).
    note: Option<String>,
    ask_again: Option<Instant>,
    asked_again: bool,
    /// `end_call` came: the part ends once the voice has said it all.
    ending: bool,
    pending: HashMap<String, oneshot::Sender<(String, bool)>>,
    calls_made: u64,
    /// The agent's last line, for an echo and a correction.
    last_said: String,
    warned_mic: bool,
}

impl Core {
    async fn run(self) {
        self.run_with_keys(Keys::default()).await
    }

    async fn run_with_keys(mut self, ears_keys: Keys) {
        let mut tick = tokio::time::interval(TICK);
        tick.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Delay);
        loop {
            let busy = self.speaker.busy() || self.ending;
            let ask_again = self.ask_again;
            let step = tokio::select! {
                piece = self.mic.recv() => piece.map_or(Step::Stop, Step::Mic),
                heard = next_heard(&mut self.ears) => Step::Heard(heard),
                event = self.brain.events.recv() => Step::Brain(event.unwrap_or_else(|| BrainEvent::Lost("its reader ended".into()))),
                Some(call) = self.calls.recv() => Step::Call(call),
                input = self.inputs.recv() => input.map_or(Step::Stop, Step::Input),
                _ = tick.tick(), if busy => Step::Tick,
                () = sleep_until(ask_again), if ask_again.is_some() => Step::AskAgain,
            };
            let go_on = match step {
                Step::Mic(pcm) => {
                    self.hear(&pcm);
                    true
                }
                Step::Heard(heard) => self.heard(heard, &ears_keys).await,
                Step::Brain(event) => self.thought(event).await,
                Step::Call(call) => {
                    self.call(call);
                    true
                }
                Step::Input(Input::ToolResult { call_id, result, is_error }) => {
                    if let Some(answer) = self.pending.remove(&call_id) {
                        let _ = answer.send((result, is_error));
                    }
                    true
                }
                #[cfg(test)]
                Step::Input(Input::Heard(heard)) => self.heard(heard, &ears_keys).await,
                Step::Input(Input::Close) | Step::Stop => false,
                Step::Tick => self.pace(),
                Step::AskAgain => {
                    self.ask_again = None;
                    self.asked_again = true;
                    let message = format!("[pause {} s: he is still silent]", VOICE_ASK_AGAIN.as_secs());
                    self.send_turn(message).await;
                    true
                }
            };
            if !go_on {
                break;
            }
        }
        self.speaker.stop();
        self.brain.stop();
        if let Some(ears) = self.ears.take() {
            ears.close();
        }
    }

    fn emit(&self, message: FromAgent) {
        let _ = self.events.send(Received::Message(message));
    }

    /// Says a whole line at once: the first line.
    fn say_line(&mut self, line: &str) {
        self.speaker.new_answer();
        for sentence in Sentences::default().all(line) {
            self.speaker.say(&self.setup, sentence);
        }
        self.emit(FromAgent::AgentResponse(line.to_string()));
        self.last_said = line.to_string();
    }

    fn hear(&mut self, pcm: &[u8]) {
        let Some(ears) = self.ears.as_ref() else { return };
        self.ears_started.get_or_insert_with(Instant::now);
        if !ears.audio(pcm) && !std::mem::replace(&mut self.warned_mic, true) {
            tracing::warn!("Azure Speech reads too slowly: audio of the mic is dropped");
        }
    }

    async fn heard(&mut self, heard: Heard, keys: &Keys) -> bool {
        match heard {
            Heard::Lost(_) => {
                // The socket close reason can include provider text.
                tracing::warn!("the ears of the voice agent were lost");
                self.ears = None;
                self.ears_started = None;
                match self.setup.ears.reopen(keys, &mut self.reopens, "the ears were lost").await {
                    Ok(ears) => {
                        self.ears = Some(ears);
                        true
                    }
                    Err(cause) => {
                        if self.events.send(Received::Lost(cause.into())).is_err() {
                            tracing::debug!("the voice agent already closed");
                        }
                        false
                    }
                }
            }
            Heard::Hypothesis(text) => {
                self.ask_again = None;
                let speaking = self.speaker.busy() || self.early_answer();
                if speaking && words(&text).len() >= 2 && !self.is_echo(&text) {
                    self.cut_in().await;
                }
                true
            }
            Heard::Phrase { text, end_ms } => {
                if self.is_echo(&text) {
                    return true;
                }
                if self.speaker.busy() || self.early_answer() {
                    self.cut_in().await;
                }
                self.last_end = self
                    .ears_started
                    .map(|started| started + Duration::from_millis(end_ms))
                    .filter(|end| *end <= Instant::now())
                    .unwrap_or_else(Instant::now);
                self.ask_again = None;
                self.asked_again = false;
                self.unsent.push(text.clone());
                self.unsaid.push(text);
                match self.turn.as_mut() {
                    // The brain is deciding on fewer words: that decision is dropped.
                    Some(turn) if !turn.cancelled => {
                        turn.cancelled = true;
                        self.brain.interrupt().await;
                    }
                    Some(_) => {}
                    None => self.send_next().await,
                }
                true
            }
        }
    }

    /// The brain chose to answer, and no sound came yet.
    fn early_answer(&self) -> bool {
        self.turn.as_ref().is_some_and(|turn| turn.answers == Some(true) && !turn.cancelled)
    }

    /// Words that are mostly what the agent is saying, or just said: its own
    /// voice, heard back through the mic.
    fn is_echo(&self, text: &str) -> bool {
        if !self.speaker.busy() && self.speaker.quiet_for() > ECHO_AFTER {
            return false;
        }
        let mut said = self.last_said.clone();
        if let Some(turn) = self.turn.as_ref() {
            said.push(' ');
            said.push_str(&turn.raw);
        }
        echo(text, &said)
    }

    /// He spoke over the agent: the voice stops, and the brain will know what
    /// he heard.
    async fn cut_in(&mut self) {
        let heard = self.speaker.heard();
        self.speaker.stop();
        self.emit(FromAgent::Interruption {
            event_id: self.speaker.event_id,
        });
        let in_flight = self.turn.as_mut().filter(|turn| !turn.cancelled);
        match in_flight {
            Some(turn) => {
                turn.cancelled = true;
                if turn.answers == Some(true) && !turn.stored {
                    turn.stored = true;
                    if !heard.is_empty() {
                        let line = format!("{heard}…");
                        let _ = self.events.send(Received::Message(FromAgent::AgentResponse(line.clone())));
                        self.last_said = line;
                    }
                }
                self.brain.interrupt().await;
            }
            None if !heard.is_empty() && heard != self.last_said => {
                self.emit(FromAgent::Correction {
                    original: self.last_said.clone(),
                    corrected: format!("{heard}…"),
                });
            }
            None => {}
        }
        self.note = Some(match heard.is_empty() {
            true => "[He spoke before you said anything: he did not hear your last answer.]".to_string(),
            false => format!("[He cut you off. He heard only: \"{heard}\"]"),
        });
    }

    async fn send_next(&mut self) {
        if self.turn.is_some() || self.unsent.is_empty() {
            return;
        }
        let text = std::mem::take(&mut self.unsent).join(" ");
        let pause = Instant::now().saturating_duration_since(self.last_end).as_secs_f32();
        self.send_turn(format!("{text} [pause {pause:.1} s]")).await;
    }

    async fn send_turn(&mut self, message: String) {
        let message = match self.note.take() {
            Some(note) => format!("{note}\n{message}"),
            None => message,
        };
        self.ask_again = None;
        self.in_flight_message = Some(message.clone());
        self.turn = Some(Turn::new());
        self.brain.say(&message).await;
    }

    fn push_history(&mut self, who: &str, text: &str) {
        self.history.push(format!("{who}: {text}"));
        let mut total: usize = self.history.iter().map(|line| line.len() + 1).sum();
        while total > TALK_RESUME_CONTEXT_BYTES && self.history.len() > 1 {
            let removed = self.history.remove(0);
            total = total.saturating_sub(removed.len() + 1);
        }
    }

    /// He finished a turn: his words of the turn become one line.
    fn store_owner_line(&mut self) {
        if !self.unsaid.is_empty() {
            let line = std::mem::take(&mut self.unsaid).join(" ");
            self.push_history("Owner", &line);
            self.emit(FromAgent::UserTranscript(line));
        }
    }

    async fn thought(&mut self, event: BrainEvent) -> bool {
        match event {
            BrainEvent::Text(text) => {
                self.brain_text(&text);
                true
            }
            BrainEvent::End { error } => {
                self.brain_end(error).await;
                true
            }
            BrainEvent::Limited {
                cause,
                window,
                resets_at_ms,
            } => self.brain_limited(cause, window, resets_at_ms).await,
            BrainEvent::Lost(cause) => {
                tracing::warn!(%cause, "the brain of the voice agent stopped");
                let _ = self.events.send(Received::Lost(format!("the brain stopped: {cause}")));
                false
            }
        }
    }

    async fn brain_limited(&mut self, cause: String, window: String, resets_at_ms: Option<u64>) -> bool {
        let account_info = match &self.setup.brain {
            BrainSetup::Claude { accounts, .. } => {
                let current = accounts
                    .get(self.account_index)
                    .map(|a| a.name.clone())
                    .unwrap_or_else(|| "a".to_string());
                let next = accounts.get(self.account_index + 1).map(|a| a.name.clone());
                Some((AgentKind::Claude, current, next))
            }
            BrainSetup::Codex(cfg) => {
                let current = cfg
                    .accounts
                    .get(self.account_index)
                    .map(|a| a.name.clone())
                    .unwrap_or_else(|| "a".to_string());
                let next = cfg.accounts.get(self.account_index + 1).map(|a| a.name.clone());
                Some((AgentKind::Codex, current, next))
            }
            _ => None,
        };
        if let Some((kind, ref current, _)) = account_info
            && let Some(on_limit) = self.setup.on_limit.clone()
        {
            let (acct, win) = (current.clone(), window.clone());
            let _ = tokio::task::spawn_blocking(move || on_limit(kind, &acct, &win, resets_at_ms)).await;
        }
        let Some((kind, current, Some(next))) = account_info else {
            let _ = self
                .events
                .send(Received::Lost(format!("usage limit reached: {}", head(&cause, 160))));
            return false;
        };
        self.account_index += 1;
        tracing::warn!(kind = kind.name(), from = %current, to = %next, "voice brain hit a usage limit; switching account");
        self.brain.stop();
        let system = append_talk_history(&self.setup.system, &self.history);
        let server = self.server.as_ref();
        match Brain::restart(&self.setup, self.account_index, &system, server).await {
            Ok(brain) => self.brain = brain,
            Err(error) => {
                tracing::warn!(%error, "could not start next voice brain account");
                let _ = self
                    .events
                    .send(Received::Lost(format!("usage limit reached; next account failed: {error}")));
                return false;
            }
        }
        let prev_turn = self.turn.take();
        let replay = self.in_flight_message.take();
        if let Some(turn) = prev_turn
            && turn.answers.is_none()
            && !turn.cancelled
            && let Some(message) = replay
        {
            self.in_flight_message = Some(message.clone());
            self.turn = Some(Turn::new());
            self.brain.say(&message).await;
        } else {
            self.send_next().await;
        }
        true
    }

    fn brain_text(&mut self, text: &str) {
        let Some(turn) = self.turn.as_mut() else { return };
        if turn.cancelled {
            return;
        }
        turn.raw.push_str(text);
        let sentences = match turn.answers {
            Some(_) => turn.sentences.push(text),
            None => {
                let seen = strip_tags(&turn.raw);
                let seen = seen.trim_start();
                if seen.is_empty() || only_dots(seen) {
                    return;
                }
                turn.answers = Some(true);
                let rest = seen.trim_start_matches(['.', '…', ' ', '\n']).to_string();
                let sentences = turn.sentences.push(&rest);
                self.speaker.new_answer();
                self.store_owner_line();
                sentences
            }
        };
        for sentence in sentences {
            self.speaker.say(&self.setup, sentence);
        }
    }

    async fn brain_end(&mut self, error: bool) {
        self.in_flight_message = None;
        let Some(mut turn) = self.turn.take() else { return };
        if !turn.cancelled {
            match turn.answers {
                None => {
                    if error {
                        tracing::warn!("a turn of the brain of the voice agent ended with an error");
                    } else if !self.asked_again && !self.unsaid.is_empty() && matches!(strip_tags(&turn.raw).trim(), "…" | "...") {
                        // Only the explicit pause signal authorizes another request.
                        self.ask_again = Some(Instant::now() + VOICE_ASK_AGAIN);
                    }
                }
                Some(_) => {
                    for sentence in turn.sentences.flush() {
                        self.speaker.say(&self.setup, sentence);
                    }
                    let line = for_voice(strip_tags(&turn.raw).trim_start_matches(['.', '…', ' ', '\n']));
                    if !turn.stored && !line.is_empty() {
                        self.push_history("Agent", &line);
                        self.emit(FromAgent::AgentResponse(line.clone()));
                        self.last_said = line;
                    }
                }
            }
        }
        self.send_next().await;
    }

    fn call(&mut self, call: ToolCall) {
        // The words before a call are said first: "Let me look that up."
        if let Some(turn) = self.turn.as_mut().filter(|turn| !turn.cancelled) {
            let sentences = turn.sentences.flush();
            if turn.answers.is_none() {
                turn.answers = Some(true);
                self.speaker.new_answer();
            }
            for sentence in sentences {
                self.speaker.say(&self.setup, sentence);
            }
        }
        self.store_owner_line();
        if call.name == END_CALL {
            self.ending = true;
            let _ = call
                .answer
                .send(("The talk ends once your last words are said.".to_string(), false));
            return;
        }
        self.calls_made += 1;
        let call_id = format!("bastion-{}", self.calls_made);
        self.pending.insert(call_id.clone(), call.answer);
        self.emit(FromAgent::ToolCall {
            call_id,
            name: call.name,
            parameters: call.arguments,
        });
    }

    /// Sends the voice at the pace of the phone. False: the part ends.
    fn pace(&mut self) -> bool {
        let Ok(pieces) = self.speaker.pace() else {
            if self.events.send(Received::Lost(OUTPUT_FAILED.into())).is_err() {
                tracing::debug!("talk ended before voice failure could be reported");
            }
            return false;
        };
        for (event_id, pcm) in pieces {
            self.emit(FromAgent::Audio { event_id, pcm });
        }
        if self.ending && !self.speaker.busy() && self.turn.is_none() {
            let _ = self.events.send(Received::Closed);
            return false;
        }
        true
    }
}

async fn next_heard(ears: &mut Option<Ears>) -> Heard {
    match ears.as_mut() {
        Some(ears) => ears.next().await,
        None => std::future::pending().await,
    }
}

async fn sleep_until(at: Option<Instant>) {
    match at {
        Some(at) => tokio::time::sleep_until(at).await,
        None => std::future::pending().await,
    }
}

// ------------------------------------------------------------------ voice

#[cfg(test)]
mod output_tests {
    use super::*;
    use prost::bytes::Bytes;

    fn queued(pieces: Vec<Piece>) -> Pending {
        let (sender, received) = mpsc::channel(pieces.len().max(1));
        for piece in pieces {
            assert!(sender.try_send(piece).is_ok());
        }
        Pending {
            text: "test".into(),
            pieces: received,
            task: tokio::spawn(async {}),
            done: false,
            began: false,
        }
    }

    #[tokio::test]
    async fn e4044_failed_empty_or_incomplete_sound_stops_before_later_sentences() {
        for pieces in [
            vec![Piece::Failed],
            vec![Piece::End],
            vec![],
            vec![Piece::Sound(Bytes::from_static(&[0])), Piece::End],
            vec![Piece::Sound(Bytes::from_static(&[0, 0])), Piece::Failed],
        ] {
            let mut speaker = Speaker::new();
            speaker.queue.push_back(queued(pieces));
            let mut later = queued(vec![Piece::Sound(Bytes::from_static(&[1, 2])), Piece::End]);
            let (hold, released) = tokio::sync::oneshot::channel::<()>();
            later.task = tokio::spawn(async move {
                std::future::pending::<()>().await;
                drop(hold);
            });
            speaker.queue.push_back(later);
            assert!(speaker.pace().is_err());
            assert_eq!(speaker.event_id, 0);
            speaker.stop();
            assert!(matches!(
                tokio::time::timeout(bastion_core::limits::VOICE_AZURE_WAIT, released).await,
                Ok(Err(_))
            ));
            assert!(!speaker.busy());
        }
    }

    #[tokio::test]
    async fn e4044_complete_pcm_sends_once_even_with_odd_sized_chunks() {
        let mut speaker = Speaker::new();
        speaker.queue.push_back(queued(vec![
            Piece::Sound(Bytes::from_static(&[1])),
            Piece::Sound(Bytes::from_static(&[2])),
            Piece::End,
        ]));
        assert_eq!(speaker.pace(), Ok(vec![(1, vec![1, 2])]));
        assert_eq!(speaker.pace(), Ok(vec![]));
    }
}

/// Only a local socket may turn this failure into a message for the phone.
pub(crate) const OUTPUT_FAILED: &str = "Voice output failed. Check the voice and its key in Settings → Vault.";

struct Pending {
    text: String,
    pieces: mpsc::Receiver<Piece>,
    task: JoinHandle<()>,
    done: bool,
    began: bool,
}

struct Span {
    text: String,
    start_ms: u64,
    end_ms: u64,
}

/// The agent's voice: each sentence is asked of Azure as soon as it is
/// written, and played in order, at most `VOICE_AHEAD` ahead of the phone.
struct Speaker {
    keys: Keys,
    queue: VecDeque<Pending>,
    buffer: VecDeque<u8>,
    /// When the first piece of this run of sound was sent: the zero of the
    /// time line of what the phone plays.
    started: Option<Instant>,
    sent_ms: u64,
    /// The sentences of the current answer, on that time line.
    spans: Vec<Span>,
    /// When the last sound ends, as the phone plays it.
    sound_ends: Option<Instant>,
    event_id: u64,
}

impl Speaker {
    fn new() -> Speaker {
        Speaker {
            keys: Keys::default(),
            queue: VecDeque::new(),
            buffer: VecDeque::new(),
            started: None,
            sent_ms: 0,
            spans: Vec::new(),
            sound_ends: None,
            event_id: 0,
        }
    }

    /// A new answer: what he heard is counted from here.
    fn new_answer(&mut self) {
        self.spans.clear();
    }

    fn say(&mut self, setup: &LocalSetup, sentence: String) {
        let text = for_voice(&sentence);
        if text.is_empty() {
            return;
        }
        let (pieces, taken) = mpsc::channel(256);
        let task = tokio::spawn(crate::voice_out::speak_into(
            setup.voice.clone(),
            self.keys.clone(),
            text.clone(),
            pieces,
        ));
        self.queue.push_back(Pending {
            text,
            pieces: taken,
            task,
            done: false,
            began: false,
        });
    }

    /// Sound is queued, or the phone still plays it.
    fn busy(&self) -> bool {
        !self.queue.is_empty() || !self.buffer.is_empty() || self.sound_ends.is_some_and(|end| end > Instant::now())
    }

    /// How long the phone has played nothing.
    fn quiet_for(&self) -> Duration {
        match self.sound_ends {
            Some(end) if !self.busy() => Instant::now().saturating_duration_since(end),
            Some(_) => Duration::ZERO,
            None => Duration::MAX,
        }
    }

    /// The pieces to send now, with their event IDs.
    fn pace(&mut self) -> Result<Vec<(u64, Vec<u8>)>, ()> {
        let now = Instant::now();
        let mut out = Vec::new();
        let ahead = VOICE_AHEAD.as_millis() as u64;
        while let Some(front) = self.queue.front_mut() {
            while !front.done {
                match front.pieces.try_recv() {
                    Ok(Piece::Sound(bytes)) => self.buffer.extend(bytes.iter()),
                    Ok(Piece::End) => {
                        if (!front.began && self.buffer.is_empty()) || !self.buffer.len().is_multiple_of(size_of::<i16>()) {
                            tracing::warn!("the voice returned empty or incomplete PCM");
                            return Err(());
                        }
                        front.done = true;
                    }
                    Ok(Piece::Failed) => return Err(()),
                    Err(mpsc::error::TryRecvError::Disconnected) => {
                        tracing::warn!("the voice stopped before the sentence finished");
                        return Err(());
                    }
                    Err(mpsc::error::TryRecvError::Empty) => break,
                }
            }
            if self.started.is_none() && self.sound_ends.is_some_and(|end| end <= now) {
                // The phone played everything: a new run of sound starts.
                self.sound_ends = None;
            }
            loop {
                let ready = self.buffer.len() >= VOICE_PIECE_BYTES || (front.done && !self.buffer.is_empty());
                if !ready {
                    break;
                }
                let elapsed = self
                    .started
                    .map_or(0, |started| now.saturating_duration_since(started).as_millis() as u64);
                if self.started.is_none() {
                    self.started = Some(now);
                    self.sent_ms = 0;
                } else if self.sent_ms < elapsed {
                    // A gap: the phone played everything and waited.
                    self.sent_ms = elapsed;
                }
                if self.sent_ms > elapsed + ahead {
                    break;
                }
                let take = VOICE_PIECE_BYTES.min(self.buffer.len()) & !1;
                if take == 0 {
                    self.buffer.clear();
                    break;
                }
                let pcm: Vec<u8> = self.buffer.drain(..take).collect();
                if !front.began {
                    front.began = true;
                    self.spans.push(Span {
                        text: front.text.clone(),
                        start_ms: self.sent_ms,
                        end_ms: self.sent_ms,
                    });
                }
                self.sent_ms += (take / 32) as u64;
                if let Some(span) = self.spans.last_mut() {
                    span.end_ms = self.sent_ms;
                }
                self.event_id += 1;
                out.push((self.event_id, pcm));
                if let Some(started) = self.started {
                    self.sound_ends = Some(started + Duration::from_millis(self.sent_ms));
                }
            }
            if front.done && self.buffer.is_empty() {
                self.queue.pop_front();
                continue;
            }
            break;
        }
        if self.queue.is_empty() && self.buffer.is_empty() && self.sound_ends.is_some_and(|end| end <= now) {
            self.started = None;
        }
        Ok(out)
    }

    /// The sentences of the current answer that the phone has played.
    fn heard(&self) -> String {
        let Some(started) = self.started else {
            return self.spans.iter().map(|span| span.text.as_str()).collect::<Vec<_>>().join(" ");
        };
        let elapsed = Instant::now().saturating_duration_since(started).as_millis() as u64;
        self.spans
            .iter()
            .filter(|span| span.start_ms + HEARD_AFTER_MS <= elapsed)
            .map(|span| span.text.as_str())
            .collect::<Vec<_>>()
            .join(" ")
    }

    fn stop(&mut self) {
        for pending in self.queue.drain(..) {
            pending.task.abort();
        }
        self.buffer.clear();
        self.started = None;
        self.sent_ms = 0;
        self.sound_ends = Some(Instant::now());
    }
}

// ------------------------------------------------------------------ brain

#[derive(Debug)]
pub(crate) enum BrainEvent {
    Text(String),
    End {
        error: bool,
    },
    Limited {
        cause: String,
        window: String,
        resets_at_ms: Option<u64>,
    },
    Lost(String),
}

/// The brain of the part, and what it says.
struct Brain {
    events: mpsc::UnboundedReceiver<BrainEvent>,
    kind: BrainKind,
}

enum BrainKind {
    /// Claude Code, headless, kept running for the whole part.
    Claude {
        child: Child,
        stdin: ChildStdin,
        group: Group,
    },
    Codex(CodexBrain),
    Acp(AcpBrain),
    Chat(ChatBrain),
}

impl Brain {
    /// The brain of `setup`, the server of its tools when it needs one, and
    /// where its tool calls come.
    async fn start(setup: &LocalSetup) -> Result<(Brain, Option<ToolServer>, mpsc::UnboundedReceiver<ToolCall>), String> {
        match &setup.brain {
            BrainSetup::Chat(chat) => {
                let (events, received) = mpsc::unbounded_channel();
                let (calls, asked) = mpsc::unbounded_channel();
                let brain = ChatBrain::new(chat.clone(), setup.system.clone(), &setup.tools, events, calls);
                Ok((
                    Brain {
                        events: received,
                        kind: BrainKind::Chat(brain),
                    },
                    None,
                    asked,
                ))
            }
            BrainSetup::Claude { .. } | BrainSetup::Codex(_) | BrainSetup::Acp(_) => {
                let (server, asked) = voice_tools::serve(setup.tools.clone())
                    .await
                    .map_err(|error| format!("the tools of the talk could not be served: {error}"))?;
                let brain = Self::restart(setup, 0, &setup.system, Some(&server)).await?;
                Ok((brain, Some(server), asked))
            }
        }
    }

    /// Starts a fresh brain process on `account_index` reusing `server`.
    async fn restart(setup: &LocalSetup, account_index: usize, system: &str, server: Option<&ToolServer>) -> Result<Brain, String> {
        let server = server.ok_or_else(|| "no local tool server for brain".to_string())?;
        let (events, received) = mpsc::unbounded_channel();
        let run_folder = setup.folder.0.join(format!("run-{account_index}"));
        let default_account = || AccountChoice {
            name: "a".to_string(),
            config_dir: None,
        };
        let kind = match &setup.brain {
            BrainSetup::Claude { program, model, accounts } => {
                let account = accounts.get(account_index).cloned().unwrap_or_else(default_account);
                claude(&run_folder, system, program, model, &account, server, events).await?
            }
            BrainSetup::Codex(cfg) => {
                let account = cfg.accounts.get(account_index).cloned().unwrap_or_else(default_account);
                BrainKind::Codex(CodexBrain::start(cfg, &account, &run_folder, system, server, events).await?)
            }
            BrainSetup::Acp(cfg) => BrainKind::Acp(AcpBrain::start(cfg, &run_folder, system, server, events).await?),
            BrainSetup::Chat(_) => return Err("chat brain cannot restart".to_string()),
        };
        Ok(Brain { events: received, kind })
    }

    async fn say(&mut self, text: &str) {
        match &mut self.kind {
            BrainKind::Chat(chat) => chat.say(text),
            BrainKind::Codex(codex) => codex.say(text),
            BrainKind::Acp(acp) => acp.say(text),
            BrainKind::Claude { stdin, .. } => {
                let line = json!({"type": "user", "message": {"role": "user", "content": text}}).to_string() + "\n";
                if let Err(error) = stdin.write_all(line.as_bytes()).await {
                    tracing::warn!(%error, "the brain of the voice agent could not be written to");
                }
            }
        }
    }

    async fn interrupt(&mut self) {
        match &mut self.kind {
            BrainKind::Chat(chat) => chat.interrupt(),
            BrainKind::Codex(codex) => codex.interrupt(),
            BrainKind::Acp(acp) => acp.interrupt(),
            BrainKind::Claude { stdin, .. } => {
                let request_id = bastion_protocol::ids::new_id();
                let line =
                    json!({"type": "control_request", "request_id": request_id, "request": {"subtype": "interrupt"}}).to_string() + "\n";
                if let Err(error) = stdin.write_all(line.as_bytes()).await {
                    tracing::warn!(%error, "the brain of the voice agent could not be interrupted");
                }
            }
        }
    }

    fn stop(&mut self) {
        match &mut self.kind {
            BrainKind::Chat(chat) => chat.stop(),
            BrainKind::Codex(codex) => codex.stop(),
            BrainKind::Acp(acp) => acp.stop(),
            BrainKind::Claude { child, group, .. } => {
                group.kill();
                let _ = child.start_kill();
            }
        }
    }
}

fn append_talk_history(base: &str, history: &[String]) -> String {
    if history.is_empty() {
        base.to_string()
    } else {
        format!(
            "{base}\n\n# Live talk so far (continuing after account switch)\n{}",
            history.join("\n")
        )
    }
}

/// Starts Claude Code for the part, with the tools of `server`.
async fn claude(
    folder: &Path,
    system: &str,
    program: &Path,
    model: &str,
    account: &AccountChoice,
    server: &ToolServer,
    events: mpsc::UnboundedSender<BrainEvent>,
) -> Result<BrainKind, String> {
    let config = json!({"mcpServers": {TOOLS_SERVER: {
        "type": "http",
        "url": server.url,
        "headers": {"Authorization": format!("Bearer {}", server.token)},
    }}})
    .to_string();
    let allowed = format!("mcp__{TOOLS_SERVER}");
    // The token of the tools and the prompt (the earlier talk) go in files of mode
    // 0600 in a folder of mode 0700, never on the command line, which any user of
    // the Mac can read.
    let folder_buf = folder.to_path_buf();
    let config_file = folder.join("mcp.json");
    let system_file = folder.join("system.txt");
    let cfg_file_buf = config_file.clone();
    let sys_file_buf = system_file.clone();
    let sys_bytes = system.as_bytes().to_vec();
    crate::helpers::blocking(move || {
        std::fs::DirBuilder::new()
            .recursive(true)
            .mode(0o700)
            .create(&folder_buf)
            .and_then(|()| crate::helpers::write_atomic(&cfg_file_buf, 0o600, config.as_bytes()))
            .and_then(|()| crate::helpers::write_atomic(&sys_file_buf, 0o600, &sys_bytes))
            .map_err(|error| bastion_core::EngineError::internal("the setup of the brain", error))
    })
    .await
    .map_err(|error| format!("the setup of the brain could not be written: {}", error.message))?;
    let mut command = tokio::process::Command::new(program);
    command
        .args(["-p", "--input-format", "stream-json", "--output-format", "stream-json"])
        .args(["--include-partial-messages", "--verbose"])
        .args(["--model", model, "--effort", "low"])
        .arg("--system-prompt-file")
        .arg(&system_file)
        .args(["--tools", ""])
        .arg("--mcp-config")
        .arg(&config_file)
        .args(["--strict-mcp-config", "--allowedTools", &allowed])
        // No settings, hooks or session of the owner's.
        .args(["--setting-sources", "", "--no-session-persistence", "--disable-slash-commands"])
        .current_dir(folder)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .process_group(0)
        .kill_on_drop(true);
    match &account.config_dir {
        Some(dir) => {
            command.env("CLAUDE_CONFIG_DIR", dir);
        }
        None => {
            command.env_remove("CLAUDE_CONFIG_DIR");
        }
    }
    for (name, _) in std::env::vars_os() {
        let text = name.to_string_lossy();
        if text == "CLAUDECODE" || text.starts_with("CLAUDE_CODE_") {
            command.env_remove(&name);
        }
    }
    let mut child = command.spawn().map_err(|error| format!("claude did not start: {error}"))?;
    let group = Group::of(&child);
    let (stdin, stdout, stderr) = match (child.stdin.take(), child.stdout.take(), child.stderr.take()) {
        (Some(stdin), Some(stdout), Some(stderr)) => (stdin, stdout, stderr),
        _ => return Err("claude started with no pipes".to_string()),
    };
    let told = std::sync::Arc::new(std::sync::Mutex::new(String::new()));
    let kept = told.clone();
    tokio::spawn(async move {
        let mut lines = BufReader::new(stderr).lines();
        while let Ok(Some(line)) = lines.next_line().await {
            let mut kept = crate::helpers::lock(&kept);
            kept.push_str(&line);
            kept.push('\n');
            let cut = kept.len().saturating_sub(1_000);
            if cut > 0 {
                let at = kept.ceil_char_boundary(cut);
                kept.drain(..at);
            }
        }
    });
    tokio::spawn(async move {
        let mut lines = BufReader::new(stdout).lines();
        let mut stream_state = ClaudeStreamState::default();
        loop {
            match lines.next_line().await {
                Ok(Some(line)) => {
                    if let Some(event) = claude_stream_event(&line, &mut stream_state)
                        && events.send(event).is_err()
                    {
                        return;
                    }
                }
                Ok(None) | Err(_) => {
                    let told = crate::helpers::lock(&told).trim().lines().last().unwrap_or("").to_string();
                    let _ = events.send(BrainEvent::Lost(format!("claude ended: {}", head(&told, 200))));
                    return;
                }
            }
        }
    });
    Ok(BrainKind::Claude { child, stdin, group })
}

#[derive(Default)]
struct ClaudeStreamState {
    rejected: bool,
    window: String,
    resets_at_ms: Option<u64>,
}

fn resets_ms(raw: u64) -> u64 {
    if raw < 1_000_000_000_000 { raw.saturating_mul(1_000) } else { raw }
}

/// One line of Claude Code's stream, as the brain uses it.
#[cfg(test)]
fn brain_event(line: &str) -> Option<BrainEvent> {
    claude_stream_event(line, &mut ClaudeStreamState::default())
}

fn claude_stream_event(line: &str, state: &mut ClaudeStreamState) -> Option<BrainEvent> {
    let event: Value = serde_json::from_str(line).ok()?;
    match event.get("type")?.as_str()? {
        "stream_event" => {
            let delta = event.get("event")?.get("delta")?;
            if delta.get("type")?.as_str()? != "text_delta" {
                return None;
            }
            Some(BrainEvent::Text(delta.get("text")?.as_str()?.to_string()))
        }
        "rate_limit_event" => {
            let info = event.get("rate_limit_info")?;
            if info.get("status").and_then(Value::as_str) == Some("rejected") {
                state.rejected = true;
                if let Some(unified) = info.get("unifiedWindows").and_then(Value::as_object) {
                    for (key, value) in unified {
                        let full = value.get("status").and_then(Value::as_str) == Some("rejected")
                            || value.get("usedPercent").and_then(Value::as_f64).is_some_and(|p| p >= 100.0);
                        if full || state.window.is_empty() {
                            state.window = key.clone();
                            state.resets_at_ms = value.get("resetsAt").and_then(Value::as_u64).map(resets_ms);
                            if full {
                                break;
                            }
                        }
                    }
                } else {
                    state.window = info.get("rateLimitType").and_then(Value::as_str).unwrap_or("").to_string();
                    state.resets_at_ms = info.get("resetsAt").and_then(Value::as_u64).map(resets_ms);
                }
            }
            None
        }
        "result" => {
            let is_error = event.get("is_error").and_then(Value::as_bool).unwrap_or(false);
            let rejected = std::mem::replace(&mut state.rejected, false);
            let window = std::mem::take(&mut state.window);
            let resets_at_ms = state.resets_at_ms.take();
            let text = event
                .get("result")
                .and_then(Value::as_str)
                .or_else(|| event.get("error").and_then(Value::as_str))
                .unwrap_or("");
            if is_error && is_claude_limit_text(text, rejected) {
                Some(BrainEvent::Limited {
                    cause: if text.is_empty() {
                        "usage limit reached".to_string()
                    } else {
                        text.to_string()
                    },
                    window,
                    resets_at_ms,
                })
            } else {
                Some(BrainEvent::End { error: is_error })
            }
        }
        _ => None,
    }
}

pub(crate) fn is_claude_limit_text(text: &str, rejected: bool) -> bool {
    let lower = text.to_lowercase();
    !lower.contains("context") && (rejected || lower.contains("usage limit") || lower.contains("hit your") || lower.contains("rate limit"))
}

// ------------------------------------------------------------------ text

/// Cuts the brain's text into sentences for the voice.
#[derive(Default)]
struct Sentences {
    buffer: String,
}

impl Sentences {
    fn push(&mut self, text: &str) -> Vec<String> {
        self.buffer.push_str(text);
        let mut out = Vec::new();
        loop {
            if let Some(end) = sentence_end(&self.buffer) {
                out.push(self.buffer[..end].trim().to_string());
                self.buffer = self.buffer[end..].trim_start().to_string();
                continue;
            }
            if self.buffer.len() > SENTENCE_MAX_BYTES {
                let limit = self.buffer.floor_char_boundary(SENTENCE_MAX_BYTES - 20);
                let head = &self.buffer[..limit];
                let cut = head.rfind(", ").map(|at| at + 1).or_else(|| head.rfind(' ')).filter(|at| *at > 40);
                if let Some(cut) = cut {
                    out.push(self.buffer[..cut].trim().to_string());
                    self.buffer = self.buffer[cut..].trim_start().to_string();
                    continue;
                }
            }
            break;
        }
        out.retain(|sentence| !sentence.is_empty());
        out
    }

    fn flush(&mut self) -> Vec<String> {
        let rest = std::mem::take(&mut self.buffer);
        let rest = rest.trim();
        match rest.is_empty() {
            true => Vec::new(),
            false => vec![rest.to_string()],
        }
    }

    /// Every sentence of a whole text.
    fn all(mut self, text: &str) -> Vec<String> {
        let mut out = self.push(text);
        out.extend(self.flush());
        out
    }
}

/// The end of the first sentence: a `.`, `!`, `?` or `…` with a space after
/// it and more text after the space.
fn sentence_end(text: &str) -> Option<usize> {
    for (at, c) in text.char_indices() {
        if matches!(c, '.' | '!' | '?' | '…') {
            let after = at + c.len_utf8();
            let rest = &text[after..];
            if rest.starts_with(char::is_whitespace) && !rest.trim_start().is_empty() {
                return Some(after);
            }
        }
    }
    None
}

/// Text without tags such as `<reasoning_effort>0</reasoning_effort>` that
/// leak into a reply: a whole element goes, its content too; a lone tag, and
/// a tag still open at the end, go as well.
fn strip_tags(text: &str) -> String {
    let mut rest = text.to_string();
    // Whole elements first: `<name ...>…</name>`.
    let mut from = 0;
    while let Some(open) = rest[from..].find('<').map(|at| from + at) {
        let Some(close) = rest[open..].find('>').map(|at| open + at) else {
            break;
        };
        let name: String = rest[open + 1..close]
            .chars()
            .take_while(|c| c.is_alphanumeric() || *c == '_' || *c == '-')
            .collect();
        let end_tag = format!("</{name}>");
        match (name.is_empty(), rest[close..].find(&end_tag)) {
            (false, Some(at)) => rest.replace_range(open..close + at + end_tag.len(), ""),
            _ => from = open + 1,
        }
    }
    let mut out = String::with_capacity(rest.len());
    let mut inside = false;
    for c in rest.chars() {
        match c {
            '<' => inside = true,
            '>' if inside => inside = false,
            c if !inside => out.push(c),
            _ => {}
        }
    }
    out
}

/// What the voice reads: no tags, no markdown marks, one space between words.
fn for_voice(text: &str) -> String {
    strip_tags(text)
        .chars()
        .filter(|c| !matches!(c, '*' | '_' | '#' | '`'))
        .collect::<String>()
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
}

fn only_dots(text: &str) -> bool {
    text.chars().all(|c| matches!(c, '.' | '…' | ' ' | '\n'))
}

fn words(text: &str) -> Vec<String> {
    text.split(|c: char| !c.is_alphanumeric() && c != '\'')
        .filter(|word| !word.is_empty())
        .map(str::to_lowercase)
        .collect()
}

/// Most words of `heard` are words of `said`.
fn echo(heard: &str, said: &str) -> bool {
    let heard = words(heard);
    if heard.is_empty() {
        return false;
    }
    let said: HashSet<String> = words(said).into_iter().collect();
    let inside = heard.iter().filter(|word| said.contains(*word)).count();
    inside * 10 >= heard.len() * 6
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn e2303_the_brain_text_is_said_sentence_by_sentence() {
        let mut sentences = Sentences::default();
        assert!(
            sentences
                .push("Two options. Switch")
                .first()
                .is_some_and(|first| first == "Two options.")
        );
        assert!(sentences.push(" to Azure, it is").is_empty());
        assert_eq!(
            sentences.push(" cheaper! Then"),
            vec!["Switch to Azure, it is cheaper!".to_string()]
        );
        assert_eq!(sentences.flush(), vec!["Then".to_string()]);
        // A number is not the end of a sentence.
        assert!(Sentences::default().push("It costs 3.5 dollars").is_empty());
        // A long sentence is said in parts, at a comma.
        let long = "word, ".repeat(40);
        assert!(!Sentences::default().push(&long).is_empty());
    }

    #[test]
    fn e2303_keep_listening_is_dots_alone_and_tags_never_reach_the_voice() {
        assert!(only_dots("…"));
        assert!(only_dots("..."));
        assert!(!only_dots("… Sure."));
        assert_eq!(for_voice("<reasoning_effort>0</reasoning_effort>Hello **there**"), "Hello there");
        assert_eq!(strip_tags("Hi <open"), "Hi ");
    }

    #[test]
    fn e2303_its_own_voice_heard_back_is_an_echo_and_his_words_are_not() {
        let said = "Cheaper voices: Azure's neural voices, or Piper, which runs free on your Mac.";
        assert!(echo("Piper which runs free on your Mac", said));
        assert!(!echo("wait, what about the price of it", said));
        assert!(!echo("", said));
    }

    #[test]
    fn e2303_the_brain_stream_gives_text_and_the_end() {
        let delta = r#"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"Hi"}}}"#;
        assert!(matches!(brain_event(delta), Some(BrainEvent::Text(text)) if text == "Hi"));
        let thinking =
            r#"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"thinking_delta","thinking":"hm"}}}"#;
        assert!(brain_event(thinking).is_none());
        let end = r#"{"type":"result","subtype":"error_during_execution","is_error":true}"#;
        assert!(matches!(brain_event(end), Some(BrainEvent::End { error: true })));
    }

    #[test]
    fn e2309_claude_stream_detects_rejected_rate_limit_and_usage_limit_text() {
        let mut state = ClaudeStreamState::default();
        let rl = r#"{"type":"rate_limit_event","rate_limit_info":{"status":"rejected","rateLimitType":"five_hour","resetsAt":1796500000}}"#;
        assert!(claude_stream_event(rl, &mut state).is_none());
        let res = r#"{"type":"result","is_error":true,"result":"You've hit your 5-hour limit"}"#;
        match claude_stream_event(res, &mut state) {
            Some(BrainEvent::Limited {
                cause,
                window,
                resets_at_ms,
            }) => {
                assert!(cause.contains("5-hour limit"));
                assert_eq!(window, "five_hour");
                assert_eq!(resets_at_ms, Some(1_796_500_000_000));
            }
            other => panic!("expected Limited, got {other:?}"),
        }

        // Context-window errors must never count as a usage limit, even if rejected was true.
        let mut ctx_state = ClaudeStreamState {
            rejected: true,
            ..ClaudeStreamState::default()
        };
        let ctx = r#"{"type":"result","is_error":true,"result":"Prompt is too long: context window exceeded"}"#;
        assert!(matches!(
            claude_stream_event(ctx, &mut ctx_state),
            Some(BrainEvent::End { error: true })
        ));
    }

    fn fake_claude_script(dir: &std::path::Path, dir_b: &std::path::Path, sys_b_out: &std::path::Path) -> PathBuf {
        use std::os::unix::fs::PermissionsExt;
        let path = dir.join("fake-claude");
        let body = format!(
            r#"#!/usr/bin/python3
import json, os, sys
sys_file = ""
args = sys.argv[1:]
for i, a in enumerate(args):
    if a == "--system-prompt-file" and i + 1 < len(args):
        sys_file = args[i + 1]
cfg = os.environ.get("CLAUDE_CONFIG_DIR", "")
is_b = cfg == {dir_b:?}
if is_b and sys_file:
    with open(sys_file, "r") as f:
        with open({sys_b_out:?}, "w") as out:
            out.write(f.read())
turn = 0
for line in sys.stdin:
    msg = json.loads(line)
    if msg.get("type") != "user":
        continue
    turn += 1
    if not is_b and turn == 1:
        sys.stdout.write(json.dumps({{"type":"stream_event","event":{{"delta":{{"type":"text_delta","text":"First answer."}}}}}}) + "\n")
        sys.stdout.write(json.dumps({{"type":"result","is_error":False}}) + "\n")
        sys.stdout.flush()
    elif not is_b and turn >= 2:
        sys.stdout.write(json.dumps({{"type":"rate_limit_event","rate_limit_info":{{"status":"rejected","rateLimitType":"five_hour","resetsAt":1796500000}}}}) + "\n")
        sys.stdout.write(json.dumps({{"type":"result","is_error":True,"result":"You've hit your 5-hour limit"}}) + "\n")
        sys.stdout.flush()
        sys.exit(1)
    else:
        sys.stdout.write(json.dumps({{"type":"stream_event","event":{{"delta":{{"type":"text_delta","text":"Second answer from b."}}}}}}) + "\n")
        sys.stdout.write(json.dumps({{"type":"result","is_error":False}}) + "\n")
        sys.stdout.flush()
"#,
            dir_b = dir_b.to_string_lossy(),
            sys_b_out = sys_b_out.to_string_lossy()
        );
        std::fs::write(&path, body).expect("write claude script");
        std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o755)).expect("chmod");
        path
    }

    fn test_setup(program: PathBuf, folder: PathBuf, accounts: Vec<AccountChoice>, on_limit: Option<LimitCallback>) -> LocalSetup {
        LocalSetup {
            ears: EarsSetup {
                key: SpeechKey {
                    key: "k".into(),
                    region: "eastus".into(),
                },
                site: SpeechSite::azure("eastus"),
                languages: vec!["en-US".into()],
            },
            brain: BrainSetup::Claude {
                program,
                model: "claude-haiku-5-5".into(),
                accounts,
            },
            voice: VoiceSetup::Azure {
                site: SpeechSite::azure("eastus"),
                key: SpeechKey {
                    key: "k".into(),
                    region: "eastus".into(),
                },
                voice: "en-US-Iris:MAI-Voice-2.1-Flash".into(),
            },
            folder: Scratch(folder),
            system: "Be brief.".into(),
            opening: "Hey.".into(),
            tools: Vec::new(),
            on_limit,
        }
    }

    #[tokio::test]
    async fn e4358_local_talk_reports_exhausted_keys_before_starting_the_brain() -> Result<(), Box<dyn std::error::Error>> {
        use crate::voice_providers::requests::e3508::{Reply, pair, serve};
        use bastion_protocol::ids::new_id;

        let (first, backup) = (new_id(), new_id());
        let run = async |url: String, keys: Keys| {
            let mut setup = test_setup(PathBuf::new(), std::env::temp_dir().join(new_id()), Vec::new(), None);
            setup.ears.key.key.clone_from(&first);
            setup.ears.site = SpeechSite {
                stt: url.replacen("http:", "ws:", 1),
                tts: url,
                loopback: true,
            };
            LocalAgent::start(setup, new_id(), keys, Keys::default()).await.err()
        };
        let header = "ocp-apim-subscription-key";
        let pool = async |url| run(url, pair(&first, &backup)).await;
        for status in [401, 402, 403, 429] {
            let replies = [
                (first.as_str(), Reply::Complete(429, "private")),
                (backup.as_str(), Reply::Complete(status, "private")),
            ];
            let message = serve(header, &replies, &pool).await?;
            assert!(message.as_deref() == Some(INPUT_REFUSED));
        }
        let lost = [(first.as_str(), Reply::Lost)];
        let message = serve(header, &lost, &pool).await?.ok_or("expected a connection error")?;
        assert!(message.starts_with("the ears did not open: ") && !message.contains(&first) && !message.contains(&backup));
        let single = [(first.as_str(), Reply::Complete(401, "private"))];
        let message = serve(header, &single, async |url| run(url, Keys::default()).await).await?;
        assert!(message.as_deref() == Some("Azure Speech refused the key: check it in Settings, Vault."));
        Ok(())
    }

    fn spawn_core_no_ears(
        setup: LocalSetup,
        brain: Brain,
        server: Option<ToolServer>,
        calls: mpsc::UnboundedReceiver<ToolCall>,
    ) -> (
        mpsc::Sender<Vec<u8>>,
        mpsc::UnboundedReceiver<Received>,
        mpsc::UnboundedSender<Input>,
        JoinHandle<()>,
    ) {
        let (events, received) = mpsc::unbounded_channel();
        let (inputs, taken) = mpsc::unbounded_channel();
        let (mic_tx, heard) = mpsc::channel(8);
        let core = Core {
            speaker: Speaker::new(),
            setup,
            events,
            ears: None,
            ears_started: None,
            reopens: 0,
            brain,
            account_index: 0,
            history: Vec::new(),
            in_flight_message: None,
            server,
            calls,
            inputs: taken,
            mic: heard,
            turn: None,
            unsent: Vec::new(),
            unsaid: Vec::new(),
            last_end: Instant::now(),
            note: None,
            ask_again: None,
            asked_again: false,
            ending: false,
            pending: HashMap::new(),
            calls_made: 0,
            last_said: String::new(),
            warned_mic: false,
        };
        let handle = tokio::spawn(core.run());
        (mic_tx, received, inputs, handle)
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e2309_mid_talk_failover_switches_claude_account_and_preserves_history() {
        let dir = tempfile::tempdir().expect("temp dir");
        let dir_b = dir.path().join(".claude-b");
        std::fs::create_dir_all(&dir_b).expect("dir_b");
        let sys_b = dir.path().join("sys_b.txt");
        let program = fake_claude_script(dir.path(), &dir_b, &sys_b);

        let limits = std::sync::Arc::new(std::sync::Mutex::new(Vec::<(String, String, String)>::new()));
        let limits_cb = limits.clone();
        let on_limit: LimitCallback = std::sync::Arc::new(move |kind, account, window, _| {
            crate::helpers::lock(&limits_cb).push((kind.name().to_string(), account.to_string(), window.to_string()));
        });

        let setup = test_setup(
            program,
            dir.path().join("brain"),
            vec![
                AccountChoice {
                    name: "a".into(),
                    config_dir: None,
                },
                AccountChoice {
                    name: "b".into(),
                    config_dir: Some(dir_b),
                },
            ],
            Some(on_limit),
        );
        let (brain, server, calls) = Brain::start(&setup).await.expect("brain starts");
        let (_mic, mut events, inputs, handle) = spawn_core_no_ears(setup, brain, server, calls);

        inputs
            .send(Input::Heard(Heard::Phrase {
                text: "First question.".into(),
                end_ms: 0,
            }))
            .expect("send phrase 1");

        let mut got_first = false;
        while let Some(ev) = tokio::time::timeout(Duration::from_secs(5), events.recv()).await.expect("wait 1") {
            if let Received::Message(FromAgent::AgentResponse(text)) = ev
                && text == "First answer."
            {
                got_first = true;
                break;
            }
        }
        assert!(got_first);

        inputs
            .send(Input::Heard(Heard::Phrase {
                text: "Second question.".into(),
                end_ms: 0,
            }))
            .expect("send phrase 2");

        let mut got_second = false;
        while let Some(ev) = tokio::time::timeout(Duration::from_secs(5), events.recv()).await.expect("wait 2") {
            match ev {
                Received::Message(FromAgent::AgentResponse(text)) if text == "Second answer from b." => {
                    got_second = true;
                    break;
                }
                Received::Lost(cause) => panic!("unexpected lost: {cause}"),
                _ => {}
            }
        }
        assert!(got_second);
        let _ = inputs.send(Input::Close);
        let _ = handle.await;

        let seen_limits = crate::helpers::lock(&limits).clone();
        assert_eq!(seen_limits, vec![("claude".into(), "a".into(), "five_hour".into())]);
        let sys_b_text = std::fs::read_to_string(&sys_b).expect("system prompt of b");
        assert!(sys_b_text.contains("Owner: First question."), "{sys_b_text}");
        assert!(sys_b_text.contains("Agent: First answer."), "{sys_b_text}");
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn e2309_mid_talk_all_accounts_limited_ends_with_clear_error() {
        let dir = tempfile::tempdir().expect("temp dir");
        let program = dir.path().join("fake-claude-limit");
        {
            use std::os::unix::fs::PermissionsExt;
            let body = r#"#!/usr/bin/python3
import json, sys
for line in sys.stdin:
    if json.loads(line).get("type") == "user":
        sys.stdout.write(json.dumps({"type":"rate_limit_event","rate_limit_info":{"status":"rejected","rateLimitType":"five_hour"}}) + "\n")
        sys.stdout.write(json.dumps({"type":"result","is_error":True,"result":"You've hit your 5-hour limit"}) + "\n")
        sys.stdout.flush()
        sys.exit(1)
"#;
            std::fs::write(&program, body).expect("write");
            std::fs::set_permissions(&program, std::fs::Permissions::from_mode(0o755)).expect("chmod");
        }
        let setup = test_setup(
            program,
            dir.path().join("brain"),
            vec![AccountChoice {
                name: "a".into(),
                config_dir: None,
            }],
            None,
        );
        let (brain, server, calls) = Brain::start(&setup).await.expect("brain starts");
        let (_mic, mut events, inputs, handle) = spawn_core_no_ears(setup, brain, server, calls);

        inputs
            .send(Input::Heard(Heard::Phrase {
                text: "Hello?".into(),
                end_ms: 0,
            }))
            .expect("send phrase");

        let mut lost = String::new();
        while let Some(ev) = tokio::time::timeout(Duration::from_secs(5), events.recv())
            .await
            .expect("wait lost")
        {
            if let Received::Lost(cause) = ev {
                lost = cause;
                break;
            }
        }
        assert!(lost.contains("usage limit"), "{lost}");
        let _ = inputs.send(Input::Close);
        let _ = handle.await;
    }

    #[tokio::test]
    async fn e4043_only_a_successful_ellipsis_arms_the_silence_timer() -> Result<(), Box<dyn std::error::Error>> {
        let dir = tempfile::tempdir()?;
        let keys = Keys::default();
        let phrase = |text: &str| Heard::Phrase {
            text: text.to_owned(),
            end_ms: 0,
        };
        for (partial, error, wait) in [
            ("", true, false),
            ("…", true, false),
            ("A partial answer", true, false),
            ("", false, false),
            ("...", false, true),
            ("…", false, true),
        ] {
            // Drive the local turn directly. Empty endpoints keep the spawned workers offline.
            let mut setup = test_setup(PathBuf::new(), dir.path().join("brain"), Vec::new(), None);
            setup.brain = BrainSetup::Chat(ChatSetup {
                url: String::new(),
                auth: Default::default(),
                keys: keys.clone(),
                model: String::new(),
                extra: Default::default(),
            });
            if let VoiceSetup::Azure { site, .. } = &mut setup.voice {
                site.tts.clear();
            }
            let (brain, server, calls) = Brain::start(&setup).await?;
            let mut core = Core {
                speaker: Speaker::new(),
                setup,
                events: mpsc::unbounded_channel().0,
                ears: None,
                ears_started: None,
                reopens: 0,
                brain,
                account_index: 0,
                history: Vec::new(),
                in_flight_message: None,
                server,
                calls,
                inputs: mpsc::unbounded_channel().1,
                mic: mpsc::channel(TALK_AUDIO_QUEUE).1,
                turn: None,
                unsent: Vec::new(),
                unsaid: Vec::new(),
                last_end: Instant::now(),
                note: None,
                ask_again: None,
                asked_again: false,
                ending: false,
                pending: HashMap::new(),
                calls_made: 0,
                last_said: String::new(),
                warned_mic: false,
            };
            assert!(core.heard(phrase("First question"), &keys).await);
            core.brain.stop();
            if !partial.is_empty() {
                assert!(core.thought(BrainEvent::Text(partial.to_owned())).await);
            }
            assert!(core.thought(BrainEvent::End { error }).await);
            core.speaker.stop();
            assert_eq!(core.ask_again.is_some(), wait);
            assert!(core.in_flight_message.is_none());
            assert!(core.heard(phrase("New request"), &keys).await);
            core.brain.stop();
            assert!(core.ask_again.is_none());
            assert!(
                core.in_flight_message
                    .as_deref()
                    .is_some_and(|text| text.starts_with("New request"))
            );
        }
        Ok(())
    }
}
