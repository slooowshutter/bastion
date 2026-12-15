//! Deployment metadata belongs to one Azure resource. It is optional for Speech.
use super::{AZURE, AzureProvider, Deployment, Keys, NOT_CHAT, ProvidersFile, http_waits, requests, stored_endpoint};
use crate::{helpers::blocking, vault};
use bastion_core::{EngineError, Paths};
use serde::Deserialize;

pub(super) fn retain_list(new: &mut AzureProvider, old: Option<AzureProvider>) {
    if let Some(old) = old
        && old.endpoint == new.endpoint
        && old.region == new.region
    {
        new.deployments = old.deployments;
    }
}

fn deployments_url(endpoint: &str) -> Option<String> {
    if !stored_endpoint(endpoint) {
        return None;
    }
    let host = endpoint.strip_prefix("https://")?;
    let resource = [".cognitiveservices.azure.com", ".openai.azure.com"]
        .iter()
        .find_map(|tail| host.strip_suffix(tail))
        .filter(|name| !name.is_empty() && !name.contains('.'))?;
    Some(format!(
        "https://{resource}.openai.azure.com/openai/deployments?api-version=2022-12-01"
    ))
}

#[derive(Deserialize)]
struct Listing {
    data: Vec<Model>,
}

#[derive(Deserialize)]
struct Model {
    id: String,
    model: Option<String>,
}

fn parse(body: &[u8], keys: &Keys) -> Result<Vec<Deployment>, &'static str> {
    let list: Listing = serde_json::from_slice(body).map_err(|_| "invalid list")?;
    let mut deployments = Vec::new();
    for Model { id, model } in list.data {
        let model = model.unwrap_or_else(|| id.clone());
        if [&id, &model]
            .iter()
            .any(|text| text.trim().is_empty() || text.chars().any(char::is_control) || keys.contains_secret(text))
        {
            return Err("invalid model");
        }
        let lower = model.to_lowercase();
        if !NOT_CHAT.iter().any(|word| lower.contains(word)) {
            deployments.push(Deployment { name: id, model });
        }
    }
    Ok(deployments)
}

async fn discover(url: &str, keys: &Keys, primary: &str, loopback: bool) -> Result<Vec<Deployment>, &'static str> {
    let body = keys
        .attempt(primary, |key| async move {
            let answer = requests::request("GET", url, &[("api-key", key)], None, 1_000_000, http_waits(), loopback)
                .await
                .map_err(|_| (None, "transport failure"))?;
            if answer.status != 200 {
                tracing::warn!(status = answer.status, "Azure deployment list request failed");
                return Err((Some(answer.status), "HTTP error"));
            }
            Ok(answer.body)
        })
        .await?;
    parse(&body, keys)
}

// Read both files together, but never hold the Vault lock over a request.
struct Snapshot {
    azure: AzureProvider,
    keys: Keys,
}

impl Snapshot {
    fn load(paths: &Paths, endpoint: &str) -> Result<Option<Self>, EngineError> {
        let guard = vault::lock();
        let Some(azure) = ProvidersFile::for_update(paths)?.azure.filter(|azure| azure.endpoint == endpoint) else {
            return Ok(None);
        };
        let keys = Keys::ordered(vault::ordered_keys_locked(&guard, paths, AZURE, endpoint, &azure.key)?);
        Ok(Some(Self { azure, keys }))
    }

    fn apply(self, paths: &Paths, deployments: Vec<Deployment>) -> Result<(), EngineError> {
        let guard = vault::lock();
        let mut file = ProvidersFile::for_update(paths)?;
        let Some(azure) = file.azure.as_mut() else { return Ok(()) };
        if *azure != self.azure || azure.deployments == deployments {
            return Ok(());
        }
        let keys = vault::ordered_keys_locked(&guard, paths, AZURE, &azure.endpoint, &azure.key)?;
        if Keys::ordered(keys) != self.keys {
            return Ok(());
        }
        azure.deployments = deployments;
        file.write(paths)
    }
}

/// Authorization and the secret write have already succeeded. A discovery
/// failure keeps the last list and must not invite the user to repeat a save.
pub(crate) async fn refresh(paths: Paths, endpoint: String) {
    let Some(url) = deployments_url(&endpoint) else { return };
    let source = paths.clone();
    let snapshot = match blocking(move || Snapshot::load(&source, &endpoint)).await {
        Ok(Some(snapshot)) => snapshot,
        Ok(None) => return,
        Err(error) => {
            tracing::warn!(code = ?error.code, "Cannot read Azure settings for deployment discovery");
            return;
        }
    };
    match discover(&url, &snapshot.keys, &snapshot.azure.key, false).await {
        Ok(models) => {
            if let Err(error) = blocking(move || snapshot.apply(&paths, models)).await {
                tracing::warn!(code = ?error.code, "Cannot save Azure deployments");
            }
        }
        Err(reason) => tracing::warn!(reason, "Cannot list Azure deployments"),
    }
}

#[cfg(test)]
mod tests {
    use super::super::{
        KeyProvider,
        requests::e3508::{Reply, pair, serve},
    };
    use super::*;
    use bastion_protocol::ids::new_id;
    use serde_json::json;

    type ResultTest = Result<(), Box<dyn std::error::Error>>;
    const ENDPOINT: &str = "https://studio.cognitiveservices.azure.com";

    #[tokio::test]
    async fn e3642_an_explicit_refusal_uses_the_next_key_for_the_model_list() -> ResultTest {
        let (one, two) = (new_id(), new_id());
        let keys = pair(&two, &one);
        for status in [401, 402, 403, 429] {
            let replies = [
                (two.as_str(), Reply::Held(status)),
                (
                    one.as_str(),
                    Reply::Complete(200, r#"{"data":[{"id":"brain","model":"small"},{"id":"whisper"},{"id":"chat"}]}"#),
                ),
            ];
            let result = serve("api-key", &replies, async |url| discover(&url, &keys, &one, true).await).await??;
            assert_eq!(
                result,
                [
                    Deployment {
                        name: "brain".into(),
                        model: "small".into()
                    },
                    Deployment {
                        name: "chat".into(),
                        model: "chat".into()
                    }
                ]
            );
        }
        Ok(())
    }

    #[tokio::test]
    async fn e3642_no_replay_after_failure_or_malformed_or_empty_success() -> ResultTest {
        let (one, two) = (new_id(), new_id());
        let keys = pair(&one, &two);
        for reply in [
            Reply::Lost,
            Reply::Partial,
            Reply::Complete(500, ""),
            Reply::Complete(200, "{}"),
            Reply::Complete(200, r#"{"data":[{"id":"ok"},{}]}"#),
        ] {
            let result = serve("api-key", &[(one.as_str(), reply)], async |url| {
                discover(&url, &keys, &one, true).await
            })
            .await?;
            assert!(result.is_err());
        }
        let empty = [(one.as_str(), Reply::Complete(200, r#"{"data":[]}"#))];
        let result = serve("api-key", &empty, async |url| discover(&url, &keys, &one, true).await).await??;
        assert!(result.is_empty());
        let echo = serde_json::to_vec(&json!({"data":[{"id":"brain","model":two}]}))?;
        assert!(parse(&echo, &keys).is_err());
        Ok(())
    }

    fn azure() -> AzureProvider {
        AzureProvider {
            endpoint: ENDPOINT.into(),
            key: new_id(),
            region: "eastus".into(),
            deployments: vec![Deployment {
                name: "brain".into(),
                model: "small".into(),
            }],
            set_ms: 1,
        }
    }

    #[test]
    fn e3642_only_the_same_azure_resource_retains_its_models() {
        let mut next = azure();
        next.deployments.clear();
        let mut other = next.clone();
        other.region = "westus".into();
        retain_list(&mut other, Some(azure()));
        assert!(other.deployments.is_empty());
        other.region = next.region.clone();
        other.endpoint = "https://another.openai.azure.com".into();
        retain_list(&mut other, Some(azure()));
        assert!(other.deployments.is_empty());
        retain_list(&mut next, Some(azure()));
        assert_eq!(next.deployments.len(), 1);
        assert!(deployments_url(ENDPOINT).is_some());
        assert!(deployments_url(&other.endpoint).is_some());
        for endpoint in [
            "https://other.invalid",
            "https://a.b.openai.azure.com",
            "https://a.openai.azure.com.example.org",
            "http://a.openai.azure.com",
        ] {
            assert!(deployments_url(endpoint).is_none());
        }
    }

    #[test]
    fn e3642_recheck_key_priority_and_resource_before_storing_a_discovery() -> ResultTest {
        let temp = tempfile::tempdir()?;
        let paths = Paths::new(temp.path());
        std::fs::create_dir(paths.state())?;
        let mut file = ProvidersFile {
            azure: Some(azure()),
            ..Default::default()
        };
        file.write(&paths)?;
        let backup = new_id();
        let other = new_id();
        let write_order = |first: bool| -> ResultTest {
            let order = if first {
                vec![backup.as_str(), "primary"]
            } else {
                vec!["primary", backup.as_str()]
            };
            let vault = json!({"keys":[],"pools":[{
                "provider_id":AZURE,"endpoint":ENDPOINT,"primary_name":"","order":order,
                "backups":[{"key_id":backup,"name":"Other","value":other,"set_ms":1}]
            }]});
            crate::voice::write_state_file(&paths, &paths.vault_file(), &serde_json::to_vec(&vault)?)?;
            Ok(())
        };
        write_order(true)?;
        let load = || -> Result<Snapshot, Box<dyn std::error::Error>> { Ok(Snapshot::load(&paths, ENDPOINT)?.ok_or("missing snapshot")?) };
        let models = || -> Result<usize, Box<dyn std::error::Error>> {
            Ok(ProvidersFile::for_update(&paths)?.azure.ok_or("missing")?.deployments.len())
        };
        let first = load()?;
        assert!(first.keys == pair(&other, &first.azure.key));
        write_order(false)?;
        first.apply(&paths, Vec::new())?;
        assert_eq!(models()?, 1);
        let replaced = load()?;
        file.azure = Some(azure());
        file.write(&paths)?;
        replaced.apply(&paths, Vec::new())?;
        assert_eq!(models()?, 1);
        let current = load()?;
        file.openrouter = Some(KeyProvider { key: new_id(), set_ms: 1 });
        file.write(&paths)?;
        current.apply(&paths, Vec::new())?;
        assert_eq!(models()?, 0);
        assert!(ProvidersFile::for_update(&paths)?.openrouter.is_some());
        let removed = load()?;
        file.azure = None;
        file.write(&paths)?;
        removed.apply(&paths, azure().deployments)?;
        assert!(ProvidersFile::for_update(&paths)?.azure.is_none());
        Ok(())
    }
}
