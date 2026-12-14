//! Part 23 (CONTRACTS-23.md 3.4). The voice of Bastion's own agent, from any
//! provider: Azure Speech, Google's voices through OpenRouter, ElevenLabs.
//! Each gives 16 kHz 16-bit mono PCM as it comes, what the phone plays.
//!
//! Nothing here logs a key or the text that is said.

use std::time::Duration;

use crate::voice_providers::requests::Keys;
use bastion_core::limits::VOICE_AZURE_WAIT;
use bastion_net::azure_speech::{self, SpeechKey, SpeechSite};
use bastion_net::mcp_http::{HttpWaits, StreamedAnswer};
use prost::bytes::Bytes;
use serde_json::json;
use tokio::sync::mpsc;

/// OpenRouter's API.
pub(crate) const OPENROUTER: &str = "https://openrouter.ai/api/v1";

/// ElevenLabs' API.
const ELEVENLABS: &str = "https://api.elevenlabs.io/v1";

/// The model of ElevenLabs that starts fastest.
const ELEVENLABS_MODEL: &str = "eleven_flash_v2_5";

/// A preview is cut at this many bytes: 8 s.
const PREVIEW_MAX_BYTES: usize = 256_000;

/// What the voice of a part speaks with.
#[derive(Clone)]
pub(crate) enum VoiceSetup {
    Azure {
        site: SpeechSite,
        key: SpeechKey,
        voice: String,
    },
    /// A text-to-speech model of OpenRouter, such as Google's
    /// `google/gemini-3.8-flash-lite-tts`, and one of its voices. It gives
    /// 24 kHz, made 16 kHz here.
    OpenRouter {
        key: String,
        model: String,
        voice: String,
    },
    ElevenLabs {
        key: String,
        voice: String,
    },
}

/// A piece of the voice, or its end.
pub(crate) enum Piece {
    Sound(Bytes),
    End,
    Failed,
}

/// Says `text`. A failure ends this stream without replaying it.
pub(crate) async fn speak_into(setup: VoiceSetup, keys: Keys, text: String, pieces: mpsc::Sender<Piece>) {
    let end = match speak(&setup, &keys, &text, &pieces).await {
        Ok(()) => Piece::End,
        Err(cause) => {
            tracing::warn!(cause, "a sentence of the voice agent was not said");
            Piece::Failed
        }
    };
    if pieces.send(end).await.is_err() {
        tracing::debug!("voice playback was cancelled");
    }
}

async fn speak(setup: &VoiceSetup, keys: &Keys, text: &str, pieces: &mpsc::Sender<Piece>) -> Result<(), String> {
    let waits = HttpWaits {
        connect: VOICE_AZURE_WAIT,
        answer: VOICE_AZURE_WAIT,
    };
    match setup {
        VoiceSetup::Azure { site, key, voice } => {
            let mut sound = keys
                .attempt(&key.key, |value| async move {
                    let current = SpeechKey {
                        key: value.to_owned(),
                        region: key.region.clone(),
                    };
                    azure_speech::speak(site, &current, voice, text, VOICE_AZURE_WAIT)
                        .await
                        .map_err(|error| {
                            let cause = match error.status {
                                Some(status) => format!("Azure Speech: HTTP {status}"),
                                None => error.to_string(),
                            };
                            (error.status, cause)
                        })
                })
                .await?;
            while let Some(piece) = sound.chunk().await {
                let bytes = piece.map_err(|error| error.to_string())?;
                if pieces.send(Piece::Sound(bytes)).await.is_err() {
                    return Ok(());
                }
            }
            Ok(())
        }
        VoiceSetup::OpenRouter { key, model, voice } => {
            let body = json!({"model": model, "voice": voice, "input": text, "response_format": "pcm"});
            let answer = keys
                .stream(
                    &format!("{OPENROUTER}/audio/speech"),
                    "authorization",
                    key,
                    body.to_string().into_bytes(),
                    waits,
                    false,
                )
                .await?;
            // 24 kHz in, 16 kHz out.
            let mut down = Downsample::default();
            relay(answer, pieces, |bytes| down.push(bytes)).await
        }
        VoiceSetup::ElevenLabs { key, voice } => {
            let url = format!("{ELEVENLABS}/text-to-speech/{voice}/stream?output_format=pcm_16000");
            let body = json!({"text": text, "model_id": ELEVENLABS_MODEL});
            let answer = keys
                .stream(&url, "xi-api-key", key, body.to_string().into_bytes(), waits, false)
                .await?;
            relay(answer, pieces, |bytes| bytes.to_vec()).await
        }
    }
}

/// Each piece of `answer`, made 16 kHz by `convert`, to `pieces`.
async fn relay(mut answer: StreamedAnswer, pieces: &mpsc::Sender<Piece>, mut convert: impl FnMut(&[u8]) -> Vec<u8>) -> Result<(), String> {
    while let Some(piece) = answer.chunk().await {
        let bytes = piece.map_err(|error| error.to_string())?;
        let pcm = convert(&bytes);
        if !pcm.is_empty() && pieces.send(Piece::Sound(Bytes::from(pcm))).await.is_err() {
            return Ok(());
        }
    }
    Ok(())
}

/// 24 kHz 16-bit mono to 16 kHz, piece by piece: two samples out for three
/// in, each between its two neighbours.
#[derive(Default)]
struct Downsample {
    /// A byte of a sample cut between two pieces.
    odd: Option<u8>,
    /// The samples not used yet.
    samples: Vec<i16>,
    /// Where the next sample out is, in samples of `samples`.
    at: f64,
}

impl Downsample {
    fn push(&mut self, bytes: &[u8]) -> Vec<u8> {
        let mut bytes = bytes.to_vec();
        if let Some(odd) = self.odd.take() {
            bytes.insert(0, odd);
        }
        if bytes.len() % 2 == 1 {
            self.odd = bytes.pop();
        }
        self.samples
            .extend(bytes.as_chunks::<2>().0.iter().map(|pair| i16::from_le_bytes(*pair)));
        let mut out = Vec::new();
        while (self.at as usize) + 1 < self.samples.len() {
            let index = self.at as usize;
            let part = self.at - index as f64;
            let value = f64::from(self.samples[index]) * (1.0 - part) + f64::from(self.samples[index + 1]) * part;
            out.extend_from_slice(&(value.round() as i16).to_le_bytes());
            self.at += 1.5;
        }
        let used = self.at as usize;
        self.samples.drain(..used.min(self.samples.len()));
        self.at -= used as f64;
        out
    }
}

/// A few seconds of `setup` saying `text`, for the owner to hear a voice.
pub(crate) async fn preview(setup: VoiceSetup, text: String, keys: Keys) -> Result<Vec<u8>, String> {
    let (pieces, mut taken) = mpsc::channel(256);
    // Keep the stream in this future so hitting the cap or cancelling the
    // preview drops it even if the provider never sends another frame.
    let speaking = async move { speak(&setup, &keys, &text, &pieces).await };
    let mut pcm = Vec::new();
    let gathering = async {
        while let Some(Piece::Sound(bytes)) = taken.recv().await {
            pcm.extend_from_slice(&bytes);
            if pcm.len() >= PREVIEW_MAX_BYTES {
                break;
            }
        }
    };
    let previewing = async {
        tokio::pin!(gathering);
        tokio::select! {
            result = speaking => {
                // The sender has closed. Keep any audio still in the queue.
                gathering.await;
                result
            }
            () = &mut gathering => Ok(()),
        }
    };
    match tokio::time::timeout(Duration::from_secs(30), previewing).await {
        Err(_) => return Err("the voice took more than 30 seconds".to_string()),
        Ok(Ok(())) => {}
        Ok(Err(cause)) if pcm.is_empty() => return Err(cause),
        Ok(Err(cause)) => tracing::warn!(cause, "a preview was cut"),
    }
    pcm.truncate(PREVIEW_MAX_BYTES & !1);
    Ok(pcm)
}

#[cfg(test)]
mod preview_tests {
    use super::*;
    use crate::voice_providers::requests::e3508::pair;
    use bastion_protocol::ids::new_id;
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    use tokio::net::{TcpListener, TcpStream};

    async fn request(listener: &TcpListener) -> Result<TcpStream, Box<dyn std::error::Error>> {
        let (mut client, _) = listener.accept().await?;
        let mut bytes = Vec::new();
        while !bytes.ends_with(b"</speak>") {
            if client.read_buf(&mut bytes).await? == 0 {
                return Err("incomplete preview request".into());
            }
        }
        Ok(client)
    }

    fn setup(listener: &TcpListener) -> std::io::Result<(VoiceSetup, Keys)> {
        let first = new_id();
        let keys = pair(&first, &new_id());
        let setup = VoiceSetup::Azure {
            site: SpeechSite {
                stt: String::new(),
                tts: format!("http://{}", listener.local_addr()?),
                loopback: true,
            },
            key: SpeechKey {
                key: first,
                region: String::new(),
            },
            voice: "en-US-Test".into(),
        };
        Ok((setup, keys))
    }

    #[tokio::test]
    async fn e4044_live_output_distinguishes_exhaustion_and_a_working_backup() -> Result<(), Box<dyn std::error::Error>> {
        for code in [403, 200] {
            let listener = TcpListener::bind("127.0.0.1:0").await?;
            let (setup, keys) = setup(&listener)?;
            let (pieces, mut taken) = mpsc::channel(8);
            let host = async {
                let mut first = request(&listener).await?;
                first.write_all(b"HTTP/1.1 429 X\r\nContent-Length: 1\r\n\r\n").await?;
                let mut backup = request(&listener).await?;
                let reply = format!("HTTP/1.1 {code} X\r\nContent-Length: 2\r\n\r\nab");
                backup.write_all(reply.as_bytes()).await?;
                Ok::<_, Box<dyn std::error::Error>>(())
            };
            let run = async { tokio::join!(host, speak_into(setup, keys, "test".into(), pieces)) };
            let (served, ()) = tokio::time::timeout(VOICE_AZURE_WAIT, run).await?;
            served?;
            if code == 200 {
                let mut bytes = vec![];
                loop {
                    match taken.recv().await {
                        Some(Piece::Sound(sound)) => bytes.extend_from_slice(&sound),
                        Some(Piece::End) => break,
                        _ => return Err("missing backup audio".into()),
                    }
                }
                assert_eq!(bytes, b"ab");
            } else {
                assert!(matches!(taken.recv().await, Some(Piece::Failed)));
            }
            assert!(taken.recv().await.is_none());
        }
        Ok(())
    }

    #[tokio::test]
    async fn e4044_interrupted_live_stream_fails_without_replaying() -> Result<(), Box<dyn std::error::Error>> {
        let listener = TcpListener::bind("127.0.0.1:0").await?;
        let (setup, keys) = setup(&listener)?;
        let (pieces, mut taken) = mpsc::channel(8);
        let host = async {
            let mut first = request(&listener).await?;
            first.write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 4\r\n\r\nab").await?;
            first.shutdown().await?;
            Ok::<_, Box<dyn std::error::Error>>(())
        };
        let run = async {
            let (served, ()) = tokio::join!(host, speak_into(setup, keys, "test".into(), pieces));
            served?;
            while let Some(piece) = taken.recv().await {
                match piece {
                    Piece::Sound(_) => continue,
                    Piece::Failed => return Ok::<_, Box<dyn std::error::Error>>(()),
                    Piece::End => break,
                }
            }
            Err("interrupted stream ended normally".into())
        };
        tokio::time::timeout(VOICE_AZURE_WAIT, run).await?
    }

    #[tokio::test]
    async fn e3899_capped_preview_closes_a_stalled_backup_stream() -> Result<(), Box<dyn std::error::Error>> {
        let listener = TcpListener::bind("127.0.0.1:0").await?;
        let (setup, keys) = setup(&listener)?;
        let host = async {
            let mut first = request(&listener).await?;
            first.write_all(b"HTTP/1.1 429 X\r\nContent-Length: 1\r\n\r\n").await?;
            let mut backup = request(&listener).await?;
            let header = format!("HTTP/1.1 200 OK\r\nContent-Length: {}\r\n\r\n", PREVIEW_MAX_BYTES + 1);
            backup.write_all(header.as_bytes()).await?;
            backup.write_all(&vec![1; PREVIEW_MAX_BYTES]).await?;
            assert_eq!(backup.read(&mut [0]).await?, 0);
            Ok::<_, Box<dyn std::error::Error>>(())
        };
        let run = async { tokio::join!(host, preview(setup, "test".into(), keys)) };
        let (served, result) = tokio::time::timeout(VOICE_AZURE_WAIT, run).await?;
        served?;
        assert_eq!(result?, vec![1; PREVIEW_MAX_BYTES]);
        Ok(())
    }

    #[tokio::test]
    async fn e3899_cancelling_a_preview_closes_its_pending_request() -> Result<(), Box<dyn std::error::Error>> {
        let listener = TcpListener::bind("127.0.0.1:0").await?;
        let (setup, keys) = setup(&listener)?;
        let run = async {
            let mut pending = tokio::select! {
                result = request(&listener) => result?,
                _ = preview(setup, "test".into(), keys) => return Err("preview ended before cancellation".into()),
            };
            assert_eq!(pending.read(&mut [0]).await?, 0);
            Ok::<_, Box<dyn std::error::Error>>(())
        };
        tokio::time::timeout(VOICE_AZURE_WAIT, run).await?
    }
}

#[cfg(test)]
mod priority_tests {
    use super::*;
    use bastion_protocol::ids::new_id;
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    use tokio::net::TcpListener;

    #[tokio::test]
    async fn e3121_azure_preview_reports_status_without_echoing_a_refusal() -> Result<(), Box<dyn std::error::Error>> {
        let listener = TcpListener::bind("127.0.0.1:0").await?;
        let marker = new_id();
        let setup = VoiceSetup::Azure {
            site: SpeechSite {
                stt: String::new(),
                tts: format!("http://{}", listener.local_addr()?),
                loopback: true,
            },
            key: SpeechKey {
                key: marker.clone(),
                region: String::new(),
            },
            voice: "en-US-Test".into(),
        };
        let host = tokio::spawn(async move {
            let (mut client, _) = listener.accept().await?;
            let mut request = Vec::new();
            while !request.ends_with(b"</speak>") {
                if client.read_buf(&mut request).await? == 0 {
                    break;
                }
            }
            let reply = format!(
                "HTTP/1.1 429 Too Many Requests\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{marker}",
                marker.len()
            );
            client.write_all(reply.as_bytes()).await
        });
        let answer = preview(setup, "test".into(), Keys::default()).await;
        host.await??;
        assert!(answer.is_err_and(|cause| cause == "Azure Speech: HTTP 429"));
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn samples(bytes: &[u8]) -> Vec<i16> {
        bytes.as_chunks::<2>().0.iter().map(|pair| i16::from_le_bytes(*pair)).collect()
    }

    #[test]
    fn e2307_24_khz_becomes_16_khz_across_pieces() {
        // A ramp of 3,000 samples at 24 kHz: 2,000 at 16 kHz, still a ramp.
        let ramp: Vec<u8> = (0..3_000i16).flat_map(|n| (n * 3).to_le_bytes()).collect();
        let mut down = Downsample::default();
        let mut out = Vec::new();
        // Pieces of odd sizes, a sample cut between two of them.
        for piece in ramp.chunks(777) {
            out.extend(down.push(piece));
        }
        let got = samples(&out);
        assert!((1_995..=2_000).contains(&got.len()), "{}", got.len());
        assert!(got.windows(2).all(|pair| pair[1] > pair[0]), "still rising");
        assert_eq!(got[0], 0);
        assert_eq!(got[2], 9, "the third sample out is the fourth in (index 3 at 24 kHz, times 3)");
    }
}
