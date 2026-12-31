//! Card E48 (lead): the ports of a workspace (CONTRACTS-6.md 11.1) and the
//! answer to a forward (11.2, step 3). The parsers get the text of `lsof`,
//! `ps` and `/proc`. The last tests run a whole engine with real listeners:
//! in a terminal of a workspace, under an agent process, in a port block,
//! and outside of every workspace.

mod common;

use std::collections::{HashMap, HashSet};
use std::net::{SocketAddr, TcpListener};
use std::path::Path;
use std::time::{Duration, Instant};

use bastion_core::limits::{PORT_BLOCK, PORT_COMMAND_MAX_CHARS, PORT_FIRST, PORT_SCAN_INTERVAL, PORTS_MAX};
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_protocol::pb::host_event::Event;
use bastion_protocol::pb::{ErrorCode, WorkspaceState};
use bastion_work::ports::{Listener, Scan, parse_lsof, parse_proc_net, parse_proc_stat, parse_ps, ports_of, scan_proc, targets_of};
use common::engine_world::{EngineWorld, PATIENCE};
use common::write;

// ------------------------------------------------------------ the parsers

/// What `lsof -nP -iTCP -sTCP:LISTEN +c 0 -FpRcPn` printed on a Mac.
const LSOF: &str = "p650\nR1\ncControlCenter\nf9\nPTCP\nn*:7000\nf10\nPTCP\nn*:7000\nf11\nPTCP\nn*:5000\n\
p878\nR1\ncnode\nf12\nPTCP\nn127.0.0.1:53076\n\
p4242\nR4200\ncnext-server (v15.1.0)\nf21\nPTCP\nn[::1]:3000\nf22\nPTCP\nn127.0.0.1:3000\n\
p5000\nR4999\ncpostgres\nf7\nPTCP\nn[fe80:4::1]:5432\nf8\nPTCP\nn100.101.102.103:5432\n";

fn listener(port: u16, address: &str, pid: u32, command: &str) -> Listener {
    Listener {
        port,
        address: address.to_string(),
        pid,
        command: command.to_string(),
    }
}

#[test]
fn e48_the_output_of_lsof_is_read() {
    let scan = parse_lsof(LSOF);
    assert_eq!(
        scan.listeners,
        [
            listener(7000, "*", 650, "ControlCenter"),
            listener(7000, "*", 650, "ControlCenter"),
            listener(5000, "*", 650, "ControlCenter"),
            listener(53076, "127.0.0.1", 878, "node"),
            listener(3000, "::1", 4242, "next-server (v15.1.0)"),
            listener(3000, "127.0.0.1", 4242, "next-server (v15.1.0)"),
            listener(5432, "fe80:4::1", 5000, "postgres"),
            listener(5432, "100.101.102.103", 5000, "postgres"),
        ]
    );
    assert_eq!(scan.parents, HashMap::from([(650, 1), (878, 1), (4242, 4200), (5000, 4999)]));
}

#[test]
fn e48_lines_of_lsof_that_do_not_parse_are_left_out() {
    // Nothing listens: `lsof` prints nothing.
    assert_eq!(parse_lsof(""), Scan::default());
    // A socket before any process, a port that is no number, a process ID
    // that is no number (its sockets belong to nobody), an empty line.
    let scan = parse_lsof("n*:80\np12\nR1\ncok\nn*:http\nn*:99999\n\nn*:81\npx\ncbad\nn*:82\np13\nRx\ncalone\nn127.0.0.1:83\n");
    assert_eq!(
        scan.listeners,
        [listener(81, "*", 12, "ok"), listener(83, "127.0.0.1", 13, "alone")]
    );
    assert_eq!(scan.parents, HashMap::from([(12, 1)]));
}

#[test]
fn e48_the_output_of_ps_is_read() {
    let table = parse_ps("    1     0\n  650     1\n 4242  4200\n\nwhat is this\n 4200   900\n");
    assert_eq!(table, HashMap::from([(1, 0), (650, 1), (4242, 4200), (4200, 900)]));
}

/// Lines of `/proc/net/tcp` and `/proc/net/tcp6` of a Linux on a
/// little-endian machine, as every Mac and every host of Bastion is.
const PROC_TCP: &str = "  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode
   0: 0100007F:0BB8 00000000:0000 0A 00000000:00000000 00:00000000 00000000  1000        0 31001 1 0000000000000000 100 0 0 10 0
   1: 00000000:1F90 00000000:0000 0A 00000000:00000000 00:00000000 00000000  1000        0 31002 1 0000000000000000 100 0 0 10 0
   2: 0100007F:0BB8 0100007F:C350 01 00000000:00000000 00:00000000 00000000  1000        0 31003 1 0000000000000000 20 4 30 10 -1
   3: 6766650A:0016 00000000:0000 0A 00000000:00000000 00:00000000 00000000     0        0 31004 1 0000000000000000 100 0 0 10 0
";
const PROC_TCP6: &str = "  sl  local_address                         remote_address                        st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode
   0: 00000000000000000000000001000000:1389 00000000000000000000000000000000:0000 0A 00000000:00000000 00:00000000 00000000  1000        0 31005 1 0000000000000000 100 0 0 10 0
   1: 00000000000000000000000000000000:2328 00000000000000000000000000000000:0000 0A 00000000:00000000 00:00000000 00000000  1000        0 31006 1 0000000000000000 100 0 0 10 0
";

#[test]
#[cfg(target_endian = "little")]
fn e48_the_listening_sockets_of_proc_net_are_read() {
    assert_eq!(
        parse_proc_net(PROC_TCP, false),
        [
            ("127.0.0.1".to_string(), 3000, 31001),
            ("0.0.0.0".to_string(), 8080, 31002),
            // The connection of line 2 is not in the state LISTEN.
            ("10.101.102.103".to_string(), 22, 31004),
        ]
    );
    assert_eq!(
        parse_proc_net(PROC_TCP6, true),
        [("::1".to_string(), 5001, 31005), ("::".to_string(), 9000, 31006)]
    );
    // An address of the wrong length for the file, and a short line.
    assert_eq!(parse_proc_net(PROC_TCP, true), []);
    assert_eq!(parse_proc_net("   0: 0100007F:0BB8 00000000:0000 0A\n", false), []);
}

#[test]
fn e48_the_stat_file_of_a_process_is_read() {
    assert_eq!(
        parse_proc_stat("4242 (node) S 4200 4242 4100 34816 4242 4194304 1 0"),
        Some(("node".to_string(), 4200))
    );
    // A name with spaces and brackets ends at the last bracket.
    assert_eq!(
        parse_proc_stat("77 (tmux: server (1) S 9) S 1 77 77 0 -1"),
        Some(("tmux: server (1) S 9".to_string(), 1))
    );
    assert_eq!(parse_proc_stat("77 node S 1"), None);
    assert_eq!(parse_proc_stat("77 (node) S"), None);
}

#[test]
#[cfg(target_endian = "little")]
fn e48_a_proc_folder_gives_each_socket_its_process_and_each_process_its_parent() {
    let dir = tempfile::tempdir().expect("temp dir");
    let proc = dir.path();
    write(&proc.join("net/tcp"), PROC_TCP);
    write(&proc.join("net/tcp6"), PROC_TCP6);
    let process = |pid: u32, stat: &str, sockets: &[(u32, u64)]| {
        write(&proc.join(format!("{pid}/stat")), stat);
        std::fs::create_dir_all(proc.join(format!("{pid}/fd"))).expect("fd");
        for (fd, inode) in sockets {
            std::os::unix::fs::symlink(format!("socket:[{inode}]"), proc.join(format!("{pid}/fd/{fd}"))).expect("link");
        }
    };
    process(900, "900 (sh) S 1 900 900 0 -1", &[]);
    process(4200, "4200 (npm run dev) S 900 4200 900 0 -1", &[]);
    // A dev server and a worker that it forked share the socket 31001: the lowest ID holds it.
    process(4242, "4242 (node) S 4200 4200 900 0 -1", &[(21, 31001), (22, 31005)]);
    process(4243, "4243 (node) S 4242 4200 900 0 -1", &[(21, 31001), (5, 31003)]);
    process(5000, "5000 (python3) S 1 5000 5000 0 -1", &[(3, 31002), (4, 31006)]);
    // Entries of /proc that are no process, and a link that is no socket.
    write(&proc.join("meminfo"), "MemTotal: 1 kB\n");
    std::os::unix::fs::symlink("/dev/null", proc.join("5000/fd/0")).expect("link");
    std::os::unix::fs::symlink("pipe:[31002]", proc.join("5000/fd/1")).expect("link");

    let mut scan = scan_proc(proc).expect("the scan");
    scan.listeners.sort_by_key(|listener| listener.port);
    assert_eq!(
        scan.listeners,
        [
            // Port 22 (inode 31004) belongs to a process of another user: no `fd` folder says so.
            listener(3000, "127.0.0.1", 4242, "node"),
            listener(5001, "::1", 4242, "node"),
            listener(8080, "0.0.0.0", 5000, "python3"),
            listener(9000, "::", 5000, "python3"),
        ]
    );
    assert_eq!(
        scan.parents,
        HashMap::from([(900, 1), (4200, 900), (4242, 4200), (4243, 4242), (5000, 1)])
    );

    // A host with no IPv6 has no `tcp6`. One with no `tcp` is an error.
    std::fs::remove_file(proc.join("net/tcp6")).expect("remove");
    assert_eq!(scan_proc(proc).expect("the scan").listeners.len(), 2);
    std::fs::remove_file(proc.join("net/tcp")).expect("remove");
    assert!(scan_proc(proc).is_err());
}

// -------------------------------------------------- which ports are whose

/// A shell (900) with `npm` (4200) and its dev server (4242), a shell of
/// another workspace (800) with its server (810), a daemon that left its
/// tree (5000, a child of process 1), and programs of the owner outside of
/// every workspace.
fn host_scan() -> Scan {
    Scan {
        listeners: vec![
            listener(3000, "127.0.0.1", 4242, "node"),
            listener(3000, "::1", 4242, "node"),
            listener(9229, "*", 4242, "node"),
            listener(8000, "127.0.0.1", 810, "python3"),
            listener(41_003, "*", 5000, "postgres"),
            listener(5432, "127.0.0.1", 6000, "postgres"),
            listener(7433, "100.101.102.103", 7000, "bastiond"),
            listener(631, "::1", 300, "cupsd"),
        ],
        parents: HashMap::from([
            (900, 1),
            (4200, 900),
            (4242, 4200),
            (800, 1),
            (810, 800),
            (5000, 1),
            (6000, 1),
            (7000, 1),
            (300, 1),
        ]),
    }
}

/// No port.
const NONE: [u32; 0] = [];

fn numbers(ports: &[pb::ListeningPort]) -> Vec<u32> {
    ports.iter().map(|port| port.port).collect()
}

fn loopback(port: u16) -> [SocketAddr; 2] {
    [
        SocketAddr::from(([127, 0, 0, 1], port)),
        SocketAddr::from((std::net::Ipv6Addr::LOCALHOST, port)),
    ]
}

#[test]
fn e48_a_workspace_has_the_ports_of_its_process_trees_and_of_its_port_block() {
    let scan = host_scan();
    let ports = ports_of(&scan, &HashSet::from([900]), 41_000);
    // The dev server is a grandchild of the shell. The daemon left its
    // tree and is found by its port. One entry for a port with two sockets.
    assert_eq!(
        ports,
        [
            pb::ListeningPort {
                port: 3000,
                address: "127.0.0.1".into(),
                pid: 4242,
                command: "node".into()
            },
            pb::ListeningPort {
                port: 9229,
                address: "*".into(),
                pid: 4242,
                command: "node".into()
            },
            pb::ListeningPort {
                port: 41_003,
                address: "*".into(),
                pid: 5000,
                command: "postgres".into()
            },
        ]
    );
    // The other workspace has its own, and nothing of the first.
    assert_eq!(numbers(&ports_of(&scan, &HashSet::from([800]), 41_010)), [8000]);
    // No tree and no block: nothing. A block that starts at 0 is no block.
    assert_eq!(ports_of(&scan, &HashSet::new(), 0), []);
    // The block ends after `PORT_BLOCK` ports.
    assert_eq!(numbers(&ports_of(&scan, &HashSet::new(), 41_003)), [41_003]);
    assert_eq!(numbers(&ports_of(&scan, &HashSet::new(), 41_003 - PORT_BLOCK)), NONE);
    assert_eq!(numbers(&ports_of(&scan, &HashSet::new(), 41_004 - PORT_BLOCK)), [41_003]);
    assert_eq!(numbers(&ports_of(&scan, &HashSet::new(), 41_004)), NONE);
}

#[test]
fn e48_a_port_of_the_host_outside_the_workspace_is_never_a_target() {
    let scan = host_scan();
    let roots = HashSet::from([900]);
    assert_eq!(targets_of(&scan, &roots, 41_000, 3000), loopback(3000));
    // `*` is every address, of IPv4 or of IPv6: both are tried.
    assert_eq!(targets_of(&scan, &roots, 41_000, 9229), loopback(9229));
    assert_eq!(targets_of(&scan, &roots, 41_000, 41_003), loopback(41_003));
    // The database of the owner, the printer service, the port of another
    // workspace, a port where nothing listens.
    for port in [5432, 631, 8000, 7433, 22, 41_004] {
        assert_eq!(targets_of(&scan, &roots, 41_000, port), [], "port {port}");
    }
    // A socket on one loopback address is reached on that one only: on the
    // other, a program outside the workspace could listen on the same number.
    assert_eq!(targets_of(&scan, &HashSet::from([800]), 0, 8000), loopback(8000)[..1]);
    assert_eq!(targets_of(&scan, &HashSet::from([300]), 0, 631), loopback(631)[1..]);
    // A process that is in no tree is not in the tree of process 1 either,
    // and a root is no pattern: the process 90 is not the process 900.
    assert_eq!(targets_of(&scan, &HashSet::from([90]), 0, 3000), []);
    assert_eq!(targets_of(&scan, &HashSet::new(), 0, 3000), []);
}

#[test]
fn e48_a_socket_on_an_address_that_loopback_does_not_reach_is_not_listed() {
    let scan = Scan {
        listeners: vec![
            listener(7433, "100.101.102.103", 10, "bastiond"),
            listener(8080, "192.168.1.20", 10, "server"),
            listener(8081, "fe80:4::1", 10, "server"),
            listener(8082, "127.0.0.2", 10, "server"),
            listener(8083, "0.0.0.0", 10, "server"),
            listener(8084, "::", 10, "server"),
        ],
        parents: HashMap::new(),
    };
    let roots = HashSet::from([10]);
    assert_eq!(numbers(&ports_of(&scan, &roots, 0)), [8083, 8084]);
    assert_eq!(targets_of(&scan, &roots, 0, 7433), []);
    assert_eq!(targets_of(&scan, &roots, 0, 8082), []);
    assert_eq!(targets_of(&scan, &roots, 0, 8083), loopback(8083)[..1]);
    assert_eq!(targets_of(&scan, &roots, 0, 8084), loopback(8084)[1..]);
}

#[test]
fn e48_the_list_has_the_lowest_ports_first_and_a_limit() {
    let mut scan = Scan::default();
    // More ports than the limit, the highest first, with a long command of
    // characters that are more than one byte.
    let command = "é".repeat(PORT_COMMAND_MAX_CHARS + 20);
    for port in (20_000..20_000 + PORTS_MAX as u16 + 10).rev() {
        scan.listeners.push(listener(port, "127.0.0.1", 10, &command));
    }
    let ports = ports_of(&scan, &HashSet::from([10]), 0);
    let expected: Vec<u32> = (20_000..20_000 + PORTS_MAX as u32).collect();
    assert_eq!(numbers(&ports), expected);
    assert_eq!(ports[0].command, "é".repeat(PORT_COMMAND_MAX_CHARS));
    // A port over the limit is still a port of the workspace for a forward.
    assert_eq!(targets_of(&scan, &HashSet::from([10]), 0, 20_000 + PORTS_MAX as u16 + 5).len(), 1);
}

#[test]
fn e48_a_process_table_with_a_loop_ends() {
    let scan = Scan {
        listeners: vec![listener(3000, "127.0.0.1", 10, "a"), listener(3001, "127.0.0.1", 30, "b")],
        // 10 and 11 are each the parent of the other; 30 is its own parent.
        parents: HashMap::from([(10, 11), (11, 10), (30, 30)]),
    };
    assert_eq!(ports_of(&scan, &HashSet::from([99]), 0), []);
    assert_eq!(numbers(&ports_of(&scan, &HashSet::from([11]), 0)), [3000]);
}

// ------------------------------------------------------ the whole engine

/// A Python program that listens on a loopback port that the system picks,
/// writes the number into `file`, and waits until `file` is gone: the folder
/// of a test goes when the test ends, also when it fails, so no listener is
/// left behind. A test that is killed leaves it for five minutes at most.
/// `fork`: the listener is a child of the program, so a grandchild of what
/// started it.
fn listen_script(file: &Path, family: &str, fork: bool) -> String {
    let (kind, address) = match family {
        "v6" => ("socket.AF_INET6", "::1"),
        _ => ("socket.AF_INET", "127.0.0.1"),
    };
    let wait = if fork { "os.fork() and os.wait()" } else { "None" };
    format!(
        "import os, socket, time\n{wait}\ns = socket.socket({kind})\ns.bind(('{address}', 0))\ns.listen()\n\
         open('{file}.part', 'w').write(str(s.getsockname()[1]))\nos.rename('{file}.part', '{file}')\n\
         s.settimeout(1)\nend = time.time() + 300\nwhile time.time() < end and os.path.exists('{file}'):\n    try:\n        c, _ = s.accept()\n    except socket.timeout:\n        continue\n    \
         c.sendall(b'hello from the workspace')\n    c.close()\n",
        file = file.display()
    )
}

async fn port_in(file: &Path) -> u16 {
    let deadline = Instant::now() + PATIENCE;
    loop {
        if let Ok(text) = std::fs::read_to_string(file) {
            return text.trim().parse().expect("a port");
        }
        assert!(Instant::now() < deadline, "{} was never written", file.display());
        tokio::time::sleep(Duration::from_millis(30)).await;
    }
}

/// The engines of these tests give their workspaces the same port blocks
/// (each has its own store), and a listener in a block is a port of every
/// workspace with that block. So the tests with an engine run one at a time.
static ONE_ENGINE: tokio::sync::Mutex<()> = tokio::sync::Mutex::const_new(());

struct Ports {
    _alone: tokio::sync::MutexGuard<'static, ()>,
    w: EngineWorld,
    /// Two workspaces of one project.
    one: pb::Workspace,
    two: pb::Workspace,
}

impl Ports {
    async fn new() -> Ports {
        let alone = ONE_ENGINE.lock().await;
        let w = EngineWorld::new("exit 1").await;
        let project = w.project("app", "").await;
        let one = w.workspace(&project.project_id).await;
        let two = w.workspace(&project.project_id).await;
        Ports {
            _alone: alone,
            w,
            one,
            two,
        }
    }

    /// Starts a listener in a new terminal of a workspace, as a grandchild
    /// of its shell, and returns the terminal and the port.
    async fn serve_in_terminal(&self, workspace: &pb::Workspace, name: &str, family: &str) -> (pb::TerminalInfo, u16) {
        let Ok(Outcome::Terminal(terminal)) = self
            .w
            .run(Body::OpenTerminal(pb::OpenTerminal {
                workspace_id: workspace.workspace_id.clone(),
                ..Default::default()
            }))
            .await
        else {
            panic!("open_terminal");
        };
        let script = self.w.top.join(format!("{name}.py"));
        let file = self.w.top.join(format!("{name}.port"));
        write(&script, &listen_script(&file, family, true));
        let session = self.w.registry.session(&terminal.terminal_id).expect("the session");
        session
            .input(terminal.epoch, format!("python3 '{}'\n", script.display()).as_bytes())
            .await
            .expect("input");
        (terminal, port_in(&file).await)
    }

    async fn target(&self, workspace: &pb::Workspace, port: u16) -> Result<Vec<SocketAddr>, i32> {
        self.w
            .engine
            .forward_target(&workspace.workspace_id, port)
            .await
            .map_err(|error| error.code as i32)
    }

    /// The ports of a workspace as the `host` snapshot holds them.
    fn listed(&self, workspace: &pb::Workspace) -> Vec<u32> {
        let snapshot = self.w.registry.subscribe_host().snapshot;
        snapshot
            .ports
            .iter()
            .find(|list| list.workspace_id == workspace.workspace_id)
            .map(|list| numbers(&list.ports))
            .unwrap_or_default()
    }

    /// Looks at the ports until the list of a workspace is `expected`.
    async fn wait_listed(&self, workspace: &pb::Workspace, expected: &[u32]) {
        let deadline = Instant::now() + PATIENCE;
        loop {
            self.w.engine.publish_ports().await.expect("the scan");
            if self.listed(workspace) == expected {
                return;
            }
            assert!(
                Instant::now() < deadline,
                "the ports are {:?}, not {expected:?}",
                self.listed(workspace)
            );
            tokio::time::sleep(Duration::from_millis(100)).await;
        }
    }
}

const NOT_FOUND: i32 = ErrorCode::NotFound as i32;

#[tokio::test(flavor = "multi_thread")]
async fn e48_a_listener_in_a_terminal_of_a_workspace_is_its_port_and_of_no_other() {
    let p = Ports::new().await;
    let (_, port) = p.serve_in_terminal(&p.one, "dev", "v4").await;
    // A program of the owner on the loopback of the host, in no workspace:
    // this test process itself.
    let outside = TcpListener::bind(("127.0.0.1", 0)).expect("bind");
    let outside_port = outside.local_addr().expect("address").port();

    assert_eq!(p.target(&p.one, port).await, Ok(loopback(port)[..1].to_vec()));
    // Not through the other workspace, and not through one that does not exist.
    assert_eq!(p.target(&p.two, port).await, Err(NOT_FOUND));
    assert_eq!(
        p.w.engine.forward_target(&new_id(), port).await.map_err(|e| e.code),
        Err(ErrorCode::NotFound)
    );
    // The port outside is refused through every workspace.
    assert_eq!(p.target(&p.one, outside_port).await, Err(NOT_FOUND));
    assert_eq!(p.target(&p.two, outside_port).await, Err(NOT_FOUND));

    // The list: the port with its process and command, for its workspace only.
    p.wait_listed(&p.one, &[u32::from(port)]).await;
    let snapshot = p.w.registry.subscribe_host().snapshot;
    assert_eq!(snapshot.ports.len(), 1, "{:?}", snapshot.ports);
    let entry = &snapshot.ports[0].ports[0];
    assert_eq!(entry.address, "127.0.0.1");
    assert!(entry.pid > 1 && entry.command.to_lowercase().contains("python"), "{entry:?}");
    assert_eq!(p.listed(&p.two), NONE);
}

#[tokio::test(flavor = "multi_thread")]
async fn e48_the_list_is_sent_only_on_a_change_and_empties_when_the_listener_ends() {
    let p = Ports::new().await;
    let mut events = p.w.registry.subscribe_host().events;
    let mut port_events = move || {
        let mut seen = Vec::new();
        while let Ok((_, event)) = events.try_recv() {
            if let Event::WorkspacePorts(list) = event {
                seen.push((list.workspace_id, numbers(&list.ports)));
            }
        }
        seen
    };
    p.w.engine.publish_ports().await.expect("the scan");
    assert_eq!(port_events(), [], "no port, no event");

    let (terminal, port) = p.serve_in_terminal(&p.one, "dev", "v4").await;
    p.wait_listed(&p.one, &[u32::from(port)]).await;
    assert_eq!(port_events(), [(p.one.workspace_id.clone(), vec![u32::from(port)])]);
    // Looked at again with no change: nothing is sent.
    for _ in 0..3 {
        p.w.engine.publish_ports().await.expect("the scan");
    }
    assert_eq!(port_events(), []);

    // The terminal is closed: its shell and the server end. One event with
    // an empty list, and the snapshot holds no entry for the workspace.
    p.w.registry.close(&terminal.terminal_id).await;
    let deadline = Instant::now() + PATIENCE;
    while p.target(&p.one, port).await.is_ok() {
        assert!(Instant::now() < deadline, "the server never ended");
        tokio::time::sleep(Duration::from_millis(100)).await;
    }
    p.wait_listed(&p.one, &[]).await;
    assert_eq!(port_events(), [(p.one.workspace_id.clone(), vec![])]);
    assert!(p.w.registry.subscribe_host().snapshot.ports.is_empty());
}

#[tokio::test(flavor = "multi_thread")]
async fn e48_a_listener_on_ipv6_loopback_only_has_that_target() {
    if std::net::TcpListener::bind(("::1", 0)).is_err() {
        eprintln!("e48: SKIPPED, this machine has no IPv6 loopback");
        return;
    }
    let p = Ports::new().await;
    let (_, port) = p.serve_in_terminal(&p.one, "dev6", "v6").await;
    assert_eq!(p.target(&p.one, port).await, Ok(loopback(port)[1..].to_vec()));
    p.wait_listed(&p.one, &[u32::from(port)]).await;
    assert_eq!(p.w.registry.subscribe_host().snapshot.ports[0].ports[0].address, "::1");
}

#[tokio::test(flavor = "multi_thread")]
async fn e48_a_shell_that_ended_is_no_root_of_a_tree() {
    let p = Ports::new().await;
    let of_one = |p: &Ports| {
        let all = p.w.registry.workspace_processes();
        all.into_iter().filter(|(id, _)| *id == p.one.workspace_id).count()
    };
    // The Setup terminal of the workspace, when it has one, counts too.
    let before = of_one(&p);
    let Ok(Outcome::Terminal(terminal)) =
        p.w.run(Body::OpenTerminal(pb::OpenTerminal {
            workspace_id: p.one.workspace_id.clone(),
            ..Default::default()
        }))
        .await
    else {
        panic!("open_terminal");
    };
    assert_eq!(of_one(&p), before + 1);
    // The shell ends. The terminal stays in the list of the engine, with
    // the process ID that the system can give to any other process now.
    let session = p.w.registry.session(&terminal.terminal_id).expect("the session");
    session.input(terminal.epoch, b"exit\n").await.expect("input");
    let deadline = Instant::now() + PATIENCE;
    while bastion_term::procinfo::start_time(session.process().pid).is_ok() {
        assert!(Instant::now() < deadline, "the shell never ended");
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    assert!(p.w.registry.session(&terminal.terminal_id).is_some(), "the terminal is still there");
    assert_eq!(of_one(&p), before);
}

/// Binds a free port of the block of a workspace in this test process,
/// which is in no process tree of the workspace.
fn bind_in_block(workspace: &pb::Workspace) -> (TcpListener, u16) {
    assert!(workspace.port_base != 0, "{workspace:?}");
    (workspace.port_base..workspace.port_base + PORT_BLOCK)
        .find_map(|port| Some((TcpListener::bind(("127.0.0.1", port as u16)).ok()?, port as u16)))
        .expect("a free port in the block of the workspace (another engine of this machine may use the same block)")
}

#[tokio::test(flavor = "multi_thread")]
async fn e48_a_port_of_the_block_belongs_to_its_workspace_whoever_listens() {
    let p = Ports::new().await;
    let (_held, port) = bind_in_block(&p.one);
    assert_eq!(p.target(&p.one, port).await, Ok(loopback(port)[..1].to_vec()));
    assert_eq!(p.target(&p.two, port).await, Err(NOT_FOUND), "the block of another workspace");
    p.wait_listed(&p.one, &[u32::from(port)]).await;
    let entry = p.w.registry.subscribe_host().snapshot.ports[0].ports[0].clone();
    assert_eq!(entry.pid, std::process::id());
}

#[tokio::test(flavor = "multi_thread")]
async fn e48_a_workspace_that_is_not_ready_has_no_port_and_no_forward() {
    let p = Ports::new().await;
    let (_held, port) = bind_in_block(&p.one);
    p.wait_listed(&p.one, &[u32::from(port)]).await;
    for state in [
        WorkspaceState::Archiving,
        WorkspaceState::Archived,
        WorkspaceState::Restoring,
        WorkspaceState::Failed,
        WorkspaceState::Creating,
    ] {
        p.w.set_state(&p.one.workspace_id, state);
        assert_eq!(p.target(&p.one, port).await, Err(NOT_FOUND), "{state:?}");
    }
    // Its list empties at the next look.
    p.wait_listed(&p.one, &[]).await;
    p.w.set_state(&p.one.workspace_id, WorkspaceState::Ready);
    assert_eq!(p.target(&p.one, port).await, Ok(loopback(port)[..1].to_vec()));
}

#[tokio::test(flavor = "multi_thread")]
async fn e48_a_listener_under_an_agent_process_is_a_port_of_its_workspace() {
    let p = Ports::new().await;
    // `claude` is a script that starts a server as its child, then answers
    // the requests of the engine and stays.
    let file = p.w.top.join("agent.port");
    let server = p.w.top.join("agent-server.py");
    write(&server, &listen_script(&file, "v4", false));
    let claude = p.w.top.join("claude");
    write(
        &claude,
        &format!(
            "#!/usr/bin/env python3\nimport json, subprocess, sys\n\
             # Only the chat owns the listener. The title task uses this same executable.\n\
             if '--permission-prompt-tool' not in sys.argv: sys.exit(0)\n\
             subprocess.Popen(['python3', '{}'], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL)\n\
             for line in sys.stdin:\n    got = json.loads(line)\n    if got.get('type') == 'control_request':\n        \
             sys.stdout.write(json.dumps({{'type': 'control_response', 'response': {{'subtype': 'success', 'request_id': got['request_id']}}}}) + '\\n')\n        sys.stdout.flush()\n",
            server.display()
        ),
    );
    std::fs::set_permissions(&claude, std::os::unix::fs::PermissionsExt::from_mode(0o755)).expect("mode");
    write(
        &p.w.top.join("root/state/settings.json"),
        &serde_json::json!({ "claude_path": claude }).to_string(),
    );
    let Ok(Outcome::Chat(chat)) =
        p.w.run(Body::CreateChat(pb::CreateChat {
            workspace_id: p.one.workspace_id.clone(),
            ..Default::default()
        }))
        .await
    else {
        panic!("create_chat");
    };
    let sent =
        p.w.run(Body::SendPrompt(pb::SendPrompt {
            steer: false,
            chat_id: chat.chat_id.clone(),
            prompt_id: new_id(),
            blocks: vec![pb::PromptBlock {
                block: Some(pb::prompt_block::Block::Text("start a server".into())),
            }],
        }))
        .await;
    assert!(sent.is_ok(), "{sent:?}");
    let port = port_in(&file).await;

    // The server can listen a moment before the engine has noted the
    // process that it just started.
    let deadline = Instant::now() + PATIENCE;
    while p.target(&p.one, port).await != Ok(loopback(port)[..1].to_vec()) {
        assert!(Instant::now() < deadline, "the port under the agent process is no target");
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    assert_eq!(p.target(&p.two, port).await, Err(NOT_FOUND));
    p.wait_listed(&p.one, &[u32::from(port)]).await;

    // The agent process is stopped: the engine names it no more as a root.
    // Its server ends with it (the stop goes to the whole process group),
    // and even one that lived on would be in no tree of the workspace.
    p.w.engine.stop_agents().await;
    let deadline = Instant::now() + PATIENCE;
    while p.target(&p.one, port).await.is_ok() {
        assert!(Instant::now() < deadline, "the port of a stopped agent is still a target");
        tokio::time::sleep(Duration::from_millis(100)).await;
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn e48_the_engine_looks_at_the_ports_only_while_a_client_watches_the_host_stream() {
    let p = Ports::new().await;
    let (_held, port) = bind_in_block(&p.one);
    // Nobody watches (a look at the snapshot is no subscriber: it is
    // dropped at once). More than one interval passes, and nothing is listed.
    tokio::time::sleep(PORT_SCAN_INTERVAL + PORT_SCAN_INTERVAL / 2).await;
    assert_eq!(p.listed(&p.one), NONE);

    // A client watches: the list comes with no other call, as an event.
    let mut watcher = p.w.registry.subscribe_host();
    assert!(watcher.snapshot.ports.is_empty());
    let found = tokio::time::timeout(PATIENCE, async {
        loop {
            if let Ok((_, Event::WorkspacePorts(list))) = watcher.events.recv().await {
                return list;
            }
        }
    })
    .await
    .expect("no workspace_ports event while a client watches");
    assert_eq!(
        (found.workspace_id.as_str(), numbers(&found.ports)),
        (p.one.workspace_id.as_str(), vec![u32::from(port)])
    );
}

#[tokio::test(flavor = "multi_thread")]
async fn e48_the_port_blocks_start_where_the_settings_of_the_engine_say() {
    let alone = ONE_ENGINE.lock().await;
    let w = EngineWorld::new("exit 1").await;
    let settings = w.top.join("root/state/settings.json");
    let project = w.project("app", "").await;
    // No settings file, and one that says nothing of it: `PORT_FIRST`.
    assert_eq!(w.workspace(&project.project_id).await.port_base, PORT_FIRST);
    write(&settings, r#"{ "claude_path": "/nowhere/claude" }"#);
    assert_eq!(w.workspace(&project.project_id).await.port_base, PORT_FIRST + PORT_BLOCK);
    // The test engine of a host is told another start.
    write(&settings, r#"{ "port_block_start": 45000 }"#);
    assert_eq!(w.workspace(&project.project_id).await.port_base, 45_000);
    assert_eq!(w.workspace(&project.project_id).await.port_base, 45_000 + PORT_BLOCK);

    // A start that is no port number gives no block: the workspace fails
    // at that step and says why. It never falls back to `PORT_FIRST`.
    for bad in [
        r#"{ "port_block_start": "45000" }"#,
        r#"{ "port_block_start": -1 }"#,
        r#"{ "port_block_start": 70000 }"#,
        "{ not json",
    ] {
        write(&settings, bad);
        let Ok(Outcome::Workspace(created)) = w
            .run(Body::CreateWorkspace(pb::CreateWorkspace {
                project_id: project.project_id.clone(),
                ..Default::default()
            }))
            .await
        else {
            panic!("create_workspace");
        };
        let deadline = Instant::now() + PATIENCE;
        let failed = loop {
            let workspace = w.stored_workspace(&created.workspace_id);
            if workspace.state != WorkspaceState::Creating as i32 {
                break workspace;
            }
            assert!(Instant::now() < deadline, "the workspace never settled");
            tokio::time::sleep(Duration::from_millis(30)).await;
        };
        assert_eq!(
            (failed.state, failed.step, failed.port_base),
            (WorkspaceState::Failed as i32, pb::WorkspaceStep::Ports as i32, 0),
            "{bad}: {failed:?}"
        );
        let message = failed.error.expect("an error").message;
        assert!(
            message.contains("settings.json") || message.contains("port blocks"),
            "{bad}: {message}"
        );
    }
    drop(alone);
}

// ------------------------------------------------- the checker of card E48

/// Checker of E48, finding 1. The rule says which *process* belongs to a
/// workspace, but a forward connects to a *port number* on `127.0.0.1`.
/// Two sockets can listen on one number: the dev server of the workspace on
/// every address (`*`), and a program outside of it on `127.0.0.1` alone
/// (macOS lets both bind with `SO_REUSEADDR`, which node, python and Rust
/// set; Linux with `SO_REUSEPORT`). The system gives a connection to
/// `127.0.0.1` to the socket with the exact address: the one outside.
#[test]
fn e48_check_a_socket_outside_the_workspace_on_the_same_number_is_never_the_target() {
    let v4 = SocketAddr::from(([127, 0, 0, 1], 3000));
    for (inside, outside) in [("*", "127.0.0.1"), ("0.0.0.0", "127.0.0.1"), ("*", "*")] {
        let scan = Scan {
            listeners: vec![
                listener(3000, inside, 4242, "next-server"),
                listener(3000, outside, 6000, "vite of another workspace"),
            ],
            parents: HashMap::from([(900, 1), (4200, 900), (4242, 4200), (6000, 1)]),
        };
        let targets = targets_of(&scan, &HashSet::from([900]), 0, 3000);
        assert!(
            !targets.contains(&v4),
            "the workspace listens on {inside}:3000, a process outside on {outside}:3000, and the forward connects to {targets:?}"
        );
    }
}

/// The same with real sockets and a whole engine, as the endpoint does it:
/// the targets in their order, the first that takes the connection.
#[cfg(target_os = "macos")]
#[tokio::test(flavor = "multi_thread")]
async fn e48_check_a_forward_never_reaches_a_program_outside_that_listens_on_the_same_number() {
    use std::io::{Read, Write};
    let p = Ports::new().await;
    // A program of the owner in no workspace (this test process), on
    // 127.0.0.1 alone. Rust sets SO_REUSEADDR.
    let outside = TcpListener::bind(("127.0.0.1", 0)).expect("bind");
    let port = outside.local_addr().expect("address").port();
    std::thread::spawn(move || {
        while let Ok((mut stream, _)) = outside.accept() {
            let _ = stream.write_all(b"SECRET of a program outside the workspace");
        }
    });
    // The dev server of the workspace, on every address, the same number.
    let Ok(Outcome::Terminal(terminal)) =
        p.w.run(Body::OpenTerminal(pb::OpenTerminal {
            workspace_id: p.one.workspace_id.clone(),
            ..Default::default()
        }))
        .await
    else {
        panic!("open_terminal");
    };
    let script = p.w.top.join("wild.py");
    let file = p.w.top.join("wild.port");
    write(
        &script,
        &format!(
            "import os, socket, time\ns = socket.socket(socket.AF_INET)\ns.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)\n\
             s.bind(('0.0.0.0', {port}))\ns.listen()\nopen('{file}.part', 'w').write('{port}')\nos.rename('{file}.part', '{file}')\n\
             s.settimeout(1)\nend = time.time() + 300\nwhile time.time() < end and os.path.exists('{file}'):\n    try:\n        c, _ = s.accept()\n    except socket.timeout:\n        continue\n    \
             c.sendall(b'hello from the workspace')\n    c.close()\n",
            file = file.display()
        ),
    );
    let session = p.w.registry.session(&terminal.terminal_id).expect("the session");
    session
        .input(terminal.epoch, format!("python3 '{}'\n", script.display()).as_bytes())
        .await
        .expect("input");
    assert_eq!(port_in(&file).await, port);

    // Not a port of the workspace at all is a fine answer too.
    let Ok(targets) = p.target(&p.one, port).await else { return };
    let mut reached = None;
    for target in &targets {
        if let Ok(stream) = std::net::TcpStream::connect(target) {
            reached = Some(stream);
            break;
        }
    }
    let mut said = String::new();
    if let Some(mut stream) = reached {
        stream.set_read_timeout(Some(Duration::from_secs(10))).expect("timeout");
        let _ = stream.read_to_string(&mut said);
    }
    assert!(
        !said.contains("SECRET"),
        "the forward of the workspace went to {targets:?} and reached: {said:?}"
    );
}

/// Checker of E48, finding 4. The name of a process is chosen by whoever
/// starts it. On Linux `/proc/<pid>/stat` gives it raw (`lsof` on macOS
/// escapes it), and the list goes to the app and to `bastion workspace
/// ports`, which prints it to a terminal: no control character may pass.
#[test]
fn e48_check_the_command_of_a_listed_port_holds_no_control_character() {
    let (command, _) = parse_proc_stat("77 (a\x1b[2J\x1b]0;x\x07\nb) S 9 77 77 0 -1").expect("a stat line");
    let scan = Scan {
        listeners: vec![listener(3000, "127.0.0.1", 77, &command)],
        parents: HashMap::from([(77, 9)]),
    };
    let ports = ports_of(&scan, &HashSet::from([9]), 0);
    assert_eq!(ports.len(), 1);
    assert!(
        !ports[0].command.chars().any(char::is_control),
        "the command of the list is {:?}",
        ports[0].command
    );
}
