//! Review finding 8: Keepers that start at the same moment for one root
//! (CONTRACTS-2.md section 8.1). The probe of the socket, its removal and
//! the bind were three steps, so two starters could each remove the socket
//! of the other: two Keepers lived for one root, and the one that ended
//! removed the socket of the other.

use std::process::{Child, Command, Stdio};
use std::time::{Duration, Instant};

use bastion_core::Paths;
use bastion_core::limits::ENGINE_LOG_BYTES;
use bastion_term::keeper::KeeperClient;

const ENGINE: &str = env!("CARGO_BIN_EXE_bastiond");

fn start(root: &std::path::Path) -> Child {
    Command::new(ENGINE)
        .args(["--role", "keeper", "--root"])
        .arg(root)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::piped())
        .spawn()
        .expect("bastiond starts")
}

/// A new connection to the socket of the root, and its answer to `list`.
async fn reachable(paths: &Paths) -> Vec<String> {
    let started = Instant::now();
    loop {
        if let Ok(client) = KeeperClient::connect(&paths.keeper_socket()).await
            && let Ok(held) = client.list().await
        {
            return held;
        }
        assert!(started.elapsed() < Duration::from_secs(30), "no Keeper answers on the socket");
        tokio::time::sleep(Duration::from_millis(20)).await;
    }
}

fn terminate(mut keeper: Child) {
    let id = keeper.id().to_string();
    assert!(Command::new("kill").args(["-TERM", &id]).status().expect("kill").success());
    let status = keeper.wait().expect("wait");
    assert!(status.success(), "{status}");
}

#[tokio::test(flavor = "multi_thread")]
async fn lead_keepers_that_start_at_once_leave_one_owner_and_its_socket() {
    // Review finding 8. Each second round starts with a log long enough to
    // be moved aside, so the winner moves it while the others start.
    for round in 0..16 {
        let root = tempfile::Builder::new().prefix("pw").tempdir_in("/tmp").expect("temp dir");
        let paths = Paths::new(root.path());
        if round % 2 == 1 {
            std::fs::create_dir_all(paths.state()).expect("state");
            let log = std::fs::File::create(paths.keeper_log()).expect("log");
            log.set_len(ENGINE_LOG_BYTES + 1).expect("a long log, with no bytes on the disk");
        }
        let mut keepers: Vec<Child> = (0..8).map(|_| start(root.path())).collect();

        // The ones that lose end at once.
        let started = Instant::now();
        let mut ended = Vec::new();
        while ended.len() < keepers.len() - 1 && started.elapsed() < Duration::from_secs(30) {
            for (index, keeper) in keepers.iter_mut().enumerate() {
                if !ended.contains(&index) && keeper.try_wait().expect("wait").is_some() {
                    ended.push(index);
                }
            }
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
        assert_eq!(
            ended.len(),
            keepers.len() - 1,
            "round {round}: {} Keepers live for one root",
            keepers.len() - ended.len()
        );
        let mut winner = None;
        for (index, keeper) in keepers.into_iter().enumerate() {
            if !ended.contains(&index) {
                winner = Some(keeper);
                continue;
            }
            let lost = keeper.wait_with_output().expect("the output of a Keeper that lost");
            let said = String::from_utf8_lossy(&lost.stderr);
            assert_eq!(lost.status.code(), Some(1), "round {round}: {said}");
            assert!(said.starts_with("bastiond: another Keeper runs on "), "round {round}: {said}");
        }

        // Every loser has ended, and the socket still takes new connections:
        // the one Keeper that lives serves it.
        assert!(reachable(&paths).await.is_empty());
        if round % 2 == 1 {
            let moved = std::fs::metadata(paths.keeper_log().with_extension("log.1")).expect("the old log");
            assert_eq!(moved.len(), ENGINE_LOG_BYTES + 1, "round {round}");
        }
        terminate(winner.expect("one Keeper lives"));
        assert!(!paths.keeper_socket().exists(), "round {round}: the Keeper removes its socket");
    }
}
