//! Acceptance tests of card E1703 (CONTRACTS-17.md 3.2 and 4.1): the steps
//! of a clone on the `host` stream, and the login "GitHub on this machine".
//! A real engine, registry, store and `git`; `gh` is a script that clones a
//! local bare repository with `git clone`, after progress lines of its own.

mod common;

use std::path::Path;
use std::time::{Duration, Instant};

use bastion_core::limits::{COMMAND_STEP_DETAIL_MAX_BYTES, COMMAND_STEPS_EVERY};
use bastion_net::version::HostNumbers;
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_protocol::pb::host_event::Event;
use bastion_protocol::pb::{ErrorCode, StartStepState};
use bastion_store::GitLoginRow;
use bastion_work::logins::{HOST_LOGIN_ID, HOST_LOGIN_NAME};
use common::engine_world::{EngineWorld, PATIENCE};
use common::{repo, with_origin, write};
use tokio::sync::broadcast;

use StartStepState::{Done, Failed, Pending, Running};

/// A line longer than `COMMAND_STEP_DETAIL_MAX_BYTES` whose byte 200 is in
/// the middle of an "é".
fn long_line() -> String {
    format!("x{}", "é".repeat(150))
}

/// A `gh` that is logged in when the folder of its login holds `hosts.yml`,
/// and that clones `<top>/remotes/<owner>/<name>.git` with `git clone` and
/// the flags after `--`. Before git, it prints the folder of the clone and
/// the folder of its login (in the engine folder), 40 progress lines in
/// 1.2 s and `long_line`; after git, one last line and 0.6 s of quiet.
/// `acme/broken` fails as git does after its progress, with a credential
/// in its URL. Each clone writes its arguments to `clones.log`.
fn gh_script() -> String {
    format!(
        r#"top=$(dirname "$0")
case "$1 $2" in
  "auth status")
    if [ -f "$GH_CONFIG_DIR/hosts.yml" ]; then echo "  ✓ Logged in to github.com account ana-lima (keyring)"; exit 0; fi
    echo "not logged in" >&2; exit 1 ;;
  "repo clone")
    repo=$3; dir=$4; shift 4
    if [ "$1" = "--" ]; then shift; fi
    echo "$repo $dir $*" >> "$top/clones.log"
    if [ "$repo" = acme/broken ]; then
      printf "Cloning into '%s'...\n" "$dir" >&2
      printf 'remote: Enumerating objects: 2866, done.\nremote: Counting objects:  50%% (1/2)\rremote: Counting objects: 100%% (2/2), done.\n' >&2
      printf 'remote: Total 2866 (delta 0), reused 0 (delta 0), pack-reused 0\n' >&2
      i=1
      while [ $i -le 20 ]; do printf 'Receiving objects: %d%% (%d/20)\n' $((i * 5)) $i >&2; i=$((i + 1)); done
      echo "fatal: unable to access 'https://ana:ghp_secret@github.com/acme/broken.git/': The requested URL returned error: 500" >&2
      exit 128
    fi
    if [ ! -d "$top/remotes/$repo.git" ]; then echo "GraphQL: Could not resolve to a Repository with the name '$repo'." >&2; exit 1; fi
    printf "Cloning into '%s'...\n" "$dir" >&2
    sleep 0.4
    echo "With $GH_CONFIG_DIR" >&2
    sleep 0.4
    i=1
    while [ $i -le 40 ]; do printf 'Receiving objects: %3d%% (%d/40)\r' $((i * 100 / 40)) $i >&2; sleep 0.03; i=$((i + 1)); done
    printf '\n{long}\n' >&2
    sleep 0.4
    git clone "$@" "file://$top/remotes/$repo.git" "$dir" || exit 1
    echo "Checked out: the last line" >&2
    sleep 0.6 ;;
  *) echo "unexpected: $*" >&2; exit 9 ;;
esac"#,
        long = long_line()
    )
}

/// An engine whose host user has `gh` logged in (`~/.config/gh/hosts.yml`)
/// from its first start, and the bare repository `acme/alpha`.
async fn world() -> EngineWorld {
    let mut w = EngineWorld::new(&gh_script()).await;
    write(&w.top.join("home/.config/gh/hosts.yml"), "github.com:\n");
    w.restart(true).await;
    let source = w.top.join("source/alpha");
    repo(&source);
    with_origin(&source, &w.top.join("remotes/acme/alpha.git"));
    w
}

fn clone_body(repo: &str, git_login_id: &str) -> Body {
    Body::CloneProject(pb::CloneProject {
        git_login_id: git_login_id.to_string(),
        repo: repo.to_string(),
        organization_id: String::new(),
    })
}

/// Every event of the `host` stream until the last step of `command_id`,
/// each with its number and the time it came.
async fn events_until_done(mut events: broadcast::Receiver<(u64, Event)>, command_id: String) -> Vec<(u64, Event, Instant)> {
    let mut seen = Vec::new();
    loop {
        match tokio::time::timeout(PATIENCE, events.recv()).await {
            Ok(Ok((seq, event))) => {
                let last = matches!(&event, Event::CommandSteps(steps) if steps.command_id == command_id && steps.done);
                seen.push((seq, event, Instant::now()));
                if last {
                    return seen;
                }
            }
            other => panic!("the stream ended before the last step: {other:?}"),
        }
    }
}

/// A command with its ID, and the events of the stream while it ran.
async fn run_watched(w: &EngineWorld, command_id: &str, body: Body) -> (Result<Outcome, pb::Error>, Vec<(u64, Event, Instant)>, u64) {
    let subscription = w.registry.subscribe_host();
    let watcher = tokio::spawn(events_until_done(subscription.events, command_id.to_string()));
    let result = w.run_with(command_id, body).await;
    let events = tokio::time::timeout(PATIENCE, watcher)
        .await
        .expect("the last step came")
        .expect("the watcher");
    (result, events, subscription.seq)
}

/// The steps of `command_id` among `events`, with the time each came.
fn steps_of(events: &[(u64, Event, Instant)], command_id: &str) -> Vec<(pb::CommandSteps, Instant)> {
    events
        .iter()
        .filter_map(|(_, event, at)| match event {
            Event::CommandSteps(steps) if steps.command_id == command_id => Some((steps.clone(), *at)),
            _ => None,
        })
        .collect()
}

fn states(steps: &pb::CommandSteps) -> Vec<StartStepState> {
    steps.steps.iter().map(|step| step.state()).collect()
}

/// The states one after the other, each kind of list once.
fn state_changes(steps: &[(pb::CommandSteps, Instant)]) -> Vec<Vec<StartStepState>> {
    let mut changes: Vec<Vec<StartStepState>> = Vec::new();
    for (event, _) in steps {
        let now = states(event);
        if changes.last() != Some(&now) {
            changes.push(now);
        }
    }
    changes
}

/// What every list of steps holds, whatever its state.
fn check_form(steps: &[(pb::CommandSteps, Instant)], top: &Path) {
    let top = top.to_string_lossy();
    for (event, _) in steps {
        let ids: Vec<&str> = event.steps.iter().map(|step| step.id.as_str()).collect();
        assert_eq!(ids, ["check", "clone", "open"], "every event is the whole list, in order");
        for step in &event.steps {
            assert!(step.detail.len() <= COMMAND_STEP_DETAIL_MAX_BYTES, "{}", step.detail);
            assert!(!step.detail.contains(top.as_ref()), "a path of the host: {}", step.detail);
            assert!(!step.detail.contains("/private/"), "a path of the host: {}", step.detail);
            let ended = matches!(step.state(), Done | Failed);
            assert_eq!(step.duration_ms.is_some(), ended, "a time only when done or failed: {step:?}");
        }
    }
    let ends: Vec<bool> = steps.iter().map(|(event, _)| event.done).collect();
    assert_eq!(ends.iter().filter(|done| **done).count(), 1, "one last event");
    assert_eq!(ends.last(), Some(&true), "the last event is done");
}

/// CONTRACTS-17.md 3.2: a clone with the login of the machine sends its
/// steps in order, git's progress at most once per period with no path of
/// the host, the latest line at the end of a period; protocol 1 gets none
/// of them, and a command sent again gets its result and no new steps.
#[tokio::test(flavor = "multi_thread")]
async fn e1703_a_clone_sends_its_steps_in_order() {
    let w = world().await;
    let command_id = new_id();
    let (result, events, seq) = run_watched(&w, &command_id, clone_body("acme/alpha", HOST_LOGIN_ID)).await;
    let Ok(Outcome::Project(project)) = result.clone() else {
        panic!("clone: {result:?}")
    };
    assert_eq!(project.name, "alpha");
    assert!(w.top.join("home/Code/alpha/README.md").is_file());
    let log = std::fs::read_to_string(w.top.join("clones.log")).expect("the log of gh");
    assert_eq!(
        log,
        format!("acme/alpha {} --progress\n", w.top.join("home/Code/alpha").display()),
        "gh repo clone <repo> <folder> -- --progress"
    );

    let steps = steps_of(&events, &command_id);
    check_form(&steps, &w.top);
    assert_eq!(states(&steps[0].0), [Running, Pending, Pending], "the first event: check runs");
    assert_eq!(
        state_changes(&steps),
        [
            vec![Running, Pending, Pending],
            vec![Done, Running, Pending],
            vec![Done, Done, Running],
            vec![Done, Done, Done],
        ]
    );
    // The project's event comes before the last step.
    let project_at = events
        .iter()
        .position(|(_, event, _)| matches!(event, Event::ProjectUpserted(p) if p.project_id == project.project_id))
        .expect("the project's event");
    let done_at = events
        .iter()
        .position(|(_, event, _)| matches!(event, Event::CommandSteps(s) if s.done))
        .expect("the last step");
    assert!(project_at < done_at);

    // The progress: while `clone` runs, every event after the first one.
    let cloning: Vec<&(pb::CommandSteps, Instant)> = steps
        .iter()
        .filter(|(event, _)| states(event) == [Done, Running, Pending])
        .collect();
    let details: Vec<&str> = cloning.iter().map(|(event, _)| event.steps[1].detail.as_str()).collect();
    assert_eq!(details[0], "", "the first event of the clone has no line yet");
    assert!(details.contains(&"Cloning into 'alpha'..."), "{details:?}");
    let login_folder = format!("With the engine folder/state/gh/{HOST_LOGIN_ID}");
    assert!(details.contains(&login_folder.as_str()), "{details:?}");
    assert!(details.iter().any(|d| d.starts_with("Receiving objects:")), "{details:?}");
    let long = long_line();
    let cut = &long[..long.floor_char_boundary(COMMAND_STEP_DETAIL_MAX_BYTES)];
    assert_eq!(cut.len(), COMMAND_STEP_DETAIL_MAX_BYTES - 1);
    assert!(details.contains(&cut), "the long line, cut at a character: {details:?}");
    assert!(
        details.contains(&"Checked out: the last line"),
        "the latest line goes out at the end of its period: {details:?}"
    );
    // At most one event per period. The time is taken where the test
    // reads, so half a period is the margin of the reader.
    for pair in cloning.windows(2) {
        let apart = pair[1].1 - pair[0].1;
        assert!(apart >= COMMAND_STEPS_EVERY / 2, "two events {apart:?} apart");
    }
    let took = Duration::from_millis(steps[steps.len() - 1].0.steps[1].duration_ms.expect("the time of the clone"));
    let most = took.as_millis() / COMMAND_STEPS_EVERY.as_millis() + 2;
    assert!(
        (cloning.len() as u128 - 1) <= most,
        "{} lines of progress in {took:?}",
        cloning.len() - 1
    );

    // Protocol 1 never gets a step, and its numbers have no gap; protocol 2
    // gets every event.
    let mut snapshot = pb::HostSnapshot::default();
    let (mut one, mut two) = (HostNumbers::start(1, seq, &mut snapshot), HostNumbers::start(2, seq, &mut snapshot));
    let mut next = seq;
    for (number, event, _) in &events {
        assert_eq!(two.number(*number, event), Some(*number));
        match (event, one.number(*number, event)) {
            (Event::CommandSteps(_), sent) => assert_eq!(sent, None, "a step on protocol 1"),
            (_, sent) => {
                next += 1;
                assert_eq!(sent, Some(next), "the numbers of protocol 1 have no gap");
            }
        }
    }

    // The same command again: its stored result, and no new steps.
    let mut later = w.registry.subscribe_host().events;
    let again = w.run_with(&command_id, clone_body("acme/alpha", HOST_LOGIN_ID)).await;
    assert_eq!(again, result);
    while let Ok((_, event)) = later.try_recv() {
        assert!(!matches!(event, Event::CommandSteps(_)), "a step for a stored result: {event:?}");
    }
    let log = std::fs::read_to_string(w.top.join("clones.log")).expect("the log of gh");
    assert_eq!(log.lines().count(), 1, "gh ran once");
    w.registry.shutdown().await;
}

/// CONTRACTS-17.md 3.2 rule 4: a step that fails is FAILED with the text of
/// the error, with no path of the host; the steps after it stay PENDING,
/// and the result is the error as before.
#[tokio::test(flavor = "multi_thread")]
async fn e1703_a_failed_step_holds_its_cause_and_the_rest_stays_pending() {
    let w = world().await;

    // The clone fails: gh does not find the repository.
    let command_id = new_id();
    let (result, events, _) = run_watched(&w, &command_id, clone_body("acme/missing", HOST_LOGIN_ID)).await;
    let error = result.expect_err("no such repository");
    assert_eq!(error.code, ErrorCode::ToolFailed as i32);
    assert!(error.message.contains("Could not resolve"), "{}", error.message);
    assert!(!w.top.join("home/Code/missing").exists());
    let steps = steps_of(&events, &command_id);
    check_form(&steps, &w.top);
    assert_eq!(
        state_changes(&steps),
        [
            vec![Running, Pending, Pending],
            vec![Done, Running, Pending],
            vec![Done, Failed, Pending]
        ]
    );
    let last = &steps[steps.len() - 1].0;
    assert_eq!(last.steps[1].detail, error.message, "the cause is the text of the error");
    assert!(last.steps[2].detail.is_empty());

    // The clone fails after git's progress, with a credential in a URL:
    // the error and the detail end with git's cause, with no progress and
    // no credential.
    let command_id = new_id();
    let (result, events, _) = run_watched(&w, &command_id, clone_body("acme/broken", HOST_LOGIN_ID)).await;
    let error = result.expect_err("git fails");
    assert_eq!(error.code, ErrorCode::ToolFailed as i32);
    let cause = "fatal: unable to access 'https://github.com/acme/broken.git/': The requested URL returned error: 500";
    assert!(error.message.ends_with(cause), "{}", error.message);
    let steps = steps_of(&events, &command_id);
    check_form(&steps, &w.top);
    let last = &steps[steps.len() - 1].0;
    assert_eq!(states(last), [Done, Failed, Pending]);
    assert_eq!(
        last.steps[1].detail,
        format!("gh repo clone failed with status 128: Cloning into 'broken'... {cause}")
    );
    for text in [error.message.as_str(), last.steps[1].detail.as_str()] {
        assert!(!text.contains("ghp_secret") && !text.contains("objects"), "{text}");
    }

    // The check fails: a login that does not exist.
    let command_id = new_id();
    let unknown = new_id();
    let (result, events, _) = run_watched(&w, &command_id, clone_body("acme/alpha", &unknown)).await;
    let error = result.expect_err("no such login");
    assert_eq!(error.code, ErrorCode::NotFound as i32);
    let steps = steps_of(&events, &command_id);
    check_form(&steps, &w.top);
    assert_eq!(
        state_changes(&steps),
        [vec![Running, Pending, Pending], vec![Failed, Pending, Pending]]
    );
    assert_eq!(steps[steps.len() - 1].0.steps[0].detail, error.message);

    // The check fails with a path of the host in the error: the folder of
    // the clone is there. The detail names it by its name.
    std::fs::create_dir_all(w.top.join("home/Code/alpha")).expect("folder");
    let command_id = new_id();
    let (result, events, _) = run_watched(&w, &command_id, clone_body("acme/alpha", HOST_LOGIN_ID)).await;
    let error = result.expect_err("the folder exists");
    assert_eq!(error.code, ErrorCode::AlreadyExists as i32);
    let target = w.top.join("home/Code/alpha");
    assert!(error.message.contains(target.to_str().expect("utf-8")), "{}", error.message);
    let steps = steps_of(&events, &command_id);
    check_form(&steps, &w.top);
    assert_eq!(
        state_changes(&steps),
        [vec![Running, Pending, Pending], vec![Failed, Pending, Pending]]
    );
    assert_eq!(
        steps[steps.len() - 1].0.steps[0].detail,
        error.message.replace(target.to_str().expect("utf-8"), "alpha")
    );
    let log = std::fs::read_to_string(w.top.join("clones.log")).expect("the log of gh");
    assert_eq!(
        log.lines().count(),
        2,
        "gh ran for the missing and the broken repository only: {log}"
    );
    w.registry.shutdown().await;
}

/// CONTRACTS-17.md 4.1: the login of the machine is there after a start
/// when `~/.config/gh` is a folder, and not before; it works through its
/// link; every organization with no login gets it, and one with a login
/// keeps its own; a second start changes nothing.
#[tokio::test(flavor = "multi_thread")]
async fn e1703_the_login_of_the_machine_is_offered_and_given_to_organizations_with_none() {
    let mut w = EngineWorld::new(&gh_script()).await;
    let link = w.top.join("root/state/gh").join(HOST_LOGIN_ID);
    let own = w.top.join("home/.config/gh");
    // No `~/.config/gh`: no login, no link.
    assert!(w.store.lock().expect("lock").git_login(HOST_LOGIN_ID).expect("store").is_none());
    assert!(std::fs::symlink_metadata(&link).is_err());
    let first = w.store.lock().expect("lock").first_organization().expect("first");
    assert!(first.git_login_id.is_empty());

    // An organization with a login of its own.
    let own_login = GitLoginRow {
        git_login_id: new_id(),
        name: "work".into(),
        created_ms: 1,
    };
    w.store.lock().expect("lock").insert_git_login(&own_login).expect("a login");
    let work_id = new_id();
    let Ok(Outcome::Organization(mut work)) = w
        .run(Body::CreateOrganization(pb::CreateOrganization {
            organization_id: work_id.clone(),
            name: "Work".into(),
        }))
        .await
    else {
        panic!("create")
    };
    work.git_login_id = own_login.git_login_id.clone();
    assert!(
        w.run(Body::UpdateOrganization(pb::UpdateOrganization { organization: Some(work) }))
            .await
            .is_ok()
    );

    // The host user logs in with gh. The next start offers it.
    write(&own.join("hosts.yml"), "github.com:\n");
    w.restart(true).await;
    let login = w
        .store
        .lock()
        .expect("lock")
        .git_login(HOST_LOGIN_ID)
        .expect("store")
        .expect("the login of the machine");
    assert_eq!(login.name, HOST_LOGIN_NAME);
    assert_eq!(HOST_LOGIN_NAME, "GitHub on this machine");
    assert!(std::fs::symlink_metadata(&link).expect("the link").file_type().is_symlink());
    assert_eq!(std::fs::read_link(&link).expect("a link"), own);
    let organizations = w.store.lock().expect("lock").organizations().expect("organizations");
    let login_of = |id: &str| {
        organizations
            .iter()
            .find(|o| o.organization_id == id)
            .expect("the organization")
            .git_login_id
            .clone()
    };
    assert_eq!(login_of(&first.organization_id), HOST_LOGIN_ID, "no login: it gets the machine's");
    assert_eq!(login_of(&work_id), own_login.git_login_id, "a login: it keeps its own");
    // As any change of an organization: in the snapshot, and its git config
    // has the helper of a login.
    let snapshot = w.registry.host_snapshot();
    assert!(
        snapshot
            .organizations
            .iter()
            .any(|o| o.organization_id == first.organization_id && o.git_login_id == HOST_LOGIN_ID)
    );
    assert!(snapshot.git_logins.iter().any(|l| l.git_login_id == HOST_LOGIN_ID));
    let config = std::fs::read_to_string(w.top.join("root/state/gitconfig").join(&first.organization_id)).expect("config");
    assert!(config.contains("[credential \"https://github.com\"]"), "{config}");

    // It is checked and used as every other login, through its link.
    let Ok(Outcome::GitLogin(checked)) = w
        .run(Body::CheckGitLogin(pb::CheckGitLogin {
            git_login_id: HOST_LOGIN_ID.into(),
        }))
        .await
    else {
        panic!("check")
    };
    assert_eq!(
        (checked.state, checked.account.as_str()),
        (pb::GitLoginState::LoggedIn as i32, "ana-lima")
    );

    // A second start changes nothing.
    let logins = w.store.lock().expect("lock").git_logins().expect("logins");
    w.restart(true).await;
    assert_eq!(w.store.lock().expect("lock").git_logins().expect("logins"), logins);
    assert_eq!(w.store.lock().expect("lock").organizations().expect("organizations"), organizations);
    assert_eq!(std::fs::read_link(&link).expect("a link"), own);
    w.registry.shutdown().await;
}

/// CONTRACTS-17.md 4.1 rule 1: the engine never removes what the link of
/// the login of the machine points to. A link to another place, or to
/// nowhere, is removed itself and made again; a failed new login removes
/// its own folder only; with `~/.config/gh` gone the link and the row stay
/// and work again when it is back; a real folder in the place of the link
/// stays, and the login is not given. `~/.config/gh` keeps its files
/// through all of it.
#[tokio::test(flavor = "multi_thread")]
async fn e1703_the_link_is_never_followed_for_a_removal() {
    let mut w = world().await;
    let own = w.top.join("home/.config/gh");
    write(&own.join("config.yml"), "git_protocol: https\n");
    let link = w.top.join("root/state/gh").join(HOST_LOGIN_ID);
    let files = |folder: &Path| {
        let mut names: Vec<String> = std::fs::read_dir(folder)
            .expect("the folder")
            .map(|entry| entry.expect("an entry").file_name().to_string_lossy().into_owned())
            .collect();
        names.sort();
        names
    };
    let intact = |own: &Path| {
        assert_eq!(files(own), ["config.yml", "hosts.yml"]);
        assert_eq!(std::fs::read_to_string(own.join("hosts.yml")).expect("hosts.yml"), "github.com:\n");
    };
    let relink = |to: &Path| {
        std::fs::remove_file(&link).expect("the link goes");
        std::os::unix::fs::symlink(to, &link).expect("a link");
    };
    w.restart(true).await;
    intact(&own);

    // A link to another folder: that link is removed and made again, and
    // the other folder keeps its files.
    let other = w.top.join("home/other-gh");
    write(&other.join("keep.yml"), "mine\n");
    relink(&other);
    w.restart(true).await;
    assert_eq!(std::fs::read_link(&link).expect("the link"), own);
    assert_eq!(files(&other), ["keep.yml"]);
    intact(&own);
    // A link to nowhere: the same.
    relink(&w.top.join("home/nowhere"));
    w.restart(true).await;
    assert_eq!(std::fs::read_link(&link).expect("the link"), own);
    intact(&own);

    // A new login whose terminal cannot open removes its own folder, and
    // nothing of the login of the machine.
    std::fs::rename(w.top.join("home"), w.top.join("away")).expect("the home folder goes away");
    let failed = w.run(Body::CreateGitLogin(pb::CreateGitLogin { name: "personal".into() })).await;
    assert_eq!(failed.expect_err("no folder for the terminal").code, ErrorCode::NotFound as i32);
    std::fs::rename(w.top.join("away"), w.top.join("home")).expect("the home folder is back");
    assert_eq!(files(&w.top.join("root/state/gh")), [HOST_LOGIN_ID]);
    assert_eq!(std::fs::read_link(&link).expect("the link"), own);
    intact(&own);

    // `~/.config/gh` is gone: the link and the row stay as they are.
    let away = w.top.join("home/gh-away");
    std::fs::rename(&own, &away).expect("move it away");
    w.restart(true).await;
    assert_eq!(std::fs::read_link(&link).expect("the link stays"), own);
    assert!(w.store.lock().expect("lock").git_login(HOST_LOGIN_ID).expect("store").is_some());
    intact(&away);

    // It is back: the login works again through the same link.
    std::fs::rename(&away, &own).expect("move it back");
    w.restart(true).await;
    assert_eq!(std::fs::read_link(&link).expect("the link"), own);
    let Ok(Outcome::GitLogin(checked)) = w
        .run(Body::CheckGitLogin(pb::CheckGitLogin {
            git_login_id: HOST_LOGIN_ID.into(),
        }))
        .await
    else {
        panic!("check")
    };
    assert_eq!(checked.state, pb::GitLoginState::LoggedIn as i32);
    intact(&own);

    // A real folder in the place of the link stays, and an organization
    // with no login does not get the login of the machine.
    std::fs::remove_file(&link).expect("the link goes");
    write(&link.join("mine"), "x\n");
    let Ok(Outcome::Organization(bare)) = w
        .run(Body::CreateOrganization(pb::CreateOrganization {
            organization_id: new_id(),
            name: "Bare".into(),
        }))
        .await
    else {
        panic!("create")
    };
    w.restart(true).await;
    assert!(std::fs::symlink_metadata(&link).expect("the folder").is_dir());
    assert_eq!(files(&link), ["mine"]);
    let organization = w
        .store
        .lock()
        .expect("lock")
        .organization(&bare.organization_id)
        .expect("store")
        .expect("the organization");
    assert!(organization.git_login_id.is_empty(), "the login was given with no link");
    intact(&own);
    w.registry.shutdown().await;
}

/// Review of E1703: a login name is unique in any case of its letters; when
/// the owner has one named "GitHub on this machine", the login of the
/// machine gets the first free number.
#[tokio::test(flavor = "multi_thread")]
async fn e1703_a_name_that_is_taken_gets_a_number() {
    let mut w = EngineWorld::new(&gh_script()).await;
    for name in ["github ON this machine", "GitHub on this machine (2)"] {
        let row = GitLoginRow {
            git_login_id: new_id(),
            name: name.into(),
            created_ms: 1,
        };
        w.store.lock().expect("lock").insert_git_login(&row).expect("a login");
    }
    write(&w.top.join("home/.config/gh/hosts.yml"), "github.com:\n");
    w.restart(true).await;
    let login = w
        .store
        .lock()
        .expect("lock")
        .git_login(HOST_LOGIN_ID)
        .expect("store")
        .expect("the login of the machine");
    assert_eq!(login.name, format!("{HOST_LOGIN_NAME} (3)"));
    let first = w.store.lock().expect("lock").first_organization().expect("first");
    assert_eq!(first.git_login_id, HOST_LOGIN_ID);
    w.restart(true).await;
    assert_eq!(
        w.store.lock().expect("lock").git_login(HOST_LOGIN_ID).expect("store"),
        Some(login),
        "a second start changes nothing"
    );
    w.registry.shutdown().await;
}
