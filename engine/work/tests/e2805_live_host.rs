//! Part 28, the lead: dictations against a real host engine, over its
//! socket as the apps do it, run by hand (`cargo test -p bastion-work --test
//! e2805_live_host -- --ignored --nocapture`). It runs only when all are
//! set, and passes at once else:
//!
//! - `BASTION_LIVE_HOST_URL`: `ws://<host>:<port>/v1/socket`;
//! - `BASTION_LIVE_DEVICE`, `BASTION_LIVE_TOKEN`: a device of that host;
//! - `BASTION_LIVE_SPEECH`: speech as raw PCM, 16 kHz, 16 bit little endian, mono.
//!
//! For each choice of `dictation_choices` (or only `BASTION_LIVE_DICTATION`):
//! the setting, one dictation of the speech in real time, done, and every
//! line that came. Then the setting as it was. It prints what came back,
//! never audio.

use std::time::Duration;

use bastion_net::client::{Client, Credentials, Incoming};
use bastion_protocol::ids::{StreamName, new_id};
use bastion_protocol::message::encode_client;
use bastion_protocol::pb;
use bastion_protocol::pb::client_message::Body as FromClient;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_protocol::pb::host_message::Body as FromHost;
use bastion_protocol::pb::talk_event::Event as TalkEvent;
use tokio::time::Instant;

/// 100 ms of 16 kHz 16 bit mono, as the apps send it.
const PIECE: usize = 3_200;

#[tokio::test(flavor = "multi_thread")]
#[ignore = "against a real host and real providers: the lead runs it by hand"]
async fn e2805_live_host_dictation() {
    let var = |name: &str| std::env::var(name).ok();
    let (Some(url), Some(device_id), Some(token), Some(speech)) = (
        var("BASTION_LIVE_HOST_URL"),
        var("BASTION_LIVE_DEVICE"),
        var("BASTION_LIVE_TOKEN"),
        var("BASTION_LIVE_SPEECH"),
    ) else {
        println!("the BASTION_LIVE_ variables are not all set: nothing to do");
        return;
    };
    let mut speech = std::fs::read(speech).expect("the speech file");
    speech.truncate(speech.len() / 2 * 2);
    let credentials = Credentials {
        device_id,
        token,
        build: "live-test".into(),
    };
    let mut app = Client::connect_ws(&url, &credentials).await.expect("the app connects");
    println!("connected to {url}");
    let before = agent(&mut app, Body::ReadVoiceAgent(pb::ReadVoiceAgent {})).await;
    println!("dictation now: {:?}", before.dictation);
    let only = var("BASTION_LIVE_DICTATION");
    let mut handle = 0u16;
    for choice in &before.dictation_choices {
        if only.as_deref().is_some_and(|only| only != choice.id) {
            continue;
        }
        let set = agent(
            &mut app,
            Body::SetVoiceAgent(pb::SetVoiceAgent {
                dictation: Some(choice.id.clone()),
                ..Default::default()
            }),
        )
        .await;
        assert_eq!(set.dictation, choice.id);
        handle += 1;
        println!("--- {} ({})", choice.label, choice.note);
        dictate(&mut app, handle, &speech).await;
    }
    agent(
        &mut app,
        Body::SetVoiceAgent(pb::SetVoiceAgent {
            dictation: Some(before.dictation.clone()),
            ..Default::default()
        }),
    )
    .await;
    app.close().await;
}

async fn agent(app: &mut Client, body: Body) -> pb::VoiceAgent {
    match app.command(body).await.expect("the command").result {
        Some(Outcome::VoiceAgent(agent)) => agent,
        other => panic!("not a voice agent: {other:?}"),
    }
}

/// One dictation on `handle`: the speech in real time, done, and every line
/// until `ended`.
async fn dictate(app: &mut Client, handle: u16, speech: &[u8]) {
    let asked = Instant::now();
    app.subscribe(handle, &StreamName::Dictate(new_id()), None)
        .await
        .expect("subscribe");
    let mut pieces: Vec<Vec<u8>> = speech.chunks(PIECE).map(<[u8]>::to_vec).collect();
    // Done.
    pieces.push(Vec::new());
    let (mut tick, mut sent) = (Instant::now(), 0);
    let mut done_at = None::<Instant>;
    loop {
        let next = match sent < pieces.len() {
            true => tokio::time::timeout_at(tick, app.next()).await,
            false => Ok(tokio::time::timeout(Duration::from_secs(70), app.next())
                .await
                .expect("the host answered in time")),
        };
        match next {
            Err(_) => {
                let audio = FromClient::TalkAudio(pb::TalkAudio {
                    handle: u32::from(handle),
                    pcm: pieces[sent].clone(),
                });
                let frame = encode_client(&pb::ClientMessage { body: Some(audio) }).expect("encodes");
                app.send_frame(frame).await.expect("send");
                sent += 1;
                if sent == pieces.len() {
                    done_at = Some(Instant::now());
                }
                tick += Duration::from_millis(100);
            }
            Ok(Ok(Some(Incoming::Message(pb::HostMessage { body: Some(body) })))) => match body {
                FromHost::ResumeReset(pb::ResumeReset {
                    state: Some(pb::resume_reset::State::Talk(reset)),
                    ..
                }) => println!("listening after {:?} ({})", asked.elapsed(), reset.conversation_id),
                FromHost::StreamError(error) => panic!("the dictation did not start: {:?}", error.error),
                FromHost::TalkEvent(pb::TalkEvent {
                    event: Some(TalkEvent::Line(line)),
                    ..
                }) => {
                    let after = done_at.map(|at| format!(" ({:?} after done)", at.elapsed())).unwrap_or_default();
                    println!("{} {}: {}{after}", line.seq, line.who, line.text);
                }
                FromHost::TalkEvent(pb::TalkEvent {
                    event: Some(TalkEvent::Ended(ended)),
                    ..
                }) => {
                    println!("ended: {:?} {}", ended.reason(), ended.message);
                    assert_eq!(ended.reason(), pb::TalkEndReason::Stopped, "{}", ended.message);
                    return;
                }
                _ => {}
            },
            Ok(Ok(Some(_))) => {}
            Ok(other) => panic!("the connection ended: {other:?}"),
        }
    }
}
