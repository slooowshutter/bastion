//! Card E12. `pitwall term attach <id>`: a terminal of the engine in the
//! terminal of the person, with no app (ARCHITECTURE.md section 4.1).

use pitwall_core::not_built;
use pitwall_net::client::{Client, ClientError};

/// The byte that ends `attach`: Ctrl-] (0x1d).
pub const DETACH_KEY: u8 = 0x1d;

/// Shows the terminal `terminal_id` until the person presses `DETACH_KEY` or
/// the connection ends.
///
/// - Puts the local terminal in raw mode, and puts it back in every case,
///   also after an error.
/// - Subscribes with no position. On `resume_reset`: clears the local
///   screen, writes the snapshot, then the output.
/// - Sends each key as input with the current epoch. After a new epoch it
///   uses the new one.
/// - Sends `resize_terminal` at the start and when the local terminal
///   changes its size.
/// - `terminal_id` is a full ID: the command line has found it already
///   (`tool::find`).
pub async fn attach(client: Client, terminal_id: &str) -> Result<(), ClientError> {
    let _ = (client, terminal_id);
    not_built("E12")
}
