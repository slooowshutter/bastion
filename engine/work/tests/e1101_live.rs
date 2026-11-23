//! Card E1101: one talk against the real ElevenLabs, run by hand by the
//! lead (`cargo test -p pitwall-work --test e1101_live -- --ignored
//! --nocapture`). It runs only when both are set, and passes at once else:
//!
//! - `PITWALL_LIVE_VOICE_FILE`: a `voice.json` (`{"api_key": …, "agent_id": …}`);
//! - `PITWALL_LIVE_SPEECH`: speech as raw PCM, 16 kHz, 16 bit little endian, mono.
//!
//! An engine in a temp folder, as the other `e1101_` tests start it, with
//! that voice file; an app device on a real connection streams the speech
//! in 100 ms pieces in real time, then 15 s of silence, and the test prints
//! what came back (never the key). Then Stop, the lists, and a resume with
//! 5 s of silence.

mod common;
mod support;

use std::path::PathBuf;
use std::time::Duration;

use pitwall_net::client::{Client, Credentials, Incoming};
use pitwall_net::conn::{self, Host, Via};
use pitwall_net::devices::DeviceStore;
use pitwall_net::local::LocalListener;
use pitwall_protocol::ids::{StreamName, new_id};
use pitwall_protocol::message::encode_client;
use pitwall_protocol::pb;
use pitwall_protocol::pb::TalkEndReason;
use pitwall_protocol::pb::client_message::Body as FromClient;
use pitwall_protocol::pb::command::Body;
use pitwall_protocol::pb::command_result::Result as Outcome;
use pitwall_protocol::pb::host_message::Body as FromHost;
use pitwall_protocol::pb::talk_event::Event as TalkEvent;
use support::{P4World, PATIENCE};
use tokio::time::Instant;

/// 100 ms of 16 kHz 16 bit mono, as the phone sends it.
const PIECE: usize = 3_200;

#[tokio::test(flavor = "multi_thread")]
#[ignore = "against the real ElevenLabs: the lead runs it by hand"]
async fn e1101_live_talk() {
    let (Some(voice_file), Some(speech)) = (std::env::var_os("PITWALL_LIVE_VOICE_FILE"), std::env::var_os("PITWALL_LIVE_SPEECH")) else {
        println!("PITWALL_LIVE_VOICE_FILE and PITWALL_LIVE_SPEECH are not both set: nothing to do");
        return;
    };
    let mut speech = std::fs::read(&speech).expect("the speech file");
    speech.truncate(speech.len() / 2 * 2);

    let w = P4World::new().await;
    let paths = w.paths();
    std::fs::copy(&voice_file, paths.voice_file()).expect("the voice file is copied");
    std::fs::set_permissions(paths.voice_file(), std::os::unix::fs::PermissionsExt::from_mode(0o600)).expect("mode");
    let (socket, _stopping) = serve(&w).await;
    let devices = DeviceStore::open(&paths.devices_file()).expect("the devices");
    let device_id = new_id();
    let credentials = Credentials {
        token: devices.issue(&device_id, "a live test phone").expect("a token"),
        device_id,
        build: "live-test".into(),
    };
    let mut phone = Client::connect_local(&socket, &credentials).await.expect("the phone connects");

    // The talk: the speech, then silence.
    let talk_id = new_id();
    let subscribed = Instant::now();
    phone
        .subscribe(1, &StreamName::Talk(talk_id.clone()), None)
        .await
        .expect("subscribe");
    let reset = wait_reset(&mut phone).await;
    println!(
        "reset after {:?}: part {}, conversation {}",
        subscribed.elapsed(),
        reset.part,
        reset.conversation_id
    );
    let mut pieces: Vec<Vec<u8>> = speech.chunks(PIECE).map(<[u8]>::to_vec).collect();
    let spoken = pieces.len();
    pieces.extend(std::iter::repeat_n(vec![0; PIECE], 150));
    let ended = stream(&mut phone, 1, &pieces, Some(spoken)).await;

    // Stop, unless the agent ended it.
    if ended.is_none() {
        phone.unsubscribe(1).await.expect("unsubscribe");
    }
    let part = ended_part(&w, &talk_id, 1).await;
    println!("part 1 ended: {:?}", part.end_reason());
    if ended.is_none() {
        assert_eq!(part.end_reason(), TalkEndReason::Stopped);
    }
    println!("list_talks: {:#?}", w.run(Body::ListTalks(pb::ListTalks {})).await);
    print_talk(&w, &talk_id).await;

    // A resume, with 5 s of silence.
    phone
        .subscribe(2, &StreamName::Talk(talk_id.clone()), None)
        .await
        .expect("subscribe again");
    let reset = wait_reset(&mut phone).await;
    println!("resumed: part {}, conversation {}", reset.part, reset.conversation_id);
    let silence = vec![vec![0; PIECE]; 50];
    if stream(&mut phone, 2, &silence, None).await.is_none() {
        phone.unsubscribe(2).await.expect("unsubscribe");
    }
    let part = ended_part(&w, &talk_id, 2).await;
    println!("part 2 ended: {:?}", part.end_reason());
    print_talk(&w, &talk_id).await;
}

/// The local socket of the engine of `w`, served as a host does, and what
/// stops its connections when it is sent true or dropped.
async fn serve(w: &P4World) -> (PathBuf, tokio::sync::watch::Sender<bool>) {
    let paths = w.paths();
    let (stopping, stopped) = tokio::sync::watch::channel(false);
    let host = Host {
        name: "Live Test Host".into(),
        build: pitwall_core::BUILD.into(),
        devices: DeviceStore::open(&paths.devices_file()).expect("the devices"),
        registry: w.registry.clone(),
        stopping: stopped,
    };
    let socket = paths.state().join("live.sock");
    let listener = LocalListener::bind(&socket).expect("the local socket");
    tokio::spawn(async move {
        while let Ok((rx, tx)) = listener.accept().await {
            tokio::spawn(conn::serve(rx, tx, "a live test phone".into(), Via::Local, host.clone()));
        }
    });
    (socket, stopping)
}

/// The reset of the talk, or a panic with the error that ended it.
async fn wait_reset(phone: &mut Client) -> pb::TalkReset {
    loop {
        match next(phone).await {
            FromHost::ResumeReset(pb::ResumeReset {
                state: Some(pb::resume_reset::State::Talk(reset)),
                ..
            }) => return reset,
            FromHost::StreamError(error) => panic!("the talk did not start: {:?}", error.error),
            FromHost::TalkEvent(event) => match event.event {
                Some(TalkEvent::Ended(ended)) => panic!("the talk ended before it started: {:?} {}", ended.reason(), ended.message),
                other => panic!("an event before the reset: {:?}", other.as_ref().map(kind)),
            },
            _ => {}
        }
    }
}

async fn next(phone: &mut Client) -> FromHost {
    loop {
        let incoming = tokio::time::timeout(PATIENCE, phone.next())
            .await
            .expect("the host sent something in time")
            .expect("no error")
            .expect("the host stays");
        if let Incoming::Message(pb::HostMessage { body: Some(body) }) = incoming {
            return body;
        }
    }
}

/// Sends `pieces` on `handle` one each 100 ms, and prints what comes. The
/// first `spoken` pieces are speech: the time from the last of them to the
/// first audio of the agent is printed. `Some`: the talk ended by itself.
async fn stream(phone: &mut Client, handle: u32, pieces: &[Vec<u8>], spoken: Option<usize>) -> Option<pb::TalkEnded> {
    let mut tick = Instant::now();
    let mut sent = 0;
    let mut last_speech: Option<Instant> = None;
    let mut answered = false;
    while sent < pieces.len() {
        match tokio::time::timeout_at(tick, phone.next()).await {
            Err(_) => {
                let audio = FromClient::TalkAudio(pb::TalkAudio {
                    handle,
                    pcm: pieces[sent].clone(),
                });
                let frame = encode_client(&pb::ClientMessage { body: Some(audio) }).expect("encodes");
                phone.send_frame(frame).await.expect("send");
                sent += 1;
                if Some(sent) == spoken {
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
                Some(TalkEvent::Line(line)) => println!("line {} ({}, part {}): {}", line.seq, line.who, line.part, line.text),
                Some(TalkEvent::Interruption(_)) => println!("interruption"),
                Some(TalkEvent::IdeaSaved(idea)) => println!("idea saved: {}", idea.title),
                Some(TalkEvent::Ended(ended)) => {
                    println!("ended: {:?} {}", ended.reason(), ended.message);
                    return Some(ended);
                }
                None => {}
            },
            Ok(Ok(Some(_))) => {}
            Ok(other) => panic!("the connection ended: {other:?}"),
        }
    }
    None
}

/// Part `part`, once it has ended.
async fn ended_part(w: &P4World, talk_id: &str, part: u32) -> pb::TalkPart {
    let deadline = Instant::now() + PATIENCE;
    loop {
        let found = w
            .stored(|s| s.read_talk(talk_id, 0))
            .and_then(|talk| talk.parts.into_iter().find(|p| p.part == part && p.end_reason != 0));
        if let Some(found) = found {
            return found;
        }
        assert!(Instant::now() < deadline, "part {part} did not end");
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
}

async fn print_talk(w: &P4World, talk_id: &str) {
    match w
        .run(Body::ReadTalk(pb::ReadTalk {
            talk_id: talk_id.to_string(),
        }))
        .await
    {
        Ok(Outcome::Talk(talk)) => {
            println!(
                "read_talk: title {:?}, {} ms, {} ideas",
                talk.title, talk.length_ms, talk.idea_count
            );
            for part in &talk.parts {
                println!(
                    "  part {} {:?} {} {}",
                    part.part,
                    part.end_reason(),
                    part.conversation_id,
                    part.summary
                );
            }
            for line in &talk.lines {
                println!("  {} {} (part {}): {}", line.seq, line.who, line.part, line.text);
            }
            for idea in &talk.ideas {
                println!("  idea: {}", idea.title);
            }
        }
        other => panic!("read_talk: {other:?}"),
    }
}

/// The kind of an event, for a panic that must not print audio.
fn kind(event: &TalkEvent) -> &'static str {
    match event {
        TalkEvent::Audio(_) => "audio",
        TalkEvent::Line(_) => "line",
        TalkEvent::Interruption(_) => "interruption",
        TalkEvent::IdeaSaved(_) => "idea_saved",
        TalkEvent::Ended(_) => "ended",
    }
}
