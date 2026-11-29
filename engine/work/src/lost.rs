//! Card E45 (lead). The lost list of an archive (CONTRACTS-6.md 7.3): what
//! a checkpoint made now would not keep, and what no other rule keeps. And
//! the choices of the owner for it (7.4).
//!
//! Only the disk and bytes that git printed: `archive.rs` runs git. Not
//! async: the caller decides on which thread it runs (the exception to
//! rule 9 of AGENTS.md, as for `copy.rs`).

use std::collections::{BTreeMap, BTreeSet};
use std::ffi::OsStr;
use std::os::unix::ffi::OsStrExt;
use std::path::{Path, PathBuf};

use bastion_core::EngineError;
use bastion_core::limits::{LOST_LIST_BYTES, LOST_LIST_MAX, REBUILD_FOLDERS};
use bastion_protocol::pb;
use bastion_protocol::pb::{LostChoice, LostWhy};
use prost::Message;

use crate::copy::matches;
use crate::moves::{same_bytes, tree_bytes};

/// The path of the entry that stands for the rest of a long list.
pub const REST: &str = "…";

/// One lost entry.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Lost {
    /// The path as git printed it, relative to the worktree. A folder ends
    /// with `/`.
    pub raw: Vec<u8>,
    /// The same as text, for the client and for the choices. A name that
    /// is not UTF-8 has replacement characters.
    pub path: String,
    pub bytes: u64,
    pub why: LostWhy,
}

impl Lost {
    /// The place of the entry on the disk, relative to the worktree.
    pub fn relative(&self) -> PathBuf {
        PathBuf::from(OsStr::from_bytes(self.raw.strip_suffix(b"/").unwrap_or(&self.raw)))
    }
}

/// The first part of a path: `data` for `data/big.bin` and for `data/`.
pub fn top_of(path: &str) -> &str {
    path.split('/').next().unwrap_or(path)
}

/// What git printed, for `entries`.
pub struct Printed<'a> {
    /// `git status --porcelain=v2 -z --ignored=matching
    /// --untracked-files=normal --no-renames --ignore-submodules=all`.
    pub status: &'a [u8],
    /// `git ls-tree -r -l -z <the worktree tree>`.
    pub tree: &'a [u8],
    /// `git ls-files --cached --others --exclude-standard --eol -z`.
    pub eol: &'a [u8],
    /// True when a checkout writes CRLF into a text file with no `eol`
    /// attribute (`core.autocrlf` true, or `core.eol` crlf).
    pub crlf_out: bool,
    /// What the worktree tree left out (`checkpoint::worktree_tree_all`).
    pub left_out: &'a [Vec<u8>],
}

/// The lost list of a worktree, and the top names of its worktree tree.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct LostList {
    /// Every entry, sorted by `path`. `page` cuts it for a client.
    pub entries: Vec<Lost>,
    /// The first part of every path that the worktree tree holds.
    pub tree_tops: BTreeSet<String>,
}

/// True when a part of the path is a folder that a build makes again
/// (`REBUILD_FOLDERS` and `rebuildable` of the project): left out at any
/// depth, when git ignores it.
fn rebuilt(path: &[u8], settings: &pb::ProjectSettings) -> bool {
    path.split(|byte| *byte == b'/').any(|part| {
        REBUILD_FOLDERS.iter().any(|name| name.as_bytes() == part) || settings.rebuildable.iter().any(|name| name.as_bytes() == part)
    })
}

/// The folders under `dir` that hold a `.git` of their own and that
/// nothing in `covered` names: git reads no such folder as a repository
/// (its `HEAD` is broken, a clone stopped in the middle), so it walks past
/// its `.git`, and neither the tree nor `git status` holds what is in it.
/// No link is followed, and no covered folder is entered.
fn stray_repositories(dir: &Path, relative: &[u8], covered: &BTreeSet<Vec<u8>>, found: &mut Vec<Vec<u8>>) {
    let Ok(entries) = std::fs::read_dir(dir) else { return };
    for entry in entries.flatten() {
        if !entry.file_type().is_ok_and(|kind| kind.is_dir()) {
            continue;
        }
        let name = entry.file_name();
        let mut child = relative.to_vec();
        if !child.is_empty() {
            child.push(b'/');
        }
        child.extend_from_slice(name.as_bytes());
        // The git folder of the worktree itself is a file, and `.git` of
        // a folder below is looked at from its parent.
        if name.as_bytes() == b".git" || covered.contains(&child) {
            continue;
        }
        if std::fs::symlink_metadata(entry.path().join(".git")).is_ok() {
            found.push(child);
        } else {
            stray_repositories(&entry.path(), &child, covered, found);
        }
    }
}

/// The lost entries of a worktree (7.3), sorted by path.
pub fn entries(worktree: &Path, main: &Path, settings: &pb::ProjectSettings, printed: &Printed<'_>) -> LostList {
    let mut found: BTreeMap<Vec<u8>, (u64, LostWhy)> = BTreeMap::new();
    let on_disk = |raw: &[u8]| worktree.join(OsStr::from_bytes(raw.strip_suffix(b"/").unwrap_or(raw)));
    let mut tree_tops = BTreeSet::new();
    // What a folder walk must not enter: every folder that an entry or a
    // rule already speaks for.
    let mut covered: BTreeSet<Vec<u8>> = BTreeSet::new();

    // How git read each file: `i/<ends> w/<ends> attr/<attributes>`, a tab, the path.
    let mut ends: BTreeMap<&[u8], &[u8]> = BTreeMap::new();
    for record in printed.eol.split(|byte| *byte == 0) {
        if let Some(tab) = record.iter().position(|byte| *byte == b'\t') {
            ends.insert(&record[tab + 1..], &record[..tab]);
        }
    }
    // True when a checkout of the tree writes the bytes that the file has
    // now, though its blob has another size: a file with CRLF whose
    // checkout writes CRLF again.
    let comes_back = |path: &[u8]| {
        let Some(read) = ends.get(path).map(|read| String::from_utf8_lossy(read)) else {
            return false;
        };
        let crlf_out = read.contains("eol=crlf") || (!read.contains("eol=lf") && printed.crlf_out);
        read.split_whitespace().any(|field| field == "w/crlf") && crlf_out
    };

    for record in printed.tree.split(|byte| *byte == 0).filter(|record| !record.is_empty()) {
        let Some(tab) = record.iter().position(|byte| *byte == b'\t') else {
            continue;
        };
        let path = &record[tab + 1..];
        let top = path.split(|byte| *byte == b'/').next().unwrap_or(path);
        tree_tops.insert(String::from_utf8_lossy(top).into_owned());
        let about = String::from_utf8_lossy(&record[..tab]);
        let mut about = about.split_whitespace();
        let (mode, size) = (about.next().unwrap_or(""), about.nth(2).unwrap_or(""));
        if mode == "160000" {
            // A folder that is a git repository of its own: the tree has
            // it as a link with no content. A link whose folder holds no
            // repository (a submodule that was never fetched) has nothing
            // to lose.
            covered.insert(path.to_vec());
            if std::fs::symlink_metadata(on_disk(path).join(".git")).is_ok() {
                let mut folder = path.to_vec();
                folder.push(b'/');
                found.insert(folder, (tree_bytes(&on_disk(path)), LostWhy::NestedRepo));
            }
        } else if let (true, Ok(size)) = (mode.starts_with("100"), size.parse::<u64>()) {
            // A file whose bytes in the tree are not its bytes on the
            // disk: git changed its line ends, or a filter changed it. A
            // restore would write the bytes of the tree.
            let Ok(meta) = std::fs::symlink_metadata(on_disk(path)) else {
                continue;
            };
            if meta.file_type().is_file() && meta.len() != size && !comes_back(path) {
                found.insert(path.to_vec(), (meta.len(), LostWhy::ChangedBytes));
            }
        }
    }
    // What the tree left out: a file that is too big, or a repository
    // with no commit yet (`sub/`).
    for path in printed.left_out {
        let Ok(meta) = std::fs::symlink_metadata(on_disk(path)) else {
            continue;
        };
        if path.ends_with(b"/") {
            found.insert(path.clone(), (tree_bytes(&on_disk(path)), LostWhy::NestedRepo));
        } else {
            found.insert(path.clone(), (meta.len(), LostWhy::TooLarge));
        }
    }

    // What git ignores: one record for each file, or for each folder that
    // an ignore rule names.
    for record in printed.status.split(|byte| *byte == 0) {
        let Some(path) = record.strip_prefix(b"! ") else { continue };
        let place = on_disk(path);
        let Ok(meta) = std::fs::symlink_metadata(&place) else { continue };
        let bare = path.strip_suffix(b"/").unwrap_or(path);
        covered.insert(bare.to_vec());
        let name = bare.rsplit(|byte| *byte == b'/').next().unwrap_or(bare);
        // Only here: a folder that git ignores and that has the name of a
        // build folder is made again. A file that git shows as its own
        // work is never left out for a name.
        if bare == b".context" || name.starts_with(b".bastion-write-") || rebuilt(bare, settings) {
            continue;
        }
        let text = std::str::from_utf8(bare).ok();
        // The link to a shared folder: the folder itself is in the main folder.
        let shared = text.is_some_and(|text| settings.shared_folders.iter().any(|entry| entry == text));
        if shared && meta.file_type().is_symlink() {
            continue;
        }
        // A file of the copy list: the restore copies the master again.
        let copied = text.filter(|text| meta.file_type().is_file() && settings.copy_list.iter().any(|pattern| matches(pattern, text)));
        let why = match copied {
            Some(text) => {
                // A master that cannot be read, or that is not there: the
                // bytes of the workspace are the only ones.
                if same_bytes(&place, &main.join(text)).unwrap_or(false) {
                    continue;
                }
                LostWhy::ChangedCopy
            }
            None => LostWhy::Ignored,
        };
        found.insert(path.to_vec(), (tree_bytes(&place), why));
    }

    // A `.git` on the disk that nothing above speaks for.
    covered.extend(found.keys().map(|raw| raw.strip_suffix(b"/").unwrap_or(raw).to_vec()));
    let mut stray = Vec::new();
    stray_repositories(worktree, b"", &covered, &mut stray);
    for mut folder in stray {
        let bytes = tree_bytes(&on_disk(&folder));
        folder.push(b'/');
        found.insert(folder, (bytes, LostWhy::NestedRepo));
    }

    let mut entries: Vec<Lost> = found
        .into_iter()
        .map(|(raw, (bytes, why))| Lost {
            path: String::from_utf8_lossy(&raw).into_owned(),
            raw,
            bytes,
            why,
        })
        .collect();
    entries.sort_by(|a, b| a.path.cmp(&b.path));
    LostList { entries, tree_tops }
}

/// The attributes with which git can change the bytes of a file on their
/// way into the repository, other than its line ends (decision 37).
pub(crate) const FILTER_ATTRIBUTES: [&str; 3] = ["filter", "ident", "working-tree-encoding"];

/// The files of `git ls-tree -r -l -z`, those of a mode `100…`: the path,
/// the blob and its size.
pub(crate) fn tree_files(tree: &[u8]) -> Vec<(&[u8], String, u64)> {
    let mut files = Vec::new();
    for record in tree.split(|byte| *byte == 0) {
        let Some(tab) = record.iter().position(|byte| *byte == b'\t') else {
            continue;
        };
        let about = String::from_utf8_lossy(&record[..tab]);
        let mut about = about.split_whitespace();
        let (mode, blob, size) = (about.next().unwrap_or(""), about.nth(1).unwrap_or(""), about.next().unwrap_or(""));
        if let (true, Ok(size)) = (mode.starts_with("100"), size.parse::<u64>()) {
            files.push((&record[tab + 1..], blob.to_string(), size));
        }
    }
    files
}

/// The paths that `git check-attr -z` printed with an attribute that is
/// set (`<path> NUL <attribute> NUL <value> NUL`, a value other than
/// `unspecified` and `unset`).
pub(crate) fn attributed(printed: &[u8]) -> BTreeSet<&[u8]> {
    let fields: Vec<&[u8]> = printed.split(|byte| *byte == 0).collect();
    fields
        .as_chunks::<3>()
        .0
        .iter()
        .filter(|[_, _, value]| *value != b"unspecified" && *value != b"unset")
        .map(|[path, _, _]| *path)
        .collect()
}

/// Adds a `CHANGED_BYTES` entry for each path of `changed` that the list
/// does not name yet: a file whose bytes on the disk are not the bytes of
/// its blob, though its size can be the same (a filter changed it). The
/// list stays sorted.
pub(crate) fn add_changed(list: &mut LostList, worktree: &Path, changed: &[Vec<u8>]) {
    let named: BTreeSet<Vec<u8>> = list.entries.iter().map(|entry| entry.raw.clone()).collect();
    for raw in changed {
        if named.contains(raw) {
            continue;
        }
        let Ok(meta) = std::fs::symlink_metadata(worktree.join(OsStr::from_bytes(raw))) else {
            continue;
        };
        list.entries.push(Lost {
            path: String::from_utf8_lossy(raw).into_owned(),
            raw: raw.clone(),
            bytes: meta.len(),
            why: LostWhy::ChangedBytes,
        });
    }
    list.entries.sort_by(|a, b| a.path.cmp(&b.path));
}

/// How many entries of the sorted list a client gets before the entry `…`:
/// at most `LOST_LIST_MAX`, and at most `LOST_LIST_BYTES` when encoded.
pub fn shown(entries: &[Lost]) -> usize {
    let mut bytes = 0;
    for (index, entry) in entries.iter().enumerate() {
        // The field number and the length before each entry.
        bytes += as_pb(entry).encoded_len() + 4;
        if index >= LOST_LIST_MAX || bytes > LOST_LIST_BYTES {
            return index;
        }
    }
    entries.len()
}

fn as_pb(entry: &Lost) -> pb::LostFile {
    pb::LostFile {
        path: entry.path.clone(),
        bytes: entry.bytes,
        why: entry.why as i32,
        count: 0,
    }
}

/// `lost` of an `archive_preview`: the entries that `shown` counts, then
/// one entry `…` for the rest, with their count and their bytes.
pub fn page(entries: &[Lost]) -> Vec<pb::LostFile> {
    let cut = shown(entries);
    let mut page: Vec<pb::LostFile> = entries[..cut].iter().map(as_pb).collect();
    if cut < entries.len() {
        page.push(pb::LostFile {
            path: REST.to_string(),
            bytes: entries[cut..].iter().map(|entry| entry.bytes).sum(),
            why: LostWhy::Unspecified as i32,
            count: (entries.len() - cut) as u32,
        });
    }
    page
}

/// The choices of an archive as the store keeps them: the path of an
/// entry, and what happens to it.
pub type Choices = Vec<(String, LostChoice)>;

/// The choices of a command against the lost list of now, before anything
/// changes (7.4): each entry that the client saw has one choice, no choice
/// names another path, and the entry `…` is kept. `INVALID_ARGUMENT`
/// otherwise.
pub fn check_choices(entries: &[Lost], sent: &[pb::ArchiveChoice]) -> Result<Choices, EngineError> {
    let cut = shown(entries);
    let mut choices: BTreeMap<&str, LostChoice> = BTreeMap::new();
    for choice in sent {
        let wanted = match LostChoice::try_from(choice.choice) {
            Ok(LostChoice::Unspecified) | Err(_) => {
                return Err(EngineError::invalid(format!(
                    "the choice for \"{}\" is not MOVE_TO_SHARED, KEEP or DELETE",
                    choice.path
                )));
            }
            Ok(wanted) => wanted,
        };
        if choices.insert(&choice.path, wanted).is_some() {
            return Err(EngineError::invalid(format!("\"{}\" has two choices", choice.path)));
        }
    }
    for entry in &entries[..cut] {
        if !choices.contains_key(entry.path.as_str()) {
            return Err(EngineError::invalid(format!("\"{}\" has no choice", entry.path)));
        }
    }
    let rest = cut < entries.len();
    for (path, wanted) in &choices {
        let known = match *path {
            REST => rest,
            path => entries[..cut].iter().any(|entry| entry.path == path),
        };
        if !known {
            return Err(EngineError::invalid(format!("\"{path}\" is not an entry of the lost list")));
        }
        if *path == REST && *wanted != LostChoice::Keep {
            return Err(EngineError::invalid("the entry \"…\" can only be kept"));
        }
    }
    if rest && !choices.contains_key(REST) {
        return Err(EngineError::invalid("\"…\" has no choice"));
    }
    Ok(choices.into_iter().map(|(path, wanted)| (path.to_string(), wanted)).collect())
}

/// The choice of each entry of the lost list of now (7.4 step 4), from the
/// choices that the owner made for the list of the preview. A choice whose
/// entry is gone is left out. An entry with no choice is kept when the
/// choice `…` covers it: it sorts after every path that the owner chose
/// for. `Err` with the path of an entry that no choice covers: a file came
/// after the preview.
pub fn resolve(entries: &[Lost], choices: &Choices) -> Result<Choices, String> {
    // A list can hold many thousands of entries: one look for each.
    let named: BTreeMap<&str, LostChoice> = choices.iter().map(|(path, wanted)| (path.as_str(), *wanted)).collect();
    let rest = named.contains_key(REST);
    let last_named = named.keys().copied().filter(|path| *path != REST).max();
    let mut resolved = Vec::new();
    for entry in entries {
        let wanted = match named.get(entry.path.as_str()) {
            Some(wanted) => *wanted,
            None if rest && last_named.is_none_or(|last| entry.path.as_str() > last) => LostChoice::Keep,
            None => return Err(entry.path.clone()),
        };
        resolved.push((entry.path.clone(), wanted));
    }
    Ok(resolved)
}

/// The rules of `MOVE_TO_SHARED` that the lists alone decide (7.4): the
/// entry is not `CHANGED_COPY`, the worktree tree holds no path under its
/// top, and every entry under that top has the same choice. `resolved` has
/// one choice for each entry. The answer is the top of each such choice.
pub fn shared_tops(list: &LostList, resolved: &Choices) -> Result<BTreeSet<String>, EngineError> {
    let named: BTreeMap<&str, LostChoice> = resolved.iter().map(|(path, wanted)| (path.as_str(), *wanted)).collect();
    let moves = |entry: &Lost| named.get(entry.path.as_str()) == Some(&LostChoice::MoveToShared);
    // The first entry under each top that does not move.
    let mut stays: BTreeMap<&str, &Lost> = BTreeMap::new();
    for entry in list.entries.iter().filter(|entry| !moves(entry)) {
        stays.entry(top_of(&entry.path)).or_insert(entry);
    }
    let mut tops = BTreeSet::new();
    for entry in list.entries.iter().filter(|entry| moves(entry)) {
        let top = top_of(&entry.path);
        if entry.why == LostWhy::ChangedCopy {
            return Err(EngineError::invalid(format!(
                "\"{}\" is a changed copy of a file of the main folder: it cannot move to a shared folder",
                entry.path
            )));
        }
        if list.tree_tops.contains(top) {
            return Err(EngineError::invalid(format!(
                "\"{top}\" holds files that git tracks or that a checkpoint keeps: it cannot become a shared folder"
            )));
        }
        if let Some(other) = stays.get(top) {
            return Err(EngineError::invalid(format!(
                "\"{}\" is under \"{top}\" too: every entry under a folder that becomes shared has the same choice",
                other.path
            )));
        }
        tops.insert(top.to_string());
    }
    Ok(tops)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn lost(path: &str) -> Lost {
        Lost {
            raw: path.as_bytes().to_vec(),
            path: path.to_string(),
            bytes: 10,
            why: LostWhy::Ignored,
        }
    }

    fn choice(path: &str, choice: LostChoice) -> pb::ArchiveChoice {
        pb::ArchiveChoice {
            path: path.to_string(),
            choice: choice as i32,
        }
    }

    fn write(path: &Path, text: &str) {
        std::fs::create_dir_all(path.parent().expect("parent")).expect("folders");
        std::fs::write(path, text).expect("write");
    }

    #[test]
    fn e45_a_long_list_ends_with_one_entry_for_the_rest() {
        let many: Vec<Lost> = (0..LOST_LIST_MAX + 5).map(|n| lost(&format!("f{n:05}.log"))).collect();
        let page = page(&many);
        assert_eq!(page.len(), LOST_LIST_MAX + 1);
        let rest = page.last().expect("the rest");
        assert_eq!((rest.path.as_str(), rest.count, rest.bytes), (REST, 5, 50));
        assert_eq!(page[0].path, "f00000.log");
        // Long paths: the bytes cut the list before the count does.
        let long: Vec<Lost> = (0..900).map(|n| lost(&format!("{}/{n:04}", "d".repeat(600)))).collect();
        let cut = shown(&long);
        assert!(cut < 900 && cut > 500, "{cut}");
        let page = super::page(&long);
        let encoded = pb::ArchivePreview {
            lost: page.clone(),
            ..Default::default()
        }
        .encoded_len();
        assert!(encoded <= LOST_LIST_BYTES + 1_024, "{encoded}");
        assert_eq!(page.last().expect("the rest").count as usize, 900 - cut);
        // A short list has no such entry.
        assert_eq!(super::page(&many[..3]).len(), 3);
    }

    #[test]
    fn e45_the_choices_must_fit_the_list() {
        let list = [lost("a.log"), lost("data/")];
        let keep_both = [choice("a.log", LostChoice::Keep), choice("data/", LostChoice::Delete)];
        let fine = check_choices(&list, &keep_both).expect("fine");
        assert_eq!(
            fine,
            vec![("a.log".to_string(), LostChoice::Keep), ("data/".to_string(), LostChoice::Delete)]
        );
        let refused = |sent: &[pb::ArchiveChoice]| {
            let error = check_choices(&list, sent).expect_err("refused");
            assert_eq!(error.code, pb::ErrorCode::InvalidArgument, "{error}");
            error.message
        };
        assert_eq!(refused(&keep_both[..1]), "\"data/\" has no choice");
        let mut more = keep_both.to_vec();
        more.push(choice("other", LostChoice::Keep));
        assert_eq!(refused(&more), "\"other\" is not an entry of the lost list");
        // No rest in this list: a choice for it names no entry.
        more[2] = choice(REST, LostChoice::Keep);
        assert_eq!(refused(&more), "\"…\" is not an entry of the lost list");
        more[2] = choice("a.log", LostChoice::Delete);
        assert_eq!(refused(&more), "\"a.log\" has two choices");
        more.truncate(2);
        more[0].choice = 0;
        assert!(refused(&more).contains("is not MOVE_TO_SHARED, KEEP or DELETE"));
        more[0].choice = 99;
        assert!(refused(&more).contains("is not MOVE_TO_SHARED, KEEP or DELETE"));
        // Nothing lost: no choice is fine, and any choice is refused.
        assert!(check_choices(&[], &[]).expect("empty").is_empty());
        assert!(check_choices(&[], &keep_both[..1]).is_err());
    }

    #[test]
    fn e45_the_rest_of_a_long_list_can_only_be_kept() {
        let many: Vec<Lost> = (0..LOST_LIST_MAX + 2).map(|n| lost(&format!("f{n:05}.log"))).collect();
        let mut sent: Vec<pb::ArchiveChoice> = many[..LOST_LIST_MAX]
            .iter()
            .map(|entry| choice(&entry.path, LostChoice::Delete))
            .collect();
        assert_eq!(check_choices(&many, &sent).expect_err("no rest").message, "\"…\" has no choice");
        for wrong in [LostChoice::Delete, LostChoice::MoveToShared] {
            sent.push(choice(REST, wrong));
            let error = check_choices(&many, &sent).expect_err("refused");
            assert_eq!(error.code, pb::ErrorCode::InvalidArgument);
            assert_eq!(error.message, "the entry \"…\" can only be kept");
            sent.pop();
        }
        // A choice for an entry that the client did not see.
        sent.push(choice(REST, LostChoice::Keep));
        sent.push(choice(&many[LOST_LIST_MAX].path, LostChoice::Delete));
        assert!(
            check_choices(&many, &sent)
                .expect_err("hidden")
                .message
                .ends_with("is not an entry of the lost list")
        );
        sent.pop();
        let choices = check_choices(&many, &sent).expect("fine");
        // Each hidden entry is kept, never deleted.
        let resolved = resolve(&many, &choices).expect("resolved");
        assert_eq!(resolved.len(), many.len());
        assert!(resolved[LOST_LIST_MAX..].iter().all(|(_, wanted)| *wanted == LostChoice::Keep));
        assert!(resolved[..LOST_LIST_MAX].iter().all(|(_, wanted)| *wanted == LostChoice::Delete));
    }

    #[test]
    fn e45_a_file_that_came_after_the_preview_has_no_choice() {
        let choices: Choices = vec![
            ("b.log".to_string(), LostChoice::Delete),
            ("gone.log".to_string(), LostChoice::Keep),
        ];
        // The entry of a choice is gone: it is left out.
        assert_eq!(
            resolve(&[lost("b.log")], &choices).expect("resolved"),
            vec![("b.log".to_string(), LostChoice::Delete)]
        );
        assert_eq!(resolve(&[lost("b.log"), lost("new.log")], &choices), Err("new.log".to_string()));
        // With a rest, only a path after the last chosen one is covered.
        let mut with_rest = choices.clone();
        with_rest.push((REST.to_string(), LostChoice::Keep));
        assert_eq!(
            resolve(&[lost("a-new.log"), lost("b.log")], &with_rest),
            Err("a-new.log".to_string())
        );
        assert_eq!(
            resolve(&[lost("b.log"), lost("z.log")], &with_rest).expect("covered"),
            vec![("b.log".to_string(), LostChoice::Delete), ("z.log".to_string(), LostChoice::Keep)]
        );
    }

    #[test]
    fn e45_the_rules_of_a_move_to_a_shared_folder() {
        let mut list = LostList {
            entries: vec![lost("data/"), lost("logs/a.log"), lost("logs/b.log"), lost("src/gen.log")],
            tree_tops: ["src".to_string(), "README.md".to_string()].into(),
        };
        list.entries[2].why = LostWhy::ChangedCopy;
        let with = |moved: &[&str]| -> Choices {
            list.entries
                .iter()
                .map(|entry| {
                    let wanted = if moved.contains(&entry.path.as_str()) {
                        LostChoice::MoveToShared
                    } else {
                        LostChoice::Keep
                    };
                    (entry.path.clone(), wanted)
                })
                .collect()
        };
        assert_eq!(shared_tops(&list, &with(&["data/"])).expect("fine"), ["data".to_string()].into());
        assert!(shared_tops(&list, &with(&[])).expect("none").is_empty());
        let refused = |moved: &[&str]| {
            let error = shared_tops(&list, &with(moved)).expect_err("refused");
            assert_eq!(error.code, pb::ErrorCode::InvalidArgument);
            error.message
        };
        assert!(refused(&["src/gen.log"]).starts_with("\"src\" holds files that git tracks"));
        assert!(refused(&["logs/a.log"]).starts_with("\"logs/b.log\" is under \"logs\" too"));
        assert!(refused(&["logs/a.log", "logs/b.log"]).contains("changed copy"));
    }

    #[test]
    fn e45_what_git_printed_becomes_the_lost_list() {
        let dir = tempfile::tempdir().expect("temp");
        let (worktree, main) = (dir.path().join("w"), dir.path().join("main"));
        let settings = pb::ProjectSettings {
            copy_list: vec![".env*".to_string()],
            shared_folders: vec!["data".to_string(), "real".to_string()],
            rebuildable: vec!["gen".to_string()],
            ..Default::default()
        };
        write(&main.join(".env"), "SECRET=1\n");
        write(&main.join(".env.same"), "same\n");
        write(&main.join("data/shared.bin"), "shared");
        write(&worktree.join(".env"), "SECRET=2\n");
        write(&worktree.join(".env.same"), "same\n");
        write(&worktree.join(".env.new"), "only here\n");
        write(&worktree.join(".context/notes.md"), "notes");
        write(&worktree.join("build/out/o.bin"), "12345");
        write(&worktree.join("build/out/p.bin"), "123");
        write(&worktree.join("top.log"), "log");
        write(&worktree.join(".bastion-write-123"), "half");
        write(&worktree.join("node_modules/m/i.js"), "js");
        write(&worktree.join("pkg/node_modules/m/i.js"), "js");
        write(&worktree.join("pkg/gen/x"), "x");
        write(&worktree.join("big.bin"), "pretend that this is big");
        write(&worktree.join("target/huge.bin"), "big, and built again");
        write(&worktree.join("sub/.git/HEAD"), "ref");
        write(&worktree.join("sub/s.txt"), "s");
        write(&worktree.join("fresh/.git/HEAD"), "ref");
        std::fs::create_dir_all(worktree.join("module")).expect("a submodule that was never fetched");
        // `real` is named as a shared folder, and is a real folder here.
        write(&worktree.join("real/file"), "real");
        std::os::unix::fs::symlink(main.join("data"), worktree.join("data")).expect("link");
        let status = [
            "1 .M N... 100644 100644 100644 aaa bbb README.md",
            "? fresh/",
            "? sub/",
            "! .context/",
            "! .env",
            "! .env.new",
            "! .env.same",
            "! .bastion-write-123",
            "! build/",
            "! data",
            "! gone.log",
            "! node_modules/",
            "! pkg/gen/",
            "! pkg/node_modules/",
            "! real/",
            "! top.log",
            "",
        ]
        .join("\0");
        // What the tree holds with other bytes than the disk: a file with
        // CRLF that comes back with LF, and one whose checkout writes CRLF.
        write(&worktree.join("README.md"), "# readme\n");
        write(&worktree.join("export.csv"), "a,b\r\n1,2\r\n");
        write(&worktree.join("windows.bat"), "echo\r\n");
        // A `.git` that git could not read: nothing that git printed names it.
        write(&worktree.join("vendor/lib/.git/objects/ab/cdef"), "an object");
        write(&worktree.join("vendor/lib/code.c"), "code");
        // In a folder that git ignores and a build makes again: not looked at.
        write(&worktree.join("node_modules/dep/.git/HEAD"), "ref");
        let tree = [
            "100644 blob aaa       9\tREADME.md",
            "100644 blob eee       8\texport.csv",
            "100755 blob fff       5\twindows.bat",
            "160000 commit bbb       -\tsub",
            "160000 commit ccc       -\tmodule",
            "100644 blob ddd      10\tsrc/deep/a.rs",
            "100644 blob ggg       4\tvendor/lib/code.c",
            "",
        ]
        .join("\0");
        let eol = [
            "i/lf    w/lf    attr/text=auto        \tREADME.md",
            "i/      w/crlf  attr/text=auto        \texport.csv",
            "i/lf    w/crlf  attr/text eol=crlf    \twindows.bat",
            "",
        ]
        .join("\0");
        let left_out = [
            b"big.bin".to_vec(),
            b"fresh/".to_vec(),
            b"target/huge.bin".to_vec(),
            b"gone.bin".to_vec(),
        ];
        let first = entries(
            &worktree,
            &main,
            &settings,
            &Printed {
                status: status.as_bytes(),
                tree: tree.as_bytes(),
                eol: eol.as_bytes(),
                crlf_out: false,
                left_out: &left_out,
            },
        );
        let list = first.clone();
        let got: Vec<(&str, u64, LostWhy)> = list
            .entries
            .iter()
            .map(|entry| (entry.path.as_str(), entry.bytes, entry.why))
            .collect();
        assert_eq!(
            got,
            vec![
                (".env", 9, LostWhy::ChangedCopy),
                (".env.new", 10, LostWhy::ChangedCopy),
                ("big.bin", 24, LostWhy::TooLarge),
                ("build/", 8, LostWhy::Ignored),
                // Decision 37: git would write other bytes back (its line ends).
                ("export.csv", 10, LostWhy::ChangedBytes),
                ("fresh/", 3, LostWhy::NestedRepo),
                ("real/", 4, LostWhy::Ignored),
                ("sub/", 4, LostWhy::NestedRepo),
                // Too big, in a folder that git does not ignore: its name does not hide it.
                ("target/huge.bin", 20, LostWhy::TooLarge),
                ("top.log", 3, LostWhy::Ignored),
                ("vendor/lib/", 13, LostWhy::NestedRepo),
            ]
        );
        // With a checkout that writes CRLF, the file with CRLF comes back as it is.
        let list = entries(
            &worktree,
            &main,
            &settings,
            &Printed {
                status: status.as_bytes(),
                tree: tree.as_bytes(),
                eol: eol.as_bytes(),
                crlf_out: true,
                left_out: &left_out,
            },
        );
        assert!(list.entries.iter().all(|entry| entry.path != "export.csv"));
        let list = first;
        assert_eq!(list.entries[3].relative(), Path::new("build"));
        assert_eq!(
            list.tree_tops,
            ["README.md", "export.csv", "module", "src", "sub", "vendor", "windows.bat"]
                .into_iter()
                .map(str::to_string)
                .collect()
        );
        assert_eq!(top_of("data/big.bin"), "data");
        assert_eq!(top_of("data/"), "data");
        assert_eq!(top_of("top.log"), "top.log");
    }
}
