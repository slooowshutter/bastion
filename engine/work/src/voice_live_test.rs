//! Part 23: a whole talk with Bastion's own voice agent, against the real
//! Azure Speech and the real Claude Code of this Mac. Ignored: it needs
//! `BASTION_TEST_AZURE_KEY` (`<region>:<key>`) and `BASTION_TEST_TALK_WAV`, a
//! WAV of 16 kHz 16-bit mono speech with pauses, played as the phone's mic.
//!
//!   cargo test -p bastion-work e2305 -- --include-ignored --nocapture

use std::path::PathBuf;
use std::sync::{Arc, Mutex};
use std::time::Duration;

use bastion_protocol::pb::talk_event::Event as TalkEvent;
use bastion_term::registry::{TalkInput, TalkLetGo, TalkOut};
use serde_json::json;
use tokio::sync::{mpsc, oneshot};

use crate::engine::Engine;

async fn test_engine() -> (tempfile::TempDir, Engine) {
    let dir = tempfile::Builder::new().prefix("pw2305").tempdir_in("/tmp").expect("temp dir");
    let paths = bastion_core::Paths::new(dir.path().join("root"));
    std::fs::create_dir_all(dir.path().join("root/state")).expect("state");
    let store: bastion_store::SharedStore = Arc::new(Mutex::new(bastion_store::Store::open(&paths.store(), 1_000).expect("store")));
    let mut options = bastion_term::registry::RegistryOptions::new(paths.clone());
    options.shell = vec!["/bin/sh".into()];
    options.store = Some(store.clone());
    let registry = bastion_term::registry::Registry::load(options).await.expect("the registry");
    let git = ["/usr/bin/git", "/opt/homebrew/bin/git"]
        .iter()
        .map(PathBuf::from)
        .find(|path| path.is_file())
        .expect("git");
    let engine = Engine::start(crate::engine::EngineOptions {
        paths,
        store,
        registry,
        tools: Ok(crate::tools::Tools {
            git,
            gh: PathBuf::from("/no/such/gh"),
        }),
        home: dir.path().join("home"),
        documents_synced: false,
        desktop_synced: false,
    })
    .await
    .expect("the engine");
    (dir, engine)
}

/// The PCM of a WAV: the bytes of its `data` chunk.
fn pcm_of(wav: &[u8]) -> Vec<u8> {
    let mut at = 12;
    while at + 8 <= wav.len() {
        let size = u32::from_le_bytes([wav[at + 4], wav[at + 5], wav[at + 6], wav[at + 7]]) as usize;
        if &wav[at..at + 4] == b"data" {
            return wav[at + 8..(at + 8 + size).min(wav.len())].to_vec();
        }
        at += 8 + size + size % 2;
    }
    Vec::new()
}

#[tokio::test(flavor = "multi_thread")]
#[ignore = "needs Azure Speech and Claude Code"]
async fn e2305_a_whole_talk_with_the_own_agent() {
    let (Ok(key), Ok(wav)) = (std::env::var("BASTION_TEST_AZURE_KEY"), std::env::var("BASTION_TEST_TALK_WAV")) else {
        return;
    };
    let pcm = pcm_of(&std::fs::read(wav).expect("the WAV"));
    assert!(pcm.len() > 32_000, "some speech");
    let (_dir, engine) = test_engine().await;
    let vault = json!({"keys": [{"key_id": "k1", "name": "Azure Speech", "value": key, "set_ms": 1}]});
    std::fs::write(engine.paths().vault_file(), vault.to_string()).expect("the vault");
    assert!(engine.own_agent_talks());
    // Other providers, brain and voice, when the run names them.
    if let Ok(openrouter) = std::env::var("BASTION_TEST_OPENROUTER_KEY") {
        let providers = json!({"openrouter": {"key": openrouter, "set_ms": 1}});
        std::fs::write(engine.paths().voice_providers_file(), providers.to_string()).expect("the providers");
    }
    if let Ok(endpoint) = std::env::var("BASTION_TEST_AZURE_ENDPOINT") {
        let bare = key.split_once(':').map_or(key.as_str(), |(_, bare)| bare).to_string();
        let providers = engine
            .set_voice_provider(bastion_protocol::pb::SetVoiceProvider {
                provider_id: "azure".into(),
                endpoint,
                key: bare,
            })
            .await
            .expect("Azure is set");
        println!("azure: {}", providers.providers[0].found);
    }
    if let Ok(brain) = std::env::var("BASTION_TEST_BRAIN") {
        engine
            .set_voice_agent(bastion_protocol::pb::SetVoiceAgent {
                brain: Some(brain),
                ..Default::default()
            })
            .expect("the brain");
    }
    if let Ok(voice) = std::env::var("BASTION_TEST_VOICE") {
        engine
            .set_voice_settings(bastion_protocol::pb::SetVoiceSettings {
                music: "more".into(),
                voice_id: voice,
                voice_name: "Test".into(),
            })
            .expect("the voice");
    }
    println!(
        "brain {}, voice {}",
        engine.voice_agent().brain,
        engine.voice_settings().expect("settings").voice_id
    );

    let (mic, heard) = mpsc::channel(64);
    let (let_go, gone) = oneshot::channel();
    let mut events = engine.talk("phone", bastion_protocol::ids::new_id(), TalkInput { mic: heard, let_go: gone });
    let feeder = tokio::spawn(async move {
        // The phone sends 0.1 s pieces in real time, then silence.
        let silence = vec![0u8; 3_200];
        let pieces = pcm.chunks(3_200).map(<[u8]>::to_vec).chain(std::iter::repeat_n(silence, 150));
        let mut tick = tokio::time::interval(Duration::from_millis(100));
        for piece in pieces {
            tick.tick().await;
            if mic.send(piece).await.is_err() {
                return;
            }
        }
    });
    let started = tokio::time::Instant::now();
    let (mut audio, mut cuts, mut saved, mut lines, mut ended) = (0usize, 0usize, 0usize, Vec::new(), None);
    let limit = Duration::from_secs(70);
    while started.elapsed() < limit {
        let Ok(Some(out)) = tokio::time::timeout(limit - started.elapsed(), events.recv()).await else {
            break;
        };
        match out {
            TalkOut::Reset(_) => println!("{:>5.1}s  the part runs", started.elapsed().as_secs_f32()),
            TalkOut::Refused(error) => panic!("the part did not start: {error}"),
            TalkOut::Event(TalkEvent::Audio(_)) => audio += 1,
            TalkOut::Event(TalkEvent::Interruption(_)) => {
                cuts += 1;
                println!("{:>5.1}s  -- cut in", started.elapsed().as_secs_f32());
            }
            TalkOut::Event(TalkEvent::Line(line)) => {
                println!("{:>5.1}s  {}: {}", started.elapsed().as_secs_f32(), line.who, line.text);
                lines.push((line.who, line.text));
            }
            TalkOut::Event(TalkEvent::IdeaSaved(idea)) => {
                println!("{:>5.1}s  -- idea saved: {}", started.elapsed().as_secs_f32(), idea.title);
                saved += 1;
            }
            TalkOut::Event(TalkEvent::Ended(end)) => {
                ended = Some(end);
                break;
            }
        }
    }
    let _ = let_go.send(TalkLetGo::Stopped);
    feeder.abort();
    while ended.is_none() {
        match tokio::time::timeout(Duration::from_secs(10), events.recv()).await {
            Ok(Some(TalkOut::Event(TalkEvent::Ended(end)))) => ended = Some(end),
            Ok(Some(_)) => {}
            _ => break,
        }
    }
    println!("audio pieces {audio}, cut-ins {cuts}, ideas saved {saved}, ended {ended:?}");
    if std::env::var("BASTION_TEST_EXPECT_IDEA").is_ok() {
        assert!(saved >= 1, "an idea was saved: {lines:?}");
    }
    let owner = lines.iter().filter(|(who, _)| who == "owner").count();
    let agent = lines.iter().filter(|(who, _)| who == "agent").count();
    assert!(owner >= 1, "his turns are lines: {lines:?}");
    assert!(agent >= 2, "the first line and an answer: {lines:?}");
    assert!(audio > 30, "the agent spoke: {audio} pieces");
}
