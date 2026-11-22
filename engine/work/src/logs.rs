//! Card E1204. The logs (CONTRACTS-12.md section 10): the list, clear and
//! delete, the level and the retention, and the read of a file.

mod files;
mod redact;

use std::collections::BTreeMap;
use std::sync::{Arc, Weak};

use pitwall_core::limits::{DEBUG_KEEP_DAYS, ENGINE_LOG_KEEP_MB, LOG_SWEEP_EVERY};
use pitwall_core::{EngineError, Paths, log_level};
use pitwall_protocol::pb;

use crate::engine::{Engine, Inner, now_ms};
use files::Kind;

/// The levels of `set_log_settings`.
const LEVELS: [&str; 5] = ["error", "warn", "info", "debug", "trace"];

/// The level with nothing kept: the one of `pitwalld` with no `PITWALL_LOG`.
const DEFAULT_LEVEL: &str = "info";

/// The rows of `log_setting` (10.2), with their defaults.
struct Settings(BTreeMap<String, String>);

impl Settings {
    fn level(&self) -> &str {
        match self.0.get("level") {
            Some(level) if LEVELS.contains(&level.as_str()) => level,
            Some(level) => {
                tracing::warn!(%level, "the kept log level is not a level: its default holds");
                DEFAULT_LEVEL
            }
            None => DEFAULT_LEVEL,
        }
    }

    fn number(&self, key: String, default: u32) -> u32 {
        let Some(value) = self.0.get(&key) else { return default };
        value.parse().unwrap_or_else(|error| {
            tracing::warn!(%error, %key, "a log setting is not a number: its default holds");
            default
        })
    }

    /// The limit of one of the four logs in MB; 0 is no limit.
    fn keep_mb(&self, kind: Kind) -> u32 {
        self.number(format!("keep_mb.{}", kind.name()), ENGINE_LOG_KEEP_MB)
    }

    /// The age of the Claude debug files in days; 0 is no limit.
    fn keep_days(&self) -> u32 {
        self.number(format!("keep_days.{}", Kind::ClaudeDebug.name()), DEBUG_KEEP_DAYS)
    }

    /// The retention of each kind that has one, in the order of 10.1.
    fn retention(&self) -> Vec<pb::LogRetention> {
        let mut retention: Vec<pb::LogRetention> = Kind::LOGS
            .into_iter()
            .map(|kind| pb::LogRetention {
                kind: kind.name().to_string(),
                keep_days: 0,
                keep_mb: self.keep_mb(kind),
            })
            .collect();
        retention.push(pb::LogRetention {
            kind: Kind::ClaudeDebug.name().to_string(),
            keep_days: self.keep_days(),
            keep_mb: 0,
        });
        retention
    }
}

/// A blocking call of `files`, off the async threads.
async fn blocking<T: Send + 'static>(
    paths: &Paths,
    call: impl FnOnce(&Paths) -> Result<T, EngineError> + Send + 'static,
) -> Result<T, EngineError> {
    let paths = paths.clone();
    tokio::task::spawn_blocking(move || call(&paths))
        .await
        .map_err(|error| EngineError::internal("the logs", error))?
}

impl Engine {
    fn log_settings(&self) -> Result<Settings, EngineError> {
        self.store(|s| s.log_settings()).map(Settings)
    }

    /// `list_log_files` (10.2).
    pub(crate) async fn list_log_files(&self) -> Result<pb::LogFiles, EngineError> {
        let settings = self.log_settings()?;
        let (files, disk_free_bytes) = blocking(self.paths(), |paths| Ok((files::list(paths, now_ms()), files::disk_free(paths)?))).await?;
        Ok(pb::LogFiles {
            total_bytes: files.iter().map(|file| file.size).sum(),
            files,
            disk_free_bytes,
            level: settings.level().to_string(),
            retention: settings.retention(),
        })
    }

    /// `log_file_action` (10.2).
    pub(crate) async fn log_file_action(&self, action: pb::LogFileAction) -> Result<pb::LogFiles, EngineError> {
        let entry = files::parse_id(self.paths(), &action.id)?;
        let kind = entry.kind.name();
        let bytes = blocking(self.paths(), move |paths| files::act(paths, &entry, action.clear)).await?;
        if action.clear {
            tracing::info!(kind, bytes, "a log was cleared");
        } else {
            tracing::info!(kind, bytes, "the Claude debug files of a chat were deleted");
        }
        self.list_log_files().await
    }

    /// `set_log_settings` (10.2). Every value is checked before one is kept.
    pub(crate) async fn set_log_settings(&self, set: pb::SetLogSettings) -> Result<pb::LogFiles, EngineError> {
        let mut rows = Vec::new();
        if let Some(level) = &set.level {
            if !LEVELS.contains(&level.as_str()) {
                return Err(EngineError::invalid("The log level is error, warn, info, debug or trace."));
            }
            rows.push(("level".to_string(), level.clone()));
        }
        for retention in &set.retention {
            match Kind::named(&retention.kind) {
                Some(kind) if kind.is_log() => {
                    if retention.keep_days != 0 {
                        return Err(EngineError::invalid("A log of the engine is kept by size, in MB, not by days."));
                    }
                    rows.push((format!("keep_mb.{}", kind.name()), retention.keep_mb.to_string()));
                }
                Some(Kind::ClaudeDebug) => {
                    if retention.keep_mb != 0 {
                        return Err(EngineError::invalid("The Claude debug files are kept by age, in days, not by MB."));
                    }
                    rows.push((format!("keep_days.{}", Kind::ClaudeDebug.name()), retention.keep_days.to_string()));
                }
                _ => {
                    return Err(EngineError::invalid(
                        "Only the logs of the engine and the Claude debug files have a retention.",
                    ));
                }
            }
        }
        self.store(|s| s.set_log_settings(&rows))?;
        if let Some(level) = &set.level {
            log_level::set(level)?;
            tracing::info!(level = %level, "the log level changed");
        }
        self.list_log_files().await
    }

    /// `read_log_file` (10.2). The chunk starts at the offset asked; a
    /// Claude debug file comes redacted, its offsets in the redacted text.
    pub(crate) async fn read_log_file(&self, read: pb::ReadLogFile) -> Result<pb::LogChunk, EngineError> {
        let entry = files::parse_id(self.paths(), &read.id)?;
        let offset = read.offset;
        let (data, size) = blocking(self.paths(), move |paths| files::read(paths, &entry, offset)).await?;
        Ok(pb::LogChunk {
            id: read.id,
            offset,
            data,
            size,
        })
    }

    /// The retention of 10.3, once. Each file deleted or cut is one INFO
    /// line with its kind and size.
    async fn sweep_logs(&self) -> Result<(), EngineError> {
        let settings = self.log_settings()?;
        let logs: Vec<(Kind, u64)> = Kind::LOGS
            .into_iter()
            .map(|kind| (kind, files::limit_bytes(settings.keep_mb(kind))))
            .collect();
        let keep_days = settings.keep_days();
        blocking(self.paths(), move |paths| {
            for (kind, limit) in logs {
                let Some(path) = files::file_of(paths, kind) else { continue };
                match files::cut_oldest(&path, limit) {
                    Ok(Some((bytes, kept))) => tracing::info!(kind = kind.name(), bytes, kept, "a log was cut to its limit"),
                    Ok(None) => {}
                    Err(error) if error.kind() == std::io::ErrorKind::NotFound => {}
                    Err(error) => tracing::warn!(%error, kind = kind.name(), "a log could not be cut to its limit"),
                }
            }
            for bytes in files::sweep_debug_files(paths, keep_days, std::time::SystemTime::now()) {
                tracing::info!(kind = Kind::ClaudeDebug.name(), bytes, "a log file was deleted by its retention");
            }
            Ok(())
        })
        .await
    }
}

/// At the engine's start: the kept log level, unless `PITWALL_LOG` is set
/// (it wins at the start, 10.2), and the retention now and every
/// `LOG_SWEEP_EVERY` (10.3).
pub(crate) fn start(engine: &Engine) {
    if std::env::var_os("PITWALL_LOG").is_none() {
        let kept = engine.log_settings().and_then(|settings| log_level::set(settings.level()));
        if let Err(error) = kept {
            tracing::warn!(%error, "the kept log level was not applied");
        }
    }
    tokio::spawn(sweep_every(Arc::downgrade(&engine.inner)));
}

/// Ends with the engine.
async fn sweep_every(engine: Weak<Inner>) {
    let mut every = tokio::time::interval(LOG_SWEEP_EVERY);
    every.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Delay);
    loop {
        every.tick().await;
        let Some(inner) = engine.upgrade() else { return };
        if let Err(error) = (Engine { inner }).sweep_logs().await {
            tracing::warn!(%error, "the retention of the logs did not run");
        }
    }
}
