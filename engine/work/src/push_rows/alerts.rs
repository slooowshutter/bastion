//! Per-pairing mute switches. Token rotation is independent of these preferences.

use std::fs::File;
use std::io::{Read, Write};
use std::os::fd::OwnedFd;
use std::os::unix::fs::MetadataExt;
use std::path::PathBuf;

use bastion_core::EngineError;
use bastion_net::devices::DeviceStore;
use bastion_protocol::ids::{is_valid_id, new_id};
use bastion_protocol::pb::{ChangePhoneAlerts, ChangeReviewAlerts, ErrorCode, PhoneAlerts, ReviewAlerts};
use bastion_store::SharedStore;
use bastion_term::registry::Caller;
use prost::Message;
use rustix::fs::{Mode, OFlags, openat};

use super::{NOT_A_PHONE, NotifyKind, PushState, blocking, check_phone};
use crate::engine::Engine;
use crate::helpers::{lock, open_folder, write_via_at};

impl Engine {
    pub(crate) fn review_alerts(&self, caller: &Caller, change: Option<ChangeReviewAlerts>) -> Result<ReviewAlerts, EngineError> {
        let devices = DeviceStore::open(&self.paths().devices_file())?;
        self.inner.push.review_alerts(&devices, caller, change)
    }

    pub(crate) fn read_phone_alerts(&self, caller: &Caller) -> Result<PhoneAlerts, EngineError> {
        let devices = DeviceStore::open(&self.paths().devices_file())?;
        self.inner.push.phone_alerts(&devices, caller, None)
    }

    pub(crate) fn change_phone_alerts(&self, caller: &Caller, change: ChangePhoneAlerts) -> Result<(), EngineError> {
        let devices = DeviceStore::open(&self.paths().devices_file())?;
        self.inner.push.phone_alerts(&devices, caller, Some(change)).map(|_| ())
    }
}

impl PushState {
    pub(crate) fn for_host(folder: PathBuf) -> Self {
        Self {
            alerts_folder: Some(folder),
            ..Self::default()
        }
    }

    pub(super) fn phone_alerts(
        &self,
        devices: &DeviceStore,
        caller: &Caller,
        change: Option<ChangePhoneAlerts>,
    ) -> Result<PhoneAlerts, EngineError> {
        let _guard = lock(&self.alert_changes);
        let folder = self.preference_folder(devices, caller)?;
        let name = filename(&caller.device_id)?;
        let current = read(&folder, &name, &caller.device_id)?;
        let Some(change) = change else { return Ok(current) };
        check_revision(&change.expected_revision, &current.revision)?;
        let (Some(mute_needs_you), Some(mute_finished), Some(mute_failed)) =
            (change.mute_needs_you, change.mute_finished, change.mute_failed)
        else {
            return Err(EngineError::new(ErrorCode::InvalidArgument, "Choose each alert setting."));
        };
        let next = PhoneAlerts {
            revision: new_id(),
            mute_needs_you,
            mute_finished,
            mute_failed,
        };
        write(&folder, &name, next)
    }

    pub(super) fn review_alerts(
        &self,
        devices: &DeviceStore,
        caller: &Caller,
        change: Option<ChangeReviewAlerts>,
    ) -> Result<ReviewAlerts, EngineError> {
        let _guard = lock(&self.alert_changes);
        let folder = self.preference_folder(devices, caller)?;
        let name = review_filename(&caller.device_id)?;
        let current = read_review(&folder, &name, &caller.device_id)?;
        let Some(change) = change else { return Ok(current) };
        check_revision(&change.expected_revision, &current.revision)?;
        let (Some(ready_to_merge), Some(merged)) = (change.ready_to_merge, change.merged) else {
            return Err(EngineError::new(ErrorCode::InvalidArgument, "Choose each review alert setting."));
        };
        write(
            &folder,
            &name,
            ReviewAlerts {
                revision: new_id(),
                ready_to_merge,
                merged,
            },
        )
    }

    fn preference_folder(&self, devices: &DeviceStore, caller: &Caller) -> Result<OwnedFd, EngineError> {
        check_phone(devices, caller)?;
        if caller.connection == 0 {
            return Err(EngineError::new(ErrorCode::FailedPrecondition, NOT_A_PHONE));
        }
        let path = self
            .alerts_folder
            .as_ref()
            .ok_or_else(|| EngineError::new(ErrorCode::FailedPrecondition, "No host for phone alerts."))?;
        open_folder(path).map_err(|error| EngineError::internal("open phone alert folder", error))
    }

    pub(super) async fn permits_review(&self, store: &SharedStore, device: &str, ready: bool) -> bool {
        let Some(path) = self.alerts_folder.clone() else { return false };
        let device = device.to_owned();
        let result = blocking(store, "review alert preferences", move || {
            let name = review_filename(&device)?;
            let folder = open_folder(&path).map_err(|error| EngineError::internal("open review alert folder", error))?;
            read_review(&folder, &name, &device)
        })
        .await;
        match result {
            Ok(alerts) if ready => alerts.ready_to_merge,
            Ok(alerts) => alerts.merged,
            Err(error) => {
                tracing::error!(%error, "skipped one review alert because its preferences could not be read");
                false
            }
        }
    }

    pub(super) async fn permits_alert(&self, store: &SharedStore, device: &str, kind: NotifyKind) -> bool {
        let Some(path) = self.alerts_folder.clone() else { return true };
        let device = device.to_owned();
        let result = blocking(store, "phone alert preferences", move || {
            let name = filename(&device)?;
            let folder = open_folder(&path).map_err(|error| EngineError::internal("open phone alert folder", error))?;
            read(&folder, &name, &device)
        })
        .await;
        match result {
            Ok(alerts) => match kind {
                NotifyKind::NeedsYou => !alerts.mute_needs_you,
                NotifyKind::Finished => !alerts.mute_finished,
                NotifyKind::Failed => !alerts.mute_failed,
            },
            Err(error) => {
                tracing::error!(%error, "skipped one phone alert because its preferences could not be read");
                false
            }
        }
    }
}

fn filename(device: &str) -> Result<String, EngineError> {
    if !is_valid_id(device) {
        return Err(EngineError::new(ErrorCode::FailedPrecondition, NOT_A_PHONE));
    }
    Ok(format!("phone-alerts-{device}.pb"))
}

fn check_revision(expected: &str, current: &str) -> Result<(), EngineError> {
    if expected != current {
        return Err(EngineError::new(
            ErrorCode::FailedPrecondition,
            "Alert settings changed. Refresh and try again.",
        ));
    }
    Ok(())
}

fn write<T: Message>(folder: &OwnedFd, name: &str, next: T) -> Result<T, EngineError> {
    let temp = format!(".{name}.{}.tmp", new_id());
    write_via_at(folder, &temp, name, 0o600, |file| file.write_all(&next.encode_to_vec()))
        .map_err(|error| EngineError::internal("save phone alerts", error))?;
    Ok(next)
}

fn review_filename(device: &str) -> Result<String, EngineError> {
    if !is_valid_id(device) {
        return Err(EngineError::new(ErrorCode::FailedPrecondition, NOT_A_PHONE));
    }
    Ok(format!("review-alerts-{device}.pb"))
}

fn read_review(folder: &OwnedFd, name: &str, device: &str) -> Result<ReviewAlerts, EngineError> {
    let largest = ReviewAlerts {
        revision: device.to_owned(),
        ready_to_merge: true,
        merged: true,
    };
    read_record(folder, name, largest, |record| &record.revision)
}

fn read(folder: &OwnedFd, name: &str, device: &str) -> Result<PhoneAlerts, EngineError> {
    let largest = PhoneAlerts {
        revision: device.to_owned(),
        mute_needs_you: true,
        mute_finished: true,
        mute_failed: true,
    };
    read_record(folder, name, largest, |record| &record.revision)
}

fn read_record<T: Message + Default>(folder: &OwnedFd, name: &str, largest: T, revision: impl Fn(&T) -> &str) -> Result<T, EngineError> {
    let flags = OFlags::RDONLY | OFlags::NOFOLLOW | OFlags::CLOEXEC | OFlags::NONBLOCK;
    let file = match openat(folder, name, flags, Mode::empty()) {
        Err(rustix::io::Errno::NOENT) => return Ok(T::default()),
        Err(error) => return Err(EngineError::internal("open phone alerts", error)),
        Ok(fd) => File::from(fd),
    };
    // All valid revisions have the same encoded length as this validated device UUID.
    let max = largest.encoded_len() as u64;
    let meta = file
        .metadata()
        .map_err(|error| EngineError::internal("inspect phone alerts", error))?;
    let invalid = || EngineError::new(ErrorCode::FailedPrecondition, "The saved alert settings are invalid or unreadable.");
    if !meta.is_file() || meta.nlink() != 1 || meta.mode() & 0o077 != 0 || meta.len() > max {
        return Err(invalid());
    }
    let mut bytes = Vec::new();
    file.take(max + 1)
        .read_to_end(&mut bytes)
        .map_err(|error| EngineError::internal("read phone alerts", error))?;
    if bytes.len() as u64 != meta.len() {
        return Err(invalid());
    }
    let settings = T::decode(bytes.as_slice()).map_err(|error| EngineError::internal("decode phone alerts", error))?;
    if !is_valid_id(revision(&settings)) || settings.encode_to_vec() != bytes {
        return Err(invalid());
    }
    Ok(settings)
}
