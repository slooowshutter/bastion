//! Cards E415a and E415b (lead). The device tool on the host
//! (CONTRACTS-4.md section 14): the registration of a device and its
//! `device` stream (E415a), and a call of the hub tool `device_run` with the
//! answers of the device (E415b).
//!
//! The device is always `Caller.device_id` of the connection, never a field
//! of a command. The local socket and the device `cli` are refused. The host
//! never opens a connection to a device: it only answers on the device's own
//! stream. Requests are kept in memory only (W14).

use pitwall_agent::hub::CallOutcome;
use pitwall_core::{EngineError, not_built};
use pitwall_protocol::pb;
use pitwall_term::registry::{Caller, DeviceSubscription};
use serde_json::Value;

use crate::chats::hub_calls::CallGuard;
use crate::engine::Engine;

/// The devices that hold a `device` stream, and the requests that wait.
pub(crate) struct DeviceTools {
    _private: (),
}

impl DeviceTools {
    pub(crate) fn new() -> DeviceTools {
        DeviceTools { _private: () }
    }
}

impl Engine {
    /// E415a. `register_device` (14.2 rule 3): the name is 1 to
    /// `DEVICE_NAME_MAX` characters with no control character, unique with
    /// no case (`ALREADY_EXISTS`); at most `DEVICES_MAX` devices
    /// (`LIMIT_EXCEEDED`); the local socket and the device `cli` are
    /// `FAILED_PRECONDITION`. Safe to repeat: it updates the name. Writes the
    /// row and `ToolMemory` in one store closure (`tool_memory()` got
    /// before it), then sends `device_upserted` with the list of the
    /// snapshot, then, for a new row only, `self.tools_changed("", "")`.
    pub(crate) async fn register_device(&self, caller: &Caller, register: pb::RegisterDevice) -> Result<pb::DeviceTool, EngineError> {
        let _ = (caller, register);
        not_built("E415a")
    }

    /// E415a. `unregister_device` (14.2 rule 4): removes the row, ends every
    /// request of the device that waits ("<name> turned the device tool
    /// off."), ends its `device` stream, sends `device_removed`, then
    /// `self.tools_changed("", "")`.
    pub(crate) async fn unregister_device(&self, caller: &Caller) -> Result<(), EngineError> {
        let _ = caller;
        not_built("E415a")
    }

    /// E415a. A subscribe of the `device` stream (section 2): the requests
    /// that wait for this device, then each event. A device that did not
    /// register, the local socket and the device `cli`: `FAILED_PRECONDITION`.
    /// `connected` is true while the subscription lives; its end is seen by
    /// `Sender::closed`, and then `seen_ms` is written and `device_upserted` sent.
    pub(crate) async fn watch_device(&self, caller: &Caller) -> Result<DeviceSubscription, EngineError> {
        let _ = caller;
        not_built("E415a")
    }

    /// E415a. The devices for `HostSnapshot.devices`, by name with no case.
    #[allow(dead_code)] // The snapshot of card E419 reads it.
    pub(crate) async fn device_snapshot(&self) -> Result<Vec<pb::DeviceTool>, EngineError> {
        not_built("E415a")
    }

    /// E415a. A device whose token was revoked, or is not in the devices
    /// file (`DeviceStore` of `pitwall_net`, at `paths.devices_file()`), loses
    /// its row (14.2 rule 4). `start_with` calls it at each start, before
    /// the snapshot (P4.0); ToolMemory is not loaded yet then. An error is
    /// logged, and the start goes on.
    ///
    /// P4.0: the body does nothing, so every engine still starts before
    /// E415a. E415a writes it.
    pub(crate) async fn forget_revoked_devices(&self) {}

    /// E415b. `answer_device_run` (14.3 rule 7): only for a request that
    /// waits and that was sent to the device of `caller.device_id`. Any other
    /// `request_id`: `done`, and nothing changes. `UNSPECIFIED`; `FAILED`
    /// without `result.error`; no `result` for `RUN_ONCE`, `ALWAYS` or
    /// `ALLOWED_BY_LIST`; a result above `DEVICE_OUTPUT_MAX_BYTES`:
    /// `INVALID_ARGUMENT`.
    pub(crate) async fn answer_device_run(&self, caller: &Caller, answer: pb::AnswerDeviceRun) -> Result<(), EngineError> {
        let _ = (caller, answer);
        not_built("E415b")
    }

    /// E415b. One call of `device_run` of `chat` (14.3), with the result
    /// texts of 14.7. `None`: the call ended by one of the ways of 5.3 (the
    /// device gets the event `cancelled`, and no reply is written). The log
    /// holds the length of the command, never the command or the output.
    pub(crate) async fn device_run(&self, chat: &pb::Chat, arguments: Value, guard: &CallGuard) -> Option<CallOutcome> {
        let _ = (chat, arguments, guard);
        not_built("E415b")
    }
}
