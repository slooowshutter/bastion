//! Card E20. The copy list (CONTRACTS-2.md section 6.1, "The copy list").
//! Only the disk: the caller asked git which paths it tracks.

use std::collections::BTreeSet;
use std::path::{Path, PathBuf};

use bastion_core::EngineError;
use bastion_core::limits::{COPY_FILE_MAX_BYTES, COPY_FILES_MAX};
use bastion_protocol::pb::ErrorCode;
use tracing::warn;

use crate::helpers::{is_in_the_way, open_below, open_folder, temp_beside, write_via_at};

/// Folder names that a command can build again (ARCHITECTURE.md 22.6). The
/// copy list never searches inside them. The list is `REBUILD_FOLDERS`.
pub const REBUILDABLE_DEFAULT: [&str; 11] = bastion_core::limits::REBUILD_FOLDERS;

/// What one copy step works with. Every path is relative, with `/`.
#[derive(Debug, Clone, Default)]
pub struct CopyOptions {
    /// The patterns of `copy_list`.
    pub patterns: Vec<String>,
    /// Folder names that the search does not enter, at any depth: the
    /// default list plus `rebuildable` of the project. `.git` is never
    /// entered, whatever this list holds.
    pub skip_names: Vec<String>,
    /// The shared folders of the project: paths from the top of the main
    /// folder that the search does not enter.
    pub shared_folders: Vec<String>,
    /// The paths that git tracks in the worktree. Such a path is never copied.
    pub tracked: BTreeSet<String>,
    /// False: a file that exists in the worktree stays. True (`copy_again`):
    /// it is replaced, unless git tracks it.
    pub replace: bool,
}

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct CopyReport {
    /// The relative paths that were copied, sorted.
    pub copied: Vec<String>,
    /// Files over `COPY_FILE_MAX_BYTES` that were left out, sorted.
    pub too_big: Vec<String>,
    /// Paths of the worktree that hold something that is not a plain file,
    /// sorted. Nothing was written there.
    pub left_alone: Vec<String>,
}

/// True when the relative path matches the pattern: `*` is any run of
/// characters except `/`, `?` is one character except `/`, and nothing
/// else is special. A pattern with no `/` is compared with the file name
/// alone. A pattern with a `/` is compared with the whole path.
pub fn matches(pattern: &str, relative_path: &str) -> bool {
    let target = if pattern.contains('/') {
        relative_path
    } else {
        relative_path.rsplit('/').next().unwrap_or(relative_path)
    };
    let pattern: Vec<char> = pattern.chars().collect();
    let target: Vec<char> = target.chars().collect();
    glob(&pattern, &target)
}

/// `*` and `?` never cross a `/`. The characters are compared as characters.
fn glob(pattern: &[char], text: &[char]) -> bool {
    let (mut pi, mut ti) = (0usize, 0usize);
    let mut star: Option<usize> = None;
    let mut mark = 0usize;
    while ti < text.len() {
        // A pattern `*` is always a star, also where the text has a literal `*`.
        if pi < pattern.len() && pattern[pi] == '*' {
            star = Some(pi);
            mark = ti;
            pi += 1;
        } else if pi < pattern.len() && (pattern[pi] == text[ti] || (pattern[pi] == '?' && text[ti] != '/')) {
            pi += 1;
            ti += 1;
        } else if let Some(star_index) = star {
            // The star cannot take a `/`.
            if text[mark] == '/' {
                return false;
            }
            mark += 1;
            ti = mark;
            pi = star_index + 1;
        } else {
            return false;
        }
    }
    while pi < pattern.len() && pattern[pi] == '*' {
        pi += 1;
    }
    pi == pattern.len()
}

/// A plain file of the main folder that a pattern picked.
struct Found {
    relative: String,
    source: PathBuf,
    size: u64,
    permissions: std::fs::Permissions,
}

/// Copies every plain file of `main` that matches a pattern to the same
/// relative path of `worktree`, by the rules of the contract. The place in the
/// worktree is looked at without following a link: anything there that is not
/// a plain file (a link, also a broken one, or a folder) is left alone, also
/// with `replace`, and goes into `left_alone`; so does a path with a link or a
/// file on the way to it, which would lead out of the worktree. A copy is written as a new file
/// beside its target and renamed over it, never into an open old file. A file keeps
/// its mode, and folders that are missing are made. A symbolic link is never
/// copied and never followed, also when it is a folder.
///
/// More than `COPY_FILES_MAX` files to copy: `LIMIT_EXCEEDED`, and
/// nothing is copied. A file that cannot be read or written: `INTERNAL`
/// with the path and the cause.
pub fn copy_files(main: &Path, worktree: &Path, options: &CopyOptions) -> Result<CopyReport, EngineError> {
    let mut found = Vec::new();
    collect(main, "", options, &mut found)?;

    let mut report = CopyReport::default();
    let mut to_copy: Vec<&Found> = Vec::new();
    for item in &found {
        if !options.patterns.iter().any(|pattern| matches(pattern, &item.relative)) {
            continue;
        }
        if options.tracked.contains(&item.relative) {
            continue;
        }
        if item.size > COPY_FILE_MAX_BYTES {
            warn!(path = %item.relative, "copy list: file over the size limit, left out");
            report.too_big.push(item.relative.clone());
            continue;
        }
        if !no_link_on_the_way(worktree, &item.relative)? {
            warn!(path = %item.relative, "copy list: a folder on the way in the worktree is a link or a file, left alone");
            report.left_alone.push(item.relative.clone());
            continue;
        }
        match std::fs::symlink_metadata(worktree.join(&item.relative)) {
            Ok(metadata) if metadata.file_type().is_file() => {
                if options.replace {
                    to_copy.push(item);
                }
            }
            Ok(_) => {
                warn!(path = %item.relative, "copy list: the worktree holds something that is not a plain file, left alone");
                report.left_alone.push(item.relative.clone());
            }
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => {
                to_copy.push(item);
            }
            Err(error) => return Err(EngineError::internal(&item.relative, error)),
        }
    }

    if to_copy.len() > COPY_FILES_MAX {
        return Err(EngineError::new(
            ErrorCode::LimitExceeded,
            format!("copy list holds {} files, over the limit of {COPY_FILES_MAX}", to_copy.len()),
        ));
    }

    for item in to_copy {
        if copy_one(worktree, item)? {
            report.copied.push(item.relative.clone());
        } else {
            warn!(path = %item.relative, "copy list: a folder on the way in the worktree became a link or a file, left alone");
            report.left_alone.push(item.relative.clone());
        }
    }

    report.copied.sort();
    report.too_big.sort();
    report.left_alone.sort();
    Ok(report)
}

/// True when no folder on the way from `worktree` to the last part of
/// `relative` is a link or a file: `create_dir_all` and `rename` would
/// follow a linked folder out of the worktree. A missing folder is fine:
/// `copy_one` makes it.
fn no_link_on_the_way(worktree: &Path, relative: &str) -> Result<bool, EngineError> {
    let mut here = worktree.to_path_buf();
    let mut parts = relative.split('/').peekable();
    while let Some(part) = parts.next() {
        if parts.peek().is_none() {
            break;
        }
        here.push(part);
        match std::fs::symlink_metadata(&here) {
            Ok(metadata) if metadata.is_dir() => {}
            Ok(_) => return Ok(false),
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => return Ok(true),
            Err(error) => return Err(EngineError::internal(relative, error)),
        }
    }
    Ok(true)
}

/// Walks the main folder with `read_dir`, never following a link: a folder
/// is entered only when it is not `.git`, not in `skip_names` and not a
/// shared folder. A non-UTF-8 name is left out with no error.
fn collect(dir: &Path, base: &str, options: &CopyOptions, found: &mut Vec<Found>) -> Result<(), EngineError> {
    let entries = std::fs::read_dir(dir).map_err(|error| EngineError::internal(display(base), error))?;
    for entry in entries {
        let entry = entry.map_err(|error| EngineError::internal(display(base), error))?;
        let Some(name) = utf8_name(&entry.file_name()).map(str::to_string) else {
            continue;
        };
        let relative = if base.is_empty() { name.clone() } else { format!("{base}/{name}") };
        let file_type = entry.file_type().map_err(|error| EngineError::internal(&relative, error))?;
        if file_type.is_dir() {
            if name == ".git"
                || options.skip_names.iter().any(|skip| skip == &name)
                || options.shared_folders.iter().any(|shared| shared == &relative)
            {
                continue;
            }
            collect(&entry.path(), &relative, options, found)?;
        } else if file_type.is_file() {
            let metadata = entry.metadata().map_err(|error| EngineError::internal(&relative, error))?;
            found.push(Found {
                relative,
                source: entry.path(),
                size: metadata.len(),
                permissions: metadata.permissions(),
            });
        }
        // A link of any kind is neither copied nor followed.
    }
    Ok(())
}

/// Copies one file to a new file beside its target and renames it over the
/// target, so that the target itself is never opened. The folders on the
/// way are opened one by one with no link followed, and made when missing,
/// so a link put there after the look of `copy_files` never takes the file
/// or a new folder out of the worktree: false, the file is left alone. The
/// new file goes away when a step fails.
fn copy_one(worktree: &Path, item: &Found) -> Result<bool, EngineError> {
    let failed = |error: std::io::Error| EngineError::internal(&item.relative, error);
    let (parents, name) = item.relative.rsplit_once('/').unwrap_or(("", &item.relative));
    let mut folder = open_folder(worktree).map_err(failed)?;
    for part in parents.split('/').filter(|part| !part.is_empty()) {
        folder = match open_below(&folder, part, Some(0o777)) {
            Ok(below) => below,
            Err(error) if is_in_the_way(&error) => return Ok(false),
            Err(error) => return Err(failed(error)),
        };
    }
    let temp = temp_beside(Path::new(name));
    let temp = temp.to_string_lossy();
    let mut source = std::fs::File::open(&item.source).map_err(failed)?;
    write_via_at(&folder, &temp, name, 0o600, |file| {
        std::io::copy(&mut source, file)?;
        file.set_permissions(item.permissions.clone())
    })
    .map_err(failed)?;
    Ok(true)
}

/// A relative path for an error message; the top of the main folder is `.`.
fn display(base: &str) -> &str {
    if base.is_empty() { "." } else { base }
}

/// The name of an entry as text, or `None` when it is not UTF-8. A name that
/// is not text is left out with no error.
fn utf8_name(name: &std::ffi::OsStr) -> Option<&str> {
    name.to_str()
}

#[cfg(test)]
mod tests {
    use std::os::unix::fs::PermissionsExt;
    use std::path::{Path, PathBuf};

    use super::*;

    fn options(patterns: &[&str]) -> CopyOptions {
        CopyOptions {
            patterns: patterns.iter().map(|pattern| pattern.to_string()).collect(),
            skip_names: REBUILDABLE_DEFAULT.iter().map(|name| name.to_string()).collect(),
            ..Default::default()
        }
    }

    fn two_folders() -> (tempfile::TempDir, PathBuf, PathBuf) {
        let dir = tempfile::tempdir().expect("temp dir");
        let (main, worktree) = (dir.path().join("main"), dir.path().join("w"));
        std::fs::create_dir_all(&main).expect("main");
        std::fs::create_dir_all(&worktree).expect("worktree");
        (dir, main, worktree)
    }

    fn write(path: &Path, text: &str) {
        if let Some(parent) = path.parent() {
            std::fs::create_dir_all(parent).expect("folders");
        }
        std::fs::write(path, text).expect("write");
    }

    #[test]
    fn bug_a_literal_star_in_a_file_name_hides_the_pattern_star() {
        assert!(matches("*a", "*ba"));
        assert!(matches("*", "*b"));
        assert!(matches(".env*", ".env*x"));
    }

    #[test]
    fn e20_a_star_at_both_ends_and_in_the_middle() {
        assert!(matches("*x*", "abcxd"));
        assert!(matches("*x*", "x"));
        assert!(!matches("*x*", "abc"));
        assert!(matches("a/*/c", "a/b/c"));
        assert!(!matches("a/*/c", "a/b/d/c"));
        assert!(matches("*.env.*", ".env.local"));
        assert!(!matches("a/*", "a"));
    }

    #[test]
    fn e20_a_folder_of_the_main_folder_that_cannot_be_read_is_internal() {
        let (_dir, main, worktree) = two_folders();
        let locked = main.join("locked");
        write(&locked.join(".env"), "A=1\n");
        std::fs::set_permissions(&locked, std::fs::Permissions::from_mode(0o000)).expect("mode");
        let error = copy_files(&main, &worktree, &options(&[".env*"])).expect_err("unreadable");
        std::fs::set_permissions(&locked, std::fs::Permissions::from_mode(0o755)).expect("restore mode");
        assert_eq!(error.code, ErrorCode::Internal);
        assert!(error.message.contains("locked"), "{}", error.message);
    }

    #[test]
    fn e20_a_file_name_that_is_not_utf8_is_left_out() {
        use std::os::unix::ffi::OsStrExt;

        let (_dir, main, worktree) = two_folders();
        write(&main.join(".env"), "A=1\n");
        let weird = std::ffi::OsStr::from_bytes(b".env.\xff");
        assert_eq!(utf8_name(weird), None);
        // The APFS of this Mac refuses a name that is not UTF-8, so the disk
        // cannot hold one here. Where it can (Linux), the whole walk leaves
        // the file out: `collect` skips every name that is not text.
        if std::fs::write(main.join(weird), "x\n").is_ok() {
            let report = copy_files(&main, &worktree, &options(&[".env*", "*"])).expect("copy");
            assert_eq!(report.copied, [".env"]);
        }
    }

    #[test]
    fn e20_a_pattern_that_names_a_folder_copies_nothing() {
        let (_dir, main, worktree) = two_folders();
        write(&main.join("config/local.json"), "{}\n");
        let report = copy_files(&main, &worktree, &options(&["config"])).expect("copy");
        assert!(report.copied.is_empty());
        assert!(!worktree.join("config").exists());
    }

    /// Fix wave "work", item 3: a link to a folder higher up in the path of
    /// the worktree (tracked, or made by an agent) is left alone: nothing is
    /// written or made outside the worktree through it.
    #[test]
    fn fix_work_a_linked_folder_on_the_way_is_never_written_through() {
        let (dir, main, worktree) = two_folders();
        let outside = dir.path().join("outside");
        std::fs::create_dir_all(&outside).expect("outside");
        write(&main.join("conf/.env"), "A=1\n");
        write(&main.join("deep/sub/.env"), "B=2\n");
        write(&main.join("real/.env"), "C=3\n");
        std::os::unix::fs::symlink(&outside, worktree.join("conf")).expect("link");
        std::os::unix::fs::symlink(&outside, worktree.join("deep")).expect("link");
        for replace in [false, true] {
            let report = copy_files(
                &main,
                &worktree,
                &CopyOptions {
                    replace,
                    ..options(&[".env"])
                },
            )
            .expect("copy");
            assert_eq!(report.copied, ["real/.env"]);
            assert_eq!(report.left_alone, ["conf/.env", "deep/sub/.env"]);
            let written: Vec<_> = std::fs::read_dir(&outside).expect("outside").collect();
            assert!(written.is_empty(), "{written:?}");
        }
        assert_eq!(std::fs::read_to_string(worktree.join("real/.env")).expect("copied"), "C=3\n");
    }

    /// The lead's finding 6: a folder on the way that became a link after
    /// the look of `copy_files` leaves the file alone; no folder is made
    /// through the link and nothing is written there. The old code made the
    /// folders through the link and failed the whole copy as `INTERNAL`.
    #[test]
    fn fix_agents_engine_a_link_put_on_the_way_leaves_the_file_alone() {
        let (dir, main, worktree) = two_folders();
        write(&main.join("a/b/c.txt"), "C\n");
        let outside = dir.path().join("outside");
        std::fs::create_dir(&outside).expect("outside");
        std::os::unix::fs::symlink(&outside, worktree.join("a")).expect("link");
        let metadata = std::fs::metadata(main.join("a/b/c.txt")).expect("metadata");
        let item = Found {
            relative: "a/b/c.txt".into(),
            source: main.join("a/b/c.txt"),
            size: metadata.len(),
            permissions: metadata.permissions(),
        };
        assert!(!copy_one(&worktree, &item).expect("no error"), "left alone");
        assert_eq!(std::fs::read_dir(&outside).expect("read").count(), 0);
        // A folder that is missing is made, and the file is copied.
        std::fs::remove_file(worktree.join("a")).expect("unlink");
        assert!(copy_one(&worktree, &item).expect("copied"));
        assert_eq!(std::fs::read_to_string(worktree.join("a/b/c.txt")).expect("read"), "C\n");
    }
}
