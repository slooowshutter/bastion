//! Redis discovery reads only the workspace's dotenv files. The app gets
//! an opaque selection and the endpoint, never the address as written.

use std::net::{Ipv4Addr, Ipv6Addr};
use std::path::Path;

use bastion_core::Secret;
use bastion_core::limits::{DATA_CONNECTIONS_MAX, REBUILD_FOLDERS, REDIS_DEFAULT_PORT};
use bastion_protocol::{ids::new_id, pb};
use bastion_store::ProjectRow;
use rustix::fs::{AtFlags, FileType, statat};
use rustls::pki_types::DnsName;
use tracing::warn;

use super::super::{address, env_file::EnvFile, finder};
use crate::files;
use crate::helpers::{open_below, open_folder};

#[derive(Clone, PartialEq)]
pub(crate) struct Source {
    pub(crate) info: pb::RedisSource,
    pub(crate) username: Option<Secret>,
    pub(crate) password: Option<Secret>,
}

impl Source {
    /// Each walk assigns fresh handles, including when rechecking a selection.
    pub(crate) fn matches(&self, other: &Self) -> bool {
        let mut info = other.info.clone();
        info.source_id.clone_from(&self.info.source_id);
        self.info == info && self.username == other.username && self.password == other.password
    }
}

#[derive(Debug, thiserror::Error)]
enum Invalid {
    #[error("invalid Redis URL syntax")]
    Syntax,
    #[error("invalid Redis credentials")]
    Credentials,
    #[error("invalid Redis host")]
    Host,
    #[error("remote Redis requires TLS")]
    Cleartext,
    #[error("invalid Redis database number")]
    Database,
    #[error(transparent)]
    Address(#[from] address::AddressError),
}

/// Blocking like the SQL finder. Occurrences never merge, even if they point
/// to the same database. A malformed file cannot flood the log with errors.
pub(crate) fn discover(folder: &Path, project: &ProjectRow) -> (Vec<Source>, bool) {
    let mut sources = Vec::new();
    let mut full = false;
    let mut warned = false;
    let cut = finder::visit_env(folder, project, |path, env| {
        if full || !safe_origin(path) {
            return;
        }
        for (key, value) in env.values() {
            match parse(value, path, key) {
                Ok(None) => {}
                Ok(Some(source)) => {
                    if sources.len() == DATA_CONNECTIONS_MAX {
                        full = true;
                        break;
                    }
                    sources.push(source);
                }
                Err(error) => {
                    if !warned {
                        warn!(%error, "invalid Redis sources skipped");
                        warned = true;
                    }
                }
            }
        }
    });
    (sources, cut || full)
}

/// Paths appear next to a host. Do not let URL syntax or invisible direction
/// changes turn an env file label into something that looks like an address.
fn safe_origin(path: &str) -> bool {
    !path.contains(['\\', '@', ':', '%', '#', '?', '=']) && !path.chars().any(|c| {
        c.is_control()
            || matches!(
                c,
                '\u{00ad}' | '\u{061c}' | '\u{180e}' | '\u{200b}'..='\u{200f}' | '\u{2028}'..='\u{202e}'
                    | '\u{2060}'..='\u{2064}' | '\u{2066}'..='\u{2069}' | '\u{feff}' | '\u{fff9}'..='\u{fffb}' | '\u{e0000}'..='\u{e007f}'
            )
    })
}

/// Recheck only the variable selected from the last walk. A suffixed file
/// can also depend on its own folder's .env through dotenv expansion.
pub(crate) fn unchanged(folder: &Path, project: &ProjectRow, source: &Source) -> bool {
    let Some(origin) = source.info.source.as_ref() else {
        return false;
    };
    let path = origin.path.as_str();
    let (parent, name) = path.rsplit_once('/').unwrap_or(("", path));
    if !finder::is_env_file(name) || !safe_origin(path) || files::check_path(path).is_err() {
        return false;
    }
    let Some(bytes) = checked_env(folder, project, path) else {
        return false;
    };
    let beside = if name != ".env" && bytes.windows(2).any(|pair| pair == b"${") {
        let other = if parent.is_empty() {
            ".env".to_string()
        } else {
            format!("{parent}/.env")
        };
        checked_env(folder, project, &other).map(|data| EnvFile::read(&data, None))
    } else {
        None
    };
    let file = EnvFile::read(&bytes, beside.as_ref());
    let Some((key, value)) = file.values().iter().find(|(key, _)| key == &origin.key) else {
        return false;
    };
    match parse(value, path, key) {
        Ok(Some(current)) => source.matches(&current),
        Ok(None) => false,
        Err(error) => {
            warn!(%error, "invalid Redis source after discovery");
            false
        }
    }
}

/// read_file allows links within the workspace, while walk_folder never
/// visits them. A direct recheck must not follow a substituted link either.
fn checked_env(folder: &Path, project: &ProjectRow, path: &str) -> Option<Vec<u8>> {
    let check = || -> std::io::Result<_> {
        let mut parent = open_folder(folder)?;
        let mut parts = path.split('/').peekable();
        while let Some(part) = parts.next() {
            if parts.peek().is_none() {
                let seen = statat(parent, part, AtFlags::SYMLINK_NOFOLLOW)?;
                return Ok(FileType::from_raw_mode(seen.st_mode)
                    .is_file()
                    .then_some((seen.st_dev, seen.st_ino)));
            }
            if REBUILD_FOLDERS.contains(&part)
                || project.settings.rebuildable.iter().any(|entry| {
                    if entry.contains('/') {
                        path.strip_prefix(entry).is_some_and(|rest| rest.starts_with('/'))
                    } else {
                        entry == part
                    }
                })
            {
                return Ok(None);
            }
            parent = open_below(parent, part, None)?;
        }
        Ok(None)
    };
    let identity = || match check() {
        Ok(id) => id,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => None,
        Err(error) => {
            warn!(cause = ?error.kind(), "could not recheck a Redis env file");
            None
        }
    };
    let before = identity()?;
    let bytes = finder::read_small(folder, project, path)?;
    (before == identity()?).then_some(bytes)
}

fn parse(value: &str, path: &str, key: &str) -> Result<Option<Source>, Invalid> {
    let Some((scheme, rest)) = value.split_once("://") else {
        return Ok(None);
    };
    let tls = scheme.eq_ignore_ascii_case("rediss");
    if !tls && !scheme.eq_ignore_ascii_case("redis") && !scheme.eq_ignore_ascii_case("valkey") {
        return Ok(None);
    }
    // The dotenv reader replaces malformed UTF-8 with U+FFFD. Never send
    // credentials repaired that way, or accept a query or fragment.
    if rest.contains(['?', '#', '\\', char::REPLACEMENT_CHARACTER]) || rest.chars().any(|c| c.is_control() || c.is_whitespace()) {
        return Err(Invalid::Syntax);
    }
    let (authority, database) = rest.split_once('/').unwrap_or((rest, ""));
    let database = if database.is_empty() {
        0
    } else if database.bytes().all(|b| b.is_ascii_digit()) {
        database.parse::<u32>().map_err(|_| Invalid::Database)?
    } else {
        return Err(Invalid::Database);
    };
    let (username, password, endpoint) = match authority.split_once('@') {
        Some((auth, endpoint)) => {
            let (user, pass) = auth.split_once(':').ok_or(Invalid::Credentials)?;
            if pass.is_empty() || pass.contains(':') || endpoint.contains('@') {
                return Err(Invalid::Credentials);
            }
            let user = (!user.is_empty()).then(|| credential(user)).transpose()?;
            (user, Some(credential(pass)?), endpoint)
        }
        None => (None, None, authority),
    };
    let (host, port) = host_port(endpoint)?;
    let local = address::is_loopback(&host);
    if !tls && !local {
        return Err(Invalid::Cleartext);
    }
    let source = finder::source(path, key);
    let tag = finder::tag_of(std::slice::from_ref(&source), local);
    Ok(Some(Source {
        info: pb::RedisSource {
            source_id: new_id(),
            host,
            port: u32::from(port),
            tls,
            database,
            tag: tag as i32,
            source: Some(source),
        },
        username,
        password,
    }))
}

fn host_port(endpoint: &str) -> Result<(String, u16), Invalid> {
    let (host, port) = if let Some(inner) = endpoint.strip_prefix('[') {
        let (host, suffix) = inner.split_once(']').ok_or(Invalid::Host)?;
        host.parse::<Ipv6Addr>().map_err(|_| Invalid::Host)?;
        let port = if suffix.is_empty() {
            None
        } else {
            Some(suffix.strip_prefix(':').ok_or(Invalid::Host)?)
        };
        (host, port)
    } else {
        let (host, port) = endpoint.split_once(':').map_or((endpoint, None), |(host, port)| (host, Some(port)));
        if host.parse::<Ipv4Addr>().is_err() && (!host.is_ascii() || host.contains('_') || DnsName::try_from(host).is_err()) {
            return Err(Invalid::Host);
        }
        (host, port)
    };
    Ok((
        host.to_ascii_lowercase(),
        port.map(address::read_port).transpose()?.unwrap_or(REDIS_DEFAULT_PORT),
    ))
}

fn credential(raw: &str) -> Result<Secret, Invalid> {
    // The shared decoder deliberately leaves broken escapes intact for
    // Postgres. Redis accepts escaped separators but no malformed escapes.
    if raw
        .split('%')
        .skip(1)
        .any(|s| !s.as_bytes().get(..2).is_some_and(|pair| pair.iter().all(u8::is_ascii_hexdigit)))
    {
        return Err(Invalid::Credentials);
    }
    let decoded = address::decode(raw)?;
    if decoded.chars().any(char::is_control) {
        return Err(Invalid::Credentials);
    }
    Ok(Secret::new(decoded))
}

#[cfg(test)]
mod tests {
    use super::*;
    use bastion_protocol::ids::is_lower_uuid;
    use std::fs;
    use std::os::unix::fs::symlink;

    fn project(folder: &Path) -> ProjectRow {
        ProjectRow {
            project_id: new_id(),
            organization_id: new_id(),
            name: "Test".into(),
            kind: pb::ProjectKind::Folder,
            origin_url: String::new(),
            main_path: folder.to_string_lossy().into_owned(),
            settings: pb::ProjectSettings::default(),
            branch_prefix: String::new(),
            created_ms: 1,
            chief: false,
        }
    }

    #[test]
    fn e3990_only_loopback_or_tls_and_well_formed_urls() {
        for value in [
            "redis://",
            "redis://127.0.0.2",
            "redis://127.1",
            "valkey://cache.example",
            "redis://localhost.example",
            "redis://[::ffff:127.0.0.1]",
            "redis://[::1]123",
            "redis://::1",
            "redis://[localhost]",
            "redis://localhost:0",
            "redis://localhost:",
            "redis://localhost:+1",
            "redis://localhost:65536",
            "redis://localhost/-1",
            "redis://localhost/1/2",
            "redis://localhost/4294967296",
            "redis://localhost/?db=1",
            "redis://localhost#fragment",
            "redis://localhost/PING",
            "redis:///tmp/cache.sock",
            "rediss://cache,host",
            "rediss://.example",
            "rediss://two..example",
            "rediss://bad_label.example",
            "rediss://bad-.example",
            "rediss://hôte.example",
            "rediss://127.0.0.999",
            "rediss://[::1",
            "rediss://[::1]:",
            "rediss://cache%2Eexample",
            "redis://user@localhost",
            "redis://user:@localhost",
            "redis://:x:y@localhost",
            "redis://:x@@localhost",
            "redis://:a b@localhost",
            "redis://:%@localhost",
            "redis://:%3@localhost",
            "redis://:%0Z@localhost",
            "redis://:%FF@localhost",
            "redis://:%00@localhost",
            "redis://:%0D%0A@localhost",
            "redis://%C2%85:x@localhost",
        ] {
            assert!(parse(value, ".env", "CACHE").is_err());
        }
        for value in ["redis+unix:///socket", "http://localhost", "valkeys://cache.example"] {
            assert!(matches!(parse(value, ".env", "CACHE"), Ok(None)));
        }
    }

    #[test]
    fn e3990_sources_in_file_order_distinct_handles_and_secrets_stay_local() -> std::io::Result<()> {
        let temp = tempfile::tempdir()?;
        let root = temp.path().canonicalize()?;
        let mut project = project(&root);
        project.settings.rebuildable.push("cache".into());
        for folder in ["cache", "node_modules", ".git", "service"] {
            fs::create_dir(root.join(folder))?;
        }
        for path in [
            "cache/.env",
            "node_modules/.env",
            ".git/.env",
            ".env.template",
            "compose.yaml",
            "data.db",
        ] {
            fs::write(root.join(path), "A=redis://localhost")?;
        }
        symlink(root.join("cache/.env"), root.join(".env.link"))?;
        let generated = new_id();
        fs::write(
            root.join(".env"),
            format!("A=redis://localhost\nB=valkey://127.0.0.1/\nA=redis://[::1]:1234/42\nC=redis://:{generated}@localhost\n"),
        )?;
        fs::write(
            root.join("service/.env.production"),
            format!("export Z=\"REDISS://test%40example:{generated}%3A%2F%3D@Cache.Example/4294967295\"\n"),
        )?;
        fs::write(
            root.join("service/.env.local"),
            "ANY=rediss://[2001:db8::1]\nX=rediss://192.0.2.1/2",
        )?;
        let (sources, cut) = discover(&root, &project);
        assert!(!cut);
        assert_eq!(sources.len(), 6);
        let keys: Vec<_> = sources
            .iter()
            .filter_map(|s| s.info.source.as_ref().map(|origin| origin.key.as_str()))
            .collect();
        assert_eq!(keys, ["A", "B", "C", "ANY", "X", "Z"]);
        assert_eq!(sources[0].info.host, "::1");
        assert_eq!(sources[0].info.port, 1234);
        assert_eq!(sources[0].info.database, 42);
        assert_eq!(sources[1].info.port, u32::from(REDIS_DEFAULT_PORT));
        assert_eq!(sources[1].info.database, 0);
        assert_eq!(sources[1].info.tag, pb::DataTag::Local as i32);
        assert!(!sources[1].info.tls && sources[1].password.is_none());
        assert!(sources[2].username.is_none() && sources[2].password.as_ref().is_some_and(|s| s.expose() == generated));
        assert_eq!(sources[3].info.tag, pb::DataTag::Remote as i32);
        assert_eq!(sources[3].info.host, "2001:db8::1");
        let secure = &sources[5];
        assert!(secure.info.tls && secure.info.host == "cache.example");
        assert_eq!(secure.info.database, u32::MAX);
        assert_eq!(secure.info.tag, pb::DataTag::Production as i32);
        assert!(secure.username.as_ref().is_some_and(|s| s.expose() == "test@example"));
        assert!(secure.password.as_ref().is_some_and(|s| s.expose() == format!("{generated}:/=")));
        let (next, _) = discover(&root, &project);
        assert_eq!(next.len(), sources.len());
        for (one, two) in sources.iter().zip(next) {
            assert!(is_lower_uuid(&one.info.source_id));
            assert_ne!(one.info.source_id, two.info.source_id);
            assert!(one.matches(&two));
            let shown = format!("{:?}", one.info);
            assert!(!shown.contains(&generated) && !shown.contains("test@") && !shown.contains("://"));
        }
        Ok(())
    }

    #[test]
    fn e3990_reread_only_the_selected_source_and_expansion_file() -> std::io::Result<()> {
        let temp = tempfile::tempdir()?;
        let root = temp.path().canonicalize()?;
        let mut project = project(&root);
        let service = root.join("service");
        fs::create_dir(&service)?;
        let base = service.join(".env");
        let selected = service.join(".env.local");
        let original = new_id();
        let data = "CACHE=redis://user:${VALUE}@localhost/3";
        fs::write(&base, format!("VALUE={original}"))?;
        fs::write(&selected, data)?;
        fs::write(root.join(".env"), "OTHER=redis://localhost")?;
        let (found, _) = discover(&root, &project);
        assert_eq!(found.len(), 2);
        let source = &found[1];
        super::super::super::env_file::READS.with(|n| n.set(0));
        assert!(unchanged(&root, &project, source));
        super::super::super::env_file::READS.with(|n| assert_eq!(n.get(), 2));
        fs::write(&base, format!("VALUE={}", new_id()))?;
        assert!(!unchanged(&root, &project, source));
        fs::write(&base, format!("VALUE={original}"))?;
        for changed in [
            data.replace("CACHE", "OTHER"),
            data.replace("user", "other"),
            data.replace("/3", "/4"),
        ] {
            fs::write(&selected, changed)?;
            assert!(!unchanged(&root, &project, source));
        }
        fs::remove_file(&selected)?;
        assert!(!unchanged(&root, &project, source));
        fs::write(service.join("copy"), data)?;
        symlink("copy", &selected)?;
        assert!(!unchanged(&root, &project, source));
        fs::remove_file(&selected)?;
        fs::write(&selected, data)?;
        fs::rename(&service, root.join("elsewhere"))?;
        symlink("elsewhere", &service)?;
        assert!(!unchanged(&root, &project, source));
        fs::remove_file(&service)?;
        fs::rename(root.join("elsewhere"), &service)?;
        project.settings.rebuildable.push("service".into());
        assert!(!unchanged(&root, &project, source));
        Ok(())
    }

    #[test]
    fn e3990_skip_unsafe_env_labels_during_discovery_and_recheck() -> std::io::Result<()> {
        let temp = tempfile::tempdir()?;
        let root = temp.path().canonicalize()?;
        let project = project(&root);
        fs::write(root.join(".env"), "CACHE=redis://localhost")?;
        let (mut clean, _) = discover(&root, &project);
        assert_eq!(clean.len(), 1);
        for path in [
            ".env.user@host",
            ".env.host:123",
            ".env.a=b",
            ".env.bad%20",
            ".env.\u{202e}reversed",
            ".env.\u{200b}hidden",
        ] {
            fs::write(root.join(path), "CACHE=redis://localhost")?;
            clean[0].info.source = Some(finder::source(path, "CACHE"));
            assert!(!unchanged(&root, &project, &clean[0]));
        }
        assert_eq!(discover(&root, &project).0.len(), 1);
        Ok(())
    }

    #[test]
    fn e3990_occurrences_are_separate_and_cut_only_when_needed() -> std::io::Result<()> {
        let temp = tempfile::tempdir()?;
        let root = temp.path().canonicalize()?;
        let project = project(&root);
        let mut lines = String::new();
        for index in 0..DATA_CONNECTIONS_MAX {
            lines.push_str(&format!("CACHE_{index}=redis://localhost\n"));
        }
        fs::write(root.join(".env"), lines)?;
        let (sources, cut) = discover(&root, &project);
        assert_eq!(sources.len(), DATA_CONNECTIONS_MAX);
        assert!(!cut);
        assert!(!sources[0].matches(&sources[1]));
        fs::write(root.join(".env.more"), "EXTRA=redis://localhost")?;
        let (sources, cut) = discover(&root, &project);
        assert_eq!(sources.len(), DATA_CONNECTIONS_MAX);
        assert!(cut);
        Ok(())
    }
}
