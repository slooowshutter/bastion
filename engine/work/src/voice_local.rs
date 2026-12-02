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
use std::path::PathBuf;
use std::process::Stdio;
use std::time::Duration;

use bastion_core::limits::{
    TALK_AUDIO_QUEUE, VOICE_AHEAD, VOICE_ASK_AGAIN, VOICE_AZURE_WAIT, VOICE_EARS_REOPENS, VOICE_PIECE_BYTES, VOICE_SILENCE_MS,
};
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
use crate::voice_chat::{ChatBrain, ChatSetup};
use crate::voice_out::{Piece, VoiceSetup};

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
}

/// The ears: Azure Speech, which finds which of `languages` he speaks.
pub(crate) struct EarsSetup {
    pub key: SpeechKey,
    pub site: SpeechSite,
    pub languages: Vec<String>,
}

impl EarsSetup {
    pub(crate) async fn open(&self) -> Result<Ears, azure_speech::SpeechError> {
        azure_speech::listen(&self.site, &self.key, &self.languages, VOICE_SILENCE_MS, VOICE_AZURE_WAIT).await
    }
}

/// The brain: Claude Code on the plan, or a model behind an API.
pub(crate) enum BrainSetup {
    Claude { program: PathBuf, model: String },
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
    ToolResult { call_id: String, result: String, is_error: bool },
    Close,
}

impl LocalAgent {
    /// Opens the ears, serves the tools and starts the brain. The first
    /// message is `Started`, then the agent says its first line.
    pub(crate) async fn start(setup: LocalSetup, conversation_id: String) -> Result<LocalAgent, String> {
        let ears = setup.ears.open().await.map_err(|error| match error.status {
            Some(401) => "Azure Speech refused the key: check it in Settings, Vault.".to_string(),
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
            _server: server,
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
        core.say_line(&opening);
        Ok(LocalAgent {
            events: received,
            inputs,
            mic,
            task: tokio::spawn(core.run()),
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
    /// Serves the tools to Claude Code while the part runs.
    _server: Option<ToolServer>,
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
    async fn run(mut self) {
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
                Step::Heard(heard) => self.heard(heard).await,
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

    async fn heard(&mut self, heard: Heard) -> bool {
        match heard {
            Heard::Lost(cause) => {
                tracing::warn!(%cause, "the ears of the voice agent were lost");
                self.ears = None;
                self.ears_started = None;
                while self.reopens < VOICE_EARS_REOPENS {
                    self.reopens += 1;
                    match self.setup.ears.open().await {
                        Ok(ears) => {
                            self.ears = Some(ears);
                            return true;
                        }
                        Err(error) => {
                            tracing::warn!(%error, "the ears of the voice agent did not open again");
                            tokio::time::sleep(Duration::from_millis(500)).await;
                        }
                    }
                }
                let _ = self.events.send(Received::Lost("the ears were lost".to_string()));
                false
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
        self.turn = Some(Turn::new());
        self.brain.say(&message).await;
    }

    /// He finished a turn: his words of the turn become one line.
    fn store_owner_line(&mut self) {
        if !self.unsaid.is_empty() {
            let line = std::mem::take(&mut self.unsaid).join(" ");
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
            BrainEvent::Lost(cause) => {
                tracing::warn!(%cause, "the brain of the voice agent stopped");
                let _ = self.events.send(Received::Lost(format!("the brain stopped: {cause}")));
                false
            }
        }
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
        let Some(mut turn) = self.turn.take() else { return };
        if !turn.cancelled {
            match turn.answers {
                None => {
                    if error {
                        tracing::warn!("a turn of the brain of the voice agent ended with an error");
                    }
                    if !self.asked_again && !self.unsaid.is_empty() {
                        self.ask_again = Some(Instant::now() + VOICE_ASK_AGAIN);
                    }
                }
                Some(_) => {
                    for sentence in turn.sentences.flush() {
                        self.speaker.say(&self.setup, sentence);
                    }
                    let line = for_voice(strip_tags(&turn.raw).trim_start_matches(['.', '…', ' ', '\n']));
                    if !turn.stored && !line.is_empty() {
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
        for (event_id, pcm) in self.speaker.pace() {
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
        let task = tokio::spawn(crate::voice_out::speak_into(setup.voice.clone(), text.clone(), pieces));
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
    fn pace(&mut self) -> Vec<(u64, Vec<u8>)> {
        let now = Instant::now();
        let mut out = Vec::new();
        let ahead = VOICE_AHEAD.as_millis() as u64;
        while let Some(front) = self.queue.front_mut() {
            while let Ok(piece) = front.pieces.try_recv() {
                match piece {
                    Piece::Sound(bytes) => self.buffer.extend(bytes.iter()),
                    Piece::End => front.done = true,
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
        out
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

pub(crate) enum BrainEvent {
    Text(String),
    End { error: bool },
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
    Chat(ChatBrain),
}

impl Brain {
    /// The brain of `setup`, the server of its tools when it needs one, and
    /// where its tool calls come.
    async fn start(setup: &LocalSetup) -> Result<(Brain, Option<ToolServer>, mpsc::UnboundedReceiver<ToolCall>), String> {
        let (events, received) = mpsc::unbounded_channel();
        match &setup.brain {
            BrainSetup::Chat(chat) => {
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
            BrainSetup::Claude { program, model } => {
                let (server, asked) = voice_tools::serve(setup.tools.clone())
                    .await
                    .map_err(|error| format!("the tools of the talk could not be served: {error}"))?;
                let kind = claude(setup, program, model, &server, events)?;
                Ok((Brain { events: received, kind }, Some(server), asked))
            }
        }
    }

    async fn say(&mut self, text: &str) {
        match &mut self.kind {
            BrainKind::Chat(chat) => chat.say(text),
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
            BrainKind::Claude { child, group, .. } => {
                group.kill();
                let _ = child.start_kill();
            }
        }
    }
}

/// Starts Claude Code for the part, with the tools of `server`.
fn claude(
    setup: &LocalSetup,
    program: &PathBuf,
    model: &str,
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
    std::fs::DirBuilder::new()
        .recursive(true)
        .mode(0o700)
        .create(&setup.folder.0)
        .map_err(|error| format!("the folder of the brain could not be made: {error}"))?;
    let (config_file, system_file) = (setup.folder.0.join("mcp.json"), setup.folder.0.join("system.txt"));
    crate::helpers::write_atomic(&config_file, 0o600, config.as_bytes())
        .and_then(|()| crate::helpers::write_atomic(&system_file, 0o600, setup.system.as_bytes()))
        .map_err(|error| format!("the setup of the brain could not be written: {error}"))?;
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
        .current_dir(&setup.folder.0)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .process_group(0)
        .kill_on_drop(true)
        .env_remove("CLAUDE_CONFIG_DIR");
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
        loop {
            match lines.next_line().await {
                Ok(Some(line)) => {
                    if let Some(event) = brain_event(&line)
                        && events.send(event).is_err()
                    {
                        return;
                    }
                }
                Ok(None) | Err(_) => {
                    let told = crate::helpers::lock(&told).trim().lines().last().unwrap_or("").to_string();
                    let _ = events.send(BrainEvent::Lost(format!(
                        "claude ended: {}",
                        &told[..told.floor_char_boundary(200)]
                    )));
                    return;
                }
            }
        }
    });
    Ok(BrainKind::Claude { child, stdin, group })
}

/// One line of Claude Code's stream, as the brain uses it.
fn brain_event(line: &str) -> Option<BrainEvent> {
    let event: Value = serde_json::from_str(line).ok()?;
    match event.get("type")?.as_str()? {
        "stream_event" => {
            let delta = event.get("event")?.get("delta")?;
            if delta.get("type")?.as_str()? != "text_delta" {
                return None;
            }
            Some(BrainEvent::Text(delta.get("text")?.as_str()?.to_string()))
        }
        "result" => Some(BrainEvent::End {
            error: event.get("is_error").and_then(Value::as_bool).unwrap_or(false),
        }),
        _ => None,
    }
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
}
