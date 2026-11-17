//! Acceptance tests of card E801a: the SSH runner of `pitwall machine`
//! (CONTRACTS-8.md 4.1 and 4.2). The programs are the fakes of
//! `support/machine_fakes.rs`: they record what the tool gave them, and no
//! real `ssh` runs.

#[path = "support/machine_fakes.rs"]
mod machine_fakes;

use std::ffi::OsString;
use std::path::PathBuf;
use std::time::{Duration, Instant};

use machine_fakes::{FakeMachine, NAME, gone_soon, stable_target, temp, test_target};
use pitwall_cli::machine_ssh::{
    ENGINE_PLIST, MachineArgs, MachineError, Mode, REMOTE_COMMAND, Values, assignments, check_root, check_ssh_name, copy, job_path, quote,
    run_script, scp_args, ssh_args, target,
};
use pitwall_core::limits::{
    KEEPER_RETRY, MACHINE_CONNECT_TIMEOUT, MACHINE_ENGINE_WAIT, MACHINE_JOB_WAIT, MACHINE_OUTPUT_MAX_BYTES, MACHINE_TURN_STEP,
    MACHINE_TURN_WAIT, PORT_STABLE, SSH_NAME_MAX,
};

fn texts(args: &[OsString]) -> Vec<String> {
    args.iter().map(|arg| arg.to_string_lossy().into_owned()).collect()
}

fn args_of(ssh_name: &str) -> MachineArgs {
    MachineArgs {
        ssh_name: ssh_name.into(),
        ..MachineArgs::default()
    }
}

fn test_args(root: &str, port: u16, suffix: &str) -> MachineArgs {
    MachineArgs {
        ssh_name: NAME.into(),
        root: Some(PathBuf::from(root)),
        port: Some(port),
        label_suffix: Some(suffix.into()),
        ssh_config: None,
    }
}

/// The `-o` options of ssh and scp (rule 3).
fn options() -> Vec<String> {
    vec![
        "-o".into(),
        "BatchMode=yes".into(),
        "-o".into(),
        format!("ConnectTimeout={}", MACHINE_CONNECT_TIMEOUT.as_secs()),
        "-o".into(),
        "ServerAliveInterval=10".into(),
    ]
}

/// Rule 3: the ssh line, always: BatchMode, the connect wait of the limits,
/// `-T`, `-F` only with an ssh config, `--`, the name, and the fixed remote
/// command. Never a change of `StrictHostKeyChecking`. Rule 4: the standard
/// input is what the tool gives, byte for byte.
#[tokio::test]
async fn e801a_ssh_line() {
    let plain = texts(&ssh_args(&stable_target()));
    let mut want = options();
    want.extend(["-T".to_string(), "--".into(), NAME.into()]);
    assert_eq!(&plain[..want.len()], want.as_slice(), "{plain:?}");
    assert_eq!(
        plain[want.len()..].join(" "),
        REMOTE_COMMAND,
        "the remote command is the fixed text"
    );
    assert!(!plain.iter().any(|arg| arg.contains("StrictHostKeyChecking")));

    let mut with_config = test_target();
    with_config.ssh_config = Some(PathBuf::from("/tmp/lima/ssh.config"));
    let configured = texts(&ssh_args(&with_config));
    let mut want = options();
    want.extend([
        "-T".to_string(),
        "-F".into(),
        "/tmp/lima/ssh.config".into(),
        "--".into(),
        NAME.into(),
    ]);
    assert_eq!(&configured[..want.len()], want.as_slice(), "{configured:?}");
    assert_eq!(configured[want.len()..].join(" "), REMOTE_COMMAND);

    let dir = temp();
    let fake = FakeMachine::new(dir.path());
    fake.reply("probe", &["os linux".to_string(), "end ok".into()]);
    let input = b"PW_MODE='probe'\nthe script\n".to_vec();
    let run = run_script(&fake.programs, &stable_target(), &input, Duration::from_secs(30))
        .await
        .expect("the run");
    assert_eq!(fake.ssh_args(1), plain, "the program gets exactly the ssh line");
    assert_eq!(fake.ssh_stdin(1), input, "the standard input is the input, byte for byte");
    assert_eq!(run.status, Some(0));
    assert_eq!(run.lines, vec!["os linux".to_string(), "end ok".into()]);
    assert!(!run.cut);
}

/// Rule 3 for scp: the same `-o` options, `-q`, `-F` with a config, `--`,
/// the files, then `<name>:<folder>/`; `copy` runs it and says whether scp
/// ended with 0.
#[tokio::test]
async fn e801a_scp_line() {
    let files = [PathBuf::from("/tmp/a/pitwalld"), PathBuf::from("/tmp/a/engine.plist")];
    let line = texts(&scp_args(&stable_target(), &files, "/opt/pitwall/state/tmp/install"));
    let mut want = options();
    want.extend([
        "-q".to_string(),
        "--".into(),
        "/tmp/a/pitwalld".into(),
        "/tmp/a/engine.plist".into(),
        format!("{NAME}:/opt/pitwall/state/tmp/install/"),
    ]);
    assert_eq!(line, want);

    let mut with_config = test_target();
    with_config.ssh_config = Some(PathBuf::from("/tmp/lima/ssh.config"));
    let line = texts(&scp_args(&with_config, &files[..1], "/tmp/pw-p8/state/tmp/install"));
    let mut want = options();
    want.extend([
        "-q".to_string(),
        "-F".into(),
        "/tmp/lima/ssh.config".into(),
        "--".into(),
        "/tmp/a/pitwalld".into(),
        format!("{NAME}:/tmp/pw-p8/state/tmp/install/"),
    ]);
    assert_eq!(line, want);

    let dir = temp();
    let fake = FakeMachine::new(dir.path());
    let file = dir.path().join("pitwalld");
    std::fs::write(&file, "a program").expect("write");
    let copied = copy(
        &fake.programs,
        &stable_target(),
        std::slice::from_ref(&file),
        "/opt/pitwall/state/tmp/install",
        Duration::from_secs(30),
    )
    .await
    .expect("the copy runs");
    assert!(copied, "scp ended with 0");
    assert_eq!(
        fake.scp_args(1),
        texts(&scp_args(
            &stable_target(),
            std::slice::from_ref(&file),
            "/opt/pitwall/state/tmp/install"
        ))
    );
    fake.status("scp", 1);
    let copied = copy(
        &fake.programs,
        &stable_target(),
        &[file],
        "/opt/pitwall/state/tmp/install",
        Duration::from_secs(30),
    )
    .await
    .expect("the copy runs");
    assert!(!copied, "scp ended with 1");
}

/// Rule 1: 1 to `SSH_NAME_MAX` characters of `[A-Za-z0-9._@-]`, not
/// starting with `-`; at the limit and one past it.
#[test]
fn e801a_ssh_name_at_limit() {
    for good in [
        "build-box",
        "marc@build-box",
        "lima-pitwall-p8",
        "host.example.com",
        "a_b",
        "100.64.0.7",
        "a",
    ] {
        assert!(check_ssh_name(good).is_ok(), "{good}");
    }
    let longest = "a".repeat(SSH_NAME_MAX);
    assert!(check_ssh_name(&longest).is_ok(), "exactly SSH_NAME_MAX characters");
    let too_long = "a".repeat(SSH_NAME_MAX + 1);
    for bad in [
        "",
        too_long.as_str(),
        "-oProxyCommand=touch",
        "-",
        "build box",
        "a;b",
        "a/b",
        "a$b",
        "a'b",
        "a\nb",
        "é",
        "a:b",
    ] {
        assert!(matches!(check_ssh_name(bad), Err(MachineError::NotSshName)), "{bad:?}");
        assert!(matches!(target(&args_of(bad)), Err(MachineError::NotSshName)), "{bad:?}");
    }
    assert_eq!(MachineError::NotSshName.to_string(), "not an SSH name");
}

/// 4.2: one line for each assignment, in the order of 4.2, each value in
/// single quotes with `'` written `'\''`, the numbers from the limits.
#[test]
fn e801a_assignments_quoted() {
    assert_eq!(quote(""), "''");
    assert_eq!(quote("abc"), "'abc'");
    assert_eq!(quote("it's"), r"'it'\''s'");
    assert_eq!(quote("'"), r"''\'''");

    let values = Values {
        job_path: "@HOME@/.local/bin:/opt/homebrew/bin:/usr/bin".into(),
        build: "abc'def".into(),
        now: true,
        name: "Marc's Mac".into(),
    };
    let text = assignments(Mode::Install, &stable_target(), &values).expect("the assignments");
    let tries = MACHINE_TURN_WAIT.as_secs() / MACHINE_TURN_STEP.as_secs();
    let want = [
        "PW_MODE='install'".to_string(),
        "PW_ROOT='/opt/pitwall'".into(),
        format!("PW_PORT='{PORT_STABLE}'"),
        "PW_SUFFIX=''".into(),
        "PW_TEST='0'".into(),
        "PW_IN_ROOT='0'".into(),
        "PW_PATH='@HOME@/.local/bin:/opt/homebrew/bin:/usr/bin'".into(),
        r"PW_BUILD='abc'\''def'".into(),
        "PW_NOW='1'".into(),
        r"PW_NAME='Marc'\''s Mac'".into(),
        format!("PW_TURN_TRIES='{tries}'"),
        format!("PW_TURN_STEP='{}'", MACHINE_TURN_STEP.as_secs()),
        format!("PW_JOB_TRIES='{}'", MACHINE_JOB_WAIT.as_millis() / 100),
        format!("PW_ENGINE_TRIES='{}'", MACHINE_ENGINE_WAIT.as_millis() / 100),
        format!("PW_KEEPER_PAUSE='{}'", KEEPER_RETRY.as_secs() + 1),
    ];
    let mut joined = want.join("\n");
    joined.push('\n');
    assert_eq!(text, joined);

    // A test target: its root, port and suffix, PW_TEST, and PW_IN_ROOT by
    // the text of the root. The mode probe has no build and no --now.
    let text = assignments(Mode::Probe, &test_target(), &Values::default()).expect("the assignments");
    for line in [
        "PW_MODE='probe'",
        "PW_ROOT='/tmp/pw-p8'",
        "PW_PORT='48100'",
        "PW_SUFFIX='p8'",
        "PW_TEST='1'",
        "PW_IN_ROOT='1'",
        "PW_BUILD=''",
        "PW_NOW='0'",
        "PW_NAME=''",
    ] {
        assert!(text.lines().any(|l| l == line), "no line {line} in:\n{text}");
    }
    for (mode, word) in [(Mode::Root, "root"), (Mode::Token, "token"), (Mode::Remove, "remove")] {
        let text = assignments(mode, &stable_target(), &Values::default()).expect("the assignments");
        assert_eq!(text.lines().next(), Some(format!("PW_MODE='{word}'").as_str()));
        assert_eq!(text.lines().count(), 15);
    }

    // The shell reads every value back as it was, whatever it holds.
    let hostile = Values {
        job_path: "@HOME@/bin:$(touch /tmp/pw-e801a-never)".into(),
        build: "a'b\"c$HOME`id`\\z".into(),
        now: false,
        name: "';exit 3;'".into(),
    };
    let text = assignments(Mode::Token, &stable_target(), &hostile).expect("the assignments");
    let printed = std::process::Command::new("/bin/sh")
        .arg("-c")
        .arg(format!("{text}printf '%s\\n' \"$PW_PATH\" \"$PW_BUILD\" \"$PW_NAME\" \"$PW_MODE\""))
        .output()
        .expect("sh runs");
    assert!(printed.status.success(), "{}", String::from_utf8_lossy(&printed.stderr));
    assert_eq!(
        String::from_utf8_lossy(&printed.stdout),
        format!("{}\n{}\n{}\ntoken\n", hostile.job_path, hostile.build, hostile.name)
    );
    assert!(!std::path::Path::new("/tmp/pw-e801a-never").exists());
}

/// 4.2: a value with a line end or a NUL is never written: the tool refuses
/// it, naming the assignment.
#[test]
fn e801a_no_line_end_in_values() {
    let base = Values {
        job_path: "/usr/bin".into(),
        build: "b".into(),
        now: false,
        name: "Mac".into(),
    };
    let cases: [(Values, &str); 5] = [
        (
            Values {
                name: "Mac\nPW_MODE='remove'".into(),
                ..base.clone()
            },
            "PW_NAME",
        ),
        (
            Values {
                name: "Mac\r".into(),
                ..base.clone()
            },
            "PW_NAME",
        ),
        (
            Values {
                build: "b\0".into(),
                ..base.clone()
            },
            "PW_BUILD",
        ),
        (
            Values {
                job_path: "/usr/bin\n".into(),
                ..base.clone()
            },
            "PW_PATH",
        ),
        (
            Values {
                build: "\n".into(),
                ..base.clone()
            },
            "PW_BUILD",
        ),
    ];
    for (values, name) in cases {
        match assignments(Mode::Token, &stable_target(), &values) {
            Err(MachineError::LineEnd(got)) => assert_eq!(got, name),
            other => panic!("{name}: {other:?}"),
        }
    }
    assert!(assignments(Mode::Token, &stable_target(), &base).is_ok());
}

/// Rule 8: every root matches `^/[A-Za-z0-9._/-]+$`, given or not.
#[test]
fn e801a_root_rule() {
    for good in ["/opt/pitwall", "/opt/pitwall-test", "/tmp/pw-p8", "/private/tmp/pw_1.x", "/a"] {
        assert!(check_root(good).is_ok(), "{good}");
    }
    for bad in [
        "",
        "/",
        "opt/pitwall",
        "/opt/pit wall",
        "/opt/a%b",
        "/opt/a&b",
        "/opt/a<b",
        "/opt/é",
        "/opt/a\nb",
        "/opt/a'b",
        "/opt/a$b",
        "/opt/a;b",
    ] {
        assert!(matches!(check_root(bad), Err(MachineError::Options(_))), "{bad:?}");
    }
    assert!(matches!(
        target(&test_args("/tmp/pw p8", 48100, "p8")),
        Err(MachineError::Options(_))
    ));
    assert!(matches!(
        target(&test_args("/tmp/pw%p8", 48100, "p8")),
        Err(MachineError::Options(_))
    ));
}

/// Rule 7: the test options together or not at all, each with its rule;
/// without them the stable engine; `in_root` by the text of the root.
#[test]
fn e801a_test_options_rule() {
    let stable = target(&args_of(NAME)).expect("no test option");
    assert_eq!(stable, stable_target());

    let test = target(&test_args("/tmp/pw-p8", 48100, "p8")).expect("the test options");
    assert_eq!(test, test_target());
    let longest = "a1".repeat(8);
    let opt = target(&test_args("/opt/pitwall-test", 7434, &longest)).expect("16 characters");
    assert_eq!(
        (opt.root.as_str(), opt.port, opt.suffix.as_str(), opt.test, opt.in_root),
        ("/opt/pitwall-test", 7434, longest.as_str(), true, false)
    );
    assert!(target(&test_args("/private/tmp/pw", 48100, "x")).expect("ok").in_root);
    assert!(!target(&test_args("/tmpx/pw", 48100, "x")).expect("ok").in_root);
    assert!(!target(&test_args("/opt/tmp/pw", 48100, "x")).expect("ok").in_root);

    let mut configured = test_args("/tmp/pw-p8", 48010, "p8");
    configured.ssh_config = Some(PathBuf::from("/tmp/lima/ssh.config"));
    assert_eq!(
        target(&configured).expect("with an ssh config").ssh_config,
        Some(PathBuf::from("/tmp/lima/ssh.config"))
    );

    let refused = |args: MachineArgs| matches!(target(&args), Err(MachineError::Options(_)));
    let full = test_args("/tmp/pw-p8", 48100, "p8");
    assert!(
        refused(MachineArgs {
            root: None,
            ..full.clone()
        }),
        "no root"
    );
    assert!(
        refused(MachineArgs {
            port: None,
            ..full.clone()
        }),
        "no port"
    );
    assert!(refused(MachineArgs {
        label_suffix: None,
        ..full.clone()
    }));
    assert!(refused(MachineArgs {
        ssh_name: NAME.into(),
        root: Some("/tmp/pw-p8".into()),
        ..MachineArgs::default()
    }));
    assert!(
        refused(MachineArgs {
            ssh_name: NAME.into(),
            ssh_config: Some("/tmp/lima/ssh.config".into()),
            ..MachineArgs::default()
        }),
        "an ssh config alone"
    );
    assert!(refused(test_args("/opt/pitwall", 48100, "p8")), "the root of the stable engine");
    assert!(refused(test_args("/tmp/pw-p8", PORT_STABLE, "p8")), "the port of the stable engine");
    assert!(refused(test_args("/tmp/pw-p8", 48100, "")), "an empty suffix");
    assert!(refused(test_args("/tmp/pw-p8", 48100, &"a".repeat(17))), "17 characters");
    for suffix in ["Test", "te-st", "te.st", "té", "a b"] {
        assert!(refused(test_args("/tmp/pw-p8", 48100, suffix)), "{suffix}");
    }
    assert!(refused(test_args("tmp/pw-p8", 48100, "p8")), "a relative root");
}

/// What the script printed: lines split at `\n` (a last line with no end
/// counts), bytes that are not UTF-8 as U+FFFD, the exit status.
#[tokio::test]
async fn e801a_script_lines_and_status() {
    let dir = temp();
    let fake = FakeMachine::new(dir.path());
    std::fs::write(fake.dir.join("reply-probe"), b"os linux\nuser m\xffrc\nend ok").expect("write");
    fake.status("probe", 3);
    let run = run_script(&fake.programs, &stable_target(), b"PW_MODE='probe'\n", Duration::from_secs(30))
        .await
        .expect("the run");
    assert_eq!(run.status, Some(3));
    assert_eq!(run.lines, vec!["os linux".to_string(), "user m\u{fffd}rc".into(), "end ok".into()]);
    assert!(!run.cut);

    // A program that cannot start is an error with its cause, not a run.
    let mut missing = fake.programs.clone();
    missing.ssh = dir.path().join("no-such-ssh");
    assert!(matches!(
        run_script(&missing, &stable_target(), b"", Duration::from_secs(5)).await,
        Err(MachineError::Io { .. })
    ));
}

/// `MACHINE_OUTPUT_MAX_BYTES`: exactly that much is read whole; one byte
/// more is cut, the rest is not read, and the program is killed.
#[tokio::test]
async fn e801a_output_at_limit() {
    let dir = temp();
    let fake = FakeMachine::new(dir.path());
    let line = format!("{}\n", "x".repeat(1023));
    assert_eq!(MACHINE_OUTPUT_MAX_BYTES % line.len(), 0);
    let exact = line.repeat(MACHINE_OUTPUT_MAX_BYTES / line.len());
    std::fs::write(fake.dir.join("reply-probe"), &exact).expect("write");
    let run = run_script(&fake.programs, &stable_target(), b"PW_MODE='probe'\n", Duration::from_secs(60))
        .await
        .expect("the run");
    assert!(!run.cut, "exactly the limit is not cut");
    assert_eq!(run.lines.len(), MACHINE_OUTPUT_MAX_BYTES / line.len());
    assert_eq!(run.lines.iter().map(|l| l.len() + 1).sum::<usize>(), MACHINE_OUTPUT_MAX_BYTES);

    std::fs::write(fake.dir.join("reply-probe"), format!("{exact}y\n")).expect("write");
    fake.hang("probe");
    let started = Instant::now();
    let run = run_script(&fake.programs, &stable_target(), b"PW_MODE='probe'\n", Duration::from_secs(60))
        .await
        .expect("the run");
    assert!(run.cut, "one byte more is cut");
    let read: usize = run.lines.iter().map(|l| l.len() + 1).sum();
    assert!(read <= MACHINE_OUTPUT_MAX_BYTES + 1, "the tool read {read} bytes");
    assert!(!run.lines.iter().any(|l| l.contains('y')), "nothing past the limit is read");
    assert!(started.elapsed() < Duration::from_secs(20), "the tool did not wait for the program");
    let pid = fake.ssh_pid(2).expect("the second run");
    assert!(gone_soon(pid), "the program was killed");
}

/// Rule 6: past its wait the run is killed and fails the step
/// (`MACHINE_PROBE_TIMEOUT` for a probe, `MACHINE_STEP_TIMEOUT` for a step
/// of an install: their callers give them); the same for a copy.
#[tokio::test]
async fn e801a_probe_timeout() {
    let dir = temp();
    let fake = FakeMachine::new(dir.path());
    fake.reply("probe", &["os linux".to_string()]);
    fake.hang("probe");
    let started = Instant::now();
    let run = run_script(&fake.programs, &stable_target(), b"PW_MODE='probe'\n", Duration::from_millis(500)).await;
    assert!(matches!(run, Err(MachineError::Timeout(_, _))), "{run:?}");
    assert!(started.elapsed() < Duration::from_secs(10), "{:?}", started.elapsed());
    let pid = fake.ssh_pid(1).expect("the run");
    assert!(gone_soon(pid), "the ssh process was killed");

    fake.hang("scp");
    let file = dir.path().join("pitwalld");
    std::fs::write(&file, "a program").expect("write");
    let started = Instant::now();
    let copied = copy(
        &fake.programs,
        &stable_target(),
        &[file],
        "/opt/pitwall/state/tmp/install",
        Duration::from_millis(500),
    )
    .await;
    assert!(matches!(copied, Err(MachineError::Timeout(_, _))), "{copied:?}");
    assert!(started.elapsed() < Duration::from_secs(10));
}

/// 4.2: `PW_PATH` is the PATH of the engine job of a service template: the
/// macOS one for the probe; the same rule reads a unit.
#[test]
fn e801a_job_path_of_the_templates() {
    assert_eq!(
        job_path(ENGINE_PLIST).as_deref(),
        Some("@HOME@/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin")
    );
    let unit = "[Service]\nExecStart=/x\nEnvironment=PATH=@HOME@/.local/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin\nEnvironment=LANG=C.UTF-8\n";
    assert_eq!(
        job_path(unit).as_deref(),
        Some("@HOME@/.local/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin")
    );
    assert_eq!(job_path("[Service]\nExecStart=/x\n"), None);
}

/// Rule 2: the fixed programs, never a shell on the client: a name with
/// shell words is refused before anything runs.
#[test]
fn e801a_fixed_programs() {
    let programs = pitwall_cli::machine_ssh::Programs::default();
    assert_eq!(programs.ssh, PathBuf::from("/usr/bin/ssh"));
    assert_eq!(programs.scp, PathBuf::from("/usr/bin/scp"));
    assert!(matches!(
        target(&args_of("x;$(touch /tmp/pw-e801a-never)")),
        Err(MachineError::NotSshName)
    ));
}
