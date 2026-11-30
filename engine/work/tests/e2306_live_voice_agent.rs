//! Part 23, the lead: the settings of Bastion's own voice agent on a real
//! host, as the Mac app's Voice page reads and changes them, run by hand
//! (`cargo test -p bastion-work --test e2306_live_voice_agent -- --ignored
//! --nocapture`). It runs only when `BASTION_LIVE_HOST_URL`,
//! `BASTION_LIVE_DEVICE` and `BASTION_LIVE_TOKEN` are set (as for
//! `e1101_live_host`), and passes at once else. It changes the brain and
//! puts it back.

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
    let before = agent(&mut client, Body::ReadVoiceAgent(pb::ReadVoiceAgent {})).await;
    println!(
        "stack {} (chosen {:?}), brain {}, language {}, own prompt {} bytes, default prompt {} bytes, azure key {}",
        before.stack,
        before.stack_chosen,
        before.brain,
        before.language,
        before.prompt.len(),
        before.default_prompt.len(),
        before.azure_key
    );
    assert!(!before.default_prompt.is_empty());
    let other = before
        .brains
        .iter()
        .find(|brain| **brain != before.brain)
        .expect("another brain")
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
    assert_eq!(changed.language, before.language, "a field not sent stays");
    let back = agent(
        &mut client,
        Body::SetVoiceAgent(pb::SetVoiceAgent {
            brain: Some(before.brain.clone()),
            ..Default::default()
        }),
    )
    .await;
    assert_eq!(back.brain, before.brain);
    match client.command(Body::ListVoices(pb::ListVoices {})).await.expect("voices").result {
        Some(Outcome::Voices(list)) => {
            println!("list_voices: {} voices", list.voices.len());
            for voice in list.voices.iter().take(4) {
                println!("  {} ({}): {}", voice.name, voice.voice_id, voice.description);
            }
            if before.stack == "bastion" {
                assert!(
                    list.voices.iter().any(|voice| voice.voice_id.contains("MAI-Voice")),
                    "Azure's voices"
                );
            }
        }
        other => panic!("list_voices: {other:?}"),
    }
    match client
        .command(Body::ReadVoiceSettings(pb::ReadVoiceSettings {}))
        .await
        .expect("settings")
        .result
    {
        Some(Outcome::VoiceSettings(settings)) => println!("voice: {} ({})", settings.voice_name, settings.voice_id),
        other => panic!("read_voice_settings: {other:?}"),
    }
    client.close().await;
}
