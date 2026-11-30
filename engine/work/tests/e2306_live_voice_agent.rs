//! Part 23, the lead: the voice agent's slots and providers on a real host,
//! as the Mac app's Settings read and change them, run by hand
//! (`cargo test -p bastion-work --test e2306_live_voice_agent -- --ignored
//! --nocapture`). It runs only when `BASTION_LIVE_HOST_URL`,
//! `BASTION_LIVE_DEVICE` and `BASTION_LIVE_TOKEN` are set (as for
//! `e1101_live_host`), and passes at once else. It changes the brain and
//! puts it back, and plays a voice of each provider.

use bastion_net::client::{Client, Credentials};
use bastion_protocol::pb;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;

async fn agent(client: &mut Client, body: Body) -> pb::VoiceAgent {
    match client.command(body).await.expect("the command").result {
        Some(Outcome::VoiceAgent(agent)) => agent,
        other => panic!("voice agent: {other:?}"),
    }
}

#[tokio::test(flavor = "multi_thread")]
#[ignore = "against a real host: the lead runs it by hand"]
async fn e2306_live_voice_agent_settings() {
    let var = |name: &str| std::env::var(name).ok();
    let (Some(url), Some(device_id), Some(token)) = (var("BASTION_LIVE_HOST_URL"), var("BASTION_LIVE_DEVICE"), var("BASTION_LIVE_TOKEN"))
    else {
        println!("the BASTION_LIVE_ variables are not all set: nothing to do");
        return;
    };
    let credentials = Credentials {
        device_id,
        token,
        build: "live-test".into(),
    };
    let mut client = Client::connect_ws(&url, &credentials).await.expect("connects");
    // Providers to set first, when the run names them (the keys come in the environment, never in a file).
    if let (Some(endpoint), Some(key)) = (var("BASTION_LIVE_SET_AZURE_ENDPOINT"), var("BASTION_LIVE_SET_AZURE_KEY")) {
        let set = Body::SetVoiceProvider(pb::SetVoiceProvider {
            provider_id: "azure".into(),
            endpoint,
            key,
        });
        match client.command(set).await.expect("set Azure").result {
            Some(Outcome::VoiceProviders(_)) => println!("Azure set"),
            other => panic!("set_voice_provider: {other:?}"),
        }
    }
    match client
        .command(Body::ListVoiceProviders(pb::ListVoiceProviders {}))
        .await
        .expect("providers")
        .result
    {
        Some(Outcome::VoiceProviders(list)) => {
            for provider in &list.providers {
                println!(
                    "provider {}: key {:?}, found {:?}",
                    provider.name,
                    provider.masked.chars().count(),
                    provider.found
                );
            }
        }
        other => panic!("list_voice_providers: {other:?}"),
    }
    let before = agent(&mut client, Body::ReadVoiceAgent(pb::ReadVoiceAgent {})).await;
    println!(
        "ears {:?} of {}, brain {} of {}, problem {:?}",
        before.ears,
        before.ears_choices.len(),
        before.brain,
        before.brain_choices.len(),
        before.problem
    );
    for choice in &before.brain_choices {
        println!("  brain {} | {} | {} | {}", choice.group, choice.label, choice.id, choice.note);
    }
    let other = before
        .brain_choices
        .iter()
        .find(|choice| choice.id != before.brain)
        .expect("another brain")
        .id
        .clone();
    let changed = agent(
        &mut client,
        Body::SetVoiceAgent(pb::SetVoiceAgent {
            brain: Some(other.clone()),
            ..Default::default()
        }),
    )
    .await;
    assert_eq!(changed.brain, other);
    let back = agent(
        &mut client,
        Body::SetVoiceAgent(pb::SetVoiceAgent {
            brain: Some(before.brain.clone()),
            ..Default::default()
        }),
    )
    .await;
    assert_eq!(back.brain, before.brain);
    let voices = match client.command(Body::ListVoices(pb::ListVoices {})).await.expect("voices").result {
        Some(Outcome::Voices(list)) => list.voices,
        other => panic!("list_voices: {other:?}"),
    };
    let mut groups: Vec<&str> = voices.iter().map(|voice| voice.group.as_str()).collect();
    groups.dedup();
    println!("list_voices: {} voices, groups {groups:?}", voices.len());
    // One voice of each provider says its preview.
    for group in groups {
        let voice = voices.iter().find(|voice| voice.group == group).expect("a voice");
        let started = std::time::Instant::now();
        match client
            .command(Body::PreviewVoice(pb::PreviewVoice {
                voice_id: voice.voice_id.clone(),
            }))
            .await
            .expect("preview")
            .result
        {
            Some(Outcome::VoicePreview(preview)) => {
                println!(
                    "  preview {} ({group}): {:.1} s of sound in {:?}",
                    voice.name,
                    preview.pcm.len() as f64 / 32_000.0,
                    started.elapsed()
                );
                assert!(preview.pcm.len() > 16_000, "half a second of sound at least");
            }
            other => panic!("preview_voice {}: {other:?}", voice.voice_id),
        }
    }
    client.close().await;
}
