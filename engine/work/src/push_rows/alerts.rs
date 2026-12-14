//! Per-pairing mute switches. Token rotation is independent of these preferences.

use std::fs::File;
use std::io::{Read, Write};
use std::os::fd::OwnedFd;
use std::os::unix::fs::MetadataExt;
use std::path::PathBuf;

use bastion_core::EngineError;
use bastion_net::devices::DeviceStore;
use bastion_protocol::ids::{is_valid_id, new_id};
use bastion_protocol::pb::{ChangePhoneAlerts, ErrorCode, PhoneAlerts};
use bastion_store::SharedStore;
use bastion_term::registry::Caller;
use prost::Message;
use rustix::fs::{Mode, OFlags, openat};

use super::{NOT_A_PHONE, NotifyKind, PushState, blocking, check_phone};
use crate::engine::Engine;
use crate::helpers::{lock, open_folder, write_via_at};

impl Engine {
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
        check_phone(devices, caller)?;
        if caller.connection == 0 {
            return Err(EngineError::new(ErrorCode::FailedPrecondition, NOT_A_PHONE));
        }
        let path = self
            .alerts_folder
            .as_ref()
            .ok_or_else(|| EngineError::new(ErrorCode::FailedPrecondition, "No host for phone alerts."))?;
        let name = filename(&caller.device_id)?;
        let folder = open_folder(path).map_err(|error| EngineError::internal("open phone alert folder", error))?;
        let current = read(&folder, &name, &caller.device_id)?;
        let Some(change) = change else { return Ok(current) };
        if change.expected_revision != current.revision {
            return Err(EngineError::new(
                ErrorCode::FailedPrecondition,
                "Alert settings changed. Refresh and try again.",
            ));
        }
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
        let temp = format!(".{name}.{}.tmp", new_id());
        write_via_at(&folder, &temp, &name, 0o600, |file| file.write_all(&next.encode_to_vec()))
            .map_err(|error| EngineError::internal("save phone alerts", error))?;
        Ok(next)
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

fn read(folder: &OwnedFd, name: &str, device: &str) -> Result<PhoneAlerts, EngineError> {
    let flags = OFlags::RDONLY | OFlags::NOFOLLOW | OFlags::CLOEXEC | OFlags::NONBLOCK;
    let file = match openat(folder, name, flags, Mode::empty()) {
        Err(rustix::io::Errno::NOENT) => return Ok(PhoneAlerts::default()),
        Err(error) => return Err(EngineError::internal("open phone alerts", error)),
        Ok(fd) => File::from(fd),
    };
    // All valid revisions have the same encoded length as this validated device UUID.
    let max = PhoneAlerts {
        revision: device.to_owned(),
        mute_needs_you: true,
        mute_finished: true,
        mute_failed: true,
    }
    .encoded_len() as u64;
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
    let settings = PhoneAlerts::decode(bytes.as_slice()).map_err(|error| EngineError::internal("decode phone alerts", error))?;
    if !is_valid_id(&settings.revision) || settings.encode_to_vec() != bytes {
        return Err(invalid());
    }
    Ok(settings)
}
