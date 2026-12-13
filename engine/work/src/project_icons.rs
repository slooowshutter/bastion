//! Card E3201. The icons of a project (CONTRACTS-32.md sections 3 to 5): the
//! image files found in its main folder, one of them read, and the pick that
//! the host keeps. The engine reads headers only: it decodes no image, runs
//! no code of the project and makes no request to the internet.

use std::cmp::Ordering;
use std::collections::{HashMap, VecDeque};
use std::fmt::Display;
use std::io::Read;
use std::os::fd::{AsFd, OwnedFd};
use std::path::{Path, PathBuf};

use bastion_core::EngineError;
use bastion_core::limits::{
    PROJECT_ICON_FILE_MAX_BYTES, PROJECT_ICON_MAX_BYTES, PROJECT_ICON_MIN_SIDE, PROJECT_ICON_PATH_MAX, PROJECT_ICON_SIDE,
    PROJECT_ICON_SQUARE_RATIO, PROJECT_ICON_WALK_MAX, PROJECT_ICONS_MAX, PROJECTS_ICONS_TOTAL_MAX_BYTES, REBUILD_FOLDERS, TOOL_TIMEOUT,
};
use bastion_protocol::ids::new_id;
use bastion_protocol::pb::{self, ErrorCode, FoundIconKind as Kind};

use crate::engine::{Engine, now_ms};
use crate::files::revision;
use crate::helpers::{blocking, is_in_the_way, open_below, open_folder};
use crate::project_file;
use crate::tools::run_via_file;

/// The SHA-256 of the stock files (section 3): a template puts them in every
/// new project, so they are listed and never picked by itself.
const STOCK_ICONS: [&str; 2] = [
    // create-next-app's `app/favicon.ico`.
    "2b8ad2d33455a8f736fc3a8ebf8f0bdea8848ad4c0db48a2833bd0f9cd775932",
    // v0's `public/icon.svg`.
    "263f117c0c69a44d3206a5702105c178ebaa164bca325f3c3973a13bd948f1bf",
];

/// The files of a project of kind `GIT`: committed or not, never ignored.
const LS_FILES: [&str; 5] = ["ls-files", "-z", "--cached", "--others", "--exclude-standard"];

/// The first 8 bytes of every PNG.
const PNG_SIGNATURE: &[u8] = b"\x89PNG\r\n\x1a\n";

/// The image types of an ICNS that the engine knows, with their side in
/// pixels. The masks and the other types are not images of their own.
const ICNS_TYPES: [(&[u8; 4], u32); 22] = [
    (b"ICN#", 32),
    (b"is32", 16),
    (b"il32", 32),
    (b"ih32", 48),
    (b"it32", 128),
    (b"icp4", 16),
    (b"icp5", 32),
    (b"icp6", 64),
    (b"ic04", 16),
    (b"ic05", 32),
    (b"ic07", 128),
    (b"ic08", 256),
    (b"ic09", 512),
    (b"ic10", 1024),
    (b"ic11", 32),
    (b"ic12", 64),
    (b"ic13", 256),
    (b"ic14", 512),
    (b"icsb", 18),
    (b"icsB", 36),
    (b"sb24", 24),
    (b"SB24", 48),
];

impl Engine {
    /// `list_project_icons` (section 3): the image files of the project now,
    /// in the engine's order, at most `PROJECT_ICONS_MAX`, with `cut` when
    /// more were found. The files come from `git ls-files -z --cached
    /// --others --exclude-standard` (kind `GIT`, with the project's
    /// environment) or from a walk that follows no link and skips `.git`,
    /// hidden folders and `REBUILD_FOLDERS`, up to `PROJECT_ICON_WALK_MAX`
    /// files (kind `FOLDER`). A file above `PROJECT_ICON_FILE_MAX_BYTES`, or
    /// whose bytes are not its format, is skipped with a log line that names
    /// it and says why. `NOT_FOUND` for no such project;
    /// `FAILED_PRECONDITION` with the cause when the main folder is gone or
    /// `git ls-files` fails. Disk work runs off the async threads.
    pub(crate) async fn list_project_icons(&self, list: pb::ListProjectIcons) -> Result<pb::ProjectIconList, EngineError> {
        let row = self.project(&list.project_id)?;
        let main = PathBuf::from(&row.main_path);
        let at = main.clone();
        let folder =
            blocking(move || open_folder(&at).map_err(|error| precondition("the main folder of the project cannot be opened", error)))
                .await?;
        let paths = if row.kind == pb::ProjectKind::Git {
            let out = self.tmp_folder()?.join(format!("bastion-icons-{}", new_id()));
            let env = self.project_env(&row)?;
            let (done, listed) = run_via_file(&self.tools()?.git, &LS_FILES, &main, &env, TOOL_TIMEOUT, &out)
                .await
                .map_err(|error| precondition("git ls-files did not run", error))?;
            done.ok("git ls-files")
                .map_err(|error| precondition("the files of the project", error))?;
            // Only the paths that can be icons are kept from a list that can
            // name a million files.
            blocking(move || Ok(listed_paths(&listed))).await?
        } else {
            let project_id = row.project_id.clone();
            blocking(move || Ok(walk(&project_id, &main))).await?
        };
        let project_id = row.project_id.clone();
        let (icons, cut) = blocking(move || Ok(found_icons(&project_id, &folder, paths))).await?;
        Ok(pb::ProjectIconList {
            project_id: row.project_id,
            icons,
            cut,
        })
    }

    /// `read_project_icon_file` (section 4): the bytes of one image file of
    /// the project, as on disk. `INVALID_ARGUMENT` for a path that breaks the
    /// rule of section 4, a link on the way, or a file above
    /// `PROJECT_ICON_FILE_MAX_BYTES`; `NOT_FOUND` for no such project or
    /// file.
    pub(crate) async fn read_project_icon_file(&self, read: pb::ReadProjectIconFile) -> Result<pb::ProjectIconFile, EngineError> {
        let row = self.project(&read.project_id)?;
        check_path(&read.path)?;
        let main = PathBuf::from(&row.main_path);
        let path = read.path.clone();
        let data = blocking(move || {
            let folder = open_folder(&main)
                .map_err(|error| EngineError::not_found(format!("the main folder of the project cannot be opened: {error}")))?;
            read_below(&folder, &path).map_err(|why| match why {
                Unread::Missing | Unread::NotAFile => EngineError::not_found(format!("the project has no image file {path:?}: {why}")),
                Unread::Link | Unread::TooBig(_) => EngineError::invalid(format!("the file {path:?} is not read: {why}")),
                Unread::Failed(error) => EngineError::internal("an image file of the project", error),
            })
        })
        .await?;
        Ok(pb::ProjectIconFile {
            project_id: row.project_id,
            path: read.path,
            data,
        })
    }

    /// `set_project_icon` (section 5): checks the mix of `pick`, `source`,
    /// `image` and `looked` and the image, keeps the icon in the store,
    /// writes `"icon"` into `bastion.json` for a pick of a path when that
    /// file exists and can be read, and publishes the project
    /// (`project_upserted`) before it answers with it. `INVALID_ARGUMENT`
    /// for a wrong mix or image; `FAILED_PRECONDITION` for what a Mac found
    /// by itself after the owner picked; `LIMIT_EXCEEDED` when the images
    /// of the host would pass `PROJECTS_ICONS_TOTAL_MAX_BYTES`; `NOT_FOUND`
    /// for no such project.
    pub(crate) async fn set_project_icon(&self, set: pb::SetProjectIcon) -> Result<pb::Project, EngineError> {
        let row = self.project(&set.project_id)?;
        check_mix(&set)?;
        if !set.image.is_empty() {
            check_image(&set.image)?;
        }
        let pb::SetProjectIcon {
            pick,
            source,
            image,
            looked,
            ..
        } = set;
        // `letter` and `upload` have no extension: only a path passes.
        let file_pick = path_is_valid(&pick).then(|| pick.clone());
        let weight = image.len() as u64;
        let now = now_ms();
        // One call of the store, so that a pick of the owner cannot come
        // between the look at the kept pick and the write.
        self.store(|s| {
            let kept = s.project_icon(&row.project_id)?;
            if looked && !kept.pick.is_empty() {
                return Ok(Err(EngineError::new(
                    ErrorCode::FailedPrecondition,
                    "the owner picked an icon for this project meanwhile",
                )));
            }
            let total = s.project_icons_bytes_except(&row.project_id)? + weight;
            if total > PROJECTS_ICONS_TOTAL_MAX_BYTES as u64 {
                return Ok(Err(EngineError::new(
                    ErrorCode::LimitExceeded,
                    format!(
                        "the images of the projects of this host would weigh {total} bytes, more than {PROJECTS_ICONS_TOTAL_MAX_BYTES}"
                    ),
                )));
            }
            let looked_ms = match (looked, pick.is_empty()) {
                (true, _) => now,
                // A reset: a Mac looks again.
                (false, true) => 0,
                (false, false) => kept.looked_ms,
            };
            let icon = pb::ProjectIcon {
                pick,
                source,
                image,
                looked_ms,
                file_pick: String::new(),
            };
            s.set_project_icon(&row.project_id, &icon).map(Ok)
        })??;
        if let Some(path) = file_pick {
            let main = PathBuf::from(&row.main_path);
            // The store keeps the pick already. A file that cannot be read is
            // never written, and a write that fails leaves the pick as it is.
            if let Err(error) = blocking(move || project_file::write_icon(&main, &path)).await {
                tracing::warn!(project = %row.project_id, %error, "the pick of the icon was not written into the project file");
            }
        }
        Ok(self.publish_project(&row).await)
    }
}

/// The rule of a path of section 4: relative, with `/` between its parts,
/// at most `PROJECT_ICON_PATH_MAX` bytes, no empty part, no `.` or `..`
/// part, no `\` and no control character, and one of the extensions of
/// section 3.
pub(crate) fn path_is_valid(path: &str) -> bool {
    path.len() <= PROJECT_ICON_PATH_MAX
        && !path.contains('\\')
        && !path.chars().any(char::is_control)
        && path.split('/').all(|part| !part.is_empty() && part != "." && part != "..")
        && path
            .rsplit_once('.')
            .is_some_and(|(_, extension)| format_of(&extension.to_ascii_lowercase()).is_some())
}

/// `INVALID_ARGUMENT` for a path that breaks the rule of section 4.
fn check_path(path: &str) -> Result<(), EngineError> {
    if path_is_valid(path) {
        return Ok(());
    }
    if path.len() > PROJECT_ICON_PATH_MAX {
        return Err(EngineError::invalid(format!(
            "the path is longer than {PROJECT_ICON_PATH_MAX} bytes"
        )));
    }
    Err(EngineError::invalid(format!(
        "the path {path:?} is not the relative path of an image of the project"
    )))
}

/// The mixes of section 5. Every other one is `INVALID_ARGUMENT`.
fn check_mix(set: &pb::SetProjectIcon) -> Result<(), EngineError> {
    let image = !set.image.is_empty();
    let source = set.source.as_str();
    let valid = match (set.pick.as_str(), set.looked) {
        ("letter", false) | ("", false) => source.is_empty() && !image,
        ("upload", false) => source == "upload" && image,
        ("", true) => (source.is_empty() && !image) || (path_is_valid(source) && image),
        (pick, false) => path_is_valid(pick) && source == pick && image,
        (_, true) => false,
    };
    if valid {
        return Ok(());
    }
    Err(EngineError::invalid(
        "this pick, source, image and looked do not go together (CONTRACTS-32.md section 5)",
    ))
}

/// The image of section 5: a PNG, square in its `IHDR`, with a side from
/// `PROJECT_ICON_MIN_SIDE` to `PROJECT_ICON_SIDE`, at most
/// `PROJECT_ICON_MAX_BYTES`.
fn check_image(image: &[u8]) -> Result<(), EngineError> {
    if image.len() > PROJECT_ICON_MAX_BYTES {
        return Err(EngineError::invalid(format!(
            "the image has {} bytes, more than {PROJECT_ICON_MAX_BYTES}",
            image.len()
        )));
    }
    let Some((width, height)) = png_size(image) else {
        return Err(EngineError::invalid("the image is not a PNG"));
    };
    if width != height || !(PROJECT_ICON_MIN_SIDE..=PROJECT_ICON_SIDE).contains(&width) {
        return Err(EngineError::invalid(format!(
            "the image is {width} by {height} pixels: it must be square, with a side from {PROJECT_ICON_MIN_SIDE} to {PROJECT_ICON_SIDE}"
        )));
    }
    Ok(())
}

/// `FAILED_PRECONDITION` with its cause.
fn precondition(what: &str, cause: impl Display) -> EngineError {
    EngineError::new(ErrorCode::FailedPrecondition, format!("{what}: {cause}"))
}

// ------------------------------------------------------------ the names

/// The format of an extension in lower case, as `FoundIcon.format` names it.
fn format_of(extension: &str) -> Option<&'static str> {
    match extension {
        "svg" => Some("svg"),
        "png" => Some("png"),
        "ico" => Some("ico"),
        "icns" => Some("icns"),
        "jpg" | "jpeg" => Some("jpeg"),
        "webp" => Some("webp"),
        _ => None,
    }
}

/// The kind and the format of a path (section 3, "The names"): the first
/// row that matches, without case. `None`: not listed.
fn kind_of(path: &str) -> Option<(Kind, &'static str)> {
    let p = path.to_ascii_lowercase();
    let (folder, name) = p.rsplit_once('/').unwrap_or(("", &p));
    let (stem, extension) = name.rsplit_once('.')?;
    let format = format_of(extension)?;
    let folders: Vec<&str> = folder.split('/').collect();
    let parent = folders.last().copied().unwrap_or_default();
    let app_icon = folders.iter().any(|folder| folder.ends_with(".appiconset"))
        || (name.starts_with("ic_launcher") && parent.starts_with("mipmap-"))
        || p == "build/icon.png"
        || p.ends_with("/build/icon.png")
        || folders.windows(2).any(|pair| pair[0] == "src-tauri" && pair[1] == "icons")
        || format == "icns";
    let favicon = stem.starts_with("favicon")
        || stem.starts_with("apple-touch-icon")
        || ["icon", "apple-icon"]
            .iter()
            .any(|base| stem.strip_prefix(base).is_some_and(|rest| rest.is_empty() || is_size(rest)));
    let logo = stem.starts_with("logo") || stem.ends_with("-logo") || stem.ends_with("_logo");
    let kind = if app_icon {
        Kind::AppIcon
    } else if favicon {
        Kind::Favicon
    } else if logo {
        Kind::Logo
    } else {
        return None;
    };
    Some((kind, format))
}

/// A size after `icon` or `apple-icon`: `-192`, `128`, `@2x`, `-512x512`,
/// `_256x256@2x`.
fn is_size(rest: &str) -> bool {
    let digits = |text: &str| !text.is_empty() && text.bytes().all(|byte| byte.is_ascii_digit());
    let rest = rest.strip_prefix(['-', '_']).unwrap_or(rest);
    let (sides, scale) = match rest.split_once('@') {
        Some((sides, scale)) => (sides, Some(scale)),
        None => (rest, None),
    };
    let sides = sides.is_empty() || digits(sides) || sides.split_once('x').is_some_and(|(w, h)| digits(w) && digits(h));
    let scale = scale.is_none_or(|scale| scale.strip_suffix('x').is_some_and(digits));
    !rest.is_empty() && sides && scale
}

/// A path that may be a found icon: the rule of section 4 and a kind.
fn is_candidate(path: &str) -> bool {
    path_is_valid(path) && kind_of(path).is_some()
}

/// The candidates of a `git ls-files -z` list, once each. A path that is not
/// UTF-8 cannot travel in the protocol.
fn listed_paths(listed: &[u8]) -> Vec<String> {
    let mut paths: Vec<String> = listed
        .split(|byte| *byte == 0)
        .filter_map(|path| std::str::from_utf8(path).ok())
        .filter(|path| is_candidate(path))
        .map(str::to_string)
        .collect();
    // An unmerged path is listed once per stage.
    paths.sort_unstable();
    paths.dedup();
    paths
}

/// The walk of a project of kind `FOLDER` (section 3): folder by folder from
/// the top, each in the order of its names, so that the limit keeps the
/// files near the top. No link is followed; `.git`, every hidden folder and
/// the folders of `REBUILD_FOLDERS` are left out; at most
/// `PROJECT_ICON_WALK_MAX` files. The candidates, in the order seen.
fn walk(project_id: &str, main: &Path) -> Vec<String> {
    let mut paths = Vec::new();
    let mut files = 0;
    let mut folders = VecDeque::from([String::new()]);
    while let Some(folder) = folders.pop_front() {
        let entries = match std::fs::read_dir(main.join(&folder)) {
            Ok(entries) => entries,
            Err(error) => {
                tracing::info!(project = project_id, folder, %error, "a folder of the project cannot be listed");
                continue;
            }
        };
        let mut names = Vec::new();
        for entry in entries {
            // The type of the entry itself: a link is never followed.
            match entry.and_then(|entry| Ok((entry.file_name(), entry.file_type()?))) {
                Ok((name, kind)) => match name.into_string() {
                    Ok(name) => names.push((name, kind)),
                    Err(name) => tracing::debug!(project = project_id, folder, ?name, "a name that is not UTF-8 is left out"),
                },
                Err(error) => tracing::info!(project = project_id, folder, %error, "an entry of a folder of the project cannot be read"),
            }
        }
        names.sort_unstable_by(|a, b| a.0.cmp(&b.0));
        for (name, kind) in names {
            let leave_out = kind.is_dir() && (name.starts_with('.') || REBUILD_FOLDERS.contains(&name.as_str()));
            let path = if folder.is_empty() { name } else { format!("{folder}/{name}") };
            if kind.is_dir() {
                if !leave_out {
                    folders.push_back(path);
                }
            } else if kind.is_symlink() {
                if is_candidate(&path) {
                    skipped(project_id, &path, "it is a link");
                }
            } else if kind.is_file() {
                if files == PROJECT_ICON_WALK_MAX {
                    tracing::info!(project = project_id, files, "the walk of the project stopped at its limit of files");
                    return paths;
                }
                files += 1;
                if is_candidate(&path) {
                    paths.push(path);
                }
            }
        }
    }
    paths
}

/// The log line of a file that is not listed.
fn skipped(project_id: &str, path: &str, why: impl Display) {
    tracing::info!(project = project_id, path, %why, "a file of the project is not listed as an icon");
}

// ------------------------------------------------------------ the files

/// The found icons of `paths`, read below the open main folder, with only
/// the largest app icon of each folder, in the order of section 3, at most
/// `PROJECT_ICONS_MAX`; and whether more were found.
fn found_icons(project_id: &str, main: &OwnedFd, paths: Vec<String>) -> (Vec<pb::FoundIcon>, bool) {
    let mut icons = Vec::new();
    let mut app_icons: HashMap<String, pb::FoundIcon> = HashMap::new();
    for path in paths {
        let Some((kind, format)) = kind_of(&path) else {
            continue;
        };
        let data = match read_below(main, &path) {
            Ok(data) => data,
            Err(why) => {
                skipped(project_id, &path, why);
                continue;
            }
        };
        let Some((width, height)) = size_of(format, &data) else {
            skipped(project_id, &path, format_args!("its bytes are not a {format} image"));
            continue;
        };
        let name = path.rsplit('/').next().unwrap_or_default().to_ascii_lowercase();
        let stock = name.starts_with("placeholder") || STOCK_ICONS.contains(&revision(&data).as_str());
        let mut icon = pb::FoundIcon {
            path,
            kind: kind as i32,
            format: format.to_string(),
            width,
            height,
            bytes: data.len() as u64,
            stock,
            by_itself: false,
        };
        icon.by_itself = !stock && (kind != Kind::Logo || close_to_square(&icon));
        if kind != Kind::AppIcon {
            icons.push(icon);
            continue;
        }
        match app_icons.entry(app_folder(&icon.path)) {
            std::collections::hash_map::Entry::Vacant(place) => {
                place.insert(icon);
            }
            std::collections::hash_map::Entry::Occupied(mut place) => {
                if larger_first(&icon, place.get()) == Ordering::Less {
                    place.insert(icon);
                }
            }
        }
    }
    icons.extend(app_icons.into_values());
    icons.sort_by(order);
    let cut = icons.len() > PROJECT_ICONS_MAX;
    icons.truncate(PROJECT_ICONS_MAX);
    (icons, cut)
}

/// The folder of an app icon, for "only the largest of a folder": the
/// folders `mipmap-*` of one folder count as one.
fn app_folder(path: &str) -> String {
    let p = path.to_ascii_lowercase();
    let folder = p.rsplit_once('/').map_or("", |(folder, _)| folder);
    match folder.rsplit_once('/').unwrap_or(("", folder)) {
        (above, name) if name.starts_with("mipmap-") => format!("{above}/mipmap-*"),
        _ => folder.to_string(),
    }
}

/// The order of section 3: by kind (`FAVICON`, `APP_ICON`, `LOGO`: the
/// order of their numbers), square or close first, then `larger_first`.
fn order(a: &pb::FoundIcon, b: &pb::FoundIcon) -> Ordering {
    a.kind
        .cmp(&b.kind)
        .then_with(|| close_to_square(b).cmp(&close_to_square(a)))
        .then_with(|| larger_first(a, b))
}

/// The larger first, then the shorter path, then the path in byte order:
/// two files never tie.
fn larger_first(a: &pb::FoundIcon, b: &pb::FoundIcon) -> Ordering {
    area(b)
        .cmp(&area(a))
        .then(a.path.len().cmp(&b.path.len()))
        .then_with(|| a.path.cmp(&b.path))
}

/// Width times height. An SVG is larger than any other format, as it draws
/// at any size, and two SVGs are as large.
fn area(icon: &pb::FoundIcon) -> u64 {
    if icon.format == "svg" {
        return u64::MAX;
    }
    u64::from(icon.width) * u64::from(icon.height)
}

/// Its long side is at most `PROJECT_ICON_SQUARE_RATIO` times its short
/// side. A size of 0 by 0, not known, counts as close.
fn close_to_square(icon: &pb::FoundIcon) -> bool {
    let (long, short) = (icon.width.max(icon.height), icon.width.min(icon.height));
    long == 0 || f64::from(long) <= PROJECT_ICON_SQUARE_RATIO * f64::from(short)
}

/// Why a file of the project is not read.
#[derive(Debug, thiserror::Error)]
enum Unread {
    #[error("it is not there")]
    Missing,
    #[error("a link is on its way")]
    Link,
    #[error("it is not a plain file")]
    NotAFile,
    #[error("it has {0} bytes, more than {max}", max = PROJECT_ICON_FILE_MAX_BYTES)]
    TooBig(u64),
    #[error("it cannot be read: {0}")]
    Failed(#[from] std::io::Error),
}

impl Unread {
    fn of(error: std::io::Error) -> Unread {
        use rustix::io::Errno;
        match error.raw_os_error() {
            Some(code) if code == Errno::LOOP.raw_os_error() => Unread::Link,
            Some(code) if code == Errno::NOENT.raw_os_error() || code == Errno::NOTDIR.raw_os_error() => Unread::Missing,
            _ => Unread::Failed(error),
        }
    }
}

/// The bytes of the file `path` (checked by `path_is_valid`) below the open
/// main folder: each folder on the way is opened with `open_below`, and the
/// file with no link followed and no wait on a pipe. At most
/// `PROJECT_ICON_FILE_MAX_BYTES`. Not async.
fn read_below(main: &OwnedFd, path: &str) -> Result<Vec<u8>, Unread> {
    use rustix::fs::{AtFlags, FileType, Mode, OFlags, fstat, openat, statat};
    let (folders, name) = path.rsplit_once('/').unwrap_or(("", path));
    let mut below: Option<OwnedFd> = None;
    for part in folders.split('/').filter(|part| !part.is_empty()) {
        let folder = below.as_ref().map_or(main.as_fd(), AsFd::as_fd);
        let opened = open_below(folder, part, None).map_err(|error| {
            // A link to a folder gives `ENOTDIR` on a Mac, as a file does.
            let link = is_in_the_way(&error)
                && statat(folder, part, AtFlags::SYMLINK_NOFOLLOW).is_ok_and(|stat| FileType::from_raw_mode(stat.st_mode).is_symlink());
            if link { Unread::Link } else { Unread::of(error) }
        })?;
        below = Some(opened);
    }
    let folder = below.as_ref().map_or(main.as_fd(), AsFd::as_fd);
    let flags = OFlags::RDONLY | OFlags::NOFOLLOW | OFlags::NONBLOCK | OFlags::CLOEXEC;
    let file = openat(folder, name, flags, Mode::empty()).map_err(|errno| Unread::of(errno.into()))?;
    let stat = fstat(&file).map_err(|errno| Unread::Failed(errno.into()))?;
    if !FileType::from_raw_mode(stat.st_mode).is_file() {
        return Err(Unread::NotAFile);
    }
    let size = u64::try_from(stat.st_size).unwrap_or_default();
    if size > PROJECT_ICON_FILE_MAX_BYTES {
        return Err(Unread::TooBig(size));
    }
    let mut data = Vec::new();
    // The file can grow after the look at its size.
    std::fs::File::from(file)
        .take(PROJECT_ICON_FILE_MAX_BYTES + 1)
        .read_to_end(&mut data)?;
    if data.len() as u64 > PROJECT_ICON_FILE_MAX_BYTES {
        return Err(Unread::TooBig(data.len() as u64));
    }
    Ok(data)
}

// ------------------------------------------------------------ the headers

/// The size in pixels that the header of `data` gives (section 3, "Each
/// file"), or `None` when the bytes are not `format`.
fn size_of(format: &str, data: &[u8]) -> Option<(u32, u32)> {
    match format {
        "png" => png_size(data),
        "ico" => ico_size(data),
        "icns" => icns_size(data),
        "jpeg" => jpeg_size(data),
        "webp" => webp_size(data),
        "svg" => svg_size(data),
        _ => None,
    }
}

/// `N` bytes of `data` at `at`, if it has them.
fn bytes<const N: usize>(data: &[u8], at: usize) -> Option<[u8; N]> {
    data.get(at..at.checked_add(N)?)?.try_into().ok()
}

/// The `IHDR` of a PNG, right after its signature.
fn png_size(data: &[u8]) -> Option<(u32, u32)> {
    if !data.starts_with(PNG_SIGNATURE) || bytes(data, 12)? != *b"IHDR" {
        return None;
    }
    Some((u32::from_be_bytes(bytes(data, 16)?), u32::from_be_bytes(bytes(data, 20)?)))
}

/// The largest entry of the directory of an ICO; a side of 0 is 256.
fn ico_size(data: &[u8]) -> Option<(u32, u32)> {
    if !data.starts_with(&[0, 0, 1, 0]) {
        return None;
    }
    let side = |byte: u8| if byte == 0 { 256 } else { u32::from(byte) };
    let mut largest: Option<(u32, u32)> = None;
    for entry in 0..usize::from(u16::from_le_bytes(bytes(data, 4)?)) {
        // Each entry has 16 bytes: a directory cut short is not an ICO.
        let entry: [u8; 16] = bytes(data, 6 + 16 * entry)?;
        let size = (side(entry[0]), side(entry[1]));
        if largest.is_none_or(|(w, h)| size.0 * size.1 > w * h) {
            largest = Some(size);
        }
    }
    largest
}

/// The largest type of an ICNS that the engine knows; 0 by 0 when it holds
/// none.
fn icns_size(data: &[u8]) -> Option<(u32, u32)> {
    if !data.starts_with(b"icns") {
        return None;
    }
    let end = usize::try_from(u32::from_be_bytes(bytes(data, 4)?)).ok()?.min(data.len());
    let mut side = 0;
    let mut at = 8;
    while end.saturating_sub(at) >= 8 {
        let kind: [u8; 4] = bytes(data, at)?;
        let length = usize::try_from(u32::from_be_bytes(bytes(data, at + 4)?)).ok()?;
        if length < 8 {
            break;
        }
        if let Some((_, known)) = ICNS_TYPES.iter().find(|(name, _)| **name == kind) {
            side = side.max(*known);
        }
        at = at.saturating_add(length);
    }
    Some((side, side))
}

/// The first `SOF0`, `SOF1` or `SOF2` of a JPEG; 0 by 0 when none comes
/// before the first scan.
fn jpeg_size(data: &[u8]) -> Option<(u32, u32)> {
    if !data.starts_with(&[0xFF, 0xD8, 0xFF]) {
        return None;
    }
    Some(jpeg_frame(data).unwrap_or((0, 0)))
}

/// The size in the first frame header of a JPEG, walking its segments.
fn jpeg_frame(data: &[u8]) -> Option<(u32, u32)> {
    let mut at = 2;
    loop {
        if *data.get(at)? != 0xFF {
            return None;
        }
        // A marker may have fill bytes before it.
        while *data.get(at)? == 0xFF {
            at += 1;
        }
        let marker = *data.get(at)?;
        at += 1;
        match marker {
            // Markers with no length.
            0x01 | 0xD0..=0xD8 => {}
            // The end, or the scan: no frame header before it.
            0xD9 | 0xDA => return None,
            // Length, precision, height, width.
            0xC0..=0xC2 => {
                let height = u16::from_be_bytes(bytes(data, at + 3)?);
                let width = u16::from_be_bytes(bytes(data, at + 5)?);
                return Some((u32::from(width), u32::from(height)));
            }
            _ => at += usize::from(u16::from_be_bytes(bytes(data, at)?)),
        }
    }
}

/// The first chunk of a WebP: `VP8 `, `VP8L` or `VP8X`.
fn webp_size(data: &[u8]) -> Option<(u32, u32)> {
    if !data.starts_with(b"RIFF") || bytes(data, 8)? != *b"WEBP" {
        return None;
    }
    match &bytes(data, 12)? {
        // A key frame: its start code, then 14 bits of width and of height.
        b"VP8 " => {
            if bytes(data, 23)? != [0x9D, 0x01, 0x2A] {
                return None;
            }
            let width = u16::from_le_bytes(bytes(data, 26)?) & 0x3FFF;
            let height = u16::from_le_bytes(bytes(data, 28)?) & 0x3FFF;
            Some((u32::from(width), u32::from(height)))
        }
        // Its signature, then 14 bits of width less 1 and of height less 1.
        b"VP8L" => {
            if *data.get(20)? != 0x2F {
                return None;
            }
            let bits = u32::from_le_bytes(bytes(data, 21)?);
            Some(((bits & 0x3FFF) + 1, ((bits >> 14) & 0x3FFF) + 1))
        }
        // Flags, 3 bytes, then 24 bits of width less 1 and of height less 1.
        b"VP8X" => {
            let [w0, w1, w2, h0, h1, h2] = bytes(data, 24)?;
            Some((u32::from_le_bytes([w0, w1, w2, 0]) + 1, u32::from_le_bytes([h0, h1, h2, 0]) + 1))
        }
        _ => None,
    }
}

/// The `svg` element: its `width` and `height` when both are plain numbers
/// (or `px`), else the last two numbers of its `viewBox`, else 0 by 0.
/// `None` when the text has no `svg` element.
fn svg_size(data: &[u8]) -> Option<(u32, u32)> {
    let text = String::from_utf8_lossy(data);
    let attributes = svg_attributes(&text)?;
    let value = |name: &str| attributes.iter().find(|(key, _)| *key == name).map(|(_, value)| *value);
    if let (Some(width), Some(height)) = (value("width").and_then(plain_number), value("height").and_then(plain_number)) {
        return Some((width, height));
    }
    Some(value("viewBox").and_then(view_box).unwrap_or((0, 0)))
}

/// The attributes of the first `svg` element, up to its `>`; `None` when
/// there is no such element.
fn svg_attributes(text: &str) -> Option<Vec<(&str, &str)>> {
    let mut rest = text;
    loop {
        let after = &rest[rest.find("<svg")? + 4..];
        rest = after;
        if after.starts_with(|c: char| c.is_ascii_whitespace() || c == '>' || c == '/') {
            break;
        }
    }
    let mut attributes = Vec::new();
    while let Some((name, after)) = rest.trim_start().split_once('=') {
        let name = name.trim_end();
        // The `>` of the element, or what is not an attribute.
        if name.is_empty() || name.contains(|c: char| c == '>' || c == '/' || c.is_whitespace()) {
            break;
        }
        let after = after.trim_start();
        let Some(quote) = after.chars().next().filter(|c| *c == '"' || *c == '\'') else {
            break;
        };
        let Some((value, after)) = after[1..].split_once(quote) else {
            break;
        };
        attributes.push((name, value));
        rest = after;
    }
    Some(attributes)
}

/// A plain number of pixels (`32`, `32.5`, `32px`), rounded.
fn plain_number(value: &str) -> Option<u32> {
    let value = value.trim();
    pixels(value.strip_suffix("px").unwrap_or(value).parse().ok()?)
}

/// The last two of the four numbers of a `viewBox`.
fn view_box(value: &str) -> Option<(u32, u32)> {
    let numbers: Vec<f64> = value
        .split(|c: char| c.is_ascii_whitespace() || c == ',')
        .filter(|part| !part.is_empty())
        .map(str::parse)
        .collect::<Result<_, _>>()
        .ok()?;
    let [_, _, width, height] = numbers[..] else {
        return None;
    };
    Some((pixels(width)?, pixels(height)?))
}

/// A length above 0 in whole pixels.
fn pixels(value: f64) -> Option<u32> {
    (value.is_finite() && value > 0.0).then(|| value.round() as u32)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn png(width: u32, height: u32) -> Vec<u8> {
        let mut bytes = PNG_SIGNATURE.to_vec();
        bytes.extend_from_slice(&[0, 0, 0, 13]);
        bytes.extend_from_slice(b"IHDR");
        bytes.extend_from_slice(&width.to_be_bytes());
        bytes.extend_from_slice(&height.to_be_bytes());
        bytes.extend_from_slice(&[8, 6, 0, 0, 0]);
        bytes
    }

    /// An ICO with one directory entry for each `(width, height)` byte pair.
    fn ico(entries: &[(u8, u8)]) -> Vec<u8> {
        let mut bytes = vec![0, 0, 1, 0];
        bytes.extend_from_slice(&(entries.len() as u16).to_le_bytes());
        for (width, height) in entries {
            bytes.extend_from_slice(&[*width, *height, 0, 0, 1, 0, 32, 0, 0, 0, 0, 0, 0, 0, 0, 0]);
        }
        bytes
    }

    /// An ICNS with an element of 8 more bytes for each type.
    fn icns(types: &[&[u8; 4]]) -> Vec<u8> {
        let mut body = Vec::new();
        for kind in types {
            body.extend_from_slice(*kind);
            body.extend_from_slice(&16u32.to_be_bytes());
            body.extend_from_slice(&[0; 8]);
        }
        let mut bytes = b"icns".to_vec();
        bytes.extend_from_slice(&(8 + body.len() as u32).to_be_bytes());
        bytes.extend_from_slice(&body);
        bytes
    }

    fn webp(chunk: &[u8; 4], body: &[u8]) -> Vec<u8> {
        let mut bytes = b"RIFF".to_vec();
        bytes.extend_from_slice(&(4 + 8 + body.len() as u32).to_le_bytes());
        bytes.extend_from_slice(b"WEBP");
        bytes.extend_from_slice(chunk);
        bytes.extend_from_slice(&(body.len() as u32).to_le_bytes());
        bytes.extend_from_slice(body);
        bytes
    }

    fn icon(path: &str, kind: Kind, format: &str, width: u32, height: u32) -> pb::FoundIcon {
        pb::FoundIcon {
            path: path.into(),
            kind: kind as i32,
            format: format.into(),
            width,
            height,
            ..Default::default()
        }
    }

    #[test]
    fn e3201_png_size_comes_from_ihdr() {
        assert_eq!(size_of("png", &png(180, 90)), Some((180, 90)));
        let mut not_ihdr = png(32, 32);
        not_ihdr[12..16].copy_from_slice(b"IDAT");
        assert_eq!(size_of("png", &not_ihdr), None);
        assert_eq!(size_of("png", &png(32, 32)[..20]), None, "a header cut short");
        assert_eq!(size_of("png", b"GIF89a"), None);
    }

    #[test]
    fn e3201_ico_size_is_its_largest_entry_and_0_is_256() {
        assert_eq!(size_of("ico", &ico(&[(16, 16), (48, 48), (32, 32)])), Some((48, 48)));
        assert_eq!(size_of("ico", &ico(&[(16, 16), (0, 0)])), Some((256, 256)));
        assert_eq!(size_of("ico", &ico(&[])), None, "no entry");
        let mut cut = ico(&[(16, 16), (32, 32)]);
        cut.truncate(cut.len() - 1);
        assert_eq!(size_of("ico", &cut), None, "a directory cut short");
        let mut cursor = ico(&[(16, 16)]);
        cursor[2] = 2;
        assert_eq!(size_of("ico", &cursor), None, "a cursor is not an icon");
    }

    #[test]
    fn e3201_icns_size_is_its_largest_known_type() {
        assert_eq!(size_of("icns", &icns(&[b"TOC ", b"is32", b"ic10", b"ic07"])), Some((1024, 1024)));
        assert_eq!(size_of("icns", &icns(&[b"il32", b"s8mk"])), Some((32, 32)));
        assert_eq!(
            size_of("icns", &icns(&[b"TOC ", b"info"])),
            Some((0, 0)),
            "no type that the engine knows"
        );
        assert_eq!(size_of("icns", b"icnz\0\0\0\x08"), None);
        // A length that points past the end stops the walk, not the file.
        let mut long = icns(&[b"ic08"]);
        long[4..8].copy_from_slice(&u32::MAX.to_be_bytes());
        assert_eq!(size_of("icns", &long), Some((256, 256)));
    }

    #[test]
    fn e3201_jpeg_size_comes_from_the_first_sof0_sof1_or_sof2() {
        let app0 = [0xFF, 0xE0, 0x00, 0x06, b'J', b'F', b'I', b'F'];
        // Length 17, precision 8, height 300, width 400.
        let sof = |marker: u8| [0xFF, marker, 0x00, 0x11, 0x08, 0x01, 0x2C, 0x01, 0x90];
        for marker in [0xC0, 0xC1, 0xC2] {
            let jpeg = [&[0xFF, 0xD8][..], &app0, &[0xFF], &sof(marker)].concat();
            assert_eq!(size_of("jpeg", &jpeg), Some((400, 300)), "SOF{}", marker - 0xC0);
        }
        // A frame of another kind is not read: 0 by 0, still a JPEG.
        let lossless = [&[0xFF, 0xD8][..], &app0, &sof(0xC3)].concat();
        assert_eq!(size_of("jpeg", &lossless), Some((0, 0)));
        let scan_first = [&[0xFF, 0xD8][..], &app0, &[0xFF, 0xDA, 0x00, 0x02], &sof(0xC0)].concat();
        assert_eq!(size_of("jpeg", &scan_first), Some((0, 0)));
        assert_eq!(size_of("jpeg", &png(1, 1)), None);
    }

    #[test]
    fn e3201_webp_size_comes_from_vp8_vp8l_or_vp8x() {
        // A key frame tag, the start code, 14 bits of each side.
        let lossy = [
            &[0x30, 0x01, 0x00, 0x9D, 0x01, 0x2A][..],
            &640u16.to_le_bytes(),
            &480u16.to_le_bytes(),
        ]
        .concat();
        assert_eq!(size_of("webp", &webp(b"VP8 ", &lossy)), Some((640, 480)));
        let mut no_start = lossy.clone();
        no_start[3] = 0;
        assert_eq!(size_of("webp", &webp(b"VP8 ", &no_start)), None);
        // 99 by 51: 98 and 50 less one, packed in 14 bits each.
        let bits: u32 = 98 | (50 << 14);
        let lossless = [&[0x2F][..], &bits.to_le_bytes()].concat();
        assert_eq!(size_of("webp", &webp(b"VP8L", &lossless)), Some((99, 51)));
        let extended = [0x10, 0, 0, 0, 0xFF, 0x0F, 0x00, 0x1F, 0x00, 0x00];
        assert_eq!(size_of("webp", &webp(b"VP8X", &extended)), Some((4096, 32)));
        assert_eq!(size_of("webp", &webp(b"ALPH", &extended)), None);
        let mut wave = webp(b"VP8X", &extended);
        wave[8..12].copy_from_slice(b"WAVE");
        assert_eq!(size_of("webp", &wave), None);
    }

    #[test]
    fn e3201_svg_size_comes_from_width_and_height_then_the_view_box() {
        let size = |text: &str| size_of("svg", text.as_bytes());
        assert_eq!(size(r#"<svg width="32" height="24"/>"#), Some((32, 24)));
        assert_eq!(size(r#"<svg width='32px' height=' 24.4px '></svg>"#), Some((32, 24)));
        assert_eq!(size(r#"<svg width="100%" height="100%" viewBox="0 0 120 60"/>"#), Some((120, 60)));
        assert_eq!(size(r#"<svg width="2em" height="16" viewBox="-5,-5, 64,64"/>"#), Some((64, 64)));
        assert_eq!(size(r#"<svg viewBox="0 0 40"/>"#), Some((0, 0)), "a viewBox of three numbers");
        assert_eq!(
            size(r#"<svg xmlns="http://www.w3.org/2000/svg"><rect width="5" height="5"/></svg>"#),
            Some((0, 0))
        );
        let prolog = "<?xml version=\"1.0\"?>\n<!-- logo -->\n<!DOCTYPE svg>\n<svg\n  version=\"1.1\"\n  width=\"48\"\n  height=\"48\">";
        assert_eq!(size(prolog), Some((48, 48)));
        assert_eq!(size(r#"<svgx width="1" height="1"/><svg width="9" height="9"/>"#), Some((9, 9)));
        assert_eq!(size("<html><body>no image</body></html>"), None);
        assert_eq!(size_of("svg", &png(32, 32)), None);
    }

    #[test]
    fn e3201_the_names_give_the_kind() {
        let cases = [
            ("public/favicon.ico", Some((Kind::Favicon, "ico"))),
            ("public/Favicon-32x32.PNG", Some((Kind::Favicon, "png"))),
            ("public/apple-touch-icon-180.png", Some((Kind::Favicon, "png"))),
            ("app/icon.svg", Some((Kind::Favicon, "svg"))),
            ("app/apple-icon.png", Some((Kind::Favicon, "png"))),
            ("public/icon-192.png", Some((Kind::Favicon, "png"))),
            ("public/icon128.webp", Some((Kind::Favicon, "webp"))),
            ("public/icon@2x.png", Some((Kind::Favicon, "png"))),
            ("public/icon-512x512.jpg", Some((Kind::Favicon, "jpeg"))),
            ("public/icon_256x256@2x.png", Some((Kind::Favicon, "png"))),
            ("public/icons.svg", None),
            ("public/icon-dark.svg", None),
            (
                "ios/App/Assets.xcassets/AppIcon.appiconset/anything.png",
                Some((Kind::AppIcon, "png")),
            ),
            ("android/res/mipmap-hdpi/ic_launcher_round.png", Some((Kind::AppIcon, "png"))),
            ("android/res/drawable/ic_launcher.png", None),
            ("build/icon.png", Some((Kind::AppIcon, "png"))),
            ("apps/desktop/build/icon.png", Some((Kind::AppIcon, "png"))),
            ("build/icon.ico", Some((Kind::Favicon, "ico"))),
            ("src-tauri/icons/32x32.png", Some((Kind::AppIcon, "png"))),
            ("assets/App.icns", Some((Kind::AppIcon, "icns"))),
            ("assets/logo.svg", Some((Kind::Logo, "svg"))),
            ("assets/brand-logo.png", Some((Kind::Logo, "png"))),
            ("assets/brand_logo.jpeg", Some((Kind::Logo, "jpeg"))),
            ("assets/logo.gif", None),
            ("docs/screenshot.png", None),
            ("favicon", None),
        ];
        for (path, kind) in cases {
            assert_eq!(kind_of(path), kind, "{path}");
        }
    }

    #[test]
    fn e3201_the_path_rule_of_section_4() {
        for good in ["favicon.ico", "public/logo.SVG", "a b/ü.png"] {
            assert!(path_is_valid(good), "{good}");
        }
        let long = format!("{}.png", "a".repeat(PROJECT_ICON_PATH_MAX));
        for bad in [
            "",
            "/favicon.ico",
            "public//logo.svg",
            "public/./logo.svg",
            "../logo.svg",
            "public\\logo.svg",
            "public/lo\ngo.svg",
            "public/",
            "notes.txt",
            "letter",
            long.as_str(),
        ] {
            assert!(!path_is_valid(bad), "{bad:?}");
        }
    }

    #[test]
    fn e3201_the_order_is_total() {
        let mut icons = vec![
            icon("b/logo.png", Kind::Logo, "png", 512, 512),
            icon("wide-logo.svg", Kind::Logo, "svg", 400, 100),
            icon("logo.svg", Kind::Logo, "svg", 0, 0),
            icon("AppIcon.appiconset/a.png", Kind::AppIcon, "png", 1024, 1024),
            icon("favicon.ico", Kind::Favicon, "ico", 48, 48),
            icon("b/favicon.svg", Kind::Favicon, "svg", 16, 16),
            icon("a/favicon.svg", Kind::Favicon, "svg", 512, 512),
            icon("favicon.svg", Kind::Favicon, "svg", 16, 16),
            icon("favicon-tall.png", Kind::Favicon, "png", 64, 200),
            icon("favicon-wide.png", Kind::Favicon, "png", 125, 100),
        ];
        icons.sort_by(order);
        let paths: Vec<&str> = icons.iter().map(|icon| icon.path.as_str()).collect();
        assert_eq!(
            paths,
            [
                // SVGs as large, then the shorter path, then byte order.
                "favicon.svg",
                "a/favicon.svg",
                "b/favicon.svg",
                // 125 by 100 is close to square, and larger than 48 by 48.
                "favicon-wide.png",
                "favicon.ico",
                "favicon-tall.png",
                "AppIcon.appiconset/a.png",
                // 0 by 0 counts as close to square.
                "logo.svg",
                "b/logo.png",
                "wide-logo.svg",
            ]
        );
    }

    #[test]
    fn e3201_the_mipmap_folders_of_one_folder_are_one() {
        assert_eq!(app_folder("res/mipmap-hdpi/ic_launcher.png"), "res/mipmap-*");
        assert_eq!(app_folder("res/Mipmap-xxxhdpi/ic_launcher.png"), "res/mipmap-*");
        assert_eq!(app_folder("mipmap-mdpi/ic_launcher.png"), "/mipmap-*");
        assert_eq!(app_folder("ios/AppIcon.appiconset/icon-20.png"), "ios/appicon.appiconset");
        assert_eq!(app_folder("App.icns"), "");
    }
}
