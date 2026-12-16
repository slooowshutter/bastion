//! Part 28 (CONTRACTS-28.md sections 1 to 3). One dictation: the mic of a
//! composer in, its words out, on a `dictate:` stream that uses the messages
//! of a talk. Each runs in a task of its own; several may run at once.
//!
//! Azure Speech writes the words as he speaks: `partial` lines of the phrase
//! that runs, an `owner` line when it ends. A model behind an OpenAI-like
//! `/audio/transcriptions` (OpenRouter's) writes them once he is done.
//!
//! Nothing of a dictation is stored, and nothing of it goes to the log: no
//! audio, no word, no key. The log says that one started and ended, its
//! choice, and the cause of an error.

use std::time::Duration;

use bastion_core::EngineError;
use bastion_core::limits::{DICTATION_BATCH_WAIT, DICTATION_DONE_WAIT, DICTATION_MAX_BYTES, TALK_NO_AUDIO_END, VOICE_AZURE_WAIT};
use bastion_net::azure_speech::Heard;
use bastion_net::mcp_http::HttpWaits;
use bastion_protocol::pb;
use bastion_protocol::pb::ErrorCode;
use bastion_protocol::pb::TalkEndReason;
use bastion_protocol::pb::talk_event::Event;
use bastion_term::registry::{TalkEvents, TalkInput, TalkOut, TalkSender, talk_channel};
use serde::{Deserialize, Serialize};
use serde_json::Value;
use tokio::time::Instant;

use crate::engine::{Engine, now_ms};
use crate::voice_local::EarsSetup;
use crate::voice_providers::requests::{self, Keys};

/// How one dictation turns his words into text.
pub(crate) enum DictationSetup {
    /// Azure Speech: the words as he speaks (3.1).
    Live(EarsSetup),
    /// A model that writes them when he is done (3.2).
    Batch(BatchSetup),
}

/// An OpenAI-like `/audio/transcriptions`.
pub(crate) struct BatchSetup {
    pub url: String,
    /// The header of the key, and its value.
    pub auth: (String, String),
    pub model: String,
    /// Its name in the lines for the owner: "OpenRouter".
    pub provider: &'static str,
    /// A server of a test on this Mac.
    pub loopback: bool,
}

/// `state/dictation.json`: the choice of the owner. Empty: the default.
#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq)]
pub(crate) struct DictationSettings {
    #[serde(default)]
    pub dictation: String,
}

/// No provider gives a dictation: said to the owner.
pub(crate) const NO_DICTATION: &str = "Add Microsoft Azure or OpenRouter in Settings, Vault, Voice providers to dictate.";
const TEN_MINUTES: &str = "Dictation stops after 10 minutes.";
const AZURE_LOST: &str = "The connection to Azure Speech was lost. The words until then are in the text.";

/// How a dictation ends.
enum End {
    /// `ended`, the last event of the stream.
    Ended(TalkEndReason, String),
    /// Before it listened: `stream_error` with the line.
    Refused(EngineError),
    /// ✕, or the app is gone: nothing more is sent.
    Dropped,
}

impl Engine {
    /// `Upper::dictate` (2): the dictation runs in a task of its own. The
    /// connection checked the device and the version.
    pub(crate) fn dictate(&self, id: String, input: TalkInput) -> TalkEvents {
        let (phone, events) = talk_channel();
        let engine = self.clone();
        tokio::spawn(async move {
            match crate::helpers::blocking(move || engine.dictation_setup()).await {
                Ok((choice, setup, keys)) if keys.is_single() => run(id, choice, setup, input, phone).await,
                Ok((choice, setup, keys)) => run_with_keys(id, choice, setup, keys, input, phone).await,
                Err(error) => phone.send(TalkOut::Refused(error)),
            }
        });
        events
    }
}

/// One dictation from its start to its end.
pub(crate) async fn run(id: String, choice: String, setup: DictationSetup, input: TalkInput, phone: TalkSender) {
    run_with_keys(id, choice, setup, Keys::default(), input, phone).await
}

async fn run_with_keys(id: String, choice: String, setup: DictationSetup, keys: Keys, input: TalkInput, phone: TalkSender) {
    tracing::info!(dictation = %id, %choice, "a dictation starts");
    let listening = pb::TalkReset {
        talk_id: id.clone(),
        conversation_id: choice,
        part: 1,
    };
    let end = match setup {
        DictationSetup::Live(ears) => live(&ears, &keys, listening, input, &phone).await,
        DictationSetup::Batch(batch) => when_done(&batch, &keys, listening, input, &phone).await,
    };
    match end {
        End::Ended(reason, message) => {
            tracing::info!(dictation = %id, ?reason, "a dictation ended");
            phone.send(TalkOut::Event(Event::Ended(pb::TalkEnded {
                reason: reason as i32,
                message,
            })));
        }
        End::Refused(error) => {
            tracing::warn!(dictation = %id, %error, "a dictation did not start");
            phone.send(TalkOut::Refused(error));
        }
        End::Dropped => tracing::info!(dictation = %id, "a dictation was dropped"),
    }
}

/// The words of a dictation, as lines for the app.
struct Lines<'a> {
    phone: &'a TalkSender,
    seq: u32,
    /// The partial words of the phrase that runs.
    partial: Option<String>,
}

impl Lines<'_> {
    fn partial(&mut self, text: String) {
        self.send("partial", text.clone());
        self.partial = Some(text);
    }

    fn owner(&mut self, text: String) {
        self.send("owner", text);
        self.partial = None;
        self.seq += 1;
    }

    /// Partial words that will never end become words that stay.
    fn keep_partial(&mut self) {
        if let Some(text) = self.partial.take() {
            self.owner(text);
        }
    }

    fn send(&self, who: &str, text: String) {
        self.phone.send(TalkOut::Event(Event::Line(pb::TalkLine {
            seq: self.seq,
            who: who.to_string(),
            text,
            at_ms: i64::try_from(now_ms()).unwrap_or(i64::MAX),
            part: 1,
        })));
    }
}

/// What woke the loop of a live dictation.
enum Step {
    Piece(Option<Vec<u8>>),
    Heard(Option<Heard>),
    LetGo,
    DoneWaitOver,
    Silent,
}

/// 3.1: Azure Speech, the words as he speaks.
async fn live(setup: &EarsSetup, keys: &Keys, listening: pb::TalkReset, input: TalkInput, phone: &TalkSender) -> End {
    let TalkInput { mut mic, mut let_go } = input;
    let opened = tokio::select! {
        opened = setup.open(keys) => opened,
        _ = &mut let_go => return End::Dropped,
    };
    let mut ears = match opened {
        Ok(ears) => ears,
        Err(error) => {
            tracing::warn!(%error, "the ears of a dictation did not open");
            let line = match error.status {
                Some(401 | 403) if keys.is_single() => "Azure Speech refused its key.",
                Some(status) if crate::vault::key_refused(status) => crate::voice_local::INPUT_REFUSED,
                _ => "Azure Speech could not be reached.",
            };
            return End::Refused(EngineError::new(ErrorCode::ToolFailed, line));
        }
    };
    phone.send(TalkOut::Reset(listening));
    let mut lines = Lines {
        phone,
        seq: 1,
        partial: None,
    };
    let (mut bytes, mut reopens, mut warned) = (0usize, 0u32, false);
    let mut message = String::new();
    // Set at done: Azure's last words come until then.
    let mut done_by: Option<Instant> = None;
    let mut last_piece = Instant::now();
    loop {
        let step = tokio::select! {
            _ = &mut let_go => Step::LetGo,
            piece = mic.recv(), if done_by.is_none() => Step::Piece(piece),
            heard = ears.next_or_end() => Step::Heard(heard),
            _ = sleep_until(done_by), if done_by.is_some() => Step::DoneWaitOver,
            _ = tokio::time::sleep_until(last_piece + TALK_NO_AUDIO_END), if done_by.is_none() => Step::Silent,
        };
        match step {
            Step::LetGo | Step::Piece(None) => {
                ears.close();
                return End::Dropped;
            }
            Step::Silent => {
                lines.keep_partial();
                ears.close();
                return End::Ended(TalkEndReason::PhoneLost, String::new());
            }
            Step::Piece(Some(pcm)) if pcm.is_empty() => {
                ears.finish();
                done_by = Some(Instant::now() + DICTATION_DONE_WAIT);
            }
            Step::Piece(Some(pcm)) => {
                last_piece = Instant::now();
                bytes += pcm.len();
                if !ears.audio(&pcm) && !std::mem::replace(&mut warned, true) {
                    tracing::warn!("Azure Speech reads too slowly: audio of a dictation is dropped");
                }
                if bytes >= DICTATION_MAX_BYTES {
                    message = TEN_MINUTES.to_string();
                    ears.finish();
                    done_by = Some(Instant::now() + DICTATION_DONE_WAIT);
                }
            }
            Step::Heard(Some(Heard::Hypothesis(text))) => lines.partial(text),
            Step::Heard(Some(Heard::Phrase { text, .. })) => lines.owner(text),
            // After done: every phrase of the audio came, or the wait ended.
            Step::Heard(None) | Step::DoneWaitOver | Step::Heard(Some(Heard::Lost(_))) if done_by.is_some() => break,
            Step::Heard(lost) => {
                tracing::warn!(turn_ended = lost.is_none(), "the ears of a dictation were lost");
                // The words of the ears that went never end now.
                lines.keep_partial();
                ears.close();
                ears = tokio::select! {
                    biased;
                    _ = &mut let_go => return End::Dropped,
                    opened = setup.reopen(keys, &mut reopens, AZURE_LOST) => match opened {
                        Ok(again) => again,
                        Err(cause) => return End::Ended(TalkEndReason::Failed, cause.into()),
                    }
                };
            }
            Step::DoneWaitOver => break,
        }
    }
    lines.keep_partial();
    ears.close();
    End::Ended(TalkEndReason::Stopped, message)
}

async fn sleep_until(at: Option<Instant>) {
    match at {
        Some(at) => tokio::time::sleep_until(at).await,
        None => std::future::pending().await,
    }
}

/// 3.2: the audio is kept, and written once he is done.
async fn when_done(setup: &BatchSetup, keys: &Keys, listening: pb::TalkReset, input: TalkInput, phone: &TalkSender) -> End {
    let TalkInput { mut mic, mut let_go } = input;
    phone.send(TalkOut::Reset(listening));
    let mut pcm = Vec::new();
    let mut message = String::new();
    loop {
        tokio::select! {
            _ = &mut let_go => return End::Dropped,
            piece = mic.recv() => match piece {
                None => return End::Dropped,
                Some(piece) if piece.is_empty() => break,
                Some(piece) => {
                    pcm.extend_from_slice(&piece);
                    if pcm.len() >= DICTATION_MAX_BYTES {
                        pcm.truncate(DICTATION_MAX_BYTES);
                        message = TEN_MINUTES.to_string();
                        break;
                    }
                }
            },
            _ = tokio::time::sleep(TALK_NO_AUDIO_END) => return End::Ended(TalkEndReason::PhoneLost, String::new()),
        }
    }
    if pcm.is_empty() {
        return End::Ended(TalkEndReason::Stopped, message);
    }
    let written = tokio::select! {
        _ = &mut let_go => return End::Dropped,
        written = transcribe(setup, keys, &pcm) => written,
    };
    match written {
        Ok(text) => {
            if !text.is_empty() {
                Lines {
                    phone,
                    seq: 1,
                    partial: None,
                }
                .owner(text);
            }
            End::Ended(TalkEndReason::Stopped, message)
        }
        Err(line) => End::Ended(TalkEndReason::Failed, line),
    }
}

/// The words of `pcm` (16 kHz 16-bit mono), or the line for the owner.
async fn transcribe(setup: &BatchSetup, keys: &Keys, pcm: &[u8]) -> Result<String, String> {
    transcribe_within(setup, keys, pcm, DICTATION_BATCH_WAIT).await
}

async fn transcribe_within(setup: &BatchSetup, keys: &Keys, pcm: &[u8], wait: Duration) -> Result<String, String> {
    // A refusal can change the key, but it cannot restart the wait after Done.
    let deadline = Instant::now() + wait;
    let boundary = format!("bastion-{}", bastion_protocol::ids::new_id());
    let body = multipart(&boundary, &setup.model, &wav(pcm));
    let kind = format!("multipart/form-data; boundary={boundary}");
    let waits = HttpWaits {
        connect: VOICE_AZURE_WAIT,
        answer: wait,
    };
    let provider = setup.provider;
    let original = setup.auth.1.strip_prefix("Bearer ").unwrap_or(&setup.auth.1);
    let mut body = Some(body);
    let kind = kind.as_str();
    let transcription = keys.attempt(original, |key| {
        let payload = if keys.is_single() { body.take() } else { body.clone() };
        async move {
            let auth = format!("Bearer {key}");
            let headers = [(setup.auth.0.as_str(), auth.as_str()), ("content-type", kind)];
            let answer = requests::request("POST", &setup.url, &headers, payload, 1_000_000, waits, setup.loopback)
                .await
                .map_err(|error| {
                    tracing::warn!(provider, %error, "the speech to text of a dictation could not be reached");
                    (None, format!("{provider} could not be reached."))
                })?;
            words(provider, answer.status, &answer.body).map_err(|why| (Some(answer.status), why))
        }
    });
    tokio::time::timeout_at(deadline, transcription).await.map_err(|_| {
        tracing::warn!(provider, ?wait, "the transcription of a dictation timed out");
        format!("{provider} took too long to transcribe.")
    })?
}

/// The words of an answer of `/audio/transcriptions`, or the line for the owner.
fn words(provider: &str, status: u16, body: &[u8]) -> Result<String, String> {
    match status {
        200 => {}
        401 | 403 => return Err(format!("{provider} refused its key.")),
        402 => return Err(format!("{provider} has no credits left.")),
        status => {
            tracing::warn!(provider, status, "the speech to text of a dictation refused it");
            return Err(format!("{provider} answered HTTP {status}."));
        }
    }
    let answer: Value = serde_json::from_slice(body).map_err(|_| format!("{provider} gave an answer that is not JSON."))?;
    let text = answer
        .get("text")
        .and_then(Value::as_str)
        .ok_or_else(|| format!("{provider} gave no text."))?;
    // Whisper puts two spaces between its phrases.
    Ok(text.split(' ').filter(|word| !word.is_empty()).collect::<Vec<_>>().join(" "))
}

/// The body of `/audio/transcriptions`: the model, JSON, and the file.
fn multipart(boundary: &str, model: &str, wav: &[u8]) -> Vec<u8> {
    let mut body = Vec::with_capacity(wav.len() + 512);
    for (name, value) in [("model", model), ("response_format", "json")] {
        body.extend_from_slice(format!("--{boundary}\r\nContent-Disposition: form-data; name=\"{name}\"\r\n\r\n{value}\r\n").as_bytes());
    }
    body.extend_from_slice(
        format!(
            "--{boundary}\r\nContent-Disposition: form-data; name=\"file\"; filename=\"dictation.wav\"\r\nContent-Type: audio/wav\r\n\r\n"
        )
        .as_bytes(),
    );
    body.extend_from_slice(wav);
    body.extend_from_slice(format!("\r\n--{boundary}--\r\n").as_bytes());
    body
}

/// A WAV file of 16 kHz 16-bit mono PCM.
fn wav(pcm: &[u8]) -> Vec<u8> {
    // At most `DICTATION_MAX_BYTES`, so the lengths fit in 32 bits.
    let length = u32::try_from(pcm.len()).unwrap_or(u32::MAX - 36);
    let mut file = Vec::with_capacity(44 + pcm.len());
    file.extend_from_slice(b"RIFF");
    file.extend_from_slice(&(36 + length).to_le_bytes());
    file.extend_from_slice(b"WAVEfmt ");
    file.extend_from_slice(&16u32.to_le_bytes());
    file.extend_from_slice(&1u16.to_le_bytes());
    file.extend_from_slice(&1u16.to_le_bytes());
    file.extend_from_slice(&16_000u32.to_le_bytes());
    file.extend_from_slice(&32_000u32.to_le_bytes());
    file.extend_from_slice(&2u16.to_le_bytes());
    file.extend_from_slice(&16u16.to_le_bytes());
    file.extend_from_slice(b"data");
    file.extend_from_slice(&length.to_le_bytes());
    file.extend_from_slice(pcm);
    file
}

#[cfg(test)]
#[tokio::test]
async fn e3899_batch_refusal_and_backup_body_share_one_deadline() -> Result<(), Box<dyn std::error::Error>> {
    use crate::voice_providers::requests::e3508::pair;
    use bastion_protocol::ids::new_id;
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    use tokio::net::TcpListener;

    let listener = TcpListener::bind("127.0.0.1:0").await?;
    let first = new_id();
    let keys = pair(&first, &new_id());
    let setup = BatchSetup {
        url: format!("http://{}", listener.local_addr()?),
        auth: ("authorization".into(), format!("Bearer {first}")),
        model: "test".into(),
        provider: "OpenRouter",
        loopback: true,
    };
    let wait = VOICE_AZURE_WAIT / 10;
    let mut backup_started = false;
    let server = async {
        for refusal in [true, false] {
            let (mut client, _) = listener.accept().await?;
            let mut request = Vec::new();
            while !request.ends_with(b"--\r\n") {
                if client.read_buf(&mut request).await? == 0 {
                    return Err("incomplete multipart request".into());
                }
            }
            if refusal {
                tokio::time::sleep(wait / 2).await;
                client.write_all(b"HTTP/1.1 429 X\r\nContent-Length: 0\r\n\r\n").await?;
            } else {
                client.write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 16\r\n\r\n{").await?;
                backup_started = true;
                // Each wait fits by itself. A fresh timer would accept the late body.
                tokio::select! {
                    extra = listener.accept() => {
                        extra?;
                        return Err("unexpected third request".into());
                    }
                    () = tokio::time::sleep(wait * 3 / 4) => return Err("the backup restarted the wait".into()),
                }
            }
        }
        Ok(())
    };
    let result = tokio::select! {
        result = transcribe_within(&setup, &keys, &[0, 0], wait) => result,
        error = server => return error,
    };
    assert!(backup_started);
    assert_eq!(result, Err("OpenRouter took too long to transcribe.".to_owned()));
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use base64::Engine as _;
    use bastion_net::azure_speech::{SpeechKey, SpeechSite};
    use bastion_term::registry::TalkLetGo;
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    use tokio::net::{TcpListener, TcpStream};
    use tokio::sync::{mpsc, oneshot};

    #[tokio::test]
    async fn e4358_dictation_reports_exhausted_keys_before_listening() -> Result<(), Box<dyn std::error::Error>> {
        use crate::voice_providers::requests::e3508::{Reply, pair, serve};
        use bastion_protocol::ids::new_id;

        let (first, backup) = (new_id(), new_id());
        let run = async |url: String, keys: Keys| {
            let setup = EarsSetup {
                site: SpeechSite {
                    stt: url.replacen("http:", "ws:", 1),
                    tts: url,
                    loopback: true,
                },
                key: SpeechKey {
                    key: first.clone(),
                    region: String::new(),
                },
                languages: vec!["en-US".into()],
            };
            let (_mic, mic) = mpsc::channel(bastion_core::limits::TALK_AUDIO_QUEUE);
            let (_cancel, let_go) = oneshot::channel();
            let (phone, _events) = talk_channel();
            match live(&setup, &keys, pb::TalkReset::default(), TalkInput { mic, let_go }, &phone).await {
                End::Refused(error) if error.code == ErrorCode::ToolFailed => Some(error.message),
                _ => None,
            }
        };
        let header = "ocp-apim-subscription-key";
        let pool = async |url| run(url, pair(&first, &backup)).await;
        for status in [401, 402, 403, 429] {
            let replies = [
                (first.as_str(), Reply::Complete(401, "private")),
                (backup.as_str(), Reply::Complete(status, "private")),
            ];
            let message = serve(header, &replies, &pool).await?;
            assert!(message.as_deref() == Some(crate::voice_local::INPUT_REFUSED));
        }
        let lost = [(first.as_str(), Reply::Complete(403, "private")), (backup.as_str(), Reply::Lost)];
        assert!(serve(header, &lost, &pool).await?.as_deref() == Some("Azure Speech could not be reached."));
        let single = [(first.as_str(), Reply::Complete(403, "private"))];
        let message = serve(header, &single, async |url| run(url, Keys::default()).await).await?;
        assert!(message.as_deref() == Some("Azure Speech refused its key."));
        Ok(())
    }

    #[tokio::test]
    async fn e3508_batch_dictation_rotates_only_after_a_decisive_refusal() -> Result<(), Box<dyn std::error::Error>> {
        use crate::voice_providers::requests::e3508::{Reply, pair, serve};
        use bastion_protocol::ids::new_id;

        let (first, second) = (new_id(), new_id());
        let keys = pair(&first, &second);
        let original = format!("Bearer {first}");
        let backup = format!("Bearer {second}");
        let run = async |url| {
            let setup = BatchSetup {
                url,
                auth: ("authorization".into(), original.clone()),
                model: "test".into(),
                provider: "OpenRouter",
                loopback: true,
            };
            transcribe(&setup, &keys, &[0, 0]).await
        };
        let replies = [
            (original.as_str(), Reply::Held(402)),
            (backup.as_str(), Reply::Complete(200, r#"{"text":"Received"}"#)),
        ];
        assert_eq!(serve("authorization", &replies, &run).await??, "Received");
        for reply in [Reply::Complete(503, "{}"), Reply::Partial, Reply::Lost] {
            assert!(serve("authorization", &[(&original, reply)], &run).await?.is_err());
        }
        Ok(())
    }

    const PATIENCE: Duration = Duration::from_secs(10);

    /// What the phone got, as short words.
    async fn heard(events: &mut TalkEvents) -> Option<String> {
        let out = tokio::time::timeout(PATIENCE, events.recv()).await.expect("in time")?;
        Some(match out {
            TalkOut::Reset(reset) => format!("reset {}", reset.conversation_id),
            TalkOut::Event(Event::Line(line)) => format!("{} {}: {}", line.seq, line.who, line.text),
            TalkOut::Event(Event::Ended(ended)) => format!("ended {:?} {}", TalkEndReason::try_from(ended.reason), ended.message),
            TalkOut::Event(_) => "another event".to_string(),
            TalkOut::Refused(error) => format!("refused {error}"),
        })
    }

    struct Phone {
        mic: mpsc::Sender<Vec<u8>>,
        let_go: Option<oneshot::Sender<TalkLetGo>>,
        events: TalkEvents,
    }

    fn start(choice: &str, setup: DictationSetup) -> Phone {
        let (mic, heard) = mpsc::channel(64);
        let (let_go, letting_go) = oneshot::channel();
        let (phone, events) = talk_channel();
        let input = TalkInput {
            mic: heard,
            let_go: letting_go,
        };
        tokio::spawn(run("d".into(), choice.into(), setup, input, phone));
        Phone {
            mic,
            let_go: Some(let_go),
            events,
        }
    }

    // ------------------------------------------------ a fake Azure Speech

    /// The fake's side of the socket of the ears.
    struct AzureSide(TcpStream);

    impl AzureSide {
        async fn say(&mut self, path: &str, body: &str) {
            let text = format!("X-RequestId:AB\r\nPath:{path}\r\nContent-Type:application/json\r\n\r\n{body}");
            let mut frame = vec![0x81];
            match text.len() {
                n if n < 126 => frame.push(n as u8),
                n => {
                    frame.push(126);
                    frame.extend_from_slice(&(n as u16).to_be_bytes());
                }
            }
            frame.extend_from_slice(text.as_bytes());
            self.0.write_all(&frame).await.expect("a frame");
        }

        /// The audio of the next binary frame, after its headers; `None`
        /// when the engine closed.
        async fn audio(&mut self) -> Option<Vec<u8>> {
            loop {
                let mut head = [0u8; 2];
                self.0.read_exact(&mut head).await.ok()?;
                let mut len = u64::from(head[1] & 0x7f);
                if len == 126 {
                    let mut bytes = [0u8; 2];
                    self.0.read_exact(&mut bytes).await.ok()?;
                    len = u64::from(u16::from_be_bytes(bytes));
                } else if len == 127 {
                    let mut bytes = [0u8; 8];
                    self.0.read_exact(&mut bytes).await.ok()?;
                    len = u64::from_be_bytes(bytes);
                }
                let mut mask = [0u8; 4];
                self.0.read_exact(&mut mask).await.ok()?;
                let mut payload = vec![0u8; len as usize];
                self.0.read_exact(&mut payload).await.ok()?;
                for (n, byte) in payload.iter_mut().enumerate() {
                    *byte ^= mask[n % 4];
                }
                match head[0] & 0x0f {
                    2 => {
                        let headers = usize::from(u16::from_be_bytes([payload[0], payload[1]]));
                        return Some(payload[2 + headers..].to_vec());
                    }
                    8 => return None,
                    _ => {}
                }
            }
        }
    }

    /// A WebSocket server on the loopback that gives each socket to the test.
    async fn fake_azure() -> (EarsSetup, mpsc::UnboundedReceiver<AzureSide>) {
        let listener = TcpListener::bind("127.0.0.1:0").await.expect("bind");
        let port = listener.local_addr().expect("address").port();
        let (found, sockets) = mpsc::unbounded_channel();
        tokio::spawn(async move {
            while let Ok((mut stream, _)) = listener.accept().await {
                let mut head = Vec::new();
                let mut byte = [0u8; 1];
                while !head.ends_with(b"\r\n\r\n") {
                    if stream.read(&mut byte).await.unwrap_or(0) != 1 {
                        break;
                    }
                    head.push(byte[0]);
                }
                let head = String::from_utf8_lossy(&head).to_string();
                let key = head
                    .lines()
                    .filter_map(|line| line.split_once(':'))
                    .find(|(name, _)| name.trim().eq_ignore_ascii_case("sec-websocket-key"))
                    .map(|(_, value)| value.trim().to_string())
                    .unwrap_or_default();
                let digest = ring::digest::digest(
                    &ring::digest::SHA1_FOR_LEGACY_USE_ONLY,
                    format!("{key}258EAFA5-E914-47DA-95CA-C5AB0DC85B11").as_bytes(),
                );
                let answer = format!(
                    "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: {}\r\n\r\n",
                    base64::engine::general_purpose::STANDARD.encode(digest.as_ref())
                );
                if stream.write_all(answer.as_bytes()).await.is_ok() {
                    let _ = found.send(AzureSide(stream));
                }
            }
        });
        let setup = EarsSetup {
            key: SpeechKey {
                key: "test-key".into(),
                region: "test".into(),
            },
            site: SpeechSite {
                stt: format!("ws://127.0.0.1:{port}"),
                tts: format!("http://127.0.0.1:{port}"),
                loopback: true,
            },
            languages: vec!["en-US".into(), "fr-FR".into()],
        };
        (setup, sockets)
    }

    mod reconnect {
        use super::*;
        use crate::voice_providers::requests::e3508::pair;
        use bastion_protocol::ids::new_id;

        type Check<T> = Result<T, Box<dyn std::error::Error>>;

        struct Session {
            phone: Phone,
            listener: TcpListener,
            azure: String,
            first: String,
            backup: String,
        }

        async fn header(client: &mut TcpStream) -> Check<Vec<u8>> {
            let mut bytes = Vec::new();
            while !bytes.ends_with(b"\r\n\r\n") {
                bytes.push(client.read_u8().await?);
            }
            Ok(bytes)
        }

        impl Session {
            async fn lost_socket() -> Check<Self> {
                let (mut setup, _) = fake_azure().await;
                let azure = setup.site.stt.strip_prefix("ws://").ok_or("not a loopback fixture")?.to_owned();
                let listener = TcpListener::bind("127.0.0.1:0").await?;
                setup.site.stt = format!("ws://{}", listener.local_addr()?);
                let (first, backup) = (new_id(), new_id());
                setup.key.key.clone_from(&first);
                let (mic, audio) = mpsc::channel(bastion_core::limits::TALK_AUDIO_QUEUE);
                let (cancel, let_go) = oneshot::channel();
                let input = TalkInput { mic: audio, let_go };
                let (output, events) = talk_channel();
                let keys = pair(&first, &backup);
                tokio::spawn(run_with_keys(
                    new_id(),
                    "azure".into(),
                    DictationSetup::Live(setup),
                    keys,
                    input,
                    output,
                ));
                let phone = Phone {
                    mic,
                    let_go: Some(cancel),
                    events,
                };
                let mut session = Self {
                    phone,
                    listener,
                    azure,
                    first,
                    backup,
                };
                let mut original = session.accept(&session.first).await?;
                assert_eq!(heard(&mut session.phone.events).await.as_deref(), Some("reset azure"));
                session.phone.mic.send(vec![1, 0]).await?;
                assert_eq!(original.audio().await, Some(vec![1, 0]));
                drop(original);
                Ok(session)
            }

            async fn request(&self, expected: &str) -> Check<(TcpStream, Vec<u8>)> {
                let (mut client, _) = self.listener.accept().await?;
                let request = header(&mut client).await?;
                assert!(std::str::from_utf8(&request)?.lines().any(|line| {
                    line.split_once(':')
                        .is_some_and(|(name, value)| name.eq_ignore_ascii_case("ocp-apim-subscription-key") && value.trim() == expected)
                }));
                Ok((client, request))
            }

            async fn accept(&self, expected: &str) -> Check<AzureSide> {
                let (mut client, request) = self.request(expected).await?;
                // Let the existing fake negotiate the upgrade, then inspect audio on this socket.
                let mut server = TcpStream::connect(&self.azure).await?;
                server.write_all(&request).await?;
                client.write_all(&header(&mut server).await?).await?;
                let mut socket = AzureSide(client);
                assert!(socket.audio().await.is_some_and(|audio| audio.starts_with(b"RIFF")));
                Ok(socket)
            }

            async fn reject(&self, expected: &str, status: u16) -> Check<()> {
                let (mut client, _) = self.request(expected).await?;
                let answer = format!("HTTP/1.1 {status} X\r\nContent-Length: 0\r\n\r\n");
                client.write_all(answer.as_bytes()).await?;
                assert_eq!(client.read(&mut [0]).await?, 0);
                Ok(())
            }

            async fn finished(&mut self) -> Check<()> {
                tokio::select! {
                    _ = self.listener.accept() => return Err("unexpected extra request".into()),
                    event = self.phone.events.recv() => assert!(event.is_none()),
                }
                Ok(())
            }
        }

        #[tokio::test]
        async fn e4067_refused_reconnect_stops_at_the_last_key() -> Check<()> {
            tokio::time::timeout(PATIENCE, async {
                for status in [401, 402, 403, 429] {
                    let mut session = Session::lost_socket().await?;
                    session.reject(&session.first, 401).await?;
                    session.reject(&session.backup, status).await?;
                    let expected = format!("ended Ok(Failed) {}", crate::voice_local::INPUT_REFUSED);
                    assert_eq!(heard(&mut session.phone.events).await, Some(expected));
                    session.finished().await?;
                }
                Ok(())
            })
            .await?
        }

        #[tokio::test]
        async fn e4067_link_loss_can_reconnect_on_a_backup_without_audio_replay() -> Check<()> {
            tokio::time::timeout(PATIENCE, async {
                let mut session = Session::lost_socket().await?;
                drop(session.request(&session.first).await?);
                session.reject(&session.first, 429).await?;
                let mut backup = session.accept(&session.backup).await?;
                session.phone.mic.send(vec![2, 0]).await?;
                assert_eq!(backup.audio().await, Some(vec![2, 0]));
                session.phone.mic.send(Vec::new()).await?;
                assert_eq!(backup.audio().await, Some(Vec::new()));
                backup.say("turn.end", "{}").await;
                assert_eq!(heard(&mut session.phone.events).await.as_deref(), Some("ended Ok(Stopped) "));
                session.finished().await
            })
            .await?
        }

        #[tokio::test]
        async fn e4067_cancel_during_reconnect_and_delay_sends_nothing_more() -> Check<()> {
            tokio::time::timeout(PATIENCE, async {
                for waiting in [false, true] {
                    let mut session = Session::lost_socket().await?;
                    let _pending = if waiting {
                        session.reject(&session.first, 503).await?;
                        None
                    } else {
                        Some(session.request(&session.first).await?)
                    };
                    let stop = session.phone.let_go.take().ok_or("missing cancel")?;
                    stop.send(TalkLetGo::Stopped).map_err(|_| "already ended")?;
                    session.finished().await?;
                }
                Ok(())
            })
            .await?
        }
    }

    #[tokio::test]
    async fn e2804_azure_writes_the_words_as_he_speaks_and_the_last_ones_after_done() {
        let (setup, mut sockets) = fake_azure().await;
        let mut phone = start("azure", DictationSetup::Live(setup));
        let mut azure = tokio::time::timeout(PATIENCE, sockets.recv())
            .await
            .expect("in time")
            .expect("a socket");
        assert_eq!(heard(&mut phone.events).await.as_deref(), Some("reset azure"));
        // The WAV header opens the audio; then the mic, as it came.
        assert_eq!(azure.audio().await.map(|audio| audio.len()), Some(44));
        phone.mic.send(vec![7; 3_200]).await.expect("a piece");
        assert_eq!(azure.audio().await, Some(vec![7; 3_200]));
        azure.say("speech.hypothesis", r#"{"Text":"make the"}"#).await;
        azure
            .say(
                "speech.phrase",
                r#"{"RecognitionStatus":"Success","DisplayText":"Make the button red."}"#,
            )
            .await;
        azure.say("speech.hypothesis", r#"{"Text":"and ship"}"#).await;
        assert_eq!(heard(&mut phone.events).await.as_deref(), Some("1 partial: make the"));
        assert_eq!(heard(&mut phone.events).await.as_deref(), Some("1 owner: Make the button red."));
        assert_eq!(heard(&mut phone.events).await.as_deref(), Some("2 partial: and ship"));
        // Done: the end of the audio goes to Azure, which ends the phrase and the turn.
        phone.mic.send(Vec::new()).await.expect("done");
        assert_eq!(azure.audio().await, Some(Vec::new()));
        azure
            .say("speech.phrase", r#"{"RecognitionStatus":"Success","DisplayText":"And ship it."}"#)
            .await;
        azure.say("turn.end", "{}").await;
        assert_eq!(heard(&mut phone.events).await.as_deref(), Some("2 owner: And ship it."));
        assert_eq!(heard(&mut phone.events).await.as_deref(), Some("ended Ok(Stopped) "));
        assert_eq!(heard(&mut phone.events).await, None);
    }

    #[tokio::test]
    async fn e2804_partial_words_that_azure_never_ended_stay() {
        let (setup, mut sockets) = fake_azure().await;
        let mut phone = start("azure", DictationSetup::Live(setup));
        let mut azure = tokio::time::timeout(PATIENCE, sockets.recv())
            .await
            .expect("in time")
            .expect("a socket");
        assert_eq!(heard(&mut phone.events).await.as_deref(), Some("reset azure"));
        azure.say("speech.hypothesis", r#"{"Text":"almost said"}"#).await;
        assert_eq!(heard(&mut phone.events).await.as_deref(), Some("1 partial: almost said"));
        phone.mic.send(Vec::new()).await.expect("done");
        azure.say("turn.end", "{}").await;
        assert_eq!(heard(&mut phone.events).await.as_deref(), Some("1 owner: almost said"));
        assert_eq!(heard(&mut phone.events).await.as_deref(), Some("ended Ok(Stopped) "));
    }

    #[tokio::test]
    async fn e2804_cancel_drops_everything_and_says_nothing_more() {
        let (setup, mut sockets) = fake_azure().await;
        let mut phone = start("azure", DictationSetup::Live(setup));
        let mut azure = tokio::time::timeout(PATIENCE, sockets.recv())
            .await
            .expect("in time")
            .expect("a socket");
        assert_eq!(heard(&mut phone.events).await.as_deref(), Some("reset azure"));
        let _ = phone.let_go.take().map(|let_go| let_go.send(TalkLetGo::Stopped));
        assert_eq!(heard(&mut phone.events).await, None);
        // The ears close.
        while azure.audio().await.is_some() {}
    }

    #[tokio::test]
    async fn e2804_azure_that_cannot_be_reached_refuses_the_stream() {
        let listener = TcpListener::bind("127.0.0.1:0").await.expect("bind");
        let port = listener.local_addr().expect("address").port();
        drop(listener);
        let setup = EarsSetup {
            key: SpeechKey {
                key: "test-key".into(),
                region: "test".into(),
            },
            site: SpeechSite {
                stt: format!("ws://127.0.0.1:{port}"),
                tts: String::new(),
                loopback: true,
            },
            languages: vec!["en-US".into()],
        };
        let mut phone = start("azure", DictationSetup::Live(setup));
        let said = heard(&mut phone.events).await.expect("an answer");
        assert!(
            said.starts_with("refused") && said.contains("Azure Speech could not be reached."),
            "{said}"
        );
    }

    // ------------------------------------------------- a fake OpenRouter

    /// An HTTP server on the loopback: each request goes to the test, which
    /// answers `status` and `body`.
    async fn fake_openrouter(status: u16, body: &'static str) -> (BatchSetup, mpsc::UnboundedReceiver<(String, Vec<u8>)>) {
        let listener = TcpListener::bind("127.0.0.1:0").await.expect("bind");
        let port = listener.local_addr().expect("address").port();
        let (found, requests) = mpsc::unbounded_channel();
        tokio::spawn(async move {
            while let Ok((mut stream, _)) = listener.accept().await {
                let mut head = Vec::new();
                let mut byte = [0u8; 1];
                while !head.ends_with(b"\r\n\r\n") {
                    if stream.read(&mut byte).await.unwrap_or(0) != 1 {
                        break;
                    }
                    head.push(byte[0]);
                }
                let head = String::from_utf8_lossy(&head).to_string();
                let length = head
                    .lines()
                    .find_map(|line| {
                        line.to_lowercase()
                            .strip_prefix("content-length:")
                            .map(|value| value.trim().to_string())
                    })
                    .and_then(|value| value.parse::<usize>().ok())
                    .unwrap_or(0);
                let mut sent = vec![0u8; length];
                if stream.read_exact(&mut sent).await.is_err() {
                    continue;
                }
                let _ = found.send((head, sent));
                let answer = format!(
                    "HTTP/1.1 {status} X\r\ncontent-type: application/json\r\ncontent-length: {}\r\nconnection: close\r\n\r\n{body}",
                    body.len()
                );
                let _ = stream.write_all(answer.as_bytes()).await;
            }
        });
        let setup = BatchSetup {
            url: format!("http://127.0.0.1:{port}/api/v1/audio/transcriptions"),
            auth: ("authorization".into(), "Bearer test-openrouter".into()),
            model: "microsoft/mai-transcribe-2".into(),
            provider: "OpenRouter",
            loopback: true,
        };
        (setup, requests)
    }

    #[tokio::test]
    async fn e2804_openrouter_writes_the_words_when_he_is_done() {
        let (setup, mut requests) = fake_openrouter(200, r#"{"text":" Hello Bastion. ","usage":{"seconds":4}}"#).await;
        let mut phone = start("openrouter:microsoft/mai-transcribe-2", DictationSetup::Batch(setup));
        assert_eq!(
            heard(&mut phone.events).await.as_deref(),
            Some("reset openrouter:microsoft/mai-transcribe-2")
        );
        phone.mic.send(vec![1; 3_200]).await.expect("a piece");
        phone.mic.send(vec![2; 3_200]).await.expect("a piece");
        phone.mic.send(Vec::new()).await.expect("done");
        let (head, body) = tokio::time::timeout(PATIENCE, requests.recv())
            .await
            .expect("in time")
            .expect("a request");
        assert!(head.starts_with("POST /api/v1/audio/transcriptions HTTP/1.1"), "{head}");
        assert!(head.to_lowercase().contains("authorization: bearer test-openrouter"));
        assert!(head.to_lowercase().contains("content-type: multipart/form-data; boundary=bastion-"));
        let text = String::from_utf8_lossy(&body);
        assert!(text.contains("name=\"model\"\r\n\r\nmicrosoft/mai-transcribe-2\r\n"));
        // The WAV holds both pieces, in order.
        let at = body.windows(4).position(|window| window == b"RIFF").expect("a WAV");
        assert_eq!(
            &body[at + 44..at + 44 + 6_400],
            [vec![1u8; 3_200], vec![2u8; 3_200]].concat().as_slice()
        );
        assert_eq!(heard(&mut phone.events).await.as_deref(), Some("1 owner: Hello Bastion."));
        assert_eq!(heard(&mut phone.events).await.as_deref(), Some("ended Ok(Stopped) "));
    }

    #[tokio::test]
    async fn e2804_openrouter_with_no_credits_ends_with_its_line() {
        let (setup, _requests) = fake_openrouter(402, r#"{"error":{"message":"Insufficient credits"}}"#).await;
        let mut phone = start("openrouter:microsoft/mai-transcribe-2", DictationSetup::Batch(setup));
        assert!(heard(&mut phone.events).await.expect("a reset").starts_with("reset"));
        phone.mic.send(vec![1; 3_200]).await.expect("a piece");
        phone.mic.send(Vec::new()).await.expect("done");
        assert_eq!(
            heard(&mut phone.events).await.as_deref(),
            Some("ended Ok(Failed) OpenRouter has no credits left.")
        );
    }

    /// The words of `pcm` with `setup`, sent at the speed of speech, then
    /// done; and how long after done the last words came.
    async fn live_words(choice: &str, setup: DictationSetup, pcm: &[u8]) -> (Vec<String>, Duration) {
        let mut phone = start(choice, setup);
        let mut said = Vec::new();
        let first = heard(&mut phone.events).await.expect("an answer");
        assert!(first.starts_with("reset"), "{first}");
        let sender = phone.mic.clone();
        let pieces: Vec<Vec<u8>> = pcm.chunks(3_200).map(<[u8]>::to_vec).collect();
        let (done, done_at) = oneshot::channel();
        tokio::spawn(async move {
            for piece in pieces {
                if sender.send(piece).await.is_err() {
                    return;
                }
                tokio::time::sleep(Duration::from_millis(100)).await;
            }
            let _ = sender.send(Vec::new()).await;
            let _ = done.send(Instant::now());
        });
        let mut last_words = Instant::now();
        let wait = Duration::from_millis(pcm.len() as u64 / 32) + Duration::from_secs(70);
        while let Some(out) = tokio::time::timeout(wait, phone.events.recv()).await.expect("in time") {
            match out {
                TalkOut::Event(Event::Line(line)) => {
                    last_words = Instant::now();
                    said.push(format!("{} {}: {}", line.seq, line.who, line.text));
                }
                TalkOut::Event(Event::Ended(ended)) => {
                    said.push(format!("ended {:?} {}", TalkEndReason::try_from(ended.reason), ended.message));
                    break;
                }
                _ => {}
            }
        }
        let done_at = done_at.await.expect("done was sent");
        (said, last_words.saturating_duration_since(done_at))
    }

    /// Live, by hand (CONTRACTS-28.md 6): `BASTION_TEST_DICTATION_WAV`, a
    /// WAV of 16 kHz 16-bit mono speech, with `BASTION_TEST_AZURE_KEY` and
    /// `BASTION_TEST_AZURE_REGION` for Azure Speech, and
    /// `BASTION_TEST_OPENROUTER_KEY` for each model of OpenRouter.
    #[tokio::test]
    #[ignore = "needs keys and a recording"]
    async fn e2805_live_dictation() {
        let Ok(path) = std::env::var("BASTION_TEST_DICTATION_WAV") else {
            return;
        };
        let file = std::fs::read(path).expect("the recording");
        let at = file.windows(4).position(|window| window == b"data").expect("a data chunk") + 8;
        let pcm = &file[at..];
        if let (Ok(key), Ok(region)) = (std::env::var("BASTION_TEST_AZURE_KEY"), std::env::var("BASTION_TEST_AZURE_REGION")) {
            let setup = EarsSetup {
                site: SpeechSite::azure(&region),
                key: SpeechKey { key, region },
                languages: vec!["en-US".into(), "fr-FR".into()],
            };
            let (said, after) = live_words("azure", DictationSetup::Live(setup), pcm).await;
            println!("azure, {after:?} after done:\n  {}", said.join("\n  "));
            assert!(said.last().is_some_and(|last| last.starts_with("ended Ok(Stopped)")), "{said:?}");
            assert!(said.iter().any(|line| line.contains(" owner: ")), "{said:?}");
        }
        if let Ok(key) = std::env::var("BASTION_TEST_OPENROUTER_KEY") {
            let only = std::env::var("BASTION_TEST_DICTATION_MODEL").ok();
            for (model, _, _) in crate::voice_providers::OPENROUTER_DICTATION {
                if only.as_deref().is_some_and(|only| only != model) {
                    continue;
                }
                let setup = BatchSetup {
                    url: "https://openrouter.ai/api/v1/audio/transcriptions".into(),
                    auth: ("authorization".into(), format!("Bearer {key}")),
                    model: model.to_string(),
                    provider: "OpenRouter",
                    loopback: false,
                };
                let (said, after) = live_words(model, DictationSetup::Batch(setup), pcm).await;
                println!("{model}, {after:?} after done:\n  {}", said.join("\n  "));
                assert!(
                    said.last().is_some_and(|last| last.starts_with("ended Ok(Stopped)")),
                    "{model}: {said:?}"
                );
                assert_eq!(said.len(), 2, "{model}: {said:?}");
            }
        }
    }

    #[tokio::test]
    async fn e2804_done_with_no_audio_asks_nothing() {
        let (setup, mut requests) = fake_openrouter(200, r#"{"text":"never"}"#).await;
        let mut phone = start("openrouter:microsoft/mai-transcribe-2", DictationSetup::Batch(setup));
        assert!(heard(&mut phone.events).await.expect("a reset").starts_with("reset"));
        phone.mic.send(Vec::new()).await.expect("done");
        assert_eq!(heard(&mut phone.events).await.as_deref(), Some("ended Ok(Stopped) "));
        assert!(requests.try_recv().is_err());
    }

    #[test]
    fn e2803_the_body_holds_the_model_json_and_a_wav_of_the_audio() {
        let pcm = vec![1u8, 2, 3, 4];
        let file = wav(&pcm);
        assert_eq!(file.len(), 48);
        assert_eq!(&file[..4], b"RIFF");
        assert_eq!(u32::from_le_bytes([file[4], file[5], file[6], file[7]]), 40);
        assert_eq!(u32::from_le_bytes([file[24], file[25], file[26], file[27]]), 16_000);
        assert_eq!(u32::from_le_bytes([file[40], file[41], file[42], file[43]]), 4);
        assert_eq!(&file[44..], &pcm[..]);
        let body = multipart("XYZ", "microsoft/mai-transcribe-2", &file);
        let text = String::from_utf8_lossy(&body);
        assert!(text.starts_with("--XYZ\r\nContent-Disposition: form-data; name=\"model\"\r\n\r\nmicrosoft/mai-transcribe-2\r\n"));
        assert!(text.contains("name=\"response_format\"\r\n\r\njson\r\n"));
        assert!(text.contains("filename=\"dictation.wav\"\r\nContent-Type: audio/wav\r\n\r\nRIFF"));
        assert!(text.ends_with("\r\n--XYZ--\r\n"));
    }

    #[test]
    fn e2803_an_answer_gives_its_words_or_a_line_for_the_owner() {
        assert_eq!(
            words("OpenRouter", 200, br#"{"text":" Hello Bastion. ","usage":{"seconds":4}}"#),
            Ok("Hello Bastion.".into())
        );
        assert_eq!(words("OpenRouter", 200, br#"{"text":""}"#), Ok(String::new()));
        assert_eq!(
            words("OpenRouter", 200, br#"{"text":" One.  two.\nThree"}"#),
            Ok("One. two.\nThree".into())
        );
        assert_eq!(words("OpenRouter", 401, b"{}"), Err("OpenRouter refused its key.".into()));
        assert_eq!(words("OpenRouter", 402, b"{}"), Err("OpenRouter has no credits left.".into()));
        assert_eq!(words("OpenRouter", 503, b"busy"), Err("OpenRouter answered HTTP 503.".into()));
        assert_eq!(
            words("OpenRouter", 200, b"<html>"),
            Err("OpenRouter gave an answer that is not JSON.".into())
        );
        assert_eq!(words("OpenRouter", 200, b"{}"), Err("OpenRouter gave no text.".into()));
    }
}
