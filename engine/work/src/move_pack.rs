//! Card E805. The pack format of a move (CONTRACTS-8.md 7.5): one file that
//! holds many files, written by the source and read by the target.
//!
//! ```text
//! "PWPACK1\n"                                              8 bytes
//! entry:  kind u8 (1 file, 2 folder, 3 link) | path length u16 BE | path |
//!         mode u32 BE (the permission bits) | size u64 BE | data (size bytes)
//! end:    kind 0, and nothing after it
//! ```
//!
//! Only the disk, and not async: the caller decides on which thread it runs
//! (the exception to rule 9 of AGENTS.md, as for `moves.rs` and `copy.rs`).
//! The reader is a security gate: a package comes from another host, and a
//! source that is broken or hostile must never make it write outside the
//! folder it unpacks into (CONTRACTS-8.md section 11).

use std::collections::{HashMap, HashSet};
use std::ffi::OsStr;
use std::fs::{DirBuilder, File, OpenOptions, Permissions};
use std::io::{BufRead, BufReader, BufWriter, ErrorKind, Read, Write};
use std::os::unix::ffi::OsStrExt;
use std::os::unix::fs::{DirBuilderExt, OpenOptionsExt, PermissionsExt};
use std::path::{Path, PathBuf};

use pitwall_core::EngineError;
use pitwall_core::limits::{MOVE_PACK_ENTRIES_MAX, MOVE_PACK_PATH_MAX_BYTES};
use pitwall_protocol::pb::ErrorCode;

/// The first 8 bytes of every pack.
pub const PACK_MAGIC: &[u8; 8] = b"PWPACK1\n";

/// The kind byte of an entry.
pub const KIND_END: u8 = 0;
pub const KIND_FILE: u8 = 1;
pub const KIND_FOLDER: u8 = 2;
pub const KIND_LINK: u8 = 3;

/// The texts of 7.5 that a client reads.
pub const DAMAGED: &str = "the package is damaged";
/// Followed by the path, as the reader found it.
pub const SAME_NAME: &str = "two files of the package have the same name on this disk: ";

/// Which pack of a package: each has its own rule for links (7.5).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PackKind {
    /// `worktree.pack`: no link at all, as `Chats` (7.5, lead, 17 Nov): the
    /// engine writes below `.context/` and the copy list after the unpack.
    Worktree,
    /// `chats.pack`: no link at all. The writer leaves a link out with a log
    /// line; the reader refuses the whole pack for one.
    Chats,
    /// `shared.pack`: a link is allowed when its target is relative and
    /// resolves, through folders of this pack only, inside its root.
    Shared,
}

/// One thing that the writer puts into a pack.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PackEntry {
    /// Its path in the pack: relative, parts joined with `/`. Every part of
    /// the path above it becomes a folder entry first, so the reader finds a
    /// parent before its child.
    pub path: String,
    /// Where it is on this disk. A file, a folder (walked: every entry below
    /// it, with `symlink_metadata`, no link followed) or a link (written as a
    /// link, with its target text).
    pub from: PathBuf,
}

/// What a pack holds.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct PackCount {
    /// Entries of every kind but the end.
    pub entries: u64,
    /// The bytes of the pack file, header and end included.
    pub bytes: u64,
}

/// Why a pack was not written or not read.
#[derive(Debug, thiserror::Error)]
pub enum PackError {
    /// The reader refused the pack (7.5). The text says why, for the log of
    /// the engine; a client reads only `DAMAGED`.
    #[error("the package is damaged: {0}")]
    Damaged(String),
    /// A name that the disk takes as one already made: a case or a Unicode
    /// form that the volume does not tell apart. The path, as in the pack.
    #[error("two files of the package have the same name on this disk: {0}")]
    SameName(String),
    /// The writer met more than `MOVE_PACK_ENTRIES_MAX` entries, or a path or
    /// a link target above `MOVE_PACK_PATH_MAX_BYTES`. The text says which.
    #[error("{0}")]
    TooLarge(String),
    /// The writer met a path that breaks the path rule of the reader (7.5),
    /// so the reader would refuse the pack. The path, its control characters
    /// escaped.
    #[error("{0} cannot travel: rename or remove it, then move again")]
    CannotTravel(String),
    /// A read or a write of the disk failed.
    #[error("{what} {path}: {source}")]
    Io {
        what: &'static str,
        path: PathBuf,
        source: std::io::Error,
    },
}

/// `FAILED_PRECONDITION` `DAMAGED` for a package of another host that a
/// check refused, the cause in the log only (as `PackError::Damaged`).
pub(crate) fn damaged_package(why: impl std::fmt::Display) -> EngineError {
    PackError::Damaged(why.to_string()).into()
}

impl From<PackError> for EngineError {
    /// `Damaged`: `FAILED_PRECONDITION` `the package is damaged`, the cause in
    /// the log only. `SameName`, `CannotTravel`: `FAILED_PRECONDITION` with
    /// its text. `TooLarge`: `LIMIT_EXCEEDED` with its text. `Io`: `INTERNAL`.
    fn from(error: PackError) -> EngineError {
        match error {
            PackError::Damaged(why) => {
                tracing::error!(why, "a pack of a move was refused");
                EngineError::new(ErrorCode::FailedPrecondition, DAMAGED)
            }
            PackError::SameName(path) => EngineError::new(ErrorCode::FailedPrecondition, format!("{SAME_NAME}{path}")),
            PackError::TooLarge(text) => EngineError::new(ErrorCode::LimitExceeded, text),
            error @ PackError::CannotTravel(_) => EngineError::new(ErrorCode::FailedPrecondition, error.to_string()),
            error @ PackError::Io { .. } => EngineError::internal("a pack of a move", error),
        }
    }
}

/// Writes the pack `to` (a new file: an existing one is `Io`) from
/// `entries`, in their order, as 7.5 says: the header, a folder entry for
/// each parent of a path that no entry before named, then each entry (a
/// folder before what it holds; the entries of a folder in the order of
/// their names as bytes), then the end. A file's data is its bytes, a
/// link's data is its target text, a folder has size 0; `mode` is the
/// permission bits (`mode & 0o7777`). No link is followed. A FIFO, a socket
/// or a device is left out with a log line, and so is any link in a
/// `Chats` or a `Worktree` pack. An entry whose `from` is missing is `Io`.
///
/// `PackError::TooLarge` past `MOVE_PACK_ENTRIES_MAX` entries, or for a path
/// or a link target above `MOVE_PACK_PATH_MAX_BYTES`; the file `to` is
/// removed then. The writer applies the path rule of the reader to every
/// entry it would write: `PackError::CannotTravel` for one that breaks it
/// (7.5, lead, 17 Nov). So does a link of a `Shared` pack that breaks the
/// link rule of the reader (an empty or absolute target, or one that pops
/// what is not a folder of this pack, or the root). An entry at or below an entry before it would be
/// written twice: `Io`. The file `to` is removed after any error, and synced
/// to the disk once it is whole.
pub fn write_pack(kind: PackKind, entries: &[PackEntry], to: &Path) -> Result<PackCount, PackError> {
    // 0600: a pack holds journals and the files of the copy list.
    let file = OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(0o600)
        .open(to)
        .map_err(io("make the pack", to))?;
    let writer = Writer {
        kind,
        to,
        out: Some(BufWriter::new(file)),
        count: PackCount::default(),
        folders: HashSet::new(),
        done: HashSet::new(),
        links: Vec::new(),
    };
    let result = writer.pack(entries);
    if result.is_err() {
        // A half pack is of no use to anyone.
        if let Err(error) = std::fs::remove_file(to) {
            tracing::error!(%error, pack = %to.display(), "a pack that was not finished stays");
        }
    }
    result
}

/// What `write_pack` of `entries` would give, by the same writer with no
/// pack made: its `PackCount` (`bytes`: the size of the pack file), or the
/// error it would stop at (a path that cannot travel, a limit, a link of a
/// `Shared` pack that breaks the link rule; a FIFO, a socket or a device
/// is left out as it is there). Each file is opened as the writer opens
/// it, and not read. For the measure of a prepare (7.3), so it refuses
/// before anything is stopped exactly what step 4 would.
pub fn pack_bytes(kind: PackKind, entries: &[PackEntry]) -> Result<PackCount, PackError> {
    let writer = Writer {
        kind,
        to: Path::new("a measure"),
        out: None,
        count: PackCount::default(),
        folders: HashSet::new(),
        done: HashSet::new(),
        links: Vec::new(),
    };
    writer.pack(entries)
}

/// Reads the pack `pack` into `into`, a folder that must not exist (its
/// parent must): the reader makes it, mode 0700, and every folder below it.
///
/// The whole pack is refused (`PackError::Damaged`, and `into` is removed
/// with what was written) for: another first 8 bytes; more than
/// `MOVE_PACK_ENTRIES_MAX` entries; a path or a link target above
/// `MOVE_PACK_PATH_MAX_BYTES`; a path that breaks the path rule of
/// CONTRACTS-6.md 3.1 (empty, absolute, an empty, `.` or `..` part, a NUL or
/// a control character, not UTF-8, a `.git` part in any case); a path whose
/// parent is not a folder entry that this pack made before it; a path seen
/// twice; an unknown kind; data shorter than its size; anything after the
/// end, or no end; a link in a `Chats` or a `Worktree` pack; in a `Shared`
/// pack, a link whose target is absolute, or that pops with `..` a part
/// that is not a folder of this pack, or the root. `copy_list` needs no
/// rule now that no link travels in `worktree.pack`.
///
/// Each file is made with `O_CREAT | O_EXCL | O_NOFOLLOW` and the mode
/// `mode & 0o777`; a folder with `mode & 0o777` once its entries are in; a
/// link only as a link. A name that the disk reports as made already
/// (`EEXIST` for a path this pack has not seen) is `PackError::SameName`.
pub fn read_pack(kind: PackKind, pack: &Path, into: &Path, copy_list: &[String]) -> Result<PackCount, PackError> {
    let file = File::open(pack).map_err(io("open the pack", pack))?;
    // `create`, not `create_all`: a folder that is there already is never
    // written into, and is not ours to remove.
    DirBuilder::new().mode(0o700).create(into).map_err(io("make the folder", into))?;
    let _ = copy_list;
    let mut reader = Reader {
        kind,
        pack,
        into,
        input: BufReader::new(file),
        count: PackCount::default(),
        seen: HashMap::new(),
        folders: Vec::new(),
        links: Vec::new(),
    };
    let result = reader.unpack();
    if result.is_err() {
        discard(into, &reader.folders);
    }
    result
}

/// Removes the folder of a refused pack. Its folders go back to 0700 first,
/// parents before children: one that its own mode closed (0500) would keep
/// what it holds. `remove_dir_all` follows no link.
fn discard(into: &Path, folders: &[(PathBuf, u32)]) {
    for (folder, _) in folders {
        if let Err(error) = std::fs::set_permissions(folder, Permissions::from_mode(0o700)) {
            tracing::error!(%error, folder = %folder.display(), "a folder of a refused pack was not opened");
        }
    }
    if let Err(error) = std::fs::remove_dir_all(into) {
        tracing::error!(%error, folder = %into.display(), "the folder of a refused pack stays");
    }
}

// ---------------------------------------------------------------- the writer

/// The mode of a folder entry that only the path of an entry names: it has
/// no folder on this disk to take a mode from, so it is private, as the
/// package folder is.
const PARENT_MODE: u32 = 0o700;

struct Writer<'a> {
    kind: PackKind,
    to: &'a Path,
    /// `None`: a measure (`pack_bytes`), with nothing written.
    out: Option<BufWriter<File>>,
    count: PackCount,
    /// The folder entries written: a parent that two entries share is
    /// written once.
    folders: HashSet<Vec<u8>>,
    /// The paths of the entries written, each with all below it.
    done: HashSet<Vec<u8>>,
    /// The links of a `Shared` pack, path and target, checked by the rule
    /// of the reader once every folder of the pack is written.
    links: Vec<(String, Vec<u8>)>,
}

impl Writer<'_> {
    fn pack(mut self, entries: &[PackEntry]) -> Result<PackCount, PackError> {
        self.put(PACK_MAGIC)?;
        for entry in entries {
            let path = entry.path.as_bytes();
            if self.overlaps(path) {
                return Err(io("pack", &entry.from)(std::io::Error::new(
                    ErrorKind::InvalidInput,
                    format!("{} is at or below an entry before it", entry.path),
                )));
            }
            for (at, byte) in path.iter().enumerate() {
                if *byte == b'/' && !self.folders.contains(&path[..at]) {
                    self.folder(&path[..at], PARENT_MODE)?;
                }
            }
            self.walk(path.to_vec(), &entry.from)?;
            self.done.insert(path.to_vec());
        }
        self.check_links()?;
        self.put(&[KIND_END])?;
        let to = self.to;
        if let Some(out) = self.out {
            let file = out.into_inner().map_err(|error| io("write the pack", to)(error.into_error()))?;
            file.sync_all().map_err(io("sync the pack", to))?;
        }
        Ok(self.count)
    }

    /// A folder written already, or a path at or below an entry before it:
    /// either would be written twice, and the reader refuses that.
    fn overlaps(&self, path: &[u8]) -> bool {
        self.folders.contains(path)
            || self.done.contains(path)
            || path
                .iter()
                .enumerate()
                .any(|(at, byte)| *byte == b'/' && self.done.contains(&path[..at]))
    }

    /// One entry of the disk, and everything below it for a folder.
    fn walk(&mut self, path: Vec<u8>, from: &Path) -> Result<(), PackError> {
        let meta = std::fs::symlink_metadata(from).map_err(io("look at", from))?;
        let mode = meta.permissions().mode() & 0o7777;
        let file_type = meta.file_type();
        if file_type.is_dir() {
            self.folder(&path, mode)?;
            let mut names = Vec::new();
            for child in std::fs::read_dir(from).map_err(io("read the folder", from))? {
                names.push(child.map_err(io("read the folder", from))?.file_name());
            }
            // The same folder gives the same bytes (card E806b compares two packages).
            names.sort_by(|a, b| a.as_bytes().cmp(b.as_bytes()));
            for name in names {
                let mut child = path.clone();
                child.push(b'/');
                child.extend_from_slice(name.as_bytes());
                self.walk(child, &from.join(&name))?;
            }
            Ok(())
        } else if file_type.is_file() {
            self.file(&path, mode, meta.len(), from)
        } else if file_type.is_symlink() {
            self.link(&path, mode, from)
        } else {
            tracing::info!(path = %String::from_utf8_lossy(&path), "a FIFO, a socket or a device is left out of a pack");
            Ok(())
        }
    }

    fn folder(&mut self, path: &[u8], mode: u32) -> Result<(), PackError> {
        self.header(KIND_FOLDER, path, mode, 0)?;
        self.folders.insert(path.to_vec());
        Ok(())
    }

    fn file(&mut self, path: &[u8], mode: u32, size: u64, from: &Path) -> Result<(), PackError> {
        // A link put in its place since the look is not read through.
        let file = OpenOptions::new()
            .read(true)
            .custom_flags(no_follow())
            .open(from)
            .map_err(io("open", from))?;
        self.header(KIND_FILE, path, mode, size)?;
        let to = self.to;
        let Some(out) = self.out.as_mut() else {
            // A measure: the file opened as the writer opens it, its data
            // counted, not read.
            self.count.bytes += size;
            return Ok(());
        };
        copy_exact(&mut BufReader::new(file), size, out).map_err(|error| match error {
            CopyError::Short => io("read", from)(std::io::Error::new(
                ErrorKind::UnexpectedEof,
                "the file got shorter while it was packed",
            )),
            CopyError::Read(error) => io("read", from)(error),
            CopyError::Write(error) => io("write the pack", to)(error),
        })?;
        self.count.bytes += size;
        Ok(())
    }

    fn link(&mut self, path: &[u8], mode: u32, from: &Path) -> Result<(), PackError> {
        if self.kind != PackKind::Shared {
            tracing::info!(path = %String::from_utf8_lossy(path), kind = ?self.kind, "a link is left out of the pack: it stays in the old copy");
            return Ok(());
        }
        let target = std::fs::read_link(from).map_err(io("read the link", from))?;
        let target = target.as_os_str().as_bytes();
        if target.len() > MOVE_PACK_PATH_MAX_BYTES {
            return Err(PackError::TooLarge(format!(
                "the target of a link is above {MOVE_PACK_PATH_MAX_BYTES} bytes"
            )));
        }
        self.header(KIND_LINK, path, mode, target.len() as u64)?;
        self.put(target)?;
        // The header passed the path rule: the path is UTF-8.
        self.links.push((String::from_utf8_lossy(path).into_owned(), target.to_vec()));
        Ok(())
    }

    /// The link rule of the reader (7.5), for every link of the pack: a
    /// target that is empty or absolute, or that pops with `..` a part that
    /// is not a folder of this pack, or the root, cannot travel. A pack that
    /// the writer makes is one that the reader takes.
    fn check_links(&self) -> Result<(), PackError> {
        let folders: HashMap<String, u8> = self
            .folders
            .iter()
            .map(|folder| (String::from_utf8_lossy(folder).into_owned(), KIND_FOLDER))
            .collect();
        for (path, target) in &self.links {
            let refused = if target.is_empty() || target.starts_with(b"/") {
                Err(damaged("an empty or absolute target"))
            } else {
                check_target(&folders, path, target)
            };
            if let Err(why) = refused {
                tracing::info!(%why, path = %shown(path.as_bytes()), "a link of a pack breaks the link rule of the reader");
                return Err(PackError::CannotTravel(shown(path.as_bytes())));
            }
        }
        Ok(())
    }

    /// Everything of an entry but its data, once the limits allow it.
    fn header(&mut self, kind: u8, path: &[u8], mode: u32, size: u64) -> Result<(), PackError> {
        self.count.entries += 1;
        if self.count.entries > MOVE_PACK_ENTRIES_MAX as u64 {
            return Err(PackError::TooLarge(format!(
                "a pack holds more than {MOVE_PACK_ENTRIES_MAX} entries"
            )));
        }
        let length = match u16::try_from(path.len()) {
            Ok(length) if path.len() <= MOVE_PACK_PATH_MAX_BYTES => length,
            _ => {
                return Err(PackError::TooLarge(format!(
                    "a path of a pack is above {MOVE_PACK_PATH_MAX_BYTES} bytes"
                )));
            }
        };
        // A pack that the writer makes is one that the reader takes (7.5).
        if let Err(why) = path_rule(path) {
            tracing::info!(why, path = %shown(path), "a path of a pack breaks the path rule");
            return Err(PackError::CannotTravel(shown(path)));
        }
        self.put(&[kind])?;
        self.put(&length.to_be_bytes())?;
        self.put(path)?;
        self.put(&mode.to_be_bytes())?;
        self.put(&size.to_be_bytes())
    }

    fn put(&mut self, bytes: &[u8]) -> Result<(), PackError> {
        if let Some(out) = self.out.as_mut() {
            out.write_all(bytes).map_err(io("write the pack", self.to))?;
        }
        self.count.bytes += bytes.len() as u64;
        Ok(())
    }
}

// ---------------------------------------------------------------- the reader

struct Reader<'a> {
    kind: PackKind,
    pack: &'a Path,
    into: &'a Path,
    input: BufReader<File>,
    count: PackCount,
    /// Every path of the pack so far, with its kind.
    seen: HashMap<String, u8>,
    /// The folders made, in order, with the mode each gets at the end.
    folders: Vec<(PathBuf, u32)>,
    /// The links, path and target, made once every folder of the pack is
    /// known: a target may pass through a folder that comes after its link.
    links: Vec<(String, Vec<u8>)>,
}

impl Reader<'_> {
    fn unpack(&mut self) -> Result<PackCount, PackError> {
        if self.array::<8>()? != *PACK_MAGIC {
            return Err(damaged("another first line"));
        }
        loop {
            let [kind] = self.array::<1>()?;
            if kind == KIND_END {
                break;
            }
            self.entry(kind)?;
        }
        if !self.at_end()? {
            return Err(damaged("bytes after the end"));
        }
        for (path, target) in &self.links {
            check_target(&self.seen, path, target)?;
        }
        for (path, target) in &self.links {
            let place = self.into.join(path);
            std::os::unix::fs::symlink(OsStr::from_bytes(target), &place).map_err(made("make the link", path, &place))?;
        }
        // Children before parents: a folder that its own mode closes has
        // its entries in, and their modes, before it closes.
        for (folder, mode) in self.folders.iter().rev() {
            std::fs::set_permissions(folder, Permissions::from_mode(*mode)).map_err(io("set the mode of", folder))?;
        }
        Ok(self.count)
    }

    /// One entry: every rule that the header can break, then the disk.
    fn entry(&mut self, kind: u8) -> Result<(), PackError> {
        if !matches!(kind, KIND_FILE | KIND_FOLDER | KIND_LINK) {
            return Err(damaged(format!("the unknown kind {kind}")));
        }
        self.count.entries += 1;
        if self.count.entries > MOVE_PACK_ENTRIES_MAX as u64 {
            return Err(damaged(format!("more than {MOVE_PACK_ENTRIES_MAX} entries")));
        }
        let length = usize::from(u16::from_be_bytes(self.array()?));
        if length > MOVE_PACK_PATH_MAX_BYTES {
            return Err(damaged(format!("a path of {length} bytes")));
        }
        let bytes = self.vec(length)?;
        let path = match path_rule(&bytes) {
            Ok(path) => path.to_owned(),
            Err(why) => return Err(damaged(format!("the path {:?}: {why}", shown(&bytes)))),
        };
        let mode = u32::from_be_bytes(self.array()?) & 0o777;
        let size = u64::from_be_bytes(self.array()?);
        self.check_place(&path)?;
        match kind {
            KIND_FOLDER => self.folder(&path, mode, size)?,
            KIND_FILE => self.file(&path, mode, size)?,
            _ => self.link(&path, size)?,
        }
        self.seen.insert(path, kind);
        Ok(())
    }

    /// Not seen before, and below a folder that this pack made before it:
    /// so no entry writes through a link or into a folder of the disk.
    fn check_place(&self, path: &str) -> Result<(), PackError> {
        if self.seen.contains_key(path) {
            return Err(damaged(format!("{path} twice")));
        }
        if let Some((parent, _)) = path.rsplit_once('/')
            && self.seen.get(parent) != Some(&KIND_FOLDER)
        {
            return Err(damaged(format!("{path} is not below a folder of the pack")));
        }
        Ok(())
    }

    fn folder(&mut self, path: &str, mode: u32, size: u64) -> Result<(), PackError> {
        if size != 0 {
            return Err(damaged(format!("the folder {path} has a size")));
        }
        let place = self.into.join(path);
        // 0700 while the reader writes into it; its own mode comes last.
        DirBuilder::new()
            .mode(0o700)
            .create(&place)
            .map_err(made("make the folder", path, &place))?;
        self.folders.push((place, mode));
        Ok(())
    }

    fn file(&mut self, path: &str, mode: u32, size: u64) -> Result<(), PackError> {
        let place = self.into.join(path);
        let mut file = OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(0o600)
            .custom_flags(no_follow())
            .open(&place)
            .map_err(made("make the file", path, &place))?;
        let pack = self.pack;
        copy_exact(&mut self.input, size, &mut file).map_err(|error| match error {
            CopyError::Short => damaged(format!("the data of {path} is shorter than its size")),
            CopyError::Read(error) => io("read the pack", pack)(error),
            CopyError::Write(error) => io("write", &place)(error),
        })?;
        self.count.bytes += size;
        // On the open file: the exact bits, whatever the umask.
        file.set_permissions(Permissions::from_mode(mode))
            .map_err(io("set the mode of", &place))
    }

    fn link(&mut self, path: &str, size: u64) -> Result<(), PackError> {
        if self.kind != PackKind::Shared {
            return Err(damaged(format!("the link {path} in a pack of the kind {:?}", self.kind)));
        }
        let length = match usize::try_from(size) {
            Ok(length) if length <= MOVE_PACK_PATH_MAX_BYTES => length,
            _ => return Err(damaged(format!("the target of {path} has {size} bytes"))),
        };
        let target = self.vec(length)?;
        if target.is_empty() || target.contains(&0) {
            return Err(damaged(format!("the link {path} has an empty target or a NUL in it")));
        }
        if target.starts_with(b"/") {
            return Err(damaged(format!("the link {path} has an absolute target")));
        }
        self.links.push((path.to_owned(), target));
        Ok(())
    }

    fn array<const N: usize>(&mut self) -> Result<[u8; N], PackError> {
        let mut bytes = [0u8; N];
        self.fill(&mut bytes)?;
        Ok(bytes)
    }

    /// `length` is a path or a link target, checked against
    /// `MOVE_PACK_PATH_MAX_BYTES` by the caller.
    fn vec(&mut self, length: usize) -> Result<Vec<u8>, PackError> {
        let mut bytes = vec![0u8; length];
        self.fill(&mut bytes)?;
        Ok(bytes)
    }

    fn fill(&mut self, bytes: &mut [u8]) -> Result<(), PackError> {
        match self.input.read_exact(bytes) {
            Ok(()) => {
                self.count.bytes += bytes.len() as u64;
                Ok(())
            }
            Err(error) if error.kind() == ErrorKind::UnexpectedEof => Err(damaged("the pack stops before its end")),
            Err(error) => Err(io("read the pack", self.pack)(error)),
        }
    }

    fn at_end(&mut self) -> Result<bool, PackError> {
        match self.input.by_ref().bytes().next() {
            None => Ok(true),
            Some(Ok(_)) => Ok(false),
            Some(Err(error)) => Err(io("read the pack", self.pack)(error)),
        }
    }
}

/// The path rule of CONTRACTS-6.md 3.1, on bytes: the path, or why not.
fn path_rule(bytes: &[u8]) -> Result<&str, &'static str> {
    let path = std::str::from_utf8(bytes).map_err(|_| "not UTF-8")?;
    // A NUL is a control character too.
    if path.chars().any(char::is_control) {
        return Err("a control character");
    }
    // An empty or an absolute path has an empty part.
    for part in path.split('/') {
        if part.is_empty() || part == "." || part == ".." {
            return Err("an empty, . or .. part");
        }
        // The Mac's disk does not tell `.git` from `.GIT`.
        if part.eq_ignore_ascii_case(".git") {
            return Err("a .git part");
        }
    }
    Ok(path)
}

/// A link target, resolved as text from the folder of the link, never by
/// asking the disk (7.5): `.` and an empty part stay, a name goes down, and
/// `..` pops only a folder entry of this pack. A link or a name that the
/// pack did not make as a folder could lead anywhere once popped; and
/// nothing pops the root.
fn check_target(seen: &HashMap<String, u8>, path: &str, target: &[u8]) -> Result<(), PackError> {
    let mut at: Vec<&[u8]> = path.as_bytes().split(|byte| *byte == b'/').collect();
    at.pop();
    for part in target.split(|byte| *byte == b'/') {
        match part {
            b"" | b"." => {}
            b".." => {
                let folder = at.join(&b'/');
                let made = std::str::from_utf8(&folder).ok().and_then(|folder| seen.get(folder));
                if at.is_empty() || made != Some(&KIND_FOLDER) {
                    return Err(damaged(format!("the link {path} goes up from what is not a folder of the pack")));
                }
                at.pop();
            }
            name => at.push(name),
        }
    }
    Ok(())
}

/// A path for a person: what is not UTF-8 replaced, a control character
/// escaped (`Icon\r`).
fn shown(path: &[u8]) -> String {
    let mut out = String::new();
    for character in String::from_utf8_lossy(path).chars() {
        if character.is_control() {
            out.extend(character.escape_default());
        } else {
            out.push(character);
        }
    }
    out
}

// ------------------------------------------------------------------- shared

/// Why `copy_exact` stopped.
enum CopyError {
    /// The source ended before the size.
    Short,
    Read(std::io::Error),
    Write(std::io::Error),
}

/// Exactly `size` bytes, one buffer of the reader at a time: `size` is
/// never allocated, so a size from a pack cannot take the memory.
fn copy_exact(from: &mut impl BufRead, size: u64, to: &mut impl Write) -> Result<(), CopyError> {
    let mut left = size;
    while left > 0 {
        let chunk = match from.fill_buf() {
            Ok(chunk) => chunk,
            Err(error) if error.kind() == ErrorKind::Interrupted => continue,
            Err(error) => return Err(CopyError::Read(error)),
        };
        if chunk.is_empty() {
            return Err(CopyError::Short);
        }
        let take = usize::try_from(left).map_or(chunk.len(), |left| left.min(chunk.len()));
        to.write_all(&chunk[..take]).map_err(CopyError::Write)?;
        from.consume(take);
        left -= take as u64;
    }
    Ok(())
}

/// `O_NOFOLLOW` for `OpenOptions`: a link at the last part is never opened.
fn no_follow() -> i32 {
    rustix::fs::OFlags::NOFOLLOW.bits() as i32
}

fn damaged(why: impl Into<String>) -> PackError {
    PackError::Damaged(why.into())
}

fn io<'a>(what: &'static str, path: &'a Path) -> impl FnOnce(std::io::Error) -> PackError + 'a {
    move |source| PackError::Io {
        what,
        path: path.to_path_buf(),
        source,
    }
}

/// The error of making an entry. The reader refused a path seen before, so
/// `EEXIST` here is a name that the disk folds into one already made.
fn made<'a>(what: &'static str, path: &'a str, place: &'a Path) -> impl FnOnce(std::io::Error) -> PackError + 'a {
    move |source| {
        if source.kind() == ErrorKind::AlreadyExists {
            PackError::SameName(path.to_owned())
        } else {
            io(what, place)(source)
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The check of wave 2, nit 6: the measure of a prepare is the pack of
    /// step 4, by the same writer. A FIFO is left out (its name is never
    /// judged), a link is measured, the size is the pack file's, and a path
    /// above the limit or a link that cannot travel stops both the same way.
    /// The old measure judged the FIFO's name and missed the path limit.
    #[test]
    fn fix_agents_engine_the_measure_of_a_pack_is_the_pack() {
        let dir = tempfile::tempdir().expect("temp dir");
        let data = dir.path().join("data");
        std::fs::create_dir_all(data.join("deep")).expect("folders");
        std::fs::write(data.join("a.txt"), "12345").expect("write");
        std::fs::write(data.join("deep/b.txt"), "123").expect("write");
        std::os::unix::fs::symlink("a.txt", data.join("link")).expect("a link");
        let fifo = data.join("pipe\u{1}x");
        let made = std::process::Command::new("mkfifo").arg(&fifo).status().expect("mkfifo runs");
        assert!(made.success());
        let entries = [PackEntry {
            path: "data".into(),
            from: data.clone(),
        }];
        let measured = pack_bytes(PackKind::Shared, &entries).expect("measured");
        let to = dir.path().join("shared.pack");
        let written = write_pack(PackKind::Shared, &entries, &to).expect("written");
        assert_eq!(measured, written);
        assert_eq!(measured.bytes, std::fs::metadata(&to).expect("the pack").len());
        // A path above `MOVE_PACK_PATH_MAX_BYTES` (a Mac's disk takes no
        // such path, so the entry's own path is long), and a link that
        // leaves: both stop the measure as they stop the pack.
        let long = [PackEntry {
            path: "x".repeat(MOVE_PACK_PATH_MAX_BYTES + 1),
            from: data.join("a.txt"),
        }];
        assert!(matches!(pack_bytes(PackKind::Shared, &long), Err(PackError::TooLarge(_))));
        assert!(matches!(
            write_pack(PackKind::Shared, &long, &dir.path().join("long.pack")),
            Err(PackError::TooLarge(_))
        ));
        std::os::unix::fs::symlink("/etc", data.join("away")).expect("a link");
        assert!(matches!(pack_bytes(PackKind::Shared, &entries), Err(PackError::CannotTravel(_))));
        assert!(matches!(
            write_pack(PackKind::Shared, &entries, &dir.path().join("away.pack")),
            Err(PackError::CannotTravel(_))
        ));
    }

    /// One entry as 7.5 writes it, with a size that the test chooses.
    fn raw(kind: u8, path: &[u8], mode: u32, size: u64, data: &[u8]) -> Vec<u8> {
        let mut out = vec![kind];
        out.extend_from_slice(&u16::try_from(path.len()).expect("a short path").to_be_bytes());
        out.extend_from_slice(path);
        out.extend_from_slice(&mode.to_be_bytes());
        out.extend_from_slice(&size.to_be_bytes());
        out.extend_from_slice(data);
        out
    }

    fn pack(entries: &[Vec<u8>]) -> Vec<u8> {
        let mut out = PACK_MAGIC.to_vec();
        for entry in entries {
            out.extend_from_slice(entry);
        }
        out.push(KIND_END);
        out
    }

    /// The kind and the path of each entry that the writer made.
    fn decode(bytes: &[u8]) -> Vec<(u8, String)> {
        let mut at = PACK_MAGIC.len();
        let mut out = Vec::new();
        while bytes[at] != KIND_END {
            let kind = bytes[at];
            let length = usize::from(u16::from_be_bytes([bytes[at + 1], bytes[at + 2]]));
            let path = String::from_utf8(bytes[at + 3..at + 3 + length].to_vec()).expect("UTF-8");
            at += 3 + length + 4;
            let size = u64::from_be_bytes(bytes[at..at + 8].try_into().expect("8 bytes"));
            at += 8 + usize::try_from(size).expect("a small size");
            out.push((kind, path));
        }
        assert_eq!(at + 1, bytes.len(), "nothing after the end");
        out
    }

    struct Read {
        _dir: tempfile::TempDir,
        into: PathBuf,
        result: Result<PackCount, PackError>,
    }

    fn read(kind: PackKind, bytes: &[u8]) -> Read {
        let dir = tempfile::tempdir().expect("temp dir");
        let pack = dir.path().join("the.pack");
        std::fs::write(&pack, bytes).expect("write the pack");
        let into = dir.path().join("out");
        let result = read_pack(kind, &pack, &into, &[]);
        Read { _dir: dir, into, result }
    }

    fn folder(path: &str) -> Vec<u8> {
        raw(KIND_FOLDER, path.as_bytes(), 0o755, 0, b"")
    }

    fn link(path: &str, target: &str) -> Vec<u8> {
        raw(KIND_LINK, path.as_bytes(), 0o777, target.len() as u64, target.as_bytes())
    }

    fn assert_damaged(read: &Read, what: &str) {
        assert!(matches!(read.result, Err(PackError::Damaged(_))), "{what}: {:?}", read.result);
        assert!(!read.into.exists(), "{what}: the folder is removed");
    }

    #[test]
    fn e805_path_length_past_the_end() {
        let mut bytes = PACK_MAGIC.to_vec();
        bytes.push(KIND_FILE);
        bytes.extend_from_slice(&4000u16.to_be_bytes());
        bytes.extend_from_slice(b"abc");
        assert_damaged(&read(PackKind::Worktree, &bytes), "a path length past the end");
    }

    #[test]
    fn e805_size_max_refused() {
        let file = raw(KIND_FILE, b"a", 0o644, u64::MAX, b"some bytes");
        assert_damaged(&read(PackKind::Worktree, &pack(&[file])), "a file of u64::MAX bytes");
        let link = raw(KIND_LINK, b"l", 0o777, u64::MAX, b"a");
        assert_damaged(&read(PackKind::Shared, &pack(&[link])), "a link target of u64::MAX bytes");
    }

    #[test]
    fn e805_folder_with_size_refused() {
        let folder = raw(KIND_FOLDER, b"d", 0o755, 3, b"abc");
        assert_damaged(&read(PackKind::Worktree, &pack(&[folder])), "a folder with a size");
    }

    #[test]
    fn e805_empty_link_target_refused() {
        let link = raw(KIND_LINK, b"l", 0o777, 0, b"");
        assert_damaged(&read(PackKind::Shared, &pack(&[link])), "a link target of 0 bytes");
    }

    #[test]
    fn e805_link_down_and_up_accepted() {
        let entries = [
            raw(KIND_FOLDER, b"a", 0o755, 0, b""),
            raw(KIND_FOLDER, b"b", 0o755, 0, b""),
            raw(KIND_LINK, b"l", 0o777, 6, b"a/../b"),
        ];
        let read = read(PackKind::Shared, &pack(&entries));
        assert_eq!(read.result.as_ref().map(|count| count.entries).ok(), Some(3));
        assert_eq!(std::fs::read_link(read.into.join("l")).expect("a link"), Path::new("a/../b"));
    }

    #[test]
    fn e805_empty_last_folder() {
        let entries = [raw(KIND_FILE, b"x", 0o644, 1, b"x"), raw(KIND_FOLDER, b"empty", 0o750, 0, b"")];
        let bytes = pack(&entries);
        let read = read(PackKind::Worktree, &bytes);
        let count = read.result.as_ref().expect("an empty folder last");
        assert_eq!((count.entries, count.bytes), (2, bytes.len() as u64));
        let meta = std::fs::symlink_metadata(read.into.join("empty")).expect("the folder");
        assert!(meta.is_dir());
        assert_eq!(meta.permissions().mode() & 0o777, 0o750);
        assert_eq!(std::fs::read_dir(read.into.join("empty")).expect("read").count(), 0);
    }

    #[test]
    fn e805_shared_parent_written_once() {
        let dir = tempfile::tempdir().expect("temp dir");
        std::fs::write(dir.path().join("a.txt"), b"a").expect("write");
        std::fs::write(dir.path().join("b.txt"), b"b").expect("write");
        let to = dir.path().join("the.pack");
        let entries = [
            PackEntry {
                path: "p/q/a.txt".into(),
                from: dir.path().join("a.txt"),
            },
            PackEntry {
                path: "p/q/b.txt".into(),
                from: dir.path().join("b.txt"),
            },
        ];
        let count = write_pack(PackKind::Worktree, &entries, &to).expect("the writer");
        let bytes = std::fs::read(&to).expect("read the pack");
        let want = [
            (KIND_FOLDER, "p".to_string()),
            (KIND_FOLDER, "p/q".to_string()),
            (KIND_FILE, "p/q/a.txt".to_string()),
            (KIND_FILE, "p/q/b.txt".to_string()),
        ];
        assert_eq!(decode(&bytes), want);
        assert_eq!((count.entries, count.bytes), (4, bytes.len() as u64));
        let into = dir.path().join("out");
        read_pack(PackKind::Worktree, &to, &into, &[]).expect("the reader takes it");
        assert_eq!(std::fs::read(into.join("p/q/b.txt")).expect("read"), b"b");
    }

    #[test]
    fn e805_missing_from() {
        let dir = tempfile::tempdir().expect("temp dir");
        let to = dir.path().join("the.pack");
        let entries = [PackEntry {
            path: "gone".into(),
            from: dir.path().join("not-there"),
        }];
        let result = write_pack(PackKind::Worktree, &entries, &to);
        assert!(matches!(result, Err(PackError::Io { .. })), "{result:?}");
        assert!(!to.exists(), "the file of a failed writer is removed");
    }

    /// Check of E805, major 1: `..` after a link goes up from the link's
    /// target, so a target passes only through folders of this pack, in any
    /// order of the entries and with the exact bytes of a folder.
    #[test]
    fn e805_link_through_a_link_refused() {
        for (entries, what) in [
            (vec![folder("d"), link("d/up", ".."), link("x", "d/up/..")], "through a link"),
            (
                vec![link("a", "z/up/.."), folder("z"), link("z/up", "..")],
                "through a link that comes after",
            ),
            (
                vec![folder("d"), link("d/up", ".."), link("x", "d/UP/..")],
                "through a link in another case",
            ),
            (vec![link("x", "nm/..")], "through a name that is not in the pack"),
            (
                vec![link("x", "node_modules/../.git/hooks")],
                "through a shared folder of the worktree",
            ),
        ] {
            assert_damaged(&read(PackKind::Shared, &pack(&entries)), what);
        }
    }

    /// Check of E805, major 2 (7.5, lead): the writer refuses a path that the
    /// reader would refuse, with the text of 7.5, and removes its file.
    #[test]
    fn e805_writer_path_rule() {
        let dir = tempfile::tempdir().expect("temp dir");
        let context = dir.path().join("context");
        std::fs::create_dir_all(context.join("lib/.GIT")).expect("a nested repository");
        let icon = dir.path().join("icon");
        std::fs::create_dir_all(&icon).expect("folder");
        std::fs::write(icon.join("Icon\r"), b"").expect("the icon file of macOS");
        for (from, want) in [(icon, ".context/Icon\\r"), (context, ".context/lib/.GIT")] {
            let to = dir.path().join("the.pack");
            let entries = [PackEntry {
                path: ".context".into(),
                from,
            }];
            match write_pack(PackKind::Worktree, &entries, &to) {
                Err(PackError::CannotTravel(path)) => {
                    assert_eq!(path, want);
                    let error = EngineError::from(PackError::CannotTravel(path));
                    assert_eq!(error.code, ErrorCode::FailedPrecondition);
                    assert_eq!(error.message, format!("{want} cannot travel: rename or remove it, then move again"));
                }
                other => panic!("{want}: {other:?}"),
            }
            assert!(!to.exists(), "{want}: the file of a refused writer is removed");
        }
    }

    /// 7.5 (lead, 17 Nov): `worktree.pack` holds no link. The writer leaves
    /// one out and writes the rest; the reader refuses one, even inside.
    #[test]
    fn e805_no_link_in_worktree_pack() {
        let dir = tempfile::tempdir().expect("temp dir");
        let src = dir.path().join("src");
        std::fs::create_dir_all(&src).expect("folder");
        std::fs::write(src.join("plan.md"), b"plan").expect("write");
        std::os::unix::fs::symlink("plan.md", src.join("to-plan")).expect("a link");
        let to = dir.path().join("the.pack");
        let entries = [PackEntry {
            path: ".context".into(),
            from: src,
        }];
        write_pack(PackKind::Worktree, &entries, &to).expect("the writer");
        let want = [(KIND_FOLDER, ".context".to_string()), (KIND_FILE, ".context/plan.md".to_string())];
        assert_eq!(decode(&std::fs::read(&to).expect("read the pack")), want);
        let inside = [raw(KIND_FILE, b"a", 0o644, 1, b"a"), link("l", "a")];
        assert_damaged(&read(PackKind::Worktree, &pack(&inside)), "a link in worktree.pack");
    }

    /// Check of E805, minor 5: entries that overlap would write a path twice.
    #[test]
    fn e805_overlapping_entries_refused() {
        let dir = tempfile::tempdir().expect("temp dir");
        let context = dir.path().join(".context");
        std::fs::create_dir_all(&context).expect("folder");
        std::fs::write(context.join("plan.md"), b"plan").expect("write");
        let whole = PackEntry {
            path: ".context".into(),
            from: context.clone(),
        };
        let plan = PackEntry {
            path: ".context/plan.md".into(),
            from: context.join("plan.md"),
        };
        for entries in [[plan.clone(), whole.clone()], [whole, plan]] {
            let to = dir.path().join("the.pack");
            let result = write_pack(PackKind::Worktree, &entries, &to);
            assert!(matches!(result, Err(PackError::Io { .. })), "{result:?}");
            assert!(!to.exists(), "the file of a refused writer is removed");
        }
    }

    /// Check of E805, minor 7: a folder that its mode closed (0500) is opened
    /// again before the folder of a refused pack is removed.
    #[test]
    fn e805_discard_opens_closed_folders() {
        let dir = tempfile::tempdir().expect("temp dir");
        let into = dir.path().join("out");
        let closed = into.join("closed");
        std::fs::create_dir_all(&closed).expect("folders");
        std::fs::write(closed.join("in.txt"), b"in").expect("write");
        std::fs::set_permissions(&closed, Permissions::from_mode(0o500)).expect("mode");
        discard(&into, &[(closed, 0o500)]);
        assert!(!into.exists(), "the folder of a refused pack is removed");
    }
}
