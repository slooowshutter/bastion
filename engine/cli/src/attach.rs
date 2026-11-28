//! Card E12. `bastion term attach <id>`: a terminal of the engine in the
//! terminal of the person, with no app (ARCHITECTURE.md section 4.1).

use std::io::{Read as _, Write as _};
use std::os::fd::AsFd;

use bastion_core::limits;
use bastion_net::carrier::CarrierError;
use bastion_net::client::{Client, ClientError, Incoming};
use bastion_protocol::ids::StreamName;
use bastion_protocol::pb;
use bastion_protocol::pb::command::Body as ToHost;
use bastion_protocol::pb::host_message::Body as FromHost;
use rustix::termios::{self, OptionalActions, Termios};

/// The byte that ends `attach`: Ctrl-] (0x1d).
pub const DETACH_KEY: u8 = 0x1d;

/// The handle of the one subscription of `attach`.
const HANDLE: u16 = 1;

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
    let mut client = client;
    let saved = termios::tcgetattr(std::io::stdin().as_fd()).map_err(errno)?;
    let _raw = RawMode { saved: saved.clone() };
    let mut raw = saved;
    raw.make_raw();
    termios::tcsetattr(std::io::stdin().as_fd(), OptionalActions::Now, &raw).map_err(errno)?;

    client
        .subscribe(HANDLE, &StreamName::Terminal(terminal_id.to_string()), None)
        .await?;
    if let Some((cols, rows)) = window_size() {
        resize(&mut client, terminal_id, cols, rows).await;
    }

    let screen = Screen::new();
    let mut interval = tokio::time::interval(limits::PING_INTERVAL);
    interval.tick().await;
    let mut winch = tokio::signal::unix::signal(tokio::signal::unix::SignalKind::window_change()).map_err(io_error)?;

    // `tokio`'s stdio needs the `io-std` feature, which this workspace does
    // not turn on. Blocking threads read stdin and write the screen, so the
    // loop below never blocks.
    let mut input = spawn_stdin_reader();

    let mut epoch: Option<u32> = None;
    let mut pending: Vec<u8> = Vec::new();

    loop {
        tokio::select! {
            read = input.recv() => {
                let Some(read) = read else { break };
                match read.iter().position(|byte| *byte == DETACH_KEY) {
                    Some(at) => {
                        send_input(&mut client, epoch, &mut pending, &read[..at]).await?;
                        break;
                    }
                    None => send_input(&mut client, epoch, &mut pending, &read).await?,
                }
            }
            incoming = client.next() => {
                match incoming? {
                    None => break,
                    Some(Incoming::Message(pb::HostMessage { body: Some(FromHost::ResumeReset(reset)) })) => {
                        epoch = Some(reset.epoch);
                        // Clear the local screen; the snapshot and the output follow.
                        screen.write(b"\x1bc").await?;
                        if !pending.is_empty() {
                            client.input(HANDLE, reset.epoch, &pending).await?;
                            pending.clear();
                        }
                    }
                    Some(Incoming::Message(pb::HostMessage { body: Some(FromHost::ResumeDelta(delta)) })) => {
                        epoch = Some(delta.epoch);
                    }
                    Some(Incoming::Message(pb::HostMessage { body: Some(FromHost::StreamError(error)) })) => {
                        return Err(ClientError::Protocol(error.error.unwrap_or_default().message));
                    }
                    Some(Incoming::Message(pb::HostMessage { body: Some(FromHost::Goodbye(_)) })) => break,
                    Some(Incoming::Output { payload, .. }) => {
                        screen.write(&payload).await?;
                    }
                    Some(_) => {}
                }
            }
            _ = interval.tick() => {
                client.ping().await?;
            }
            _ = winch.recv() => {
                if let Some((cols, rows)) = window_size() {
                    resize(&mut client, terminal_id, cols, rows).await;
                }
            }
        }
    }

    client.close().await;
    Ok(())
}

/// Reads stdin on a blocking thread and hands each block over. `None` on the
/// receiver means stdin ended.
fn spawn_stdin_reader() -> tokio::sync::mpsc::Receiver<Vec<u8>> {
    let (tx, rx) = tokio::sync::mpsc::channel::<Vec<u8>>(64);
    tokio::task::spawn_blocking(move || {
        let mut stdin = std::io::stdin();
        let mut buffer = [0u8; 1024];
        loop {
            match stdin.read(&mut buffer) {
                Ok(0) => break,
                Ok(read) => {
                    if tx.blocking_send(buffer[..read].to_vec()).is_err() {
                        break;
                    }
                }
                Err(error) => {
                    tracing::warn!(%error, "stdin cannot be read");
                    break;
                }
            }
        }
    });
    rx
}

/// Sends `bytes` as input when the epoch is known, else holds them for the
/// first reset.
async fn send_input(client: &mut Client, epoch: Option<u32>, pending: &mut Vec<u8>, bytes: &[u8]) -> Result<(), ClientError> {
    if bytes.is_empty() {
        return Ok(());
    }
    match epoch {
        Some(epoch) => client.input(HANDLE, epoch, bytes).await,
        None => {
            pending.extend_from_slice(bytes);
            Ok(())
        }
    }
}

/// Sends `resize_terminal`. A refusal is logged, not fatal: the shell keeps
/// working at its old size.
async fn resize(client: &mut Client, terminal_id: &str, cols: u16, rows: u16) {
    let body = ToHost::ResizeTerminal(pb::ResizeTerminal {
        terminal_id: terminal_id.to_string(),
        cols: u32::from(cols),
        rows: u32::from(rows),
    });
    match client.command(body).await {
        Ok(result) => {
            if let Some(pb::command_result::Result::Error(error)) = result.result {
                tracing::warn!(message = %error.message, "the engine refused a resize");
            }
        }
        Err(error) => tracing::warn!(%error, "a resize cannot be sent"),
    }
}

/// The size of the local terminal, when it has one.
fn window_size() -> Option<(u16, u16)> {
    let size = termios::tcgetwinsize(std::io::stdout().as_fd()).ok()?;
    if size.ws_col == 0 || size.ws_row == 0 {
        return None;
    }
    Some((size.ws_col, size.ws_row))
}

/// Writes bytes to the local screen, in order, and flushes each one. A
/// blocking thread does the writing so that the loop never blocks.
struct Screen {
    tx: tokio::sync::mpsc::Sender<Vec<u8>>,
}

impl Screen {
    fn new() -> Screen {
        let (tx, mut rx) = tokio::sync::mpsc::channel::<Vec<u8>>(64);
        tokio::task::spawn_blocking(move || {
            let mut out = std::io::stdout();
            while let Some(bytes) = rx.blocking_recv() {
                if let Err(error) = out.write_all(&bytes).and_then(|()| out.flush()) {
                    tracing::warn!(%error, "the screen cannot be written");
                    break;
                }
            }
        });
        Screen { tx }
    }

    async fn write(&self, bytes: &[u8]) -> Result<(), ClientError> {
        self.tx.send(bytes.to_vec()).await.map_err(|_| ClientError::Closed)
    }
}

fn io_error(error: std::io::Error) -> ClientError {
    ClientError::Carrier(CarrierError::Io(error))
}

fn errno(error: rustix::io::Errno) -> ClientError {
    io_error(error.into())
}

/// Puts the local terminal back to its saved mode, in every way out.
struct RawMode {
    saved: Termios,
}

impl Drop for RawMode {
    fn drop(&mut self) {
        if let Err(error) = termios::tcsetattr(std::io::stdin().as_fd(), OptionalActions::Now, &self.saved) {
            tracing::error!(%error, "the terminal mode cannot be put back");
        }
    }
}
