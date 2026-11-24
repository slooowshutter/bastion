//! Part 11, the lead: one talk against a real host engine and the real
//! ElevenLabs, over the tailnet as the phone does it, run by hand
//! (`cargo test -p pitwall-work --test e1101_live_host -- --ignored
//! --nocapture`). It runs only when all are set, and passes at once else:
//!
//! - `PITWALL_LIVE_HOST_URL`: `ws://<host>:<port>/v1/socket`;
//! - `PITWALL_LIVE_DEVICE`, `PITWALL_LIVE_TOKEN`: a device of that host
//!   (`deploy/deploy-host.sh --token <name> <host>`);
//! - `PITWALL_LIVE_SPEECH`, `PITWALL_LIVE_SPEECH_RESUME`: speech as raw PCM,
//!   16 kHz, 16 bit little endian, mono.
//!
//! A talk with the first speech, Stop, then a resume with the second, and
//! what the host keeps of it. It prints what came back, never audio.

use std::time::Duration;

use pitwall_net::client::{Client, Credentials, Incoming};
use pitwall_protocol::ids::{StreamName, new_id};
use pitwall_protocol::message::encode_client;
use pitwall_protocol::pb;
use pitwall_protocol::pb::client_message::Body as FromClient;
use pitwall_protocol::pb::command::Body;
use pitwall_protocol::pb::command_result::Result as Outcome;
use pitwall_protocol::pb::host_message::Body as FromHost;
use pitwall_protocol::pb::talk_event::Event as TalkEvent;
use tokio::time::Instant;

/// 100 ms of 16 kHz 16 bit mono, as the phone sends it.
const PIECE: usize = 3_200;

#[tokio::test(flavor = "multi_thread")]
#[ignore = "against a real host and the real ElevenLabs: the lead runs it by hand"]
async fn e1101_live_host_talk() {
    let var = |name: &str| std::env::var(name).ok();
    let (Some(url), Some(device_id), Some(token), Some(first), Some(second)) = (
        var("PITWALL_LIVE_HOST_URL"),
        var("PITWALL_LIVE_DEVICE"),
        var("PITWALL_LIVE_TOKEN"),
        var("PITWALL_LIVE_SPEECH"),
        var("PITWALL_LIVE_SPEECH_RESUME"),
    ) else {
        println!("the PITWALL_LIVE_ variables are not all set: nothing to do");
        return;
    };
    let credentials = Credentials {
        device_id,
        token,
        build: "live-test".into(),
    };
    let mut phone = Client::connect_ws(&url, &credentials).await.expect("the phone connects");
    println!("connected to {url}");

    let talk_id = new_id();
    talk(&mut phone, 1, &talk_id, &first).await;
    println!("--- resume");
    talk(&mut phone, 2, &talk_id, &second).await;

    match phone
        .command(Body::ReadTalk(pb::ReadTalk { talk_id: talk_id.clone() }))
        .await
        .expect("read_talk")
        .result
    {
        Some(Outcome::Talk(talk)) => {
            println!(
                "read_talk: {} ms, {} ideas, {} parts",
                talk.length_ms,
                talk.idea_count,
                talk.parts.len()
            );
            for part in &talk.parts {
                println!("  part {} {:?} {}", part.part, part.end_reason(), part.conversation_id);
            }
            for line in &talk.lines {
                println!("  {} {} (part {}): {}", line.seq, line.who, line.part, line.text);
            }
            for idea in &talk.ideas {
                println!("  idea: {} (talk {})", idea.title, idea.talk_id);
            }
        }
        other => panic!("read_talk: {other:?}"),
    }
    match phone
        .command(Body::ListVoices(pb::ListVoices {}))
        .await
        .expect("list_voices")
        .result
    {
        Some(Outcome::Voices(list)) => println!("list_voices: {} voices", list.voices.len()),
        other => panic!("list_voices: {other:?}"),
    }
    match phone
        .command(Body::ReadVoiceSettings(pb::ReadVoiceSettings {}))
        .await
        .expect("settings")
        .result
    {
        Some(Outcome::VoiceSettings(settings)) => println!("voice settings: {settings:?}"),
        other => panic!("read_voice_settings: {other:?}"),
    }
    phone.close().await;
}

/// One part of the talk on `handle`: 3 s of silence for the agent's first
/// line, the speech in real time, 15 s of silence for its answer, then Stop.
async fn talk(phone: &mut Client, handle: u16, talk_id: &str, speech: &str) {
    let mut speech = std::fs::read(speech).expect("the speech file");
    speech.truncate(speech.len() / 2 * 2);
    let asked = Instant::now();
    phone
        .subscribe(handle, &StreamName::Talk(talk_id.to_string()), None)
        .await
        .expect("subscribe");
    let reset = loop {
        match next(phone).await {
            FromHost::ResumeReset(pb::ResumeReset {
                state: Some(pb::resume_reset::State::Talk(reset)),
                ..
            }) => break reset,
            FromHost::StreamError(error) => panic!("the talk did not start: {:?}", error.error),
            FromHost::TalkEvent(pb::TalkEvent {
                event: Some(TalkEvent::Ended(ended)),
                ..
            }) => panic!("the talk ended before it ran: {:?} {}", ended.reason(), ended.message),
            _ => {}
        }
    };
    println!(
        "part {} runs after {:?}, conversation {}",
        reset.part,
        asked.elapsed(),
        reset.conversation_id
    );
    let mut pieces: Vec<Vec<u8>> = std::iter::repeat_n(vec![0; PIECE], 30).collect();
    pieces.extend(speech.chunks(PIECE).map(<[u8]>::to_vec));
    let spoken = pieces.len();
    pieces.extend(std::iter::repeat_n(vec![0; PIECE], 150));

    let mut tick = Instant::now();
    let (mut sent, mut last_speech, mut answered) = (0, None::<Instant>, false);
    while sent < pieces.len() {
        match tokio::time::timeout_at(tick, phone.next()).await {
            Err(_) => {
                let audio = FromClient::TalkAudio(pb::TalkAudio {
                    handle: u32::from(handle),
                    pcm: pieces[sent].clone(),
                });
                let frame = encode_client(&pb::ClientMessage { body: Some(audio) }).expect("encodes");
                phone.send_frame(frame).await.expect("send");
                sent += 1;
                if sent == spoken {
                    last_speech = Some(Instant::now());
                }
                tick += Duration::from_millis(100);
            }
            Ok(Ok(Some(Incoming::Message(pb::HostMessage {
                body: Some(FromHost::TalkEvent(event)),
            })))) => match event.event {
                Some(TalkEvent::Audio(_)) => {
                    if let (Some(at), false) = (last_speech, answered) {
                        println!("first audio of the agent {:?} after the last piece of speech", at.elapsed());
                        answered = true;
                    }
                }
                Some(TalkEvent::Line(line)) => println!("line {} ({}): {}", line.seq, line.who, line.text),
                Some(TalkEvent::Interruption(_)) => println!("interruption"),
                Some(TalkEvent::IdeaSaved(idea)) => println!("idea saved: {}", idea.title),
                Some(TalkEvent::Ended(ended)) => {
                    println!("ended by the host: {:?} {}", ended.reason(), ended.message);
                    return;
                }
                None => {}
            },
            Ok(Ok(Some(_))) => {}
            Ok(other) => panic!("the connection ended: {other:?}"),
        }
    }
    phone.unsubscribe(handle).await.expect("Stop");
    println!("Stop");
}

async fn next(phone: &mut Client) -> FromHost {
    loop {
        let incoming = tokio::time::timeout(Duration::from_secs(30), phone.next())
            .await
            .expect("the host sent something in time")
            .expect("no error")
            .expect("the host stays");
        if let Incoming::Message(pb::HostMessage { body: Some(body) }) = incoming {
            return body;
        }
    }
}
