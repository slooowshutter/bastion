//! Test D5: the first proof of the Keeper (ARCHITECTURE.md section 4.2), now
//! against the real Keeper (`pitwalld --role keeper`, card E29). This small
//! engine stands in for the real one until card E30 gives the real engine its
//! adoption. `tests/d5/keeper-under-launchd.sh` runs both under LaunchAgents.
//!
//!   d5_keeper engine <socket> <dir>    first run: starts a shell that counts, puts its PTY.
//!                                      later runs: takes the PTY. Appends what it reads to <dir>/log
//!   d5_keeper verify <dir> <n>         the first n lines of the log are exactly 1, 2, ... n
//!   d5_keeper list <socket>            prints the IDs that the Keeper holds
//!   d5_keeper drop <socket> <id>

use std::io::{BufRead, Write};
use std::os::fd::{AsFd, OwnedFd};
use std::path::Path;

use pitwall_term::keeper::KeeperClient;

type Res<T> = Result<T, Box<dyn std::error::Error>>;

const ID: &str = "t1";

async fn engine(socket: &str, dir: &Path) -> Res<()> {
    use tokio::signal::unix::{SignalKind, signal};
    // The handler is in place before the first read: a SIGTERM never ends
    // this process between a read and its write to the log.
    let mut terminate = signal(SignalKind::terminate())?;

    let keeper = KeeperClient::connect(Path::new(socket)).await?;
    let master: OwnedFd = match keeper.take(ID).await? {
        Some(fd) => fd,
        None => {
            let (pty, pts) = pty_process::blocking::open()?;
            let script = format!(
                "i=0; while [ ! -e '{0}/stop' ]; do i=$((i+1)); echo $i; done; echo END $i; exec sleep 100000",
                dir.display()
            );
            let child = pty_process::blocking::Command::new("/bin/sh").arg("-c").arg(script).spawn(pts)?;
            std::fs::write(dir.join("child.pid"), child.id().to_string())?;
            keeper.put(ID, pty.as_fd()).await?;
            pty.as_fd().try_clone_to_owned()?
        }
    };
    rustix::fs::fcntl_setfl(&master, rustix::fs::fcntl_getfl(&master)? | rustix::fs::OFlags::NONBLOCK)?;
    // The one `unsafe` that adoption needs: tokio has no safe way to watch a
    // descriptor that it did not open. SAFETY: `master` is an `OwnedFd`, so it
    // is open and stays open for as long as the `AsyncFd` that now owns it.
    #[allow(unsafe_code)]
    let master = unsafe { tokio::io::unix::AsyncFd::register(master) }?;
    let mut log = std::fs::OpenOptions::new().create(true).append(true).open(dir.join("log"))?;
    let mut runs = std::fs::OpenOptions::new().create(true).append(true).open(dir.join("runs"))?;
    writeln!(runs, "{}", std::process::id())?;

    let mut buf = [0u8; 65536];
    loop {
        tokio::select! {
            biased;
            _ = terminate.recv() => break,
            guard = master.readable() => {
                let mut guard = guard?;
                match rustix::io::read(master.get_ref(), &mut buf) {
                    Ok(0) => break,
                    Ok(n) => log.write_all(&buf[..n])?,
                    Err(rustix::io::Errno::WOULDBLOCK) => guard.clear_ready(),
                    // The shell ended: macOS answers EIO on the master.
                    Err(rustix::io::Errno::IO) => break,
                    Err(error) => return Err(error.into()),
                }
            }
        }
    }
    // The planned stop: nothing more is read, and what was read is on disk.
    log.sync_all()?;
    Ok(())
}

/// The first `exact` lines must be 1, 2, ... with nothing lost. After them
/// (the kill -9 part) a break in the count is allowed and counted.
fn verify(dir: &Path, exact: u64) -> Res<()> {
    let file = std::io::BufReader::new(std::fs::File::open(dir.join("log"))?);
    let (mut expected, mut lines, mut breaks, mut ended) = (0u64, 0u64, 0u64, false);
    for line in file.split(b'\n') {
        let line = String::from_utf8_lossy(&line?).trim_end_matches('\r').to_string();
        lines += 1;
        if ended {
            return Err(format!("text after the end: {line:?}").into());
        }
        if line.starts_with("END ") {
            ended = true;
            if line != format!("END {expected}") {
                breaks += 1;
            }
            continue;
        }
        expected += 1;
        if line != expected.to_string() {
            if lines <= exact {
                return Err(format!("line {lines} is {line:?}, in the part that must be exact").into());
            }
            breaks += 1;
            // Count on from what the shell printed, when it is a number.
            expected = line.parse().unwrap_or(expected);
        }
    }
    if !ended {
        return Err(format!("no END line after {expected}").into());
    }
    println!("verified: {lines} lines, the first {exact} exact, {breaks} breaks after them");
    Ok(())
}

fn main() -> Res<()> {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let args: Vec<&str> = args.iter().map(String::as_str).collect();
    let runtime = tokio::runtime::Builder::new_current_thread().enable_all().build()?;
    match args.as_slice() {
        ["engine", socket, dir] => runtime.block_on(engine(socket, Path::new(dir))),
        ["verify", dir, exact] => verify(Path::new(dir), exact.parse()?),
        ["list", socket] => runtime.block_on(async {
            println!("{}", KeeperClient::connect(Path::new(socket)).await?.list().await?.join(" "));
            Ok(())
        }),
        ["drop", socket, id] => runtime.block_on(async {
            KeeperClient::connect(Path::new(socket)).await?.drop_id(id).await?;
            Ok(())
        }),
        _ => Err("usage: d5_keeper engine|verify|list|drop ...".into()),
    }
}
