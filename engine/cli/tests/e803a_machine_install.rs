//! Acceptance tests of card E803a: `bastion machine install` and `remove`
//! (CONTRACTS-8.md 5.1 to 5.3, 4.5). The machine is the fake of
//! `support/machine_fakes.rs`: its `ssh` answers each mode of the script
//! with canned lines and records what the tool sent, its `scp` keeps a copy
//! of each file. No real machine, no real ssh. The wait of one step
//! (`MACHINE_STEP_TIMEOUT`) is tested in `e803a_step_timeout.rs`.

#[path = "support/machine_fakes.rs"]
mod machine_fakes;

use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};

use bastion_cli::machine_install::{
    InstallArgs, KEEPER_PLIST, STEPS, Services, check_home, credential_line, install_with, label, programs_for, remove_with, render,
    render_services,
};
use bastion_cli::machine_ssh::{ENGINE_PLIST, MachineArgs, MachineError, SCRIPT};
use bastion_core::BUILD;
use bastion_core::limits::PORT_STABLE;
use bastion_protocol::ids::new_id;
use machine_fakes::{
    ADDRESS, FakeMachine, NAME, client_status, linux_lines, mac_lines, repo, script, stable_target, temp, test_target, with,
};

/// The engine unit of 5.3, as the contract writes it.
const ENGINE_UNIT: &str = "[Unit]
Description=Bastion engine @LABEL@

[Service]
ExecStart=@ROOT@/bin/bastiond --role host --root @ROOT@ --port @PORT@
WorkingDirectory=@HOME@
Environment=PATH=@HOME@/.local/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin
Environment=LANG=C.UTF-8
Restart=on-failure
RestartSec=5
KillMode=process
TimeoutStopSec=30
LimitNOFILE=65536
StandardOutput=append:@ROOT@/state/bastiond.out.log
StandardError=append:@ROOT@/state/bastiond.err.log

[Install]
WantedBy=default.target
";

/// A token of the form of `bastion token new`: 64 lower-case hex.
const TOKEN: &str = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";

fn fill(template: &str, label: &str, root: &str, port: u16, home: &str) -> String {
    template
        .replace("@LABEL@", label)
        .replace("@ROOT@", root)
        .replace("@PORT@", &port.to_string())
        .replace("@HOME@", home)
}

fn executable(path: &Path, body: &str) {
    std::fs::create_dir_all(path.parent().expect("a folder")).expect("folder");
    script(path, body);
    std::fs::set_permissions(path, std::fs::Permissions::from_mode(0o755)).expect("mode");
}

/// A program that prints `build` for `--build`, and writes `ran` beside
/// itself when it runs at all.
fn program(path: &Path, build: &str) {
    let ran = path.with_file_name(format!("{}-ran", path.file_name().expect("a name").to_string_lossy()));
    executable(
        path,
        &format!(
            "touch '{}'\nif [ \"$1\" = --build ]; then printf '%s\\n' '{build}'; fi",
            ran.display()
        ),
    );
}

/// An app bundle with the tool in `Contents/Helpers/` and the programs of
/// 5.1 for each OS and arch, all of the build `build`. The answer: the tool.
fn bundle(top: &Path, build: &str) -> PathBuf {
    let helpers = top.join("Bastion.app/Contents/Helpers");
    program(&helpers.join("bastiond"), build);
    program(&helpers.join("bastion"), build);
    for arch in ["arm64", "x86_64"] {
        let engines = top.join(format!("Bastion.app/Contents/Resources/engines/linux-{arch}"));
        program(&engines.join("bastiond"), build);
        program(&engines.join("bastion"), build);
        std::fs::write(engines.join("BUILD"), format!("{build}\n")).expect("write BUILD");
    }
    helpers.join("bastion")
}

/// A folder for `--programs`: `<os>-<arch>/` of each machine.
fn programs_folder(top: &Path, build: &str) -> PathBuf {
    let folder = top.join("programs");
    for name in ["macos-arm64", "linux-arm64", "linux-x86_64"] {
        program(&folder.join(name).join("bastiond"), build);
        program(&folder.join(name).join("bastion"), build);
        std::fs::write(folder.join(name).join("BUILD"), format!("{build}\n")).expect("write BUILD");
    }
    folder
}

/// A fake machine whose script answers every mode of an install that
/// passes, and a client whose Tailscale sees it.
fn machine(dir: &Path) -> FakeMachine {
    let fake = FakeMachine::new(dir);
    fake.reply("probe", &linux_lines());
    fake.reply("root", &["step root".to_string(), "end ok".into()]);
    fake.reply(
        "install",
        &[
            "step programs".to_string(),
            "step services".into(),
            "check ok engine the engine answers a ping; build x".into(),
            "check ok keeper the Keeper holds 0 descriptors".into(),
            "step started".into(),
            "end ok".into(),
        ],
    );
    fake.reply("remove", &["step removed".to_string(), "end ok".into()]);
    fake.client(&client_status());
    fake
}

fn install_args(dir: &Path, device_name: Option<&str>) -> InstallArgs {
    InstallArgs {
        machine: MachineArgs {
            ssh_name: NAME.into(),
            ..MachineArgs::default()
        },
        update: false,
        device_name: device_name.map(str::to_string),
        now: false,
        programs: Some(programs_folder(dir, BUILD)),
    }
}

/// The JSON lines that the tool wrote.
fn json_lines(out: &[u8]) -> Vec<serde_json::Value> {
    String::from_utf8_lossy(out)
        .lines()
        .map(|line| serde_json::from_str(line).unwrap_or_else(|error| panic!("not a JSON line: {line:?}: {error}")))
        .collect()
}

/// The step lines: (name, state).
fn steps(lines: &[serde_json::Value]) -> Vec<(String, String)> {
    lines
        .iter()
        .filter(|line| line["kind"] == "step")
        .map(|line| {
            (
                line["name"].as_str().unwrap_or_default().to_string(),
                line["state"].as_str().unwrap_or_default().to_string(),
            )
        })
        .collect()
}

fn pairs(list: &[(&str, &str)]) -> Vec<(String, String)> {
    list.iter().map(|(a, b)| (a.to_string(), b.to_string())).collect()
}

async fn install(fake: &FakeMachine, tool: &Path, args: &InstallArgs) -> (bool, Vec<u8>, Vec<u8>) {
    let (mut out, mut log) = (Vec::new(), Vec::new());
    let passed = install_with(
        &fake.programs,
        std::slice::from_ref(&fake.tailscale),
        tool,
        args,
        &mut out,
        &mut log,
    )
    .await;
    (passed, out, log)
}

/// 5.3: for the same values, the plist of the tool is byte for byte the one
/// that `deploy-host.sh --print-plist` prints, for the stable and the test
/// engine.
#[cfg(target_os = "macos")]
#[test]
fn e803a_plist_matches_deploy_script() {
    let user = std::process::Command::new("/usr/bin/id").arg("-un").output().expect("id runs");
    let home = format!("/Users/{}", String::from_utf8_lossy(&user.stdout).trim());
    let print = |args: &[&str]| {
        let output = std::process::Command::new("/bin/bash")
            .arg(repo().join("deploy/deploy-host.sh"))
            .args(args)
            .output()
            .expect("bash runs");
        assert!(output.status.success(), "{}", String::from_utf8_lossy(&output.stderr));
        String::from_utf8(output.stdout).expect("utf-8")
    };
    assert_eq!(label("macos", false, ""), "com.marclamy.bastion.engine");
    assert_eq!(label("macos", true, ""), "com.marclamy.bastion.keeper");
    assert_eq!(label("macos", false, "test"), "com.marclamy.bastion.engine.test");
    assert_eq!(label("macos", true, "test"), "com.marclamy.bastion.keeper.test");
    assert_eq!(
        render(
            ENGINE_PLIST,
            "com.marclamy.bastion.engine",
            "/opt/bastion",
            PORT_STABLE,
            &home,
            true
        ),
        print(&["--print-plist", "home-mac"])
    );
    assert_eq!(
        render(
            ENGINE_PLIST,
            "com.marclamy.bastion.engine.test",
            "/opt/bastion-test",
            7434,
            &home,
            true
        ),
        print(&["--print-plist", "--test", "home-mac"])
    );
}

/// 5.3: the values of a plist are escaped for XML; a unit's are not.
#[test]
fn e803a_plist_escapes() {
    let plist = render(ENGINE_PLIST, "com.marclamy.bastion.engine", "/opt/a&b", 7433, "/Users/<m>", true);
    assert!(plist.contains("/opt/a&amp;b/bin/bastiond"), "{plist}");
    assert!(plist.contains("/Users/&lt;m&gt;"), "{plist}");
    assert!(!plist.contains("a&b") && !plist.contains("<m>"));
    assert!(!plist.contains('@'), "every field is filled");
    let keeper = render(
        KEEPER_PLIST,
        "com.marclamy.bastion.keeper",
        "/opt/bastion",
        7433,
        "/Users/marc",
        true,
    );
    assert_eq!(
        keeper,
        fill(KEEPER_PLIST, "com.marclamy.bastion.keeper", "/opt/bastion", 7433, "/Users/marc")
    );
    let unit = render(ENGINE_UNIT, "bastion-engine", "/opt/bastion", 7433, "/home/marc", false);
    assert_eq!(unit, fill(ENGINE_UNIT, "bastion-engine", "/opt/bastion", 7433, "/home/marc"));
}

/// 5.3: the two unit templates are the contract's, and render for a
/// machine: the stable names, or `-<suffix>` for a test install; on a Mac
/// the two plists with `.<suffix>`.
#[test]
fn e803a_units_render() {
    let engine_template = std::fs::read_to_string(repo().join("deploy/bastion-engine.service.template")).unwrap_or_default();
    assert_eq!(
        engine_template, ENGINE_UNIT,
        "deploy/bastion-engine.service.template is the text of 5.3"
    );

    assert_eq!(label("linux", false, ""), "bastion-engine");
    assert_eq!(label("linux", true, ""), "bastion-keeper");
    assert_eq!(label("linux", false, "p8"), "bastion-engine-p8");
    assert_eq!(label("linux", true, "p8"), "bastion-keeper-p8");

    let units: Services = render_services("linux", &stable_target(), "/home/marc");
    assert_eq!(
        (units.engine_name.as_str(), units.keeper_name.as_str()),
        ("engine.service", "keeper.service")
    );
    assert_eq!(
        units.engine,
        fill(ENGINE_UNIT, "bastion-engine", "/opt/bastion", PORT_STABLE, "/home/marc")
    );
    let keeper: Vec<&str> = units.keeper.lines().collect();
    for line in [
        "ExecStart=/opt/bastion/bin/bastiond --role keeper --root /opt/bastion",
        "WorkingDirectory=/home/marc",
        "Restart=always",
        "RestartSec=1",
        "LimitNOFILE=4096",
        "StandardOutput=append:/opt/bastion/state/keeper.out.log",
        "StandardError=append:/opt/bastion/state/keeper.err.log",
        "WantedBy=default.target",
    ] {
        assert!(keeper.contains(&line), "no line {line} in:\n{}", units.keeper);
    }
    assert!(!units.keeper.contains("KillMode"), "the Keeper is its own unit, killed whole");
    assert!(!units.keeper.contains("Environment"));
    assert!(!units.keeper.contains('@') && !units.engine.contains('@'));

    let test = render_services("linux", &test_target(), "/home/marc");
    assert_eq!(
        test.engine,
        fill(ENGINE_UNIT, "bastion-engine-p8", "/tmp/pw-p8", 48100, "/home/marc")
    );
    assert!(
        test.keeper
            .contains("ExecStart=/tmp/pw-p8/bin/bastiond --role keeper --root /tmp/pw-p8")
    );

    let plists = render_services("macos", &test_target(), "/Users/marc");
    assert_eq!(
        (plists.engine_name.as_str(), plists.keeper_name.as_str()),
        ("engine.plist", "keeper.plist")
    );
    assert_eq!(
        plists.engine,
        render(
            ENGINE_PLIST,
            "com.marclamy.bastion.engine.p8",
            "/tmp/pw-p8",
            48100,
            "/Users/marc",
            true
        )
    );
    assert_eq!(
        plists.keeper,
        render(
            KEEPER_PLIST,
            "com.marclamy.bastion.keeper.p8",
            "/tmp/pw-p8",
            48100,
            "/Users/marc",
            true
        )
    );
}

/// Rule 5: the home folder goes into a service file only when it matches
/// `^/[A-Za-z0-9._/-]+$`; else the install stops with its text, before any
/// file is copied.
#[tokio::test]
async fn e803a_home_rule() {
    assert!(check_home("/home/marc", "marc", NAME).is_ok());
    assert!(check_home("/Users/marc.lamy_2", "marc", NAME).is_ok());
    for bad in [
        "/Users/Marc Lamy",
        "/home/a%b",
        "/home/a&b",
        "home/marc",
        "/home/é",
        "/home/a\nb",
        "",
        "/",
    ] {
        match check_home(bad, "ma\u{7}rc", NAME) {
            Err(error @ MachineError::Options(_)) => assert_eq!(
                error.to_string(),
                "The home folder of marc on build-box holds characters that a service file cannot hold.",
                "{bad:?}"
            ),
            other => panic!("{bad:?}: {other:?}"),
        }
    }

    let dir = temp();
    let fake = machine(dir.path());
    fake.reply("probe", &with(&linux_lines(), "home ", "home /home/marc lamy"));
    let tool = bundle(dir.path(), BUILD);
    let (passed, out, _) = install(&fake, &tool, &install_args(dir.path(), None)).await;
    assert!(!passed);
    let lines = json_lines(&out);
    assert!(
        lines.iter().any(|line| line["kind"] == "step"
            && line["state"] == "fail"
            && line["text"] == "The home folder of marc on build-box holds characters that a service file cannot hold."),
        "{lines:?}"
    );
    let order = fake.order();
    assert!(!order.iter().any(|run| run == "scp" || run == "ssh install"), "{order:?}");
}

/// 5.1: the programs for the OS and arch of a machine: beside the tool on a
/// Mac (their build by `--build`), from the bundle's `engines/linux-<arch>/`
/// on Linux (their build from `BUILD`), or from `--programs`.
#[tokio::test]
async fn e803a_programs_for_os_arch() {
    let dir = temp();
    let tool = bundle(dir.path(), BUILD);
    let helpers = tool.parent().expect("Helpers").to_path_buf();
    let mac = programs_for(&tool, None, "macos", "arm64").await.expect("the programs of a Mac");
    assert_eq!(mac.bastiond, helpers.join("bastiond"));
    assert_eq!(mac.bastion, helpers.join("bastion"));
    assert_eq!(mac.build, BUILD);
    for arch in ["arm64", "x86_64"] {
        let engines = dir.path().join(format!("Bastion.app/Contents/Resources/engines/linux-{arch}"));
        let linux = programs_for(&tool, None, "linux", arch).await.expect("the programs of Linux");
        assert_eq!((linux.bastiond, linux.bastion), (engines.join("bastiond"), engines.join("bastion")));
        assert_eq!(linux.build, BUILD);
    }
    let folder = programs_folder(dir.path(), BUILD);
    for (os, arch) in [("macos", "arm64"), ("linux", "arm64"), ("linux", "x86_64")] {
        let given = programs_for(&tool, Some(&folder), os, arch).await.expect("the given programs");
        assert_eq!(given.bastiond, folder.join(format!("{os}-{arch}/bastiond")), "{os} {arch}");
        assert_eq!(given.bastion, folder.join(format!("{os}-{arch}/bastion")));
    }
    for (os, arch) in [("macos", "x86_64"), ("linux", "other"), ("other", "arm64")] {
        assert!(
            matches!(programs_for(&tool, None, os, arch).await, Err(MachineError::Options(_))),
            "{os} {arch}"
        );
    }

    // A program that is missing, or a Mac program of another build.
    std::fs::remove_file(folder.join("linux-arm64/bastion")).expect("remove");
    assert!(matches!(
        programs_for(&tool, Some(&folder), "linux", "arm64").await,
        Err(MachineError::Options(_))
    ));
    program(&helpers.join("bastiond"), "another-build");
    match programs_for(&tool, None, "macos", "arm64").await {
        Err(error @ MachineError::Options(_)) => assert!(error.to_string().contains("bastiond"), "{error}"),
        other => panic!("{other:?}"),
    }
}

/// 5.1: a Linux program is never run on the Mac: its build is the first
/// line of `BUILD`, and another build, or no file, is refused.
#[tokio::test]
async fn e803a_linux_build_file_checked() {
    let dir = temp();
    let tool = bundle(dir.path(), BUILD);
    let engines = dir.path().join("Bastion.app/Contents/Resources/engines/linux-arm64");
    programs_for(&tool, None, "linux", "arm64").await.expect("the programs");
    assert!(!engines.join("bastiond-ran").exists(), "a Linux program ran on the Mac");
    assert!(!engines.join("bastion-ran").exists());

    std::fs::write(engines.join("BUILD"), "another-build\n").expect("write");
    assert!(matches!(
        programs_for(&tool, None, "linux", "arm64").await,
        Err(MachineError::Options(_))
    ));
    std::fs::remove_file(engines.join("BUILD")).expect("remove");
    assert!(matches!(
        programs_for(&tool, None, "linux", "arm64").await,
        Err(MachineError::Options(_))
    ));
    std::fs::write(engines.join("BUILD"), format!("{BUILD}\nmore text\n")).expect("write");
    assert_eq!(
        programs_for(&tool, None, "linux", "arm64").await.expect("the first line").build,
        BUILD
    );
}

/// 5.1: the steps in their order, each `run` then `ok`; the script runs in
/// the modes root, install and token, each time the assignments then the
/// script; the copy takes the two programs and the two rendered unit files
/// into `<root>/state/tmp/install/`, between `root` and `install`.
#[tokio::test]
async fn e803a_step_order() {
    let dir = temp();
    let fake = machine(dir.path());
    let device_id = new_id();
    fake.reply("token", &[format!("device {device_id}"), format!("token {TOKEN}"), "end ok".into()]);
    let tool = bundle(dir.path(), BUILD);
    let args = install_args(dir.path(), Some("Marc's MacBook"));
    let (passed, out, log) = install(&fake, &tool, &args).await;
    assert!(passed, "{}\n{}", String::from_utf8_lossy(&out), String::from_utf8_lossy(&log));
    let lines = json_lines(&out);
    let mut want = Vec::new();
    for step in STEPS {
        want.push((step, "run"));
        want.push((step, "ok"));
    }
    assert_eq!(steps(&lines), pairs(&want));

    let order = fake.order();
    let ssh: Vec<&str> = order.iter().filter(|run| run.starts_with("ssh ")).map(String::as_str).collect();
    assert_eq!(ssh, ["ssh probe", "ssh root", "ssh install", "ssh token"]);
    let root_at = order.iter().position(|run| run == "ssh root").expect("root");
    let install_at = order.iter().position(|run| run == "ssh install").expect("install");
    let copies: Vec<usize> = order
        .iter()
        .enumerate()
        .filter(|(_, run)| *run == "scp")
        .map(|(at, _)| at)
        .collect();
    assert!(
        !copies.is_empty() && copies.iter().all(|at| root_at < *at && *at < install_at),
        "{order:?}"
    );
    for n in 1..=copies.len() {
        let scp = fake.scp_args(n);
        assert_eq!(
            scp.last().map(String::as_str),
            Some(format!("{NAME}:/opt/bastion/state/tmp/install/").as_str())
        );
        assert!(scp.iter().any(|arg| arg == "BatchMode=yes"), "{scp:?}");
    }
    let units = render_services("linux", &stable_target(), "/home/marc");
    assert_eq!(fake.copied("engine.service").as_deref(), Some(units.engine.as_str()));
    assert_eq!(fake.copied("keeper.service").as_deref(), Some(units.keeper.as_str()));
    let folder = args.programs.clone().expect("a folder");
    assert_eq!(
        fake.copied("bastiond"),
        std::fs::read_to_string(folder.join("linux-arm64/bastiond")).ok()
    );
    assert!(fake.copied("bastion").is_some());

    let unit_path = "PW_PATH='@HOME@/.local/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin'";
    for (n, mode) in [(2, "root"), (3, "install"), (4, "token")] {
        let stdin = String::from_utf8(fake.ssh_stdin(n)).expect("utf-8");
        assert!(stdin.starts_with(&format!("PW_MODE='{mode}'\n")), "{mode}: {stdin:.200}");
        assert!(stdin.ends_with(SCRIPT), "{mode}: the script comes last");
        assert!(stdin.lines().any(|line| line == unit_path), "{mode}: the PATH of the Linux unit");
    }
    let install_stdin = String::from_utf8(fake.ssh_stdin(3)).expect("utf-8");
    assert!(install_stdin.lines().any(|line| line == format!("PW_BUILD='{BUILD}'")));
    assert!(install_stdin.lines().any(|line| line == "PW_NOW='0'"));
    let token_stdin = String::from_utf8(fake.ssh_stdin(4)).expect("utf-8");
    assert!(token_stdin.lines().any(|line| line == r"PW_NAME='Marc'\''s MacBook'"));
}

/// 5.1: a step that fails stops the install with its fixed text and its
/// command; what came before stays.
#[tokio::test]
async fn e803a_failed_step_stops() {
    let dir = temp();
    let tool = bundle(dir.path(), BUILD);

    let fake = machine(dir.path());
    fake.reply("root", &["fail root_sudo".to_string()]);
    fake.status("root", 1);
    let (passed, out, _) = install(&fake, &tool, &install_args(dir.path(), None)).await;
    assert!(!passed);
    let lines = json_lines(&out);
    assert_eq!(
        steps(&lines),
        pairs(&[("probe", "run"), ("probe", "ok"), ("root", "run"), ("root", "fail")])
    );
    let failed = lines.iter().rev().find(|line| line["kind"] == "step").expect("a step");
    assert_eq!(failed["text"], "/opt/bastion is missing, and sudo needs a password.");
    assert_eq!(failed["command"], "sudo mkdir -p /opt/bastion && sudo chown $USER /opt/bastion");
    assert_eq!(fake.order(), ["ssh probe", "ssh root"]);

    let dir = temp();
    let fake = machine(dir.path());
    fake.reply("install", &["step programs".to_string(), "wait 1".into(), "fail turns".into()]);
    fake.status("install", 1);
    let (passed, out, _) = install(&fake, &tool, &install_args(dir.path(), None)).await;
    assert!(!passed);
    let lines = json_lines(&out);
    let failed = lines.iter().rev().find(|line| line["kind"] == "step").expect("a step");
    assert_eq!(
        (&failed["name"], &failed["state"]),
        (&serde_json::json!("install"), &serde_json::json!("fail"))
    );
    assert_eq!(
        failed["text"],
        "A chat of build-box still runs a turn. Install again with --now to stop it."
    );

    // A machine that is not ready: the probe step fails, nothing else runs.
    let dir = temp();
    let fake = machine(dir.path());
    fake.reply("probe", &with(&linux_lines(), "tool gh ", "tool gh -"));
    let (passed, out, _) = install(&fake, &tool, &install_args(dir.path(), None)).await;
    assert!(!passed);
    assert_eq!(steps(&json_lines(&out)), pairs(&[("probe", "run"), ("probe", "fail")]));
    assert_eq!(fake.order(), ["ssh probe"]);
}

/// 4.5, 5.2: the credential line only with `--device-name`, only on
/// standard output; the token is in no log line, no argument and no file
/// of the tool. What the machine printed is checked: an ID and 64 hex.
#[tokio::test]
async fn e803a_credential_only_on_stdout() {
    let dir = temp();
    let fake = machine(dir.path());
    let device_id = new_id();
    fake.reply("token", &[format!("device {device_id}"), format!("token {TOKEN}"), "end ok".into()]);
    let tool = bundle(dir.path(), BUILD);
    let (passed, out, log) = install(&fake, &tool, &install_args(dir.path(), Some("MacBook"))).await;
    assert!(passed);
    let out_text = String::from_utf8_lossy(&out).to_string();
    assert_eq!(out_text.matches(TOKEN).count(), 1, "{out_text}");
    let lines = json_lines(&out);
    let last = lines.last().expect("a line");
    assert_eq!(
        *last,
        serde_json::json!({"kind": "credential", "name": NAME, "url": format!("ws://{ADDRESS}:{PORT_STABLE}/v1/socket"),
            "device_id": device_id, "token": TOKEN})
    );
    let keys = ["\"kind\"", "\"name\"", "\"url\"", "\"device_id\"", "\"token\""];
    let line = out_text.lines().last().expect("a line");
    let places: Vec<usize> = keys.iter().map(|key| line.find(key).expect("a key")).collect();
    assert!(places.windows(2).all(|pair| pair[0] < pair[1]), "{line}");
    assert!(!String::from_utf8_lossy(&log).contains(TOKEN), "the token is in the log");
    assert!(!String::from_utf8_lossy(&log).contains(&TOKEN[..16]));
    let mut sent = String::new();
    for n in 1..=4 {
        sent.push_str(&fake.ssh_args(n).join(" "));
        sent.push_str(&String::from_utf8_lossy(&fake.ssh_stdin(n)));
    }
    for n in 1..=8 {
        sent.push_str(&fake.scp_args(n).join(" "));
    }
    assert!(!sent.contains(TOKEN), "the token went to the machine or into an argument");

    let line = credential_line(&[format!("device {device_id}"), format!("token {TOKEN}")], NAME, ADDRESS, 48100).expect("a line");
    assert_eq!(
        serde_json::from_str::<serde_json::Value>(&line).expect("JSON"),
        serde_json::json!({"kind": "credential", "name": NAME, "url": format!("ws://{ADDRESS}:48100/v1/socket"),
            "device_id": device_id, "token": TOKEN})
    );
    assert!(!line.contains('\n'));
    let bad_tokens = [
        TOKEN[..63].to_string(),
        TOKEN.to_uppercase(),
        format!("{}g", &TOKEN[..63]),
        format!("{TOKEN}0"),
    ];
    for bad in &bad_tokens {
        match credential_line(&[format!("device {device_id}"), format!("token {bad}")], NAME, ADDRESS, PORT_STABLE) {
            Err(error) => assert!(
                !error.to_string().contains(&bad[..20]),
                "the text holds a part of the line: {error}"
            ),
            Ok(line) => panic!("{bad}: {line}"),
        }
    }
    assert!(
        credential_line(
            &["device not-an-id".to_string(), format!("token {TOKEN}")],
            NAME,
            ADDRESS,
            PORT_STABLE
        )
        .is_err()
    );
    assert!(credential_line(&[format!("token {TOKEN}")], NAME, ADDRESS, PORT_STABLE).is_err());

    // A machine that prints no valid token: the step fails, no credential.
    let dir = temp();
    let fake = machine(dir.path());
    fake.reply("token", &[format!("device {device_id}"), "token short".into(), "end ok".into()]);
    let (passed, out, _) = install(&fake, &tool, &install_args(dir.path(), Some("MacBook"))).await;
    assert!(!passed);
    let lines = json_lines(&out);
    assert!(!lines.iter().any(|line| line["kind"] == "credential"));
    assert_eq!(steps(&lines).last(), Some(&("credential".to_string(), "fail".to_string())));
}

/// 4.2: the device name follows the name rule, and a line end is refused
/// before anything runs.
#[tokio::test]
async fn e803a_device_name_checked() {
    let dir = temp();
    let tool = bundle(dir.path(), BUILD);
    let fake = machine(dir.path());
    let (passed, _, _) = install(&fake, &tool, &install_args(dir.path(), Some("Mac\nPW_MODE='remove'"))).await;
    assert!(!passed);
    assert!(fake.order().is_empty(), "nothing ran: {:?}", fake.order());

    let dir = temp();
    let fake = machine(dir.path());
    fake.reply(
        "token",
        &[format!("device {}", new_id()), format!("token {TOKEN}"), "end ok".into()],
    );
    let (passed, _, _) = install(&fake, &tool, &install_args(dir.path(), Some("Mac\u{202e}"))).await;
    assert!(!passed);
    assert!(!fake.order().iter().any(|run| run == "ssh token"), "{:?}", fake.order());
}

/// 5.5: an update (`--update`, no `--device-name`) makes no token and
/// writes no credential; rule 9 holds for its probe; `--now` reaches the
/// script.
#[tokio::test]
async fn e803a_update_has_no_token() {
    let dir = temp();
    let fake = machine(dir.path());
    fake.reply("probe", &with(&linux_lines(), "tailscale ", "tailscale missing"));
    let tool = bundle(dir.path(), BUILD);
    let mut args = install_args(dir.path(), None);
    args.update = true;
    args.now = true;
    let (mut out, mut log) = (Vec::new(), Vec::new());
    let no_client = [dir.path().join("no-tailscale")];
    let passed = install_with(&fake.programs, &no_client, &tool, &args, &mut out, &mut log).await;
    assert!(passed, "{}", String::from_utf8_lossy(&out));
    let lines = json_lines(&out);
    assert!(!lines.iter().any(|line| line["kind"] == "credential"));
    assert!(!steps(&lines).iter().any(|(name, _)| name == "credential"));
    assert_eq!(
        steps(&lines),
        pairs(&[
            ("probe", "run"),
            ("probe", "ok"),
            ("root", "run"),
            ("root", "ok"),
            ("copy", "run"),
            ("copy", "ok"),
            ("install", "run"),
            ("install", "ok")
        ])
    );
    assert!(!fake.order().iter().any(|run| run == "ssh token"));
    let install_stdin = String::from_utf8(fake.ssh_stdin(3)).expect("utf-8");
    assert!(install_stdin.lines().any(|line| line == "PW_NOW='1'"));
}

/// 4.3 `remove`: the script in the mode remove, one step line, the root
/// stays; a Mac machine gets the same assignments as Linux.
#[tokio::test]
async fn e803a_remove_runs_the_script() {
    let dir = temp();
    let fake = machine(dir.path());
    fake.reply("probe", &mac_lines());
    let args = MachineArgs {
        ssh_name: NAME.into(),
        root: Some("/tmp/pw-p8".into()),
        port: Some(48000),
        label_suffix: Some("p8".into()),
        ssh_config: None,
    };
    let (mut out, mut log) = (Vec::new(), Vec::new());
    assert!(remove_with(&fake.programs, &args, &mut out, &mut log).await);
    let ssh: Vec<String> = fake.order().into_iter().filter(|run| run.starts_with("ssh ")).collect();
    assert_eq!(ssh.last().map(String::as_str), Some("ssh remove"));
    let stdin = String::from_utf8(fake.ssh_stdin(fake.order().len())).expect("utf-8");
    for line in [
        "PW_MODE='remove'",
        "PW_ROOT='/tmp/pw-p8'",
        "PW_SUFFIX='p8'",
        "PW_TEST='1'",
        "PW_IN_ROOT='1'",
    ] {
        assert!(stdin.lines().any(|l| l == line), "{line}");
    }
    assert!(stdin.ends_with(SCRIPT));
    let lines = json_lines(&out);
    assert!(
        lines.iter().any(|line| line["kind"] == "step" && line["state"] == "ok"),
        "{lines:?}"
    );

    fake.reply("remove", &["fail mode".to_string()]);
    fake.status("remove", 1);
    let (mut out, mut log) = (Vec::new(), Vec::new());
    assert!(!remove_with(&fake.programs, &args, &mut out, &mut log).await);
}
