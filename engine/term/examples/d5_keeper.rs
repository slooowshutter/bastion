//! Test D5: the first proof of the Keeper (ARCHITECTURE.md section 4.2).
//! A prototype, not the Keeper of part 2. `tests/d5/keeper-under-launchd.sh`
//! runs it under two LaunchAgents.
//!
//!   d5_keeper keeper <socket>          holds PTY masters: put, take, drop, list
//!   d5_keeper engine <socket> <dir>    first run: starts a shell that counts, puts its PTY.
//!                                      later runs: takes the PTY. Appends what it reads to <dir>/log
//!   d5_keeper verify <dir> <n>         the first n lines of the log are exactly 1, 2, ... n
//!   d5_keeper list <socket>            prints the IDs that the Keeper holds
//!   d5_keeper drop <socket> <id>
//!
//! One request for each connection: one line, with at most one descriptor.

use std::collections::BTreeMap;
use std::io::{BufRead, IoSlice, IoSliceMut, Write};
use std::mem::MaybeUninit;
use std::os::fd::{AsFd, BorrowedFd, OwnedFd};
use std::os::unix::net::{UnixListener, UnixStream};
use std::path::Path;

use rustix::net::{
    RecvAncillaryBuffer, RecvAncillaryMessage, RecvFlags, SendAncillaryBuffer, SendAncillaryMessage, SendFlags, recvmsg, sendmsg,
};

type Res<T> = Result<T, Box<dyn std::error::Error>>;

const ID: &str = "t1";

fn send(sock: &UnixStream, line: &str, fd: Option<BorrowedFd<'_>>) -> Res<()> {
    let mut space = [MaybeUninit::uninit(); rustix::cmsg_space!(ScmRights(1))];
    let mut ancillary = SendAncillaryBuffer::new(&mut space);
    let fds = fd.map(|fd| [fd]);
    if let Some(fds) = &fds {
        ancillary.push(SendAncillaryMessage::ScmRights(fds));
    }
    sendmsg(sock, &[IoSlice::new(line.as_bytes())], &mut ancillary, SendFlags::empty())?;
    Ok(())
}

fn receive(sock: &UnixStream) -> Res<(String, Option<OwnedFd>)> {
    let mut space = [MaybeUninit::uninit(); rustix::cmsg_space!(ScmRights(1))];
    let mut ancillary = RecvAncillaryBuffer::new(&mut space);
    let mut buf = [0u8; 256];
    let got = recvmsg(sock, &mut [IoSliceMut::new(&mut buf)], &mut ancillary, RecvFlags::empty())?;
    let mut fd = None;
    for message in ancillary.drain() {
        if let RecvAncillaryMessage::ScmRights(mut fds) = message {
            fd = fds.next();
        }
    }
    Ok((String::from_utf8_lossy(&buf[..got.bytes]).trim().to_string(), fd))
}

fn ask(socket: &str, line: &str, fd: Option<BorrowedFd<'_>>) -> Res<(String, Option<OwnedFd>)> {
    let sock = UnixStream::connect(socket)?;
    send(&sock, line, fd)?;
    receive(&sock)
}

fn keeper(socket: &str) -> Res<()> {
    let _ = std::fs::remove_file(socket);
    let listener = UnixListener::bind(socket)?;
    let mut held: BTreeMap<String, OwnedFd> = BTreeMap::new();
    for sock in listener.incoming() {
        let sock = sock?;
        let (line, fd) = match receive(&sock) {
            Ok(request) => request,
            Err(error) => {
                eprintln!("keeper: bad request: {error}");
                continue;
            }
        };
        let mut words = line.split_whitespace();
        let (command, id) = (words.next().unwrap_or(""), words.next().unwrap_or(""));
        let answer = match (command, fd) {
            ("put", Some(fd)) => {
                held.insert(id.to_string(), fd);
                send(&sock, "ok\n", None)
            }
            ("take", None) => match held.get(id) {
                Some(fd) => send(&sock, "ok\n", Some(fd.as_fd())),
                None => send(&sock, "missing\n", None),
            },
            ("drop", None) => {
                held.remove(id);
                send(&sock, "ok\n", None)
            }
            ("list", None) => send(&sock, &format!("ok {}\n", held.keys().cloned().collect::<Vec<_>>().join(" ")), None),
            _ => send(&sock, "bad\n", None),
        };
        if let Err(error) = answer {
            eprintln!("keeper: answer failed: {error}");
        }
    }
    Ok(())
}

async fn engine(socket: &str, dir: &Path) -> Res<()> {
    use tokio::signal::unix::{SignalKind, signal};
    // The handler is in place before the first read: a SIGTERM never ends
    // this process between a read and its write to the log.
    let mut terminate = signal(SignalKind::terminate())?;

    let master: OwnedFd = match ask(socket, &format!("take {ID}\n"), None)? {
        (_, Some(fd)) => fd,
        (answer, None) if answer == "missing" => {
            let (pty, pts) = pty_process::blocking::open()?;
            let script = format!(
                "i=0; while [ ! -e '{0}/stop' ]; do i=$((i+1)); echo $i; done; echo END $i; exec sleep 100000",
                dir.display()
            );
            let child = pty_process::blocking::Command::new("/bin/sh").arg("-c").arg(script).spawn(pts)?;
            std::fs::write(dir.join("child.pid"), child.id().to_string())?;
            let (answer, _) = ask(socket, &format!("put {ID}\n"), Some(pty.as_fd()))?;
            if answer != "ok" {
                return Err(format!("put: {answer}").into());
            }
            pty.as_fd().try_clone_to_owned()?
        }
        (answer, None) => return Err(format!("take: {answer}").into()),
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
    match args.as_slice() {
        ["keeper", socket] => keeper(socket),
        ["engine", socket, dir] => tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()?
            .block_on(engine(socket, Path::new(dir))),
        ["verify", dir, exact] => verify(Path::new(dir), exact.parse()?),
        ["list", socket] => {
            println!("{}", ask(socket, "list\n", None)?.0);
            Ok(())
        }
        ["drop", socket, id] => {
            println!("{}", ask(socket, &format!("drop {id}\n"), None)?.0);
            Ok(())
        }
        _ => Err("usage: d5_keeper keeper|engine|verify|list|drop ...".into()),
    }
}
