//! Card E48 (lead). The ports of a workspace, and the answer to a forward
//! (CONTRACTS-6.md sections 11.1 and 11.2, step 3).
//!
//! A port belongs to a workspace when the process that listens on it is in
//! a process tree that the engine started for the workspace (the shell of
//! one of its terminals, one of its agent processes, and every descendant),
//! or when its number is in the port block of the workspace. Nothing else
//! of the loopback of the host is ever listed, so nothing else is ever
//! reached by a forward (decision 15).
//!
//! The parsers are pure: the text of `lsof`, of `ps` and of `/proc` goes in,
//! a `Scan` comes out. `scan` runs the programs of this system.

use std::collections::{BTreeMap, HashMap, HashSet};
use std::net::{IpAddr, Ipv4Addr, Ipv6Addr, SocketAddr};
use std::sync::Weak;
use std::time::Instant;

use pitwall_core::EngineError;
use pitwall_core::limits::{PORT_BLOCK, PORT_COMMAND_MAX_CHARS, PORT_FIRST, PORT_SCAN_INTERVAL, PORTS_MAX};
use pitwall_protocol::pb;
use pitwall_protocol::pb::host_event::Event;

use crate::engine::{Engine, Inner};

/// One TCP socket that listens.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Listener {
    pub port: u16,
    /// As the system names it: `127.0.0.1`, `::1`, `0.0.0.0`, `::`, or `*`
    /// (macOS: every address, of IPv4 or of IPv6), or any other address.
    pub address: String,
    pub pid: u32,
    pub command: String,
}

/// Every listening TCP socket of the host at one moment, and the parent of
/// each process.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Scan {
    pub listeners: Vec<Listener>,
    /// Process ID to the ID of its parent.
    pub parents: HashMap<u32, u32>,
}

/// Reads the output of `lsof -nP -iTCP -sTCP:LISTEN +c 0 -FpRcPn`: one field
/// on each line, the first character names it. `p` starts a process, `R` is
/// its parent, `c` its command, and each `n` is one socket of it, as
/// `<address>:<port>`. A line that does not parse is left out.
pub fn parse_lsof(text: &str) -> Scan {
    let mut scan = Scan::default();
    let (mut pid, mut command) = (None, String::new());
    for line in text.lines() {
        let Some(field) = line.chars().next() else { continue };
        let value = &line[field.len_utf8()..];
        match field {
            'p' => {
                pid = value.parse::<u32>().ok();
                command.clear();
            }
            'R' => {
                if let (Some(pid), Ok(parent)) = (pid, value.parse()) {
                    scan.parents.insert(pid, parent);
                }
            }
            'c' => command = value.to_string(),
            'n' => {
                let Some((address, port)) = value.rsplit_once(':') else { continue };
                if let (Some(pid), Ok(port)) = (pid, port.parse()) {
                    scan.listeners.push(Listener {
                        port,
                        address: address.trim_start_matches('[').trim_end_matches(']').to_string(),
                        pid,
                        command: command.clone(),
                    });
                }
            }
            _ => {}
        }
    }
    scan
}

/// Reads the output of `ps -axo pid=,ppid=`: process ID to parent ID.
pub fn parse_ps(text: &str) -> HashMap<u32, u32> {
    text.lines()
        .filter_map(|line| {
            let mut fields = line.split_whitespace();
            Some((fields.next()?.parse().ok()?, fields.next()?.parse().ok()?))
        })
        .collect()
}

/// Reads `/proc/net/tcp` (`v6` false) or `/proc/net/tcp6` (`v6` true): the
/// address, the port and the inode of each socket in the state LISTEN.
pub fn parse_proc_net(text: &str, v6: bool) -> Vec<(String, u16, u64)> {
    text.lines()
        .filter_map(|line| {
            let fields: Vec<&str> = line.split_whitespace().collect();
            // sl, local_address, rem_address, st, ..., and the inode as the tenth field.
            let (local, state, inode) = (fields.get(1)?, fields.get(3)?, fields.get(9)?);
            if *state != "0A" {
                return None;
            }
            let (address, port) = local.rsplit_once(':')?;
            let port = u16::from_str_radix(port, 16).ok()?;
            // The kernel prints each 32 bits of the address as one number of
            // this machine: its bytes in memory are the bytes of the address.
            let mut bytes = Vec::new();
            for word in address.as_bytes().chunks(8) {
                let word = u32::from_str_radix(std::str::from_utf8(word).ok()?, 16).ok()?;
                bytes.extend(word.to_ne_bytes());
            }
            let address = match (v6, bytes.len()) {
                (false, 4) => Ipv4Addr::new(bytes[0], bytes[1], bytes[2], bytes[3]).to_string(),
                (true, 16) => Ipv6Addr::from(<[u8; 16]>::try_from(bytes).ok()?).to_string(),
                _ => return None,
            };
            Some((address, port, inode.parse().ok()?))
        })
        .collect()
}

/// Reads `/proc/<pid>/stat`: the command and the parent ID. The command can
/// hold spaces and brackets: it ends at the last ")".
pub fn parse_proc_stat(text: &str) -> Option<(String, u32)> {
    let (head, rest) = text.rsplit_once(')')?;
    let command = head.split_once('(')?.1.to_string();
    // After the command: the state, then the parent.
    let parent = rest.split_whitespace().nth(1)?.parse().ok()?;
    Some((command, parent))
}

/// The scan of Linux, from a `/proc` folder: the sockets of `net/tcp` and
/// `net/tcp6`, the process that holds each (a link `socket:[<inode>]` in
/// its `fd` folder), and the parent of every process. A process of another
/// user has an `fd` folder that cannot be read: its sockets are in no tree.
pub fn scan_proc(proc: &std::path::Path) -> std::io::Result<Scan> {
    let mut sockets = parse_proc_net(&std::fs::read_to_string(proc.join("net/tcp"))?, false);
    // A host with no IPv6 has no such file.
    match std::fs::read_to_string(proc.join("net/tcp6")) {
        Ok(text) => sockets.extend(parse_proc_net(&text, true)),
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => {}
        Err(error) => return Err(error),
    }
    let wanted: HashSet<u64> = sockets.iter().map(|(_, _, inode)| *inode).collect();
    let mut scan = Scan::default();
    let mut holders: HashMap<u64, (u32, String)> = HashMap::new();
    for entry in std::fs::read_dir(proc)? {
        let entry = entry?;
        let Some(pid) = entry.file_name().to_str().and_then(|name| name.parse::<u32>().ok()) else {
            continue;
        };
        // A process can end between the list and the read.
        let Some((command, parent)) = std::fs::read_to_string(entry.path().join("stat"))
            .ok()
            .and_then(|stat| parse_proc_stat(&stat))
        else {
            continue;
        };
        scan.parents.insert(pid, parent);
        let Ok(files) = std::fs::read_dir(entry.path().join("fd")) else {
            continue;
        };
        for file in files.flatten() {
            let inode = std::fs::read_link(file.path())
                .ok()
                .and_then(|link| link.to_str()?.strip_prefix("socket:[")?.strip_suffix(']')?.parse::<u64>().ok());
            if let Some(inode) = inode.filter(|inode| wanted.contains(inode)) {
                // A socket that a fork shares: the lowest process ID, so
                // that two scans say the same.
                let holder = holders.entry(inode).or_insert((pid, command.clone()));
                if pid < holder.0 {
                    *holder = (pid, command.clone());
                }
            }
        }
    }
    for (address, port, inode) in sockets {
        if let Some((pid, command)) = holders.get(&inode) {
            scan.listeners.push(Listener {
                port,
                address,
                pid: *pid,
                command: command.clone(),
            });
        }
    }
    Ok(scan)
}

/// Which loopback addresses reach a socket that listens on `address`:
/// `127.0.0.1`, then `::1`. A socket on another address (the tailnet, the
/// LAN) is reached by neither.
fn loopback_of(address: &str) -> (bool, bool) {
    match address {
        "127.0.0.1" | "0.0.0.0" => (true, false),
        "::1" | "::" => (false, true),
        // macOS: every address, and `lsof` does not say of which family.
        "*" => (true, true),
        _ => (false, false),
    }
}

/// On which loopback addresses a socket that listens on `address` can take
/// a connection. As `loopback_of`, but a socket on `::` can also take the
/// connections to `127.0.0.1` (Linux, with both families on one socket).
fn accepts_on(address: &str) -> (bool, bool) {
    match address {
        "::" => (true, true),
        other => loopback_of(other),
    }
}

/// True when `pid` is one of `roots` or a descendant of one.
fn in_tree(scan: &Scan, roots: &HashSet<u32>, pid: u32) -> bool {
    let mut at = pid;
    // No chain is longer than the table. A table with a loop ends here too.
    for _ in 0..=scan.parents.len() {
        if roots.contains(&at) {
            return true;
        }
        match scan.parents.get(&at) {
            Some(parent) if *parent != at => at = *parent,
            _ => return false,
        }
    }
    false
}

/// The sockets of `scan` that belong to a workspace with the process trees
/// `roots` and the port block that starts at `port_base` (0: no block), and
/// that a loopback address reaches.
pub fn listeners_of<'a>(scan: &'a Scan, roots: &HashSet<u32>, port_base: u32) -> Vec<&'a Listener> {
    let block = port_base..port_base.saturating_add(PORT_BLOCK);
    scan.listeners
        .iter()
        .filter(|listener| loopback_of(&listener.address) != (false, false))
        .filter(|listener| (port_base != 0 && block.contains(&u32::from(listener.port))) || in_tree(scan, roots, listener.pid))
        .collect()
}

/// The list of CONTRACTS-6.md 11.1 for one workspace: one entry for each
/// port, the lowest first, at most `PORTS_MAX`. A port with several sockets
/// (IPv4 and IPv6, or a socket that a fork shares) shows the first of them
/// in the order of address and process ID, so that two scans say the same.
pub fn ports_of(scan: &Scan, roots: &HashSet<u32>, port_base: u32) -> Vec<pb::ListeningPort> {
    let mut ports: BTreeMap<u16, &Listener> = BTreeMap::new();
    for listener in listeners_of(scan, roots, port_base) {
        let shown = ports.entry(listener.port).or_insert(listener);
        if (&listener.address, listener.pid) < (&shown.address, shown.pid) {
            *shown = listener;
        }
    }
    ports
        .into_values()
        // A port that a forward would refuse gets no link.
        .filter(|listener| !targets_of(scan, roots, port_base, listener.port).is_empty())
        .take(PORTS_MAX)
        .map(|listener| pb::ListeningPort {
            port: u32::from(listener.port),
            address: listener.address.clone(),
            pid: listener.pid,
            // The name of a process is chosen by whoever starts it, and
            // the list is printed to a terminal: no control character.
            command: listener
                .command
                .chars()
                .map(|c| if c.is_control() { ' ' } else { c })
                .take(PORT_COMMAND_MAX_CHARS)
                .collect(),
        })
        .collect()
}

/// Where a forward to `port` of that workspace connects: `127.0.0.1` when a
/// socket of the workspace listens there, then `::1` the same way. Empty:
/// the port is not a port of the workspace now.
///
/// A forward connects to a number, and two sockets can listen on one
/// number: the dev server of the workspace on every address, and another
/// program on `127.0.0.1` alone, which then gets the connection. So a
/// loopback address is a target only when every socket of the scan that
/// can take a connection on that address and port belongs to the
/// workspace. One socket of somebody else, and the address is dropped.
///
/// What stays open: the scan shows the sockets of the user of the engine
/// only (`lsof` and `/proc` show no more without root). A socket of another
/// user of the host on the same number is not seen here.
pub fn targets_of(scan: &Scan, roots: &HashSet<u32>, port_base: u32, port: u16) -> Vec<SocketAddr> {
    let mine = listeners_of(scan, roots, port_base);
    let (mut v4, mut v6) = (false, false);
    for listener in mine.iter().filter(|listener| listener.port == port) {
        let (on_v4, on_v6) = loopback_of(&listener.address);
        v4 |= on_v4;
        v6 |= on_v6;
    }
    for other in scan.listeners.iter().filter(|listener| listener.port == port) {
        if !mine.iter().any(|listener| std::ptr::eq(*listener, other)) {
            let (on_v4, on_v6) = accepts_on(&other.address);
            v4 &= !on_v4;
            v6 &= !on_v6;
        }
    }
    let mut targets = Vec::new();
    if v4 {
        targets.push(SocketAddr::new(IpAddr::V4(Ipv4Addr::LOCALHOST), port));
    }
    if v6 {
        targets.push(SocketAddr::new(IpAddr::V6(Ipv6Addr::LOCALHOST), port));
    }
    targets
}

/// The scan of this system, now.
#[cfg(target_os = "macos")]
pub async fn scan() -> Result<Scan, EngineError> {
    use pitwall_core::limits::PORT_SCAN_TIMEOUT;
    use pitwall_protocol::pb::ErrorCode;
    use std::path::Path;

    use crate::tools;

    // The programs of the system by their paths: the `PATH` of the engine
    // decides nothing here.
    let lsof = tools::run(
        Path::new("/usr/sbin/lsof"),
        &["-nP", "-iTCP", "-sTCP:LISTEN", "+c", "0", "-FpRcPn"],
        Path::new("/"),
        &[],
        PORT_SCAN_TIMEOUT,
    );
    // `lsof` names the parent of a process that listens, and no more. The
    // tree needs every step up to the shell of the terminal: a dev server
    // is a child of `npm`, which listens nowhere.
    let ps = tools::run(
        Path::new("/bin/ps"),
        &["-axo", "pid=,ppid="],
        Path::new("/"),
        &[],
        PORT_SCAN_TIMEOUT,
    );
    let (lsof, ps) = tokio::join!(lsof, ps);
    let (lsof, ps) = (lsof?, ps?.ok("ps")?);
    // Status 1 with no output: nothing listens. That is no failure.
    if !lsof.success() && !(lsof.status == Some(1) && lsof.stdout.trim().is_empty()) {
        return Err(EngineError::new(
            ErrorCode::ToolFailed,
            format!("lsof ended with {:?}: {}", lsof.status, lsof.stderr.trim()),
        ));
    }
    let mut scan = parse_lsof(&lsof.stdout);
    for (pid, parent) in parse_ps(&ps.stdout) {
        scan.parents.entry(pid).or_insert(parent);
    }
    Ok(scan)
}

/// The scan of this system, now.
#[cfg(not(target_os = "macos"))]
pub async fn scan() -> Result<Scan, EngineError> {
    let read = tokio::task::spawn_blocking(|| scan_proc(std::path::Path::new("/proc")));
    tokio::time::timeout(pitwall_core::limits::PORT_SCAN_TIMEOUT, read)
        .await
        .map_err(|_| EngineError::internal("the scan of the ports", "reading /proc took too long"))?
        .map_err(|error| EngineError::internal("the scan of the ports", error))?
        .map_err(|error| EngineError::internal("reading /proc for the ports", error))
}

/// Where the port blocks of this engine start: `port_block_start` of
/// `state/settings.json`, else `PORT_FIRST`. Two engines of one host (the
/// stable one and the test one) get different starts there, so that their
/// workspaces never have the same port numbers. A value that is no port
/// number is an error, and no block is given: a start that was meant and
/// misspelled must not fall back to the blocks of the other engine.
pub fn port_block_start(paths: &pitwall_core::Paths) -> Result<u32, EngineError> {
    let raw = match std::fs::read(paths.settings_file()) {
        Ok(raw) => raw,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => return Ok(PORT_FIRST),
        Err(error) => return Err(EngineError::internal("reading state/settings.json", error)),
    };
    let settings: serde_json::Value =
        serde_json::from_slice(&raw).map_err(|error| EngineError::invalid(format!("state/settings.json is not JSON: {error}")))?;
    match &settings["port_block_start"] {
        serde_json::Value::Null => Ok(PORT_FIRST),
        value => value
            .as_u64()
            .and_then(|start| u32::try_from(start).ok())
            .ok_or_else(|| EngineError::invalid(format!("port_block_start of state/settings.json is not a port number: {value}"))),
    }
}

/// The newest answer of something that is asked in rounds, and the moment
/// when its run started.
pub(crate) struct Rounds<T> {
    last: tokio::sync::Mutex<Option<(Instant, T)>>,
}

impl<T> Default for Rounds<T> {
    fn default() -> Self {
        Rounds {
            last: tokio::sync::Mutex::new(None),
        }
    }
}

impl<T: Clone> Rounds<T> {
    /// The answer of a run that started after this call. One run at a
    /// time: of the callers that wait for it, the first starts the next
    /// one and the others take its answer. An answer that is an error is
    /// the answer of its round too: the callers that waited do not each
    /// start a run that fails the same way, one after the other.
    async fn fresh<F: Future<Output = T>>(&self, run: impl FnOnce() -> F) -> T {
        let asked = Instant::now();
        let mut last = self.last.lock().await;
        if let Some((started, answer)) = last.as_ref()
            && *started >= asked
        {
            return answer.clone();
        }
        let started = Instant::now();
        let answer = run().await;
        *last = Some((started, answer.clone()));
        answer
    }
}

/// The scans of the ports of one engine.
pub(crate) type Scans = Rounds<Result<std::sync::Arc<Scan>, EngineError>>;

impl Engine {
    /// A scan that started after this call: a page that opens thirty
    /// connections at once costs two scans, and each connection still sees
    /// the ports of a moment after it asked.
    async fn fresh_scan(&self) -> Result<std::sync::Arc<Scan>, EngineError> {
        self.inner.ports.fresh(|| async { scan().await.map(std::sync::Arc::new) }).await
    }

    /// The roots of the process trees of each workspace: the shells of its
    /// terminals and its agent processes.
    fn process_roots(&self) -> HashMap<String, HashSet<u32>> {
        let mut roots: HashMap<String, HashSet<u32>> = HashMap::new();
        for (workspace_id, pid) in self.registry().workspace_processes().into_iter().chain(self.agent_processes()) {
            roots.entry(workspace_id).or_default().insert(pid);
        }
        roots
    }

    /// Looks at the ports of every workspace and puts each list that
    /// changed on the `host` stream (11.1). Only a `READY` workspace has
    /// ports: a list of another state, or of a workspace that is gone,
    /// becomes empty.
    pub async fn publish_ports(&self) -> Result<(), EngineError> {
        let scan = self.fresh_scan().await?;
        let roots = self.process_roots();
        let none = HashSet::new();
        let mut now: HashMap<String, Vec<pb::ListeningPort>> = HashMap::new();
        for workspace in self.store(|s| s.workspaces())? {
            if workspace.state != pb::WorkspaceState::Ready as i32 {
                continue;
            }
            let ports = ports_of(&scan, roots.get(&workspace.workspace_id).unwrap_or(&none), workspace.port_base);
            if !ports.is_empty() {
                now.insert(workspace.workspace_id, ports);
            }
        }
        // The snapshot holds the workspaces with a port, and no empty list.
        let mut before = Vec::new();
        self.registry().publish(|snapshot| {
            before = snapshot.ports.iter().map(|list| list.workspace_id.clone()).collect();
            None
        });
        let ids: HashSet<String> = before.into_iter().chain(now.keys().cloned()).collect();
        for workspace_id in ids {
            let ports = now.remove(&workspace_id).unwrap_or_default();
            self.registry().publish(|snapshot| {
                let old = snapshot.ports.iter().position(|list| list.workspace_id == workspace_id);
                if old.map(|at| &snapshot.ports[at].ports[..]).unwrap_or_default() == &ports[..] {
                    return None;
                }
                let list = pb::WorkspacePorts { workspace_id, ports };
                match old {
                    Some(at) if list.ports.is_empty() => {
                        snapshot.ports.remove(at);
                    }
                    Some(at) => snapshot.ports[at] = list.clone(),
                    None => snapshot.ports.push(list.clone()),
                }
                Some(Event::WorkspacePorts(list))
            });
        }
        Ok(())
    }

    /// The answer to a forward (11.2, step 3): the workspace is `READY`,
    /// the ports are scanned again, and the port is one of its ports now.
    /// Everything else is `NOT_FOUND`.
    pub async fn forward_target(&self, workspace_id: &str, port: u16) -> Result<Vec<SocketAddr>, EngineError> {
        let workspace = self.workspace(workspace_id)?;
        if workspace.state != pb::WorkspaceState::Ready as i32 {
            return Err(EngineError::not_found(format!("the workspace {workspace_id} is not ready")));
        }
        let scan = self.fresh_scan().await?;
        let roots = self.process_roots().remove(workspace_id).unwrap_or_default();
        let targets = targets_of(&scan, &roots, workspace.port_base, port);
        if targets.is_empty() {
            return Err(EngineError::not_found(format!(
                "the port {port} is not a port of the workspace {workspace_id} now"
            )));
        }
        Ok(targets)
    }
}

/// Every `PORT_SCAN_INTERVAL`, while a client watches the `host` stream:
/// `publish_ports`. It ends with the engine. The task of push is no client
/// (`Engine::host_clients`).
pub(crate) async fn watch(engine: Weak<Inner>) {
    loop {
        tokio::time::sleep(PORT_SCAN_INTERVAL).await;
        let Some(inner) = engine.upgrade() else { return };
        let engine = Engine { inner };
        if engine.host_clients() == 0 {
            continue;
        }
        if let Err(error) = engine.publish_ports().await {
            tracing::warn!(%error, "the ports could not be scanned");
        }
    }
}

#[cfg(test)]
mod tests {
    use std::sync::Arc;
    use std::sync::atomic::{AtomicUsize, Ordering};
    use std::time::Duration;

    use super::Rounds;

    #[tokio::test]
    async fn e48_a_burst_of_callers_costs_two_runs_also_when_the_run_fails() {
        let rounds: Arc<Rounds<Result<u32, String>>> = Arc::default();
        let runs = Arc::new(AtomicUsize::new(0));
        let ask = |rounds: Arc<Rounds<Result<u32, String>>>, runs: Arc<AtomicUsize>| async move {
            rounds
                .fresh(|| async {
                    let run = runs.fetch_add(1, Ordering::SeqCst) + 1;
                    tokio::time::sleep(Duration::from_millis(200)).await;
                    Err::<u32, String>(format!("run {run} failed"))
                })
                .await
        };
        // One caller starts a run. Thirty more ask while it runs.
        let first = tokio::spawn(ask(rounds.clone(), runs.clone()));
        tokio::time::sleep(Duration::from_millis(50)).await;
        let burst: Vec<_> = (0..30).map(|_| tokio::spawn(ask(rounds.clone(), runs.clone()))).collect();
        assert_eq!(first.await.expect("the first"), Err("run 1 failed".to_string()));
        for caller in burst {
            // Never the answer of the run that started before they asked.
            assert_eq!(caller.await.expect("a caller"), Err("run 2 failed".to_string()));
        }
        assert_eq!(runs.load(Ordering::SeqCst), 2);
        // A caller of a later moment gets a run of its own.
        assert_eq!(ask(rounds.clone(), runs.clone()).await, Err("run 3 failed".to_string()));
    }
}
