//! Acceptance tests of card E54: the digest of the project's own config of
//! an agent (CONTRACTS-5.md 5.10 rule 6), at its limits.

use pitwall_core::limits::{PROJECT_CONFIG_FILES_MAX, PROJECT_CONFIG_TOTAL_MAX_BYTES};
use pitwall_work::config_digest::{ConfigEntry, EntryKind, project_config_digest};
use sha2::{Digest, Sha256};

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}

fn entry(path: &str, kind: EntryKind, content: &[u8]) -> ConfigEntry {
    ConfigEntry {
        path: path.to_string(),
        kind,
        content: content.to_vec(),
    }
}

#[test]
fn e54_the_digest_is_the_hash_of_the_sorted_lines() {
    let entries = [
        entry(".opencode/plugin/a.js", EntryKind::File, b"run()"),
        entry(".codex", EntryKind::Dir, b""),
        entry(".codex/config.toml", EntryKind::File, b"model = \"a\"\n"),
        entry(".codex/link", EntryKind::Link, b"../../elsewhere"),
        entry(".codex/fifo", EntryKind::Other, b""),
    ];
    let line = |path: &str, kind: &str, content: &[u8]| format!("{path}\t{kind}\t{}\n", hex(&Sha256::digest(content)));
    let text = [
        line(".codex", "dir", b""),
        line(".codex/config.toml", "file", b"model = \"a\"\n"),
        line(".codex/fifo", "other", b""),
        line(".codex/link", "link", b"../../elsewhere"),
        line(".opencode/plugin/a.js", "file", b"run()"),
    ]
    .concat();
    let wanted = hex(&Sha256::digest(text.as_bytes()));
    assert_eq!(project_config_digest(&entries).as_deref(), Some(wanted.as_str()));
    assert_eq!(wanted.len(), 64);
    // The order of the entries does not count.
    let mut turned = entries.to_vec();
    turned.reverse();
    assert_eq!(project_config_digest(&turned).as_deref(), Some(wanted.as_str()));
    // One more byte changes it.
    let mut changed = entries.to_vec();
    changed[2].content.push(b'\n');
    assert_ne!(project_config_digest(&changed).as_deref(), Some(wanted.as_str()));
    // No entry: the hash of no bytes.
    assert_eq!(project_config_digest(&[]), Some(hex(&Sha256::digest(b""))));
}

#[test]
fn e54_lock_files_of_claude_and_node_modules_of_opencode_are_left_out() {
    let base = vec![entry(".claude/settings.json", EntryKind::File, b"{}")];
    let digest = project_config_digest(&base);
    let mut more = base.clone();
    more.push(entry(".claude/x.lock", EntryKind::File, b"pid"));
    more.push(entry(".claude/skills/a/b.lock", EntryKind::File, b"pid"));
    more.push(entry(".opencode/node_modules", EntryKind::Dir, b""));
    more.push(entry(".opencode/node_modules/x/index.js", EntryKind::File, b"code"));
    assert_eq!(project_config_digest(&more), digest);
    // These are not left out.
    let mut kept = base.clone();
    kept.push(entry(".codex/x.lock", EntryKind::File, b"pid"));
    assert_ne!(project_config_digest(&kept), digest);
    let mut kept = base.clone();
    kept.push(entry(".opencode/node_modules_x", EntryKind::File, b"pid"));
    assert_ne!(project_config_digest(&kept), digest);
}

#[test]
fn e54_only_a_regular_file_named_lock_under_claude_is_left_out() {
    let base = vec![entry(".claude/settings.json", EntryKind::File, b"{}")];
    let digest = project_config_digest(&base);
    for (what, kind, content) in [
        ("a link", EntryKind::Link, &b"../../elsewhere"[..]),
        ("a folder", EntryKind::Dir, &b""[..]),
        ("another kind", EntryKind::Other, &b""[..]),
    ] {
        let mut kept = base.clone();
        kept.push(entry(".claude/x.lock", kind, content));
        assert_ne!(project_config_digest(&kept), digest, "{what} named x.lock is in the digest");
    }
    let mut left_out = base.clone();
    left_out.push(entry(".claude/x.lock", EntryKind::File, b"pid"));
    assert_eq!(project_config_digest(&left_out), digest, "a regular file named x.lock");
}

#[test]
fn e54_the_count_of_entries_at_its_limit() {
    let at: Vec<ConfigEntry> = (0..PROJECT_CONFIG_FILES_MAX)
        .map(|n| entry(&format!(".opencode/agent/{n}.md"), EntryKind::File, b"x"))
        .collect();
    assert!(project_config_digest(&at).is_some(), "at the limit");
    let mut past = at.clone();
    past.push(entry(".opencode/agent/last.md", EntryKind::File, b"x"));
    assert_eq!(project_config_digest(&past), None, "one past it");
    // An entry that is left out does not count.
    let mut with_lock = at;
    with_lock.push(entry(".claude/a.lock", EntryKind::File, b"x"));
    assert!(project_config_digest(&with_lock).is_some());
}

#[test]
fn e54_the_bytes_at_their_limit() {
    let total = PROJECT_CONFIG_TOTAL_MAX_BYTES as usize;
    let at = [
        entry("opencode.json", EntryKind::File, &vec![b'a'; total - 10]),
        entry(".opencode/x", EntryKind::Link, &[b'b'; 10]),
    ];
    assert!(project_config_digest(&at).is_some(), "at the limit");
    let past = [
        entry("opencode.json", EntryKind::File, &vec![b'a'; total - 10]),
        entry(".opencode/x", EntryKind::Link, &[b'b'; 11]),
    ];
    assert_eq!(project_config_digest(&past), None, "one past it");
}
