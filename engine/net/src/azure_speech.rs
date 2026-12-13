//! Part 23 (CONTRACTS-23.md section 3). Azure Speech, the ears and the voice
//! of Bastion's own voice agent: speech to text over one WebSocket for a
//! part of a talk, and text to speech in one HTTPS request for each sentence.
//!
//! The socket speaks the protocol of Microsoft's Speech SDK, as its
//! JavaScript client (1.53) sent it on 27 Nov 2026: text messages of headers
//! then a JSON body (`speech.config`, `speech.context`), and the audio as
//! binary messages of a 2-byte header length, the headers, then the bytes.
//! The first audio message is a WAV header with no length. Azure answers
//! `speech.hypothesis` while he speaks and `speech.phrase` once a phrase
//! ends, after `segmentationSilenceTimeoutMs` of silence.
//!
//! Nothing here logs or puts in an error a frame, a key or what was said.
//! Writes go through a task of their own, so the reader never waits for one.

use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use bastion_core::limits::TALK_AUDIO_QUEUE;
use bytes::Bytes;
use futures_util::stream::SplitStream;
use futures_util::{SinkExt, StreamExt};
use serde_json::{Value, json};
use tokio::sync::{mpsc, oneshot};
use tokio::task::JoinHandle;
use tokio_tungstenite::WebSocketStream;
use tokio_tungstenite::tungstenite::client::IntoClientRequest;
use tokio_tungstenite::tungstenite::http::HeaderValue;
use tokio_tungstenite::tungstenite::{Error as WsError, Message};

use crate::mcp_http::{self, HttpWaits, Io, StreamedAnswer};

/// The key of an Azure Speech (or AI services) resource, and its region.
/// The key never shows in a `Debug`, a log or an error.
#[derive(Clone)]
pub struct SpeechKey {
    pub key: String,
    pub region: String,
}

impl std::fmt::Debug for SpeechKey {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "SpeechKey {{ region: {:?} }}", self.region)
    }
}

/// Where Azure is: its endpoints for a region, or a server on this Mac in a
/// test (`loopback`).
#[derive(Debug, Clone)]
pub struct SpeechSite {
    /// `wss://<region>.stt.speech.microsoft.com`.
    pub stt: String,
    /// `https://<region>.tts.speech.microsoft.com`.
    pub tts: String,
    pub loopback: bool,
}

impl SpeechSite {
    pub fn azure(region: &str) -> SpeechSite {
        SpeechSite {
            stt: format!("wss://{region}.stt.speech.microsoft.com"),
            tts: format!("https://{region}.tts.speech.microsoft.com"),
            loopback: false,
        }
    }
}

/// The ears could not open, or the voice could not speak. `cause` is for the
/// log: no key, no text of the talk.
#[derive(Debug, thiserror::Error)]
#[error("Azure Speech: {cause}")]
pub struct SpeechError {
    pub cause: String,
    /// The HTTP status, when Azure answered one: 401 is a wrong key.
    pub status: Option<u16>,
}

impl SpeechError {
    fn new(cause: impl Into<String>) -> SpeechError {
        SpeechError {
            cause: cause.into(),
            status: None,
        }
    }
}

/// What the ears heard.
#[derive(Debug, PartialEq)]
pub enum Heard {
    /// He is speaking: the words so far of the phrase.
    Hypothesis(String),
    /// A phrase ended: its words, and where it ended, in milliseconds from
    /// the start of the audio of this socket.
    Phrase { text: String, end_ms: u64 },
    /// The socket ended. Why, for the log.
    Lost(String),
}

/// One message of Azure that is used: a thing heard, or the end of the
/// turn (`turn.end`), which a talk never waits for.
enum Said {
    Heard(Heard),
    TurnEnd,
}

/// One open socket of speech to text.
pub struct Ears {
    incoming: SplitStream<WebSocketStream<Io>>,
    outgoing: mpsc::UnboundedSender<Message>,
    queued: Arc<AtomicUsize>,
    /// Ends when the queue closes, with the last `Ears`.
    _writer: JoinHandle<()>,
    write_failed: Option<oneshot::Receiver<String>>,
    request_id: String,
}

/// Opens the ears for `languages` (such as `en-US` and `fr-FR`): with more
/// than one, Azure finds which one he speaks, phrase by phrase. A phrase ends
/// after `silence_ms` of silence. Within `wait`.
pub async fn listen(
    site: &SpeechSite,
    key: &SpeechKey,
    languages: &[String],
    silence_ms: u32,
    wait: Duration,
) -> Result<Ears, SpeechError> {
    let first = languages.first().map_or("en-US", String::as_str);
    let detect = if languages.len() > 1 { "&lidEnabled=true" } else { "" };
    let url = format!(
        "{}/stt/speech/universal/v2?language={}&format=simple{detect}&segmentationSilenceTimeoutMs={silence_ms}",
        site.stt,
        percent(first)
    );
    let as_http = match (url.strip_prefix("wss://"), url.strip_prefix("ws://")) {
        (Some(rest), _) => format!("https://{rest}"),
        (None, Some(rest)) => format!("http://{rest}"),
        (None, None) => return Err(SpeechError::new("the address of the ears is not a WebSocket address")),
    };
    let io = mcp_http::open_stream(&as_http, site.loopback, wait)
        .await
        .map_err(|error| SpeechError::new(format!("{error:?}")))?;
    let mut request = url
        .as_str()
        .into_client_request()
        .map_err(|error| SpeechError::new(format!("the request of the ears: {error}")))?;
    let value = HeaderValue::from_str(&key.key).map_err(|_| SpeechError::new("the key has a character that cannot be in a header"))?;
    request.headers_mut().insert("Ocp-Apim-Subscription-Key", value);
    let (socket, _) = match tokio::time::timeout(wait, tokio_tungstenite::client_async(request, io)).await {
        Err(_) => return Err(SpeechError::new("the WebSocket handshake took too long")),
        Ok(Err(WsError::Http(response))) => {
            return Err(SpeechError {
                cause: format!("the ears answered HTTP {}", response.status().as_u16()),
                status: Some(response.status().as_u16()),
            });
        }
        Ok(Err(error)) => return Err(SpeechError::new(ws_cause(&error))),
        Ok(Ok(opened)) => opened,
    };
    let (sink, incoming) = socket.split();
    let (outgoing, queue) = mpsc::unbounded_channel();
    let queued = Arc::new(AtomicUsize::new(0));
    let (failed, write_failed) = oneshot::channel();
    let writer = tokio::spawn(write(sink, queue, queued.clone(), failed));
    let request_id = hex::encode(rand::random::<[u8; 16]>()).to_uppercase();
    let ears = Ears {
        incoming,
        outgoing,
        queued,
        _writer: writer,
        write_failed: Some(write_failed),
        request_id,
    };
    ears.send_text("speech.config", &config_body());
    ears.send_text("speech.context", &context_body(languages, silence_ms));
    // The WAV header with no length opens the audio.
    ears.send_binary(&audio_headers(&ears.request_id, true), &wav_header());
    Ok(ears)
}

impl Ears {
    /// Queues a piece of 16 kHz 16-bit mono PCM. False: `TALK_AUDIO_QUEUE`
    /// pieces wait already, and this one is dropped.
    pub fn audio(&self, pcm: &[u8]) -> bool {
        if self.queued.load(Ordering::Acquire) >= TALK_AUDIO_QUEUE {
            return false;
        }
        self.send_binary(&audio_headers(&self.request_id, false), pcm);
        true
    }

    /// What the ears heard next. Messages it does not use are passed over.
    /// Cancel-safe.
    pub async fn next(&mut self) -> Heard {
        loop {
            if let Said::Heard(heard) = self.said().await {
                return heard;
            }
        }
    }

    /// Part 28: as `next`, or `None` at `turn.end`: after `finish`, Azure
    /// sent every phrase of the audio. Cancel-safe.
    pub async fn next_or_end(&mut self) -> Option<Heard> {
        match self.said().await {
            Said::Heard(heard) => Some(heard),
            Said::TurnEnd => None,
        }
    }

    async fn said(&mut self) -> Said {
        loop {
            let (incoming, write_failed) = (&mut self.incoming, &mut self.write_failed);
            let frame = tokio::select! {
                frame = incoming.next() => frame,
                failed = async {
                    match write_failed.as_mut() {
                        Some(failed) => failed.await,
                        None => std::future::pending().await,
                    }
                } => match failed {
                    Ok(cause) => return Said::Heard(Heard::Lost(format!("a write failed: {cause}"))),
                    Err(_) => {
                        self.write_failed = None;
                        continue;
                    }
                },
            };
            let text = match frame {
                None => return Said::Heard(Heard::Lost("the socket ended with no close".to_string())),
                Some(Err(error)) => return Said::Heard(Heard::Lost(ws_cause(&error))),
                Some(Ok(Message::Text(text))) => text.to_string(),
                Some(Ok(Message::Close(close))) => {
                    let why = close
                        .map(|close| format!("{} {}", u16::from(close.code), close.reason))
                        .unwrap_or_default();
                    return Said::Heard(Heard::Lost(format!("Azure closed the ears: {why}")));
                }
                Some(Ok(_)) => continue,
            };
            if let Some(said) = parse_said(&text) {
                return said;
            }
        }
    }

    /// Part 28 (CONTRACTS-28.md 3.1): the end of the audio, an audio
    /// message with no body, as the Speech SDK sends it. Azure then ends the
    /// phrase that runs and answers `turn.end` (`next_or_end` gives `None`).
    pub fn finish(&self) {
        self.send_binary(&audio_headers(&self.request_id, false), &[]);
    }

    /// Ends the socket: the writer sends a close, then ends by itself.
    pub fn close(self) {
        let _ = self.outgoing.send(Message::Close(None));
    }

    fn send_text(&self, path: &str, body: &str) {
        let message = format!(
            "Path: {path}\r\nX-RequestId: {}\r\nX-Timestamp: {}\r\nContent-Type: application/json\r\n\r\n{body}",
            self.request_id,
            timestamp()
        );
        let _ = self.outgoing.send(Message::Text(message.into()));
    }

    fn send_binary(&self, headers: &str, payload: &[u8]) {
        let mut frame = Vec::with_capacity(2 + headers.len() + payload.len());
        // A header is a few hundred bytes: it fits in 16 bits.
        frame.extend_from_slice(&(headers.len() as u16).to_be_bytes());
        frame.extend_from_slice(headers.as_bytes());
        frame.extend_from_slice(payload);
        self.queued.fetch_add(1, Ordering::AcqRel);
        if self.outgoing.send(Message::Binary(frame.into())).is_err() {
            self.queued.fetch_sub(1, Ordering::AcqRel);
        }
    }
}

async fn write<S>(mut sink: S, mut queue: mpsc::UnboundedReceiver<Message>, queued: Arc<AtomicUsize>, failed: oneshot::Sender<String>)
where
    S: futures_util::Sink<Message, Error = WsError> + Unpin,
{
    while let Some(message) = queue.recv().await {
        let binary = matches!(message, Message::Binary(_));
        let close = matches!(message, Message::Close(_));
        let sent = sink.send(message).await;
        if binary {
            queued.fetch_sub(1, Ordering::AcqRel);
        }
        if let Err(error) = sent {
            let _ = failed.send(ws_cause(&error));
            return;
        }
        if close {
            return;
        }
    }
}

/// One message of Azure, with `turn.end`, or `None` for one that is not used.
fn parse_said(message: &str) -> Option<Said> {
    let head = message.split_once("\r\n\r\n").map_or(message, |(head, _)| head);
    let end = head.lines().any(|line| {
        line.split_once(':')
            .is_some_and(|(name, value)| name.trim().eq_ignore_ascii_case("path") && value.trim().eq_ignore_ascii_case("turn.end"))
    });
    if end {
        return Some(Said::TurnEnd);
    }
    parse(message).map(Said::Heard)
}

/// One message of Azure, or `None` for one that is not used.
fn parse(message: &str) -> Option<Heard> {
    let (head, body) = message.split_once("\r\n\r\n").unwrap_or((message, ""));
    let path = head.lines().find_map(|line| {
        let (name, value) = line.split_once(':')?;
        name.trim().eq_ignore_ascii_case("path").then(|| value.trim().to_ascii_lowercase())
    })?;
    let body: Value = serde_json::from_str(body).ok()?;
    match path.as_str() {
        "speech.hypothesis" => {
            let text = body.get("Text")?.as_str()?.trim();
            (!text.is_empty()).then(|| Heard::Hypothesis(text.to_string()))
        }
        "speech.phrase" => {
            if body.get("RecognitionStatus").and_then(Value::as_str) != Some("Success") {
                return None;
            }
            let text = body.get("DisplayText")?.as_str()?.trim();
            if text.is_empty() {
                return None;
            }
            // Offsets are in ticks of 100 ns.
            let ticks = body.get("Offset").and_then(Value::as_u64).unwrap_or(0) + body.get("Duration").and_then(Value::as_u64).unwrap_or(0);
            Some(Heard::Phrase {
                text: text.to_string(),
                end_ms: ticks / 10_000,
            })
        }
        _ => None,
    }
}

fn config_body() -> String {
    json!({
        "context": {
            "system": {"name": "Bastion", "version": env!("CARGO_PKG_VERSION"), "build": "Rust", "lang": "Rust"},
            "os": {"platform": std::env::consts::OS, "name": std::env::consts::OS, "version": ""},
            "audio": {"source": {
                "bitspersample": 16, "channelcount": 1, "connectivity": "Unknown",
                "manufacturer": "Bastion", "model": "Phone", "samplerate": 16000, "type": "Stream"
            }}
        },
        "recognition": "conversation"
    })
    .to_string()
}

/// The context of the ears, as the Speech SDK sends it: with more than one
/// language, the `languageId` of its continuous detection.
fn context_body(languages: &[String], silence_ms: u32) -> String {
    let mut context = json!({
        "phraseDetection": {
            "mode": "Conversation",
            "conversation": {"segmentation": {"mode": "Custom", "segmentationSilenceTimeoutMs": silence_ms}},
            "enrichment": {}
        },
        "phraseOutput": {}
    });
    match languages {
        [one] => context["phraseDetection"]["language"] = json!(one),
        _ => {
            context["languageId"] = json!({
                "languages": languages,
                "mode": "DetectContinuous",
                "onSuccess": {"action": "Recognize"},
                "onUnknown": {"action": "None"},
                "priority": "PrioritizeLatency",
            });
        }
    }
    context.to_string()
}

fn audio_headers(request_id: &str, first: bool) -> String {
    let kind = if first { "Content-Type: audio/x-wav\r\n" } else { "" };
    format!("Path: audio\r\nX-RequestId: {request_id}\r\nX-Timestamp: {}\r\n{kind}", timestamp())
}

/// A WAV header of 16 kHz 16-bit mono PCM, its lengths left at 0: a stream.
fn wav_header() -> Vec<u8> {
    let mut header = Vec::with_capacity(44);
    header.extend_from_slice(b"RIFF");
    header.extend_from_slice(&0u32.to_le_bytes());
    header.extend_from_slice(b"WAVEfmt ");
    header.extend_from_slice(&16u32.to_le_bytes());
    header.extend_from_slice(&1u16.to_le_bytes());
    header.extend_from_slice(&1u16.to_le_bytes());
    header.extend_from_slice(&16_000u32.to_le_bytes());
    header.extend_from_slice(&32_000u32.to_le_bytes());
    header.extend_from_slice(&2u16.to_le_bytes());
    header.extend_from_slice(&16u16.to_le_bytes());
    header.extend_from_slice(b"data");
    header.extend_from_slice(&0u32.to_le_bytes());
    header
}

/// Now, as `2026-11-27T23:24:01.137Z`.
fn timestamp() -> String {
    let since = SystemTime::now().duration_since(UNIX_EPOCH).unwrap_or_default();
    let (seconds, millis) = (since.as_secs() as i64, since.subsec_millis());
    let (days, rest) = (seconds.div_euclid(86_400), seconds.rem_euclid(86_400));
    let (year, month, day) = bastion_agent::claude::usage_text::civil_from_days(days);
    format!(
        "{year:04}-{month:02}-{day:02}T{:02}:{:02}:{:02}.{millis:03}Z",
        rest / 3600,
        rest % 3600 / 60,
        rest % 60
    )
}

fn percent(text: &str) -> String {
    percent_encoding::utf8_percent_encode(text, percent_encoding::NON_ALPHANUMERIC).to_string()
}

fn ws_cause(error: &WsError) -> String {
    match error {
        WsError::Io(error) => format!("input or output: {}", error.kind()),
        WsError::Http(response) => format!("HTTP {}", response.status().as_u16()),
        other => other.to_string().chars().take(200).collect(),
    }
}

/// The voice: the PCM of one sentence, 16 kHz 16-bit mono, as it comes.
pub struct Voice {
    answer: StreamedAnswer,
}

impl Voice {
    /// The next piece of sound; `None` at the end of the sentence.
    pub async fn chunk(&mut self) -> Option<Result<Bytes, SpeechError>> {
        Some(self.answer.chunk().await?.map_err(|error| SpeechError::new(format!("{error:?}"))))
    }
}

/// Starts to say `text` with the voice `voice` (such as
/// `en-US-Iris:MAI-Voice-2.1-Flash`), within `wait` for the status.
pub async fn speak(site: &SpeechSite, key: &SpeechKey, voice: &str, text: &str, wait: Duration) -> Result<Voice, SpeechError> {
    let language = voice
        .get(..5)
        .filter(|language| language.as_bytes().get(2) == Some(&b'-'))
        .unwrap_or("en-US");
    let body = format!(
        "<speak version='1.0' xml:lang='{}'><voice name='{}'>{}</voice></speak>",
        xml(language),
        xml(voice),
        xml(text)
    );
    let headers = [
        ("ocp-apim-subscription-key", key.key.as_str()),
        ("content-type", "application/ssml+xml"),
        ("x-microsoft-outputformat", "raw-16khz-16bit-mono-pcm"),
        ("user-agent", "Bastion"),
    ];
    let url = format!("{}/cognitiveservices/v1", site.tts);
    let waits = HttpWaits {
        connect: wait,
        answer: wait,
    };
    let answer = mcp_http::request_streamed("POST", &url, &headers, Some(body.into_bytes()), waits, site.loopback)
        .await
        .map_err(|error| SpeechError::new(format!("{error:?}")))?;
    if answer.status != 200 {
        let status = answer.status;
        // A refusal is final at the headers. Its body can stall or echo request data.
        return Err(SpeechError {
            cause: format!("the voice answered HTTP {status}"),
            status: Some(status),
        });
    }
    Ok(Voice { answer })
}

fn xml(text: &str) -> String {
    text.chars()
        .map(|c| match c {
            '<' => "&lt;".to_string(),
            '>' => "&gt;".to_string(),
            '&' => "&amp;".to_string(),
            '\'' => "&apos;".to_string(),
            '"' => "&quot;".to_string(),
            c => c.to_string(),
        })
        .collect()
}

/// The voices of the resource, for the list of the app: `(name, display
/// name, locale, gender)` of each voice of `locale` (such as `en`) whose
/// name says it is a MAI, HD or multilingual voice.
pub async fn voices(site: &SpeechSite, key: &SpeechKey, wait: Duration) -> Result<Vec<Value>, SpeechError> {
    let url = format!("{}/cognitiveservices/voices/list", site.tts);
    let headers = [("ocp-apim-subscription-key", key.key.as_str())];
    let waits = HttpWaits {
        connect: wait,
        answer: wait,
    };
    let answer = mcp_http::request_streamed("GET", &url, &headers, None, waits, site.loopback)
        .await
        .map_err(|error| SpeechError::new(format!("{error:?}")))?;
    if answer.status != 200 {
        return Err(SpeechError {
            cause: format!("the list of voices answered HTTP {}", answer.status),
            status: Some(answer.status),
        });
    }
    let body = tokio::time::timeout(waits.answer, answer.rest(4_000_000))
        .await
        .map_err(|_| SpeechError::new("the list of voices took too long"))?
        .map_err(|error| SpeechError::new(format!("{error:?}")))?;
    match serde_json::from_slice::<Value>(&body) {
        Ok(Value::Array(list)) => Ok(list),
        _ => Err(SpeechError::new("the list of voices is not a JSON list")),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn e2301_a_phrase_and_a_hypothesis_are_read() {
        let phrase = "X-RequestId:AB\r\nPath:speech.phrase\r\nContent-Type:application/json; charset=utf-8\r\n\r\n{\"RecognitionStatus\":\"Success\",\"DisplayText\":\"So I've been thinking.\",\"Offset\":700000,\"Duration\":19200000}";
        assert_eq!(
            parse(phrase),
            Some(Heard::Phrase {
                text: "So I've been thinking.".into(),
                end_ms: 1990
            })
        );
        let hypothesis = "Path:speech.hypothesis\r\n\r\n{\"Text\":\"so\",\"Offset\":700000,\"Duration\":3300000}";
        assert_eq!(parse(hypothesis), Some(Heard::Hypothesis("so".into())));
        // No words, a failed phrase and other messages are not used.
        assert_eq!(
            parse("Path:speech.phrase\r\n\r\n{\"RecognitionStatus\":\"InitialSilenceTimeout\"}"),
            None
        );
        assert_eq!(parse("Path:speech.hypothesis\r\n\r\n{\"Text\":\" \"}"), None);
        assert_eq!(parse("Path:turn.start\r\n\r\n{}"), None);
        assert_eq!(parse("not a message"), None);
    }

    #[test]
    fn e2802_the_end_of_the_turn_is_read_for_a_dictation_only() {
        let end = "X-RequestId:AB\r\nPath:turn.end\r\nContent-Type:application/json; charset=utf-8\r\n\r\n{}";
        assert!(matches!(parse_said(end), Some(Said::TurnEnd)));
        assert!(matches!(parse_said("path: Turn.End\r\n\r\n"), Some(Said::TurnEnd)));
        // A talk's `next` never sees it, and other messages are as before.
        assert_eq!(parse(end), None);
        let phrase = "Path:speech.phrase\r\n\r\n{\"RecognitionStatus\":\"Success\",\"DisplayText\":\"Done.\"}";
        assert!(matches!(parse_said(phrase), Some(Said::Heard(Heard::Phrase { .. }))));
        assert!(parse_said("Path:turn.start\r\n\r\n{}").is_none());
    }

    #[test]
    fn e2301_the_wav_header_is_16_khz_mono_with_no_length() {
        let header = wav_header();
        assert_eq!(header.len(), 44);
        assert_eq!(&header[..4], b"RIFF");
        assert_eq!(u32::from_le_bytes([header[24], header[25], header[26], header[27]]), 16_000);
        assert_eq!(&header[36..40], b"data");
        assert_eq!(&header[40..], &[0, 0, 0, 0]);
    }

    #[test]
    fn e2301_the_timestamp_is_iso_utc_with_milliseconds() {
        let now = timestamp();
        assert_eq!(now.len(), 24, "{now}");
        assert!(now.ends_with('Z') && now.as_bytes()[10] == b'T', "{now}");
    }

    #[test]
    fn e2301_text_in_ssml_is_escaped_and_the_key_never_shows() {
        assert_eq!(xml("a <b> & 'c'"), "a &lt;b&gt; &amp; &apos;c&apos;");
        let key = SpeechKey {
            key: "secret-key".into(),
            region: "eastus2".into(),
        };
        assert!(!format!("{key:?}").contains("secret"));
    }

    /// The real Azure, with `BASTION_TEST_AZURE_KEY` and
    /// `BASTION_TEST_AZURE_REGION`: says a sentence, then hears it back.
    #[tokio::test]
    #[ignore = "needs an Azure Speech key"]
    async fn e2301_azure_says_a_sentence_and_hears_it_back() {
        let (Ok(key), Ok(region)) = (std::env::var("BASTION_TEST_AZURE_KEY"), std::env::var("BASTION_TEST_AZURE_REGION")) else {
            return;
        };
        let key = SpeechKey { key, region };
        let site = SpeechSite::azure(&key.region);
        let wait = Duration::from_secs(10);
        let mut voice = speak(
            &site,
            &key,
            "en-US-Iris:MAI-Voice-2.1-Flash",
            "The quick brown fox jumps over the lazy dog.",
            wait,
        )
        .await
        .expect("the voice speaks");
        let mut pcm = Vec::new();
        while let Some(piece) = voice.chunk().await {
            pcm.extend_from_slice(&piece.expect("a piece"));
        }
        assert!(pcm.len() > 32_000, "about a second of sound at least: {}", pcm.len());
        let languages = ["en-US".to_string(), "fr-FR".to_string()];
        let mut ears = listen(&site, &key, &languages, 500, wait).await.expect("the ears open");
        // The sentence, then a second of silence, sent at about real time.
        pcm.extend(std::iter::repeat_n(0u8, 32_000));
        for piece in pcm.chunks(3_200) {
            assert!(ears.audio(piece));
            tokio::time::sleep(Duration::from_millis(50)).await;
        }
        let heard = tokio::time::timeout(Duration::from_secs(15), async {
            loop {
                match ears.next().await {
                    Heard::Phrase { text, .. } => return text,
                    Heard::Hypothesis(_) => {}
                    Heard::Lost(cause) => panic!("lost: {cause}"),
                }
            }
        })
        .await
        .expect("a phrase in time");
        assert!(heard.to_lowercase().contains("fox"), "{heard}");
        ears.close();
    }

    /// As above in French, with the ears open for English and French: Azure
    /// finds the language by itself.
    #[tokio::test]
    #[ignore = "needs an Azure Speech key"]
    async fn e2301_azure_hears_french_with_no_language_chosen() {
        let (Ok(key), Ok(region)) = (std::env::var("BASTION_TEST_AZURE_KEY"), std::env::var("BASTION_TEST_AZURE_REGION")) else {
            return;
        };
        let key = SpeechKey { key, region };
        let site = SpeechSite::azure(&key.region);
        let wait = Duration::from_secs(10);
        let said = "Le petit renard brun saute par-dessus le chien paresseux.";
        let mut voice = speak(&site, &key, "fr-FR-Marc:MAI-Voice-2.1-Flash", said, wait)
            .await
            .expect("the voice speaks");
        let mut pcm = Vec::new();
        while let Some(piece) = voice.chunk().await {
            pcm.extend_from_slice(&piece.expect("a piece"));
        }
        let languages = ["en-US".to_string(), "fr-FR".to_string()];
        let mut ears = listen(&site, &key, &languages, 500, wait).await.expect("the ears open");
        pcm.extend(std::iter::repeat_n(0u8, 32_000));
        for piece in pcm.chunks(3_200) {
            assert!(ears.audio(piece));
            tokio::time::sleep(Duration::from_millis(50)).await;
        }
        let heard = tokio::time::timeout(Duration::from_secs(15), async {
            loop {
                match ears.next().await {
                    Heard::Phrase { text, .. } => return text,
                    Heard::Hypothesis(_) => {}
                    Heard::Lost(cause) => panic!("lost: {cause}"),
                }
            }
        })
        .await
        .expect("a phrase in time");
        assert!(heard.to_lowercase().contains("renard"), "{heard}");
        ears.close();
    }
}
