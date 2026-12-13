use super::{AZURE, ELEVENLABS_ID, OPENROUTER_ID, Providers};
use crate::engine::Engine;
use crate::vault::{key_refused, ordered_keys};
use crate::voice_out::VoiceSetup;
use bastion_core::{EngineError, Secret};
use bastion_net::mcp_http::{self, HttpWaits, StreamedAnswer};
use std::sync::Arc;

/// Snapshot one service and resource per talk. An empty list uses the original key alone.
#[derive(Clone, Default)]
pub(crate) struct Keys(Arc<[Secret]>);

impl Keys {
    pub(crate) fn for_provider(engine: &Engine, now: &Providers, id: &str) -> Result<Self, EngineError> {
        let (endpoint, primary) = match id {
            AZURE => now.azure.as_ref().map(|a| (a.endpoint.as_str(), a.key.as_str())),
            ELEVENLABS_ID => now.elevenlabs.as_deref().map(|k| ("", k)),
            OPENROUTER_ID => now.openrouter.as_deref().map(|k| ("", k)),
            _ => None,
        }
        .ok_or_else(|| EngineError::invalid("No key is configured for this service."))?;
        let keys = match &now.azure {
            Some(azure) if id == AZURE && endpoint.is_empty() => crate::vault::legacy_speech_keys(engine.paths(), &azure.region, primary)?,
            _ => ordered_keys(engine.paths(), id, endpoint, primary)?,
        };
        Ok(if keys.len() > 1 { Self(keys.into()) } else { Self::default() })
    }

    pub(crate) fn for_voice(engine: &Engine, now: &Providers, voice: &VoiceSetup) -> Result<Self, EngineError> {
        let id = match voice {
            VoiceSetup::Azure { .. } => AZURE,
            VoiceSetup::ElevenLabs { .. } => ELEVENLABS_ID,
            VoiceSetup::OpenRouter { .. } => OPENROUTER_ID,
        };
        let mut keys = Self::for_provider(engine, now, id)?;
        if let VoiceSetup::ElevenLabs { voice, .. } = voice
            && let Some(entries) = Arc::get_mut(&mut keys.0)
            && let Some(list) = crate::helpers::lock(&engine.inner.speech_voices).as_ref()
        {
            list.prioritize(voice, entries);
        }
        Ok(keys)
    }

    pub(crate) fn is_single(&self) -> bool {
        self.0.is_empty()
    }

    /// The callback stops at response headers. A stream, once accepted, is consumed
    /// outside this loop. In particular a lost connection never replays a paid request.
    pub(crate) async fn attempt<'a, T, E, F: Future<Output = Result<T, (Option<u16>, E)>>>(
        &'a self,
        primary: &'a str,
        mut send: impl FnMut(&'a str) -> F,
    ) -> Result<T, E> {
        let mut keys = self.0.iter().peekable();
        loop {
            let key = keys.next().map_or(primary, Secret::expose);
            match send(key).await {
                Err((Some(status), _)) if key_refused(status) && keys.peek().is_some() => {
                    tracing::debug!(status, "provider rejected an API key, trying the next key");
                }
                Err((_, error)) => return Err(error),
                Ok(response) => return Ok(response),
            }
        }
    }

    pub(crate) async fn stream(
        &self,
        url: &str,
        header: &str,
        primary: &str,
        body: Vec<u8>,
        waits: HttpWaits,
        loopback: bool,
    ) -> Result<StreamedAnswer, String> {
        self.attempt(primary, |key| {
            let body = body.clone();
            async move {
                let bearer;
                let value = if header == "authorization" {
                    bearer = format!("Bearer {key}");
                    &bearer
                } else {
                    key
                };
                let headers = [(header, value), ("content-type", "application/json")];
                let answer = mcp_http::request_streamed("POST", url, &headers, Some(body), waits, loopback)
                    .await
                    .map_err(|error| (None, error.to_string()))?;
                if answer.status == 200 {
                    return Ok(answer);
                }
                // A provider can echo request data in its error body.
                Err((Some(answer.status), format!("HTTP {}", answer.status)))
            }
        })
        .await
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use bastion_core::limits::VOICE_AZURE_WAIT;
    use bastion_protocol::ids::new_id;
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    use tokio::net::TcpListener;

    fn ordered() -> Keys {
        Keys(Arc::new([Secret::new(new_id()), Secret::new(new_id()), Secret::new(new_id())]))
    }

    #[tokio::test]
    async fn e3222_azure_speech_tries_the_next_key_before_the_error_body_arrives() -> Result<(), Box<dyn std::error::Error>> {
        use bastion_net::azure_speech::{SpeechKey, SpeechSite};

        let listener = TcpListener::bind("127.0.0.1:0").await?;
        let keys = ordered();
        let setup = VoiceSetup::Azure {
            site: SpeechSite {
                stt: String::new(),
                tts: format!("http://{}", listener.local_addr()?),
                loopback: true,
            },
            key: SpeechKey {
                key: keys.0[0].expose().to_owned(),
                region: String::new(),
            },
            voice: "en-US-Test".into(),
        };
        let expected = keys.clone();
        let host = async {
            let mut sockets = Vec::new();
            for (index, reply) in [
                "HTTP/1.1 429 Too Many Requests\r\nContent-Length: 1\r\n\r\n",
                "HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nab",
            ]
            .into_iter()
            .enumerate()
            {
                let (mut client, _) = tokio::time::timeout(VOICE_AZURE_WAIT, listener.accept()).await??;
                let mut data = Vec::new();
                while !data.ends_with(b"</speak>") {
                    if client.read_buf(&mut data).await? == 0 {
                        break;
                    }
                }
                let valid = String::from_utf8_lossy(&data)
                    .lines()
                    .filter_map(|line| line.split_once(':'))
                    .any(|(name, value)| {
                        name.eq_ignore_ascii_case("ocp-apim-subscription-key") && value.trim() == expected.0[index].expose()
                    });
                assert!(valid);
                client.write_all(reply.as_bytes()).await?;
                // Keep the 429 open until the second response has been sent.
                sockets.push(client);
            }
            Ok::<_, Box<dyn std::error::Error>>(())
        };
        let (result, audio) = tokio::join!(host, crate::voice_out::preview(setup, "test".into(), keys));
        result?;
        assert_eq!(audio?, b"ab");
        Ok(())
    }

    #[tokio::test]
    async fn e3121_refusal_advances_once_and_success_stops() {
        let keys = ordered();
        for status in [401, 402, 403, 429] {
            let mut attempts = 0;
            let response = keys
                .attempt("", |key| {
                    assert!(keys.0[attempts].expose() == key);
                    attempts += 1;
                    std::future::ready(if attempts == 1 { Err((Some(status), "refused")) } else { Ok(()) })
                })
                .await;
            assert_eq!(response, Ok(()));
            assert_eq!(attempts, 2);
        }
    }

    #[tokio::test]
    async fn e3121_transport_or_other_error_is_final_and_exhaustion_is_bounded() {
        let keys = ordered();
        for (status, expected) in [(None, 1), (Some(400), 1), (Some(500), 1), (Some(429), 3)] {
            let mut attempts = 0;
            let result: Result<(), _> = keys
                .attempt("", |_| {
                    attempts += 1;
                    std::future::ready(Err((status, "failed")))
                })
                .await;
            assert_eq!(result, Err("failed"));
            assert_eq!(attempts, expected);
        }
    }

    #[tokio::test]
    async fn e3121_http_changes_one_header_and_never_replays_a_partial_stream() -> Result<(), Box<dyn std::error::Error>> {
        for header in ["authorization", "xi-api-key", "api-key"] {
            let listener = TcpListener::bind("127.0.0.1:0").await?;
            let route = format!("http://{}/request", listener.local_addr()?);
            let keys = ordered();
            let expected = keys.clone();
            let host = tokio::spawn(async move {
                for (index, status) in ["429 Too Many Requests", "200 OK"].into_iter().enumerate() {
                    let (mut client, _) = listener.accept().await?;
                    let mut data = Vec::new();
                    while !data.ends_with(b"{}") {
                        if client.read_buf(&mut data).await? == 0 {
                            break;
                        }
                    }
                    let message = String::from_utf8_lossy(&data);
                    let prefix = if header == "authorization" { "Bearer " } else { "" };
                    let wanted = format!("{prefix}{}", expected.0[index].expose());
                    let valid = message
                        .lines()
                        .filter_map(|line| line.split_once(':'))
                        .any(|(name, value)| name.eq_ignore_ascii_case(header) && value.trim() == wanted);
                    assert!(valid);
                    let reply = format!("HTTP/1.1 {status}\r\nContent-Length: 9\r\nConnection: close\r\n\r\nhalf");
                    client.write_all(reply.as_bytes()).await?;
                }
                Ok::<_, std::io::Error>(())
            });
            let waits = HttpWaits {
                connect: VOICE_AZURE_WAIT,
                answer: VOICE_AZURE_WAIT,
            };
            let mut response = keys.stream(&route, header, "", b"{}".to_vec(), waits, true).await?;
            assert_eq!(response.status, 200);
            assert!(response.chunk().await.is_some());
            host.await??;
        }
        Ok(())
    }
}
