# 06. Host abstraction: design the seam now, swap the host later

Research date: 10 Nov 2026. Author: research agent 06.

Legend for evidence tags:

- **[V]** = VERIFIED. I read the primary source today (vendor documentation, source repository, or the CLI on this laptop). The number is the source in section 6.
- **[V2]** = read today, but only in a secondary source (a search excerpt, a price tracker, a competitor page). Treat it as likely, not certain.
- **[U]** = UNVERIFIED. From memory or derived by calculation. Check it before you rely on it.

Placeholders: `<ide>` is the product name. `hostd` is the host daemon. Monthly prices for "always on" use 730 hours.

---

## 1. Recommendation in 10 lines

1. **Make the seam one object: an `Endpoint`** (URL, pinned daemon key, credential reference). The client knows a host only as an endpoint. A Provisioner and a Connector exist only to produce an endpoint. VS Code uses the same model: `ResolvedAuthority(host, port, connectionToken)` [V 12].
2. **Define four layers, build two in v1.** The host daemon API and Capabilities are real. `Provisioner` and `Connector` are Swift protocols with one trivial implementation each, plus a `make deploy-host` script that pushes the daemon over SSH.
3. **"Local" is the same daemon on the laptop**, with rank equal to the home Mac. No client code path may go around the daemon for Local files or Local terminals.
4. **No host path in the protocol.** A path is `(workspaceID, relative path)` or an opaque `HostPath` token that only the daemon creates. Time, signals, shells, file events and login state use protocol-defined forms.
5. **Use one fixed workspace root on every host**: `/opt/<ide>/w/<workspaceID>`. Start `claude` with `CLAUDE_CONFIG_DIR` and `CLAUDE_CODE_PROJECT_DIR_NAME=<workspaceID>` [V 31]. Then session folders and the absolute paths inside transcripts stay valid after a move.
6. **Run a second host from the first week**: the same daemon in a Linux arm64 VM on the laptop (Lima and Docker are already installed there [V 37]). A conformance suite runs against macOS and Linux for each build. Only this test proves that the swap is free.
7. **Move a workspace as a stream between two daemons**: an incremental `git bundle`, a stash-like WIP commit, a tar of listed ignored files (`.env`), the agent session files, and terminal scrollback. Do not copy `.git`, dependencies or build output.
8. **Logins stay with the vendor tools.** The daemon opens a terminal that runs `claude auth login`, `codex login --device-auth` or `gh auth login`. It reads state only with `claude auth status --json` and similar commands [V 37]. It never opens a credential file.
9. **First cloud targets for v2**: one plain Linux VM through SSH (Azure, because the credits pay for it) and one sandbox API with a persistent disk (boat.dev or Fly Sprites). For a Mac in the cloud: Scaleway M4-S at EUR 0.22 per hour [V2 45] or MacStadium M4.S at USD 149 per month [V 49].
10. **Own the seam.** In 2026 Conductor (Meta), Ona (OpenAI), Cirrus Labs and Tart (OpenAI), Daytona (closed source) and DevPod (abandoned upstream) all changed owner or direction [V 4, 11, 53] [V2 9, 58]. Use each provider through a thin adapter only.

---

## 2. Findings with evidence

### 2.1 Question 1. How existing systems model "a place where a workspace runs"

| System | Unit and names | Lifecycle verbs | How the client reaches it | What runs on the machine | Evidence |
|---|---|---|---|---|---|
| DevPod | Provider (`provider.yaml`), machine, workspace | `exec.init`, `create`, `delete`, `start`, `stop`, `status`, `command`. Only `command` is required. `status` prints `Running`, `Busy`, `Stopped` or `NotFound` | `command` gives a stdin and stdout tunnel. DevPod injects its agent through it | `devpod agent` (same binary). Fields: `agent.path`, `inactivityTimeout`, `containerInactivityTimeout`, `injectGitCredentials`, `injectDockerCredentials`, `exec.shutdown`, `driver` | [V 1, 2, 3] |
| Coder | Template (Terraform), workspace, resource, agent | Terraform apply with start and stop transitions, run by `provisionerd` | WireGuard tunnel, direct or through a DERP relay. Tailscale code | Workspace agent: SSH, port forward, liveness, `startup_script`. `coder_agent { os, arch, auth, dir, env, startup_script }` exports `init_script` and `token` | [V 5, 6, 7] |
| Ona (was Gitpod) | Runner, environment | Runner provisions VMs from Dev Container configs | Hosted management plane coordinates. Runner executes in the customer cloud | Runner types on the page: AWS (CloudFormation) and GCP (Terraform), Enterprise plan | [V 8] |
| GitHub Codespaces | Codespace, machine | REST: create, start, stop, delete, export, publish. 17 states, for example `Provisioning`, `Available`, `Shutdown`, `Archived` | GitHub relays. Client needs `name`, `state`, `machine { cpus, memory_in_bytes, storage_in_bytes, operating_system }`, `idle_timeout_minutes`, `retention_period_minutes` | Container from `devcontainer.json` at `/workspaces/<repo>` [U] | [V 10] |
| Daytona | Sandbox, snapshot | create, start, stop, pause, resume, archive, delete, recover, fork, resize | SDK and API | Container by default. VM class supports fork, pause and snapshot | [V 11] |
| VS Code Remote | Remote authority, resolver, tunnel | The resolver returns `ResolvedAuthority(host, port, connectionToken)` or `ManagedResolvedAuthority(makeConnection)` | SSH, tunnel relay, container exec | VS Code Server. "The server needs to match the VS Code client version exactly." Installed at first connect. `ExecServer { spawn, env, kill, tcpConnect, fs }` | [V 12, 13, 14, 15] |
| JetBrains Gateway | Backend IDE, JetBrains Client | Gateway installs the backend and opens a thin client of the same version | SSH | Full IDE backend. Gateway supports Linux servers only. Toolbox also supports macOS and Windows servers | [V2 16] |
| Zed remote | Remote project, remote server | Connect. Zed checks `~/.zed_server` for a binary with the exact same version | SSH. "Proxy mode" starts the daemon or reconnects to it | Headless Zed server. Download on the remote, or `upload_binary_over_ssh` | [V 17] |
| Docker context | Context | `docker context create`, `use`, `ls`, `inspect`, `export`, `import`, `update` | Record `{ name, description, endpoint, TLS }`. `DOCKER_CONTEXT` overrides | Docker daemon | [V 18] |
| Kubernetes exec | Pod, container | One HTTP upgrade. Channels: stdin 0, stdout 1, stderr 2, error 3, resize 4. Subprotocol `v5.channel.k8s.io` | API server | kubelet and container runtime | [U] (page body not readable today, source 19) |
| E2B | Sandbox | `Sandbox.create`, `pause()`, `connect()`, `kill()`, `setTimeout()`. Pause saves memory and disk | SDK over HTTPS | `envd` agent in a microVM [U] | [V 20] |
| Modal | Sandbox | `Sandbox.create`, `exec`, `terminate`, `from_id`, `from_name`, `detach`. States: created, scheduled, started, ready, finished | SDK, tunnels | gVisor or VM runtime. Lifetime 5 minutes by default, 24 hours maximum | [V 21] |
| Fly Machines | App, Machine | REST: create, start, stop, suspend, wait, delete, lease, cordon. States `created`, `starting`, `started`, `stopped`, `suspended`, `destroyed` | Private network or public proxy | Firecracker microVM with your image | [V 22] |
| Fly Sprites | Sprite, checkpoint | `PUT /v1/sprites/{name}`, `POST /v1/sprites/{name}/exec`, checkpoint, restore. Sleep and wake are automatic | API, `sprite exec`, `sprite console`, per-Sprite HTTPS URL | microVM with a 100 GB persistent volume | [V 23] |
| Cloudflare Sandbox | Container, Durable Object | `container.start()`, `container.exec()` | Through a Worker | Linux microVM | [V 24] |
| Morph | Snapshot, instance | start, stop, pause, resume, reboot, branch, exec, snapshot, expose HTTP, "update wake-on" | REST, SSH key per instance | VM | [V 25] |
| Runloop | Devbox, blueprint, snapshot | create, `cmd.exec`, snapshot, suspend, resume, `shutdown()` | API | VM | [V 26] |
| boat.dev | Sandbox, snapshot | `boat ssh`, `boat scp`, `boat fork`, auto-stop | SSH and SCP, HTTP API, Python and TypeScript SDKs | "A persistent Linux (Ubuntu) virtual machine with SSH and SCP access" | [V 27] |
| Vercel Sandbox | Sandbox, session, snapshot, drive | `Sandbox.create()`, `sandbox.stop()`, `sandbox.extendTimeout()` | SDK | Firecracker microVM. 24 hour maximum session on Pro | [V 28] |
| Claude Code self-hosted environment | Environment (pool, `ccpool_...`), runner, session | Runner registers, polls `api.anthropic.com`, claims a session with a lease, clones the repo, starts a child `claude` process. Flags `--capacity`, `--retire-at`, `--drain-grace-sec` | Outbound HTTPS only. "Anthropic never connects into your network" | Runner plus one `claude` process for each session. Public beta, Team and Enterprise only | [V 33] |
| Codex `exec-server` | Environment, executor | JSON-RPC: `initialize`, `process/start`, `process/read`, `process/write`, `process/terminate`. Notifications `process/output`, `process/exited`, `process/closed`. Filesystem RPCs | `ws://IP:PORT`, or outbound registration plus a Noise relay | `codex exec-server` | [V 36, 37] |

**Three patterns repeat in all of them.**

1. **Machine lifecycle.** `create`, `start`, `stop`, `destroy`, `status`. Optional: `snapshot`, `fork` or `branch`, `suspend` or `pause`, `resize`. DevPod reduces `status` to four values. That is enough.
2. **Reach.** Each system reduces to one of three forms: (a) "run this command and give me its stdin and stdout" (DevPod `command`, sandbox exec APIs, `kubectl exec`), (b) "open a byte stream to this port" (VS Code `tcpConnect`, tunnels, WireGuard), or (c) "here is a URL and a token" (`ResolvedAuthority`).
3. **A product agent on the machine.** It is one binary. The client installs it at first connect, either by download on the remote or by upload over SSH. VS Code and Zed require the exact client version. The agent survives a client disconnect.

**The smallest common interface** therefore has two halves:

- For a *provider*: `create, start, stop, destroy, status` plus `access()` that returns form (a), (b) or (c).
- For the *client*: an `Endpoint` and a `hello` handshake that returns identity, protocol version and capabilities. Nothing else.

**Two details from vendor tools are worth copying.** Codex `exec-server` uses `file:` URIs for `cwd`, a caller-chosen `processId`, and `process/read { afterSeq, maxBytes, waitMs }` for catch-up by sequence number [V 36]. Its `initialize` response returns `environmentInfo { shell { name, path }, executorVersion, providerId, cwd }`. This is the same shape as the decisions already made for our protocol.

**One detail must not be copied.** In `exec-server`, "if the websocket connection closes, the server terminates any remaining managed processes for that client connection" [V 36]. Our rule is the opposite: closing the laptop stops nothing.

### 2.2 Question 2. The four layers

```
            client (Mac app, later iPhone)
                      |
                  Endpoint            <- the only thing the client holds
                      |
   +------------------+-------------------+
   | (c) Host daemon API  +  (d) Capabilities |   same protocol on every host
   +------------------+-------------------+
                      ^ produced by
   (b) Connector: puts hostd on a machine, returns an Endpoint
                      ^ needs
   (a) Provisioner: creates, starts, stops, snapshots, destroys a machine
```

#### Shared types

```swift
struct HostID: Hashable      { let raw: String }   // "h_" + ULID. hostd makes it at first start and stores it.
struct WorkspaceID: Hashable { let raw: String }   // "w_" + ULID. Never changes, also not after a move.
struct RepoID: Hashable      { let raw: String }   // "r_" + 16 hex of SHA-256(normalized origin URL)

struct Endpoint {
    var url: URL                   // wss://host.example.ts.net:7443/v1, ws+unix:///path/hostd.sock, or a relay URL
    var daemonKey: PublicKey       // pinned at pairing. hostd proves it in the handshake.
    var credential: CredentialRef  // name of a Keychain item on the client. Never the secret.
    var route: Route               // .direct | .sshForward(SSHTarget) | .relay(URL)
}

struct HostRecord {                // stored by the client
    var id: HostID
    var displayName: String        // "Home Mac", "Local", "Azure VM 1"
    var endpoint: Endpoint
    var machine: MachineRef?       // nil for a manual host
    var lastCapabilities: Capabilities?
}
```

#### (a) Provisioner

```swift
protocol Provisioner {
    static var kind: String { get }                   // "manual", "ssh", "azure-vm", "sprites", "boat", "scaleway-mac"
    var features: Set<ProvisionerFeature> { get }     // .stop .suspend .snapshot .fork .resize .autoStop .wakeOnConnect

    func validate() async throws                                  // DevPod `init`
    func create(_ spec: MachineSpec) async throws -> MachineRef
    func status(_ m: MachineRef) async throws -> MachineStatus    // .running .busy .stopped .suspended .notFound
    func start(_ m: MachineRef) async throws
    func stop(_ m: MachineRef) async throws
    func destroy(_ m: MachineRef) async throws
    func access(_ m: MachineRef) async throws -> BootstrapAccess

    // Only when `features` has the matching value.
    func snapshot(_ m: MachineRef, name: String) async throws -> SnapshotRef
    func fork(_ s: SnapshotRef, _ spec: MachineSpec) async throws -> MachineRef
}

struct MachineSpec {
    var os: OSFamily               // .macos | .linux
    var arch: Arch                 // .arm64 | .x86_64
    var cpus: Int
    var memoryGB: Int
    var diskGB: Int
    var region: String?
    var image: String?             // provider image or snapshot name
    var idleStopAfter: Duration?
    var labels: [String: String]
}

struct MachineRef {
    var provider: String           // Provisioner.kind
    var id: String                 // provider machine ID
    var opaque: Data               // provider state. Only the Provisioner reads it.
}

enum BootstrapAccess {
    case manual(instructions: String)                                   // v1
    case ssh(host: String, port: Int, user: String, key: CredentialRef) // v1.5
    case exec(ExecChannel)                                              // sandbox exec API, `kubectl exec` style
    case preinstalled(Endpoint)                                         // the image already runs hostd
}
```

#### (b) Connector (bootstrap)

```swift
protocol Connector {
    func probe(_ a: BootstrapAccess) async throws -> Platform             // `uname -sm`, libc, free disk
    func install(_ a: BootstrapAccess, _ d: DaemonArtifact) async throws  // idempotent
    func ensureRunning(_ a: BootstrapAccess) async throws -> Endpoint     // registers the service, returns URL and pairing data
    func upgrade(_ a: BootstrapAccess, to d: DaemonArtifact) async throws // must keep terminals alive. See risk R4.
    func uninstall(_ a: BootstrapAccess) async throws
}

struct DaemonArtifact {
    var version: String
    var protocolRange: ClosedRange<Int>
    var os: OSFamily
    var arch: Arch
    var sha256: String
    var localURL: URL              // inside the app bundle
}
```

The Connector hides four things from all other code:

- The install path: `~/.<ide>/bin/<version>/hostd`.
- The service manager: a launchd LaunchAgent on macOS, a `systemd --user` unit on Linux, a plain background process in a sandbox.
- The transfer method: upload from the app bundle over SSH (Zed `upload_binary_over_ssh` [V 17]), or a prebuilt image, or cloud-init.
- The route: how the returned `Endpoint` is reachable.

Routes compared:

| Route | How | Works for | Limit |
|---|---|---|---|
| `.direct` | hostd listens on the tailnet interface or on a Unix socket | Home Mac on Tailscale, Local | Needs Tailscale on the host, or a private network |
| `.sshForward` | Client runs `ssh -N -L <local>:127.0.0.1:<port> user@host` | Any SSH host | The iPhone app cannot start `ssh`. It needs a Swift SSH library or another route |
| Embedded Tailscale node | hostd joins the tailnet itself | Cloud VM with no Tailscale install | `tsnet` is a Go library [V 57]. A C binding exists [U]. Expensive for a Swift daemon |
| `.relay` | hostd dials out to a relay. The client dials the same relay | Sandboxes with no inbound port, hosted product | Needs a relay service. Claude runners and VS Code tunnels use this model [V 15, 33] |

#### (c) Host daemon API (only the part that forms the seam)

```
hello            { clientVersion, protocol: [min, max], cursor? }
              -> { hostID, bootID, daemonVersion, protocol, capabilities, serverTimeMs }

capabilities.get                          capabilities.changed (event)

repo.list        repo.add { originURL }   repo.remove { repoID }
workspace.list   workspace.create { repoID, branch, base, isolation? }
workspace.archive { ws }   workspace.export { ws } -> stream   workspace.import { stream } -> ws

fs.list / fs.stat / fs.read { ws, rel }
fs.write { ws, rel, baseRevision, bytes }          // rejected if the file changed
fs.changed (event) { ws, rels[], rescan: Bool }

proc.start  { ws?, argv[], env{}, cwdRel?, tty: { cols, rows }? } -> { procID }
proc.write / proc.resize / proc.read { procID, afterSeq }
proc.signal { procID, name: "interrupt" | "terminate" | "kill" | "hangup" }

agent.start { ws, tool: "claude" | "codex", account?, resume? }   agent.send   agent.interrupt

auth.status     { tool, account? } -> { state: "loggedIn" | "loggedOut" | "expired" | "unknown", label? }
auth.beginLogin { tool, account? } -> { procID }    // a PTY that runs the vendor login command

net.forward { ws?, port } -> stream                 // like VS Code ExecServer.tcpConnect
events.subscribe { afterSeq }   events.history { fromSeq, toSeq }
```

Rules for this API:

- `hostID` identifies the installation. `bootID` changes when hostd restarts, so the client knows which terminals died.
- Sequence numbers belong to one host. The client keeps one cursor for each host.
- The client and hostd negotiate a protocol range. A newer client must work with an older hostd for at least one version, because hosts upgrade one at a time.

#### (d) Capabilities

```swift
struct Capabilities {
    var os: OS                      // family: "macos" | "linux", version: "26.5", kernel
    var arch: String                // "arm64" | "x86_64"
    var cpu: CPU                    // cores, model
    var memoryBytes: UInt64
    var diskFreeBytes: UInt64
    var fs: FSTraits                // caseSensitive, unicodeNormalizing, watch: "fsevents" | "inotify" | "poll"
    var shell: ShellInfo            // default path and name, list of installed shells
    var limits: Limits              // maxTerminals, maxAgents, maxWorkspaces
    var tools: [Tool]               // id, version, state
    var features: Set<String>       // "xcode", "ios-simulator", "docker", "gpu:metal", "gpu:cuda",
                                    // "nested-virt", "client-colocated"
    var isolation: Set<String>      // "worktree", "tool-sandbox", "container", "vm"
    var provider: ProviderTraits    // kind, canStop, canSnapshot, canFork, sleepsWhenIdle,
                                    // keepsProcessesAcrossSleep
    var time: TimeInfo              // utcNowMs, tzIdentifier
}

struct Tool {
    var id: String                  // "git", "claude", "codex", "gh", "xcodebuild", "simctl", "docker", "node"
    var version: String?
    var accounts: [AccountState]    // for agent CLIs: label + loggedIn | loggedOut | expired | unknown
    var detail: [String: String]    // xcodebuild: { "xcode": "26.6" }. simctl: { "runtimes": "iOS 26.4,iOS 26.5" }
}
```

How hostd fills it without leaks:

- Tool versions: `git --version`, `claude --version`, `codex --version`, `xcodebuild -version`, `xcrun simctl list runtimes --json` [U for the last two flags].
- Login state: `claude auth status --json` (the command exists in 2.1.306 [V 37]), `codex login status` [V 37], `gh auth status` [V 38]. hostd reads the exit code and the public fields only.
- `fs.caseSensitive`: hostd creates two temp files that differ only in case, inside the workspace root.

#### What v1 builds and what v1 only names

| Layer | v1 builds | v1 only names |
|---|---|---|
| (a) Provisioner | `ManualProvisioner`: `status` from reachability. All other verbs throw `unsupported` | The protocol, `MachineSpec`, `MachineRef`, `ProvisionerFeature` |
| (b) Connector | `scripts/deploy-host.sh`: `scp` the binary, `launchctl bootstrap gui/<uid>`, print the pairing code | The `Connector` protocol, `BootstrapAccess`, `DaemonArtifact` |
| (c) Daemon API | All of it. This is the product | |
| (d) Capabilities | Real probes on macOS. The Linux probes compile and run in the test VM | Provider traits are constants for a manual host |
| Client model | `HostRecord` list with two entries (Local, Home Mac). All UI code takes a `HostID` | |

Build the deploy script in v1. The reason is practical: each new client build needs a matching hostd, and one developer who builds daily cannot copy a binary by hand each time.

### 2.3 Question 3. What must not leak, and how to enforce it

The VS Code extension guide states the main rule: "Preserve resource URIs returned by VS Code APIs, including their scheme and authority", instead of a conversion to paths [V 14]. It also says that a forwarded URL "may not reference localhost at all" [V 14].

Facts about this laptop that a Linux host will not share [V 37]: `/tmp` is a symlink to `private/tmp`. `TMPDIR` is `/var/folders/XX/YYYY/T/`. The login shell is `zsh`. `sed --version` fails because `sed` is the BSD version. The volume is APFS. Home is under `/Users`.

| # | Rule | Enforce with |
|---|---|---|
| 1 | The client never builds a host path by string concatenation | `HostPath` is an opaque Swift type with no public `init(String)`. `WorkspacePath` is a validated relative path (no leading `/`, no `..`). SwiftLint custom rules ban `NSHomeDirectory`, `FileManager.default`, `URL(fileURLWithPath:)` and the literals `"/Users"`, `"/home"`, `"~/"` in the client target |
| 2 | No protocol field carries an absolute host path | A schema test fails if a field is named `path`, `dir` or `cwd` with type string. A traffic test records a full session and greps the JSON frames for the host user name, `/Users/`, `/home/`, `/opt/<ide>/` and `/private/`. The count must be 0 outside content fields (terminal bytes, agent text) |
| 3 | The user name and the home directory never appear in protocol fields | Same traffic test. The Linux test host runs as user `tester-ünï` with home `/srv/home dir/t` (a space and non-ASCII characters) |
| 4 | Paths inside content are not parsed by the client | To make a path in agent text clickable, the client calls `fs.resolve { ws, text }`. A client unit test feeds `/home/x/w/a.swift:12` and expects no local parse |
| 5 | Path identity belongs to the host | The client never changes the case of a path and never compares paths without case. Test fixture: a repo with `README.md` and `readme.md` on the Linux host. The file tree must show both |
| 6 | Unicode normalization is not assumed | Fixture: a file name in NFC and one in NFD. A round trip through `fs.list`, `fs.read` and `fs.write` must keep the exact bytes of the name |
| 7 | File content is bytes | `fs.write` sends bytes and a `baseRevision` token that only hostd understands. No newline conversion. Fixture: a CRLF file must stay byte-identical after a save with no edit |
| 8 | No shell assumption | `proc.start` takes `argv[]`, not a command string. When the user wants a shell, the client sends `shell: "default"`. The Linux test host uses `bash`, and one test image has only `sh` |
| 9 | Environment comes from the host | hostd captures the login environment once (`$SHELL -ilc 'env -0'`) and caches it. The client sends only explicit additions. Test: `PATH` in a host terminal contains no laptop path |
| 10 | Signals are names | `proc.signal { name }`. Process IDs are hostd IDs, never PIDs. Test: `interrupt` stops `sleep 100` on both systems |
| 11 | Time comes from the host | Each event has host UTC milliseconds and a sequence number. The client orders by sequence number only. Test: the Linux host runs with `TZ=Pacific/Auckland` and a clock 7 minutes in the future. The UI must still show correct relative times from `serverTimeMs` |
| 12 | File events are hints | The contract is: "these paths changed, maybe more than once, maybe late. `rescan: true` means read the directory again." No rename pairs, no order promise. Test: 20,000 file writes on Linux must end with a correct tree, also after an inotify queue overflow |
| 13 | No service manager in the protocol | launchd and systemd exist only in the Connector. A grep test fails if `launchctl`, `plist` or `systemctl` appear in the client target or in the protocol schema |
| 14 | No credential store in the protocol | Only `auth.status` and `auth.beginLogin`. A code review rule and a grep test ban `.credentials.json`, `auth.json`, `security find-generic-password` and `hosts.yml` in all our code |
| 15 | No `localhost` assumption for ports | The client opens a dev server only through `net.forward`. Test: a server on port 3000 of the Linux host opens in the client while port 3000 on the laptop is in use |
| 16 | Local is not special | The integration suite runs each test three times: against Local, the home Mac and the Linux VM. A lint rule allows `host.isLocal` only in files under `Colocation/` (Reveal in Finder, Open in Cursor) |
| 17 | macOS-only features are capabilities | Code checks `features.contains("xcode")`, never `os == "macos"`. Test: a fake host reports `os: linux` plus `xcode`. The Xcode UI must appear |
| 18 | Tool behavior differences stay in hostd | hostd uses only `git` plumbing and its own code for file work. No `sed -i`, `stat -f`, `readlink -f`, `date -v`, `pbcopy`, `open` in shared code paths. A grep test over the hostd sources enforces the list |
| 19 | The terminal type is set by the host | hostd sets `TERM=xterm-256color` and a locale that exists on the host. The client sends only `cols` and `rows` |
| 20 | Capabilities are data, not code | The client has one `FakeHost` that returns random valid capability sets (property test). The UI must not crash and must grey out what is missing |

Two rules have the most value for the least work: rule 2 (the traffic grep) and rule 16 (the three-host test matrix). Add both before the protocol grows.

### 2.4 Question 4. Workspace portability between hosts

#### What exists today in the tools

- Claude Code stores a transcript at `~/.claude/projects/<project>/<session-id>.jsonl`. `<project>` is the working directory "with non-alphanumeric characters replaced by `-`". Above 200 characters the name is cut and a hash is added [V 31]. Example from this laptop: a directory `.../Documents - Local` becomes `...-Documents---Local` [V 37].
- `CLAUDE_CONFIG_DIR` moves all of this. `CLAUDE_CODE_PROJECT_DIR_NAME` (Claude Code 2.1.234 or later) lets the caller choose `<project>`. The documentation says this "suits a host that embeds Claude Code and gives each session its own config directory". It works only together with `CLAUDE_CONFIG_DIR`, and the value must be 1 to 64 letters, digits, hyphens or underscores [V 31].
- `claude --resume <session-id>` works from any directory. It searches the current project first, then all other projects. `claude --resume <transcript-path>` accepts an absolute path to a `.jsonl` file [V 31].
- "The entry format is internal to Claude Code and changes between versions" [V 31]. In 2.1.306 the lines carry `cwd`, `gitBranch`, `sessionId`, `version`, `accountUuid`, `organizationUuid`, and there is a `session-owner` entry type [V 37].
- Codex stores `$CODEX_HOME/sessions/YYYY/MM/DD/rollout-<timestamp>-<uuid>.jsonl`. The first line holds `cwd`, `runtime_workspace_roots`, `cli_version`, `creator_account_id` [V 37]. `codex resume <uuid>` takes a session ID. `--all` "disables cwd filtering" [V 37].
- Claude Code already moves repositories for its cloud sessions. `claude --cloud` makes a git bundle with "all branches, plus uncommitted changes to tracked files". It leaves out `.env` files, key files and untracked files. The limit is 100 MB, then it falls back to one branch, then to one squashed snapshot [V 32]. `--teleport` needs a clean git state, the same repository, a pushed branch and the same account [V 32].

#### Design

**Step 0, at workspace creation (v1).** Three choices make later moves cheap:

1. Root path `/opt/<ide>/w/<workspaceID>` on every host. On macOS `/opt` exists and a user-owned directory below it works (`/opt/homebrew` is the proof on this laptop [V 37]). Setup is one command: `sudo mkdir -p /opt/<ide> && sudo chown $USER /opt/<ide>`.
2. Start Claude Code with `CLAUDE_CONFIG_DIR=<account dir>` and `CLAUDE_CODE_PROJECT_DIR_NAME=<workspaceID>`. Session files then live at `<account dir>/projects/<workspaceID>/<session-id>.jsonl`, with no path in the folder name.
3. Give each terminal `HISTFILE=/opt/<ide>/state/<workspaceID>/history`, so shell history is workspace data.

**Step 1, quiesce.** hostd refuses the export while an agent turn runs. It stops agents between turns and lists the running terminal processes. The user confirms that they will end.

**Step 2, export on the source host.** `workspace.export` writes one stream with these parts:

| Part | Content | How |
|---|---|---|
| `manifest.json` | `workspaceID`, `repoID`, origin URL, branch, base branch, `HEAD`, source `os`, `arch`, `fs.caseSensitive`, tool versions, session list, checksums | hostd |
| `commits.bundle` | Commits that the origin does not have | `git bundle create - <branch> --not --remotes=origin` |
| `wip.bundle` | Uncommitted state as two commits: the index tree, and the worktree tree with untracked files that are not ignored | Temp index: `GIT_INDEX_FILE=$tmp git read-tree HEAD`, `git add -A`, `git write-tree`, `git commit-tree`, then `git update-ref refs/<ide>/wip/<workspaceID>/worktree`. The real index and worktree do not change [U: standard git plumbing, not run today] |
| `copyfiles.tar` | Ignored files that the repo config lists, for example `.env*` | Globs from the committed project settings. The UI shows the list and asks once |
| `sessions/claude/*.jsonl` | Transcripts of this workspace, plus the `memory/` folder | Copied as bytes. Never edited |
| `sessions/codex/rollout-*.jsonl` | Rollouts whose first line has this workspace root as `cwd` | Copied as bytes |
| `terminals/*.log` | Scrollback of each terminal tab, raw bytes | From hostd's ring buffers |
| `history` | The workspace `HISTFILE` | File copy |

I did not run the git commands of this section today [U]. Prototype 4 in section 5 tests them.

**Step 3, transfer.** The stream goes host to host when the two hosts reach each other. If not, the client relays it. The client reaches both hosts by definition, so the relay always works. The client keeps no copy.

**Step 4, import on the target host.**

1. Preflight: required capabilities present, agent CLI versions not older than on the source, enough disk, no case collision (`git ls-files | sort -f | uniq -di` must be empty when the target is not case sensitive).
2. `git fetch origin`, then `git fetch commits.bundle`, then `git worktree add /opt/<ide>/w/<workspaceID> <branch>`.
3. Restore WIP: `git fetch wip.bundle`, `git restore --source=<worktree commit> --worktree -- .`, then `git restore --source=<index commit> --staged -- .`.
4. Unpack `copyfiles.tar`. Put session files under the target account directory. Create read-only "previous host" scrollback tabs.
5. Run the repo setup script. Dependencies and build output are rebuilt, never copied.
6. Verify: the tree hash of a new WIP snapshot on the target must equal the source hash.

**Step 5, finish.** The source workspace becomes `archived (moved to <host>)`. hostd does not delete it. The user deletes it later.

**Resume.** On the target: `claude --resume <session-id>` and `codex resume <uuid>`, each with the same environment variables as on the source.

#### The hard parts

1. **Session format is private.** A new CLI release can break a cross-host resume. Keep the files byte-identical, keep the path identical, and run a canary test for each CLI release.
2. **Account identity in transcripts.** Lines carry `accountUuid` and `organizationUuid` [V 37]. The owner saw one successful resume across accounts. The behavior is not documented [U].
3. **Logins do not move.** The target needs its own login for each account (question 5).
4. **Running processes do not move.** No process migration exists on macOS. Terminals restart. Dev servers restart.
5. **State outside the worktree.** Docker volumes, local databases, simulators, Xcode DerivedData, global caches. The manifest cannot list them all. The setup script must rebuild them.
6. **Operating system change.** macOS to Linux is safe for file names. Linux to macOS can collide on case. An iOS workspace cannot move to Linux at all. Capabilities must block it.
7. **Git edge cases.** Submodules, Git LFS objects that were never pushed, sparse checkouts, hooks, local config (`user.email`, signing keys). Start with: block the move and say why.
8. **Secrets in transit.** `.env` files cross the wire. Use the authenticated daemon channel only. Never write them on the client disk.
9. **Hosts without `sudo`.** The fixed root is not possible there. Fall back to `$HOME/.<ide>/w/<workspaceID>`. Resume still works because of `CLAUDE_CODE_PROJECT_DIR_NAME`, but old absolute paths in the transcript are stale. Add one line of context for the agent: "The workspace moved from X to Y."

### 2.5 Question 5. Credentials on new hosts

| Tool | Login on a headless host | Where it stores credentials | Status check | Evidence |
|---|---|---|---|---|
| Claude Code | `claude auth login` (flags `--claudeai`, `--console`, `--sso`, `--email`). It prints a URL. The user opens it on any device and pastes the code at "Paste code here if prompted" | macOS: Keychain. If the Keychain rejects the write, "such as when it's locked in an SSH session", it uses `~/.claude/.credentials.json` with mode `0600`. Linux: `~/.claude/.credentials.json`. `CLAUDE_CONFIG_DIR` moves the file and "keys the macOS Keychain entry to that directory too" | `claude auth status --json` | [V 29, 37] |
| Claude Code, long-lived | `claude setup-token` prints a one-year OAuth token and does not save it. Use it as `CLAUDE_CODE_OAUTH_TOKEN`. It can only make model requests, so no Remote Control. `--bare` does not read it | The user decides | | [V 29] |
| Codex | `codex login --device-auth` (beta, must be enabled in ChatGPT security settings). Fallbacks from the docs: `ssh -L 1455:localhost:1455 user@remote` then `codex login`, or copy `~/.codex/auth.json` | `~/.codex/auth.json` (plain text) or the OS store. `cli_auth_credentials_store` is `file`, `keyring`, `auto` or `ephemeral`. `CODEX_HOME` moves it | `codex login status` | [V 35, 37] |
| GitHub CLI | `gh auth login` shows a one-time device code. `--with-token` reads a token from stdin | System credential store, or a plain text file when no store exists | `gh auth status` | [V 38] |
| AWS CLI | `aws login --remote` (CLI 2.32.0 or later): URL on another device, paste the code | `~/.aws/` [U] | `aws sts get-caller-identity` [U] | [V2 39] |
| Azure CLI | `az login --use-device-code` | `~/.azure/` [U] | `az account show` [U] | [U] |
| Google Cloud CLI | `gcloud auth login --no-browser` | `~/.config/gcloud/` [U] | `gcloud auth list` [U] | [U] |

**The compliance rules, from the Claude Code legal page** [V 30]:

- "The Claude Code binary must not be modified." A product may not "remove, disable, or restrict any authentication method built into it".
- "Each end user must authenticate with their own Anthropic API key, Claude subscription plan credentials, or 3P inference provider credential."
- The page says that "developers may not collect, store, or intermediate Claude.ai credentials or session tokens". Sign-in "must complete through Anthropic's own flow".
- The page also says this does not "prevent an end user from signing in to the unmodified Claude Code binary with their own Claude subscription, including where a platform hosts Claude Code".
- Running Claude Code in "hosted sandboxes or other agent infrastructure" as a product "requires agreeing to our Commercial Terms of Service". This matters for v3.

**How the IDE guides a login without touching a token:**

1. The host row shows a badge for each `(tool, account)` pair from `auth.status`: logged in, logged out, expired.
2. The user clicks "Log in". The client calls `auth.beginLogin`. hostd starts the vendor command in a PTY with the correct `CLAUDE_CONFIG_DIR` or `CODEX_HOME`.
3. The client shows that terminal. It finds the first `https://` URL in the output and offers "Open in browser" on the laptop. The user pastes the code into the terminal.
4. hostd runs the status command again and updates the badge.

The client only opens a URL that the vendor tool printed. No token passes through our code.

**Three traps:**

- **Keychain on a remote Mac.** A hostd that starts from an SSH shell gets a locked Keychain. Claude Code then writes `.credentials.json`, and a `claude` in the desktop session reads a different login [V 29]. Start hostd as a LaunchAgent in the user's desktop session (`launchctl bootstrap gui/<uid>`), and run all logins through hostd.
- **`setup-token` is a gray area.** If the IDE stored or sent that token, it would "store" a credential. Do not build it. If the owner wants it on a VM, he sets `CLAUDE_CODE_OAUTH_TOKEN` himself in that host's shell profile.
- **Accounts multiply.** With 3 Claude accounts and 3 hosts there are 9 logins. The capability report must show them all, and "new host" onboarding must list what is missing.

### 2.6 Question 6. Provider survey

Target size: 8 vCPU and 16 GB, always on. Read the tags. Prices moved a lot in 2026.

#### Linux VMs

| Provider and plan | Size | Price | Regions | Notes | Evidence |
|---|---|---|---|---|---|
| Hetzner CX43 (shared) | 8 vCPU, 16 GB, 160 GB | EUR 16.49 per month, EUR 0.0264 per hour, excl. VAT | Nuremberg, Helsinki | The page shows "currently unavailable" for every plan today. Billed until deleted, also when powered off | [V 40] |
| Hetzner CAX31 (Arm) | 8 vCPU, 16 GB, 160 GB | EUR 21.49 per month | EU | Same notice | [V 40] |
| Hetzner CPX42 / CPX41 | 8 vCPU, 16 GB | EUR 69.99 (EU) / EUR 120.99 (US) per month | EU, US, Singapore | Same notice | [V 40] |
| Hetzner CCX33 (dedicated) | 8 vCPU, 32 GB, 240 GB | EUR 138.99 per month (EU) | EU, US, Singapore | Same notice | [V 40] |
| OVHcloud VPS-4 | 8 vCores, 24 GB, 200 GB | From USD 23.37 per month | Many | Daily backup included. Snapshots from USD 0.40 per month | [V 43] |
| Contabo Cloud VPS 8 | 8 vCPU, 24 GB, 300 GB SSD | EUR 11.20 per month on a 24-month term. About EUR 14 monthly [V2] | Several | Monthly billing only. The cheapest option. Shared CPU | [V 42] |
| netcup VPS 2000 G12.5 | 8 vCores, 16 GB, 256 GB | EUR 30.96 per month incl. 19% VAT, 12-month term | Vienna, Nuremberg, Amsterdam, Manassas, Singapore | Snapshots on all plans | [V 44] |
| Scaleway POP2-HC-8C-16G | 8 vCPU, 16 GB | EUR 0.2128 per hour, about EUR 155 per month | Paris, Amsterdam, Warsaw [U] | A price change on 1 June 2026 is reported. Check the page | [V2 45] |
| Azure F8s_v2 | 8 vCPU, 16 GB | USD 0.338 per hour, about USD 247 per month | Many | The owner has credits. Spot USD 0.076 per hour | [V2 46] |
| Azure B8als_v2 | 8 vCPU, 16 GB | USD 0.266 per hour, about USD 194 per month | Many | Burstable series [U] | [V2 46] |
| AWS c7g.2xlarge (Arm) | 8 vCPU, 16 GB | USD 0.29 per hour, about USD 212 per month. 1-year reserved USD 0.191 per hour | Many | | [V2 46] |
| GCP c4a-highcpu-8 (Arm) | 8 vCPU, 16 GB | USD 0.303 per hour, about USD 221 per month (us-central1) | Many | Spot USD 0.1572 per hour | [V2 48] |
| GitHub Codespaces 8-core | 8 cores | USD 0.72 per hour, about USD 526 per month. Storage USD 0.07 per GB-month | 4 regions | Not a general host. We cannot run a long-lived daemon with our own protocol in a clean way [U] | [V 10] |

All plain VMs share these properties [U]: start in 10 to 60 seconds, a disk that persists, snapshots through an API, a fork only as "new machine from snapshot" in minutes, and full SSH. They are the easiest fit for hostd: `SSHConnector` works on all of them.

#### Agent sandboxes

| Provider | 8 vCPU / 16 GB price | Persistence and limits | Snapshot or fork | Fit as a host for hostd | Evidence |
|---|---|---|---|---|---|
| boat.dev `large` | USD 0.072 per hour, about USD 53 per month. Plan from USD 20 per month, which includes USD 20 of VM time | Ubuntu VM, 111 GB disk, SSH and SCP, Docker inside. Disk saved each minute. Memory not saved. Auto-stop default 1 hour, up to 30 days or off on paid plans. Regions: Germany, Finland, France only. IP changes at each resume. Some sandboxes are IPv6 only | Snapshots USD 0.056 per day each. `boat fork` clones from a snapshot | Good and cheap. Risks: a young vendor, and "If a machine fails, you lose what was written after the last good snapshot" | [V 27] |
| Fly Sprites | USD 0.0385 per CPU-hour and USD 0.021875 per GB-hour. 8 and 16 give USD 0.658 per hour, about USD 480 per month if never idle. Idle time costs no compute | 100 GB volume, billed on use: USD 0.50 per GB-month hot, USD 0.02 cold. Sleeps when idle. An open TCP connection resets the idle timer | Checkpoint in "about a second", copy on write. Restore rewinds files, not processes | Good for burst work. An always-connected client keeps it awake and billed. See risk R2 | [V 23] |
| E2B | USD 0.0504 per vCPU-hour, USD 0.0162 per GiB-hour. Maximum 8 vCPU and 8 GiB, so no 16 GB size | Pro plan USD 150 per month. 24 hours maximum continuous run on Pro. Pause saves memory and disk. Resume takes about 1 second. Paused sandboxes stay with no expiry | Pause and resume. A snapshot state exists | Poor as an always-on host. Good for short tasks | [V 20] |
| Modal Sandboxes | USD 0.00003942 per physical core-second (1 core = 2 vCPU) and USD 0.00000667 per GiB-second. About USD 0.95 per hour, USD 695 per month | Lifetime 24 hours maximum. gVisor or VM runtime | Filesystem snapshots | Poor for always on | [V 21] |
| Daytona | USD 0.0504 per vCPU-hour, USD 0.0162 per GiB-hour. USD 0.662 per hour if the limits are raised | Organization maximum is 4 vCPU, 8 GB, 10 GB disk by default. Container by default. VM class exists. USD 200 free compute | VM class: fork, pause, resume, snapshot | Too small by default. Closed source since June 2026 | [V 11] |
| Runloop | USD 0.108 per CPU-hour, USD 0.0252 per GB-hour. USD 1.27 per hour, about USD 925 per month | Suspend and resume need the Pro plan at USD 250 per month | Snapshots, blueprints | Expensive for always on | [V 26] |
| Vercel Sandbox | Memory USD 0.0212 per GB-hour (16 GB is about USD 248 per month). Active CPU USD 0.128 per hour, billed only when the CPU works | Pro maximum is 8 vCPU and 16 GB. 24 hours maximum for one session. 64 GB disk. 19 regions | Snapshots USD 0.08 per GB-month. Persistent sandboxes | A session limit of 24 hours forces a restart each day | [V 28] |
| Cloudflare Containers | Not possible. The largest instance `standard-4` has 4 vCPU, 12 GiB, 20 GB disk | Controlled through a Worker and a Durable Object | Snapshots restore a set of files | No fit | [V 24] |
| Morph | USD 0.05 per MCU. One MCU is 1 vCPU-hour with 4 GB. About USD 0.40 per hour or more for 8 vCPU [U] | Pause, resume, "wake-on" | Snapshot and branch are the core feature | Possible. Pricing unit needs a test | [V 25] |
| Fly Machines `performance-8x` | About USD 250 to 265 per month [U, derived from `performance-2x` 4 GB at USD 66] | Stop keeps the root file system at USD 0.15 per GB-month. `suspend` saves memory, but the API page says a resume can fail and fall back to a cold boot | Volume snapshots USD 0.08 per GB-month | Good technical fit. Price is similar to a hyperscaler | [V 22] |

Start times: the pages that I read today give numbers only for E2B (resume about 1 second, pause about 4 seconds per GiB) and Sprites (checkpoint about 1 second) [V 20, 23]. Other "milliseconds" claims are marketing until measured [U].

#### Rented Macs

| Provider | Machine | Price | Minimum | Notes | Evidence |
|---|---|---|---|---|---|
| Scaleway M4-S | Mac mini M4, 16 GB, 256 GB | EUR 0.22 per hour, about EUR 149 per month | 24 hours | Hourly billing and an API [U]. Paris. Direct page fetch returned 403 today | [V2 45] |
| Scaleway M4-M | Mac mini M4, 32 GB, 1 TB | EUR 0.29 per hour, about EUR 199 per month | 24 hours | An M4 Pro 64 GB model is listed at EUR 0.49 per hour | [V2 45] |
| MacStadium M4.S | Mac mini M4 10-core, 16 GB, 256 GB | USD 149 per month | Monthly | M4.M (24 GB, 512 GB) USD 249. M4.L (M4 Pro 12-core, 48 GB, 1 TB) USD 349. Prices rose 17 to 25% between March and June 2026 [V2] | [V 49] |
| AWS EC2 `mac-m4.metal` | M4, 10 cores, 24 GiB | USD 1.23 per hour, about USD 898 per month. `mac-m4pro.metal` USD 1.97 per hour | 24 hours for the Dedicated Host | The AWS page confirms the 24-hour minimum | [V 47] [V2 46] |
| MacinCloud | Dedicated M4 | About USD 125 per month | Monthly | Number from a competitor page | [V2 50] |
| Hetzner | Mac mini M1 in the past | No current M4 offer found | | Status unclear | [U] |
| GitHub Actions macOS runner | 3 or 4 cores | USD 0.062 per minute, which is USD 3.72 per hour | Per minute | A build worker, not a host | [V 51] |

Azure and GCP do not rent Macs [U]. The Azure credits therefore do not help for an Xcode host.

#### Local virtualization on Apple silicon

| Tool | Version, license | Guests | Fit | Evidence |
|---|---|---|---|---|
| Apple `container` | 1.7.1 (6 Nov 2026), Apache-2.0 | Linux containers, each in its own light VM. Needs macOS 26 on Apple silicon | Best free Linux test host. Both Macs run macOS 26 | [V 52] |
| Lima | 2.3.0 (6 Nov 2026), Apache-2.0 | Linux VMs | Already installed on the laptop. Use it for the first prototype | [V 37, 54] |
| Tart | 2.41.1 (15 Oct 2026). The repository is now `openai/tart`. `LICENSE` says FSL-1.1-ALv2, "Copyright 2022-2026 OpenAI" | macOS and Linux VMs, images in OCI registries | Good for macOS guests. The page `tart.run/licensing` still lists the old Fair Source tiers, so the license text is in conflict. Free for one person in both readings | [V 53] |
| Lume | Part of `trycua/cua`, MIT | macOS and Linux VMs | Alternative to Tart with a permissive license | [V 54] |
| UTM | 5.0.8 (17 Oct 2026), Apache-2.0 | macOS, Linux, others | GUI tool. Less useful for automation | [V 54] |

Limits for macOS guests:

- At most 2 macOS VMs run at the same time on one Mac. The kernel enforces it. The license text is section 2B(iii) [V2 56].
- Apple Account and iCloud sign-in work only in a VM that was created on macOS 15 or later from a macOS 15 or later image. The VM identity comes from the Secure Enclave of the host. After a move to another Mac, the user must sign in again [V 55].
- Leasing a Mac to another person has a 24-hour minimum period in the license [V2 56]. This is why AWS and Scaleway have that minimum.
- Xcode builds and the Simulator work inside macOS VMs in common CI use [U]. Physical iPhone access from a guest and nested virtualization on an M1 are not available [U].

A macOS VM for each workspace on the M1 Max is therefore limited to 2 workspaces. It is not a general isolation model.

### 2.7 Question 7. Multi-host UX and data model

#### Identifiers

| ID | Made by | Stable across | Notes |
|---|---|---|---|
| `HostID` (`h_` + ULID) | hostd at first start, saved in its state directory | IP change, rename, daemon upgrade | Not the hostname and not the Tailscale name. A reinstall with a wiped state directory is a new host |
| `bootID` | hostd at each start | One daemon run | Tells the client that terminals from the old run are gone |
| `RepoID` (`r_` + hash) | Derived from the normalized origin URL (lower-case host, no `.git`, SSH and HTTPS forms give the same value). With no origin: the root commit SHA plus a name | Hosts, clones | The same repository on two hosts has the same `RepoID` |
| `WorkspaceID` (`w_` + ULID) | The client at creation | Hosts, renames, branch changes | Never derived from a path or a branch |
| `TerminalID`, `ChatID` | The client | Reconnects | `ChatID` maps to the tool session ID, the account label and the `HostID` |
| Event position | `(HostID, seq)` | One host | No global order exists across hosts |

#### Records

```
Project   = RepoID + display name + settings file committed in the repo (setup, run, copy-files, requires)
Checkout  = (HostID, RepoID): the main clone on one host. Its path is private to hostd.
Workspace = WorkspaceID + RepoID + HostID + branch + status + isolation + requires
Terminal  = TerminalID + target HostID + optional WorkspaceID
```

- **Project settings travel with the repository.** Each host gets them through git. Host-specific values (for example which Xcode) stay in hostd.
- **Each hostd is the source of truth for its own workspaces**, also for the status column (in progress, in review, done, backlog, canceled). The client merges the lists and caches the last known list of an offline host. No central server is needed before v3. This fits "No Redis, no Kafka".
- **One workspace belongs to one host at a time.** A move keeps the `WorkspaceID`.

#### UX rules

- The sidebar groups by status, as today. When more than one host is connected, each row shows a small host mark (color plus a Mac or Linux glyph). A filter limits the list to one host.
- A host has a state pill: connected, reconnecting, offline, asleep, stopped. For a provisioned host the pill has a Start action that calls `Provisioner.start`.
- The "new workspace" sheet has a Host picker. Hosts that lack a required capability are grey with the reason, for example "No Xcode".
- The terminal "+" menu lists targets: the workspace host first, then Local, then other hosts. The tab shows the target name at all times.
- Workspaces of an offline host stay visible and grey. The chat history comes from the client cache and is read-only.

#### "Local" as a host of equal rank

- The app bundle contains hostd for macOS. The app registers it as a LaunchAgent and connects through a Unix socket: `ws+unix://~/Library/Application Support/<ide>/hostd.sock`.
- Local has a `HostID`, capabilities and a workspace list like each other host.
- Local has one extra feature flag, `client-colocated`. Only that flag enables "Reveal in Finder" and "Open in Cursor" with a direct path. For other hosts, "Open in Cursor" uses an SSH remote target that hostd returns as an opaque value.
- Local stops when the laptop sleeps. The UI must say so on Local terminals. This is the expected behavior, not an error.

### 2.8 Question 8. Isolation for each workspace

| Level | Mechanism | macOS host | Linux host | Cost |
|---|---|---|---|---|
| 0 | Worktrees in one user account | v1 | v1 | None. Agents can read all files of the user |
| 1 | Tool sandbox | Claude Code `sandbox.enabled` uses Seatbelt. Codex `--sandbox` with `read-only`, `workspace-write` or `danger-full-access` [V 37] uses Seatbelt through `/usr/bin/sandbox-exec` [V2 59] | Claude Code uses bubblewrap and `socat`. Codex uses Landlock, seccomp and bubblewrap. Sources disagree on the default [V2 59] | Low. Off by default in Claude Code. Writes go only to the working directory. Network goes through a proxy with an allowlist. `docker` is not compatible and needs `excludedCommands` [V 34] |
| 1b | Wrap any process | `@anthropic-ai/sandbox-runtime` (`srt`) 0.0.82, Apache-2.0: `sandbox-exec` on macOS, `bubblewrap` on Linux, proxy for network. "Beta Research Preview" [V 34] | Same | hostd could wrap terminals and setup scripts |
| 2 | Container for each workspace | Linux containers only (Apple `container`). No Xcode inside | Docker or Podman | Medium. Image builds, volume mounts |
| 3 | VM for each workspace | macOS VM (Tart, Lume). Maximum 2 at one time | microVM | High on a Mac. Normal on a sandbox API |
| 4 | Machine for each workspace | One rented Mac for each workspace | One Sprite or one boat sandbox for each workspace, made with `fork` | Host and workspace become the same thing |

What the abstraction must allow:

1. **A policy on the workspace, not on the call.** `isolation: { level, network: open | allowlist([domain]) | none, extraWritePaths, secrets }`. The client sets it once. hostd decides how to enter it for each `proc.start`. The client never builds a `docker exec` or `sandbox-exec` command.
2. **Capabilities list the levels that a host supports.** The UI offers only those.
3. **Paths stay relative.** Inside a container the root can be `/workspace`. Outside it is `/opt/<ide>/w/<id>`. The protocol does not change. This is the second reason for rule 1 in section 2.3.
4. **Ports belong to a workspace.** `net.forward { ws, port }`. hostd gives each workspace a port base in an environment variable, so two worktrees that both want port 3000 do not collide.
5. **Host to workspace can be 1 to N or 1 to 1.** The data model already allows both. For level 4, "create workspace" calls `Provisioner.fork` on a prepared snapshot and then the Connector.

Do not build levels 2 to 4 before v2. In v1, expose the tool sandbox setting of Claude Code and Codex as a per-workspace switch. It costs almost nothing.

### 2.9 Question 9. Mac-specific future

**Routing.**

- A project declares needs in its committed settings: `requires = ["xcode>=26", "ios-simulator"]`. The client proposes a default when the repository contains `*.xcodeproj`, `*.xcworkspace` or a `Package.swift` with Apple platforms.
- A host matches when `capabilities.features` and `tools` satisfy all hard requirements. Soft preferences then rank the matches: a checkout of the repository exists, the agent account is logged in, the load is low.
- The owner's main project is an iPhone app. For him, the swap from the M1 to a Linux VM is free only for non-Apple work. Capability routing is needed for his own use, not only for other users.
- A split model (agent on Linux, `xcodebuild` on a remote Mac worker) is possible later. It needs file sync and is complex. Do not design for it now beyond the capability names.

**Cheapest credible "Mac in the cloud" for other users.**

| Path | Cost | Verdict |
|---|---|---|
| Bring your own Mac: any Apple silicon Mac at home plus Tailscale | Hardware only. A Mac mini M4 costs about USD 599 new [U]. That equals about 4 months of rent | Best first answer. Make "turn this Mac into a host" one command |
| Scaleway M4-S by the hour | EUR 0.22 per hour, 24-hour minimum, so about EUR 5.28 for one day and about EUR 149 for a month [V2 45] | The only option that fits a Provisioner: API, hourly billing |
| MacStadium M4.S | USD 149 per month [V 49] | Simple monthly rent. No hourly use |
| AWS `mac-m4.metal` | USD 29.52 for the 24-hour minimum, about USD 898 per month [V2 46] | Only with AWS credits |
| Shared Mac with macOS VMs | 2 VMs for each Mac at most [V2 56] | A hosted Mac service has a floor of about half a Mac mini for each user |

### 2.10 Question 10. Staged path

| Stage | Built | Stays a stub |
|---|---|---|
| **v1** One manual Mac host plus Local | hostd for macOS arm64 with the full protocol. `hello` with `hostID`, `bootID`, protocol range. Capabilities with real macOS probes. Client model with a `HostRecord` list (Local, Home Mac) and a `HostID` in each call. Pairing with a token and a pinned key. `scripts/deploy-host.sh` over SSH. Fixed root `/opt/<ide>/w`. `CLAUDE_CODE_PROJECT_DIR_NAME`. `auth.status` and `auth.beginLogin`. Leak lint and the three-host test matrix with a Linux VM. Tool sandbox switch | `Provisioner` protocol with `ManualProvisioner`. `Connector` protocol. `workspace.export` and `import` exist in the schema and return `unsupported`. Linux hostd runs only in tests |
| **v1.5** Any SSH host by address | `SSHConnector`: probe, upload, service registration (launchd, `systemd --user`), `.sshForward` route. Released Linux builds of hostd for x86_64 and arm64 inside the app bundle with SHA-256 checks. "Add host" flow: type `user@address`. Login guide for each host. Workspace move (export, transfer, import, verify). Capability routing with hard requirements. Host health (disk, load) in the UI. Protocol version skew of one release | Provisioners. Relay route. Isolation above level 1 |
| **v2** Provisioners | One VM provisioner (`AzureVMProvisioner`: create, start, stop, destroy, status, snapshot, with cloud-init for the SSH key). One sandbox provisioner (`BoatProvisioner` or `SpritesProvisioner`, with `BootstrapAccess.exec` or SSH). Idle stop and wake on connect. Detach of an idle client so a sleeping host can sleep. Relay route for hosts with no inbound port. Container isolation on Linux. Cost display from provider data | Hosted control plane. Multi-user. Mac provisioner (Scaleway) is optional |
| **v3** Hosted product | Control plane: accounts, billing, host registry, relay. Prebuilt images with hostd. One host or sandbox for each user. Mac hosts through a rental API. Commercial Terms with Anthropic for preinstalled Claude Code, with each user's own login [V 30]. Organization policies and audit | |

---

## 3. Options compared

### 3.1 Where to put the seam

| Option | v1 cost | Swap cost later | Mac with Xcode | Laptop closed, exact catch-up | Vendor risk | Verdict |
|---|---|---|---|---|---|---|
| A. SSH is the protocol (no daemon, `ssh` plus `tmux`) | Lowest | High. Each feature is shell text | Yes | No. No event log, no sequence numbers | None | Reject. It breaks a must-have |
| **B. Own daemon behind an `Endpoint`, four named layers** | Medium. About 2 extra days for IDs, capabilities, lint and the Linux test host | Near zero for a new SSH host. One adapter for each new provider | Yes | Yes | None | **Choose** |
| C. Use the DevPod provider format and CLI for provisioning | Medium | Low for the 10 or more clouds that have providers | Weak. DevPod is built around dev containers | Not its job | High. Upstream stopped in 2025. The fork has 213 stars [V 4] | Reject as a dependency. Copy the seven verbs |
| D. Run Coder as the control plane | High. `coderd`, Postgres, Terraform. AGPL-3.0 | Low | Yes, through an agent on macOS | Coder gives SSH, not our event protocol | Medium | Reject. Too heavy for one user |
| E. Build on vendor runners (Claude self-hosted environments, Codex `exec-server`) | Medium | Low inside each vendor | Runner platform support not confirmed [U] | Claude: yes, through Anthropic's servers. Codex: processes die when the socket closes [V 36] | High. Claude runners need Team or Enterprise and are a beta [V 33]. Two different systems | Reject as the base. Watch both. They may become an optional backend |
| F. Sandbox API first (each workspace is a sandbox) | Medium | Locked to one API style | No | Depends on the provider. Most stop or sleep | High. Five providers changed course in 2026 | Reject for v1. It is a v2 provider type |

### 3.2 Where a workspace lives on disk

| Option | Move cost | Setup cost | Problems |
|---|---|---|---|
| `~/<ide>/workspaces/<repo>/<name>` (the Conductor style) | High. The user name and repo name are in each path, in session folder names and in transcripts | None | Path rewrite needed at each move |
| **`/opt/<ide>/w/<workspaceID>` on every host** | Low. Same bytes, same path | One `sudo` command for each host | Hosts without `sudo` need the fallback |
| Container path `/workspace` everywhere | Low | High. Needs containers on macOS too, and Xcode cannot run in them | Not possible for Apple work |

### 3.3 How to transfer git state

| Option | Works with commits that are not pushed | Leaves marks on the remote | Needs host to host network | Verdict |
|---|---|---|---|---|
| **`git bundle` through the daemon stream** | Yes | No | No. The client can relay | Default |
| Push to `refs/<ide>/wip/<workspaceID>` on origin | Yes | Yes. Hidden refs on GitHub [U whether GitHub accepts the namespace] | No | Fallback |
| `rsync` of the whole worktree with `.git` | Yes | No | Yes | Reject. A worktree `.git` file points into the source host's main clone |

---

## 4. Risks and unknowns

- **R1. The daemon must build for Linux from the first week.** The laptop has Swift 6.4 and no Swift SDK for Linux installed [V 37]. If hostd is Swift, it needs the static Linux SDK and separate PTY and file-watch code for each system [U]. VS Code Server requires glibc 2.17 or later and does not run on Alpine [V 13]. A static binary avoids that class of problem. Decide the language with this in mind.
- **R2. Sandboxes that sleep fight an always-open WebSocket.** On Sprites an open TCP connection resets the idle timer [V 23], so a connected client means 24 hours of billing. A restore brings back files, not processes. The protocol needs a clean idle detach, and `provider.keepsProcessesAcrossSleep` must be false for such hosts. The UI must then say that terminals end when the host sleeps.
- **R3. Session files are a private format.** Any CLI release can break a cross-host or cross-account resume. Run a canary test for each new `claude` and `codex` release.
- **R4. An upgrade of hostd can end all terminals.** VS Code and Zed require an exact version match and replace the server [V 14, 17]. We promise that nothing stops. The PTY holder must be a small separate process with a frozen protocol, or `Connector.upgrade` cannot keep its promise. This needs a decision with the protocol research.
- **R5. A macOS host after a reboot.** A LaunchAgent starts only after a desktop login. With FileVault on, automatic login is off [U]. A LaunchDaemon starts at boot but has no login Keychain, and Claude Code then uses `.credentials.json` [V 29]. Choose one mode for the home Mac and test a power cut.
- **R6. The fixed root needs `sudo` once for each host.** Some hosts will not allow it. The fallback works but leaves stale paths in old transcripts.
- **R7. Provider churn and prices.** Hetzner raised prices three times in 2026 [V2 41] and shows no stock today [V 40]. MacStadium rose by up to 25% [V2 49]. Never hard-code a price or a plan name outside one adapter.
- **R8. Compliance for a hosted product.** v3 needs Anthropic's Commercial Terms. We may not pay for, resell or pass on Claude usage, and may not store tokens [V 30]. Ask Anthropic sales before v3 work starts. The status of `setup-token` inside an IDE is not stated.
- **R9. A Linux host cannot build the owner's iPhone app.** See section 2.9.
- **R10. Other software on the home Mac.** CI runners under another user share CPU, disk and the 2-VM limit. Capabilities should report free resources, not only totals.
- **R11. One network path.** If the tailnet path fails (for example a second VPN client on the laptop), the client has no route. The `.sshForward` route over a normal address is the fallback. Build it in v1.5.
- **Unknowns that I could not close today:** Sprites maximum CPU and RAM. boat.dev boot time and track record. The Scaleway Mac prices from the page itself (403). The default Codex sandbox on Linux. Whether `accountUuid` in a transcript blocks a resume under another account. Whether GitHub accepts pushes to a custom ref namespace. Flags of Apple `container` for port publishing.

---

## 5. What to prototype first

Order by risk removed for each hour of work.

1. **Session move with the real CLIs (half a day).** On the home Mac, in `/opt/<ide>/w/w_TEST`, run:
   `CLAUDE_CONFIG_DIR=/opt/<ide>/accounts/a CLAUDE_CODE_PROJECT_DIR_NAME=w_TEST claude -p "create notes.txt" --session-id <uuid>`.
   Copy `accounts/a/projects/w_TEST/<uuid>.jsonl` to a Lima VM at the same path. Log in there. Run `claude -p --resume <uuid> "what did we do?"`. Then repeat with a different root path, and with a second account. Do the same for Codex: copy the rollout file to `$CODEX_HOME/sessions/YYYY/MM/DD/` and run `codex resume <uuid>`. This test decides recommendation 5.
2. **Second host on day one (half a day).** Start a 150-line stub hostd (`hello`, `proc.start` with a PTY, `fs.list`) in a Lima VM as user `tester` with `bash`. Connect the client to Local and to the VM with the same code. Add the traffic grep from rule 2.
3. **Headless login through a daemon PTY (2 hours).** In the VM, run `claude auth login` and `codex login --device-auth` inside a hostd terminal. Confirm that the URL and the code paste are enough. Then compare `claude auth status --json` from a LaunchAgent and from an SSH shell on the home Mac (trap in section 2.5).
4. **Git WIP round trip (2 hours).** Script the temp-index snapshot, the two bundles and the restore between two clones. Compare `git status --porcelain=v2` and the tree hashes. Include one untracked file, one staged file, one deleted file and one `.env`.
5. **Reboot test of the home Mac (1 hour).** Cut power, wait, and record what comes back without a person: Tailscale, hostd, the Keychain state.
6. **Idle billing test on one sandbox (1 hour, v2 preparation).** Open a silent WebSocket to a Sprite and to a boat sandbox for 2 hours. Read the bill. This decides how much "detach when idle" work v2 needs.
7. **Static Linux build (1 hour).** Build the stub hostd for `linux-arm64` and `linux-x86_64` from the laptop in one command. Run it in `ubuntu:24.04` and in `alpine`.

---

## 6. Sources

All read on 10 Nov 2026 unless the tag in the text says [U].

1. DevPod provider quickstart: https://devpod.sh/docs/developing-providers/quickstart
2. DevPod agent configuration: https://devpod.sh/docs/developing-providers/agent
3. DevPod `ProviderConfig` source: https://github.com/loft-sh/devpod/blob/main/pkg/provider/provider.go
4. DevPod repositories (GitHub API, `gh api`): https://github.com/loft-sh/devpod (last release v0.6.15, 10 Mar 2025, last push 14 Nov 2025, MPL-2.0) and https://github.com/skevetter/devpod (v0.26.3, 2 Oct 2026)
5. Coder architecture: https://coder.com/docs/admin/infrastructure/architecture (repository https://github.com/coder/coder, v2.38.6, AGPL-3.0)
6. Coder networking: https://coder.com/docs/admin/networking
7. `coder_agent` resource schema: https://github.com/coder/terraform-provider-coder/blob/main/docs/resources/agent.md
8. Ona runners and changelog: https://ona.com/docs/ona/runners/overview and https://ona.com/changelog
9. OpenAI and Ona (secondary): https://siliconangle.com/2026/06/11/openai-acquires-ai-agent-orchestration-startup-ona/ and https://thenextweb.com/news/openai-acquires-ona-codex
10. GitHub Codespaces REST API and billing: https://docs.github.com/en/rest/codespaces/codespaces and https://docs.github.com/en/billing/concepts/product-billing/github-codespaces
11. Daytona: https://www.daytona.io/docs/en/sandboxes/ , https://www.daytona.io/pricing , https://daytona.io/dotfiles/updates/daytona-is-going-closed-source , https://github.com/daytonaio/daytona (archived, README notice)
12. VS Code proposed resolver API: https://github.com/microsoft/vscode/blob/main/src/vscode-dts/vscode.proposed.resolvers.d.ts
13. VS Code Remote SSH: https://code.visualstudio.com/docs/remote/ssh
14. VS Code remote extension guide: https://code.visualstudio.com/api/advanced-topics/remote-extensions
15. VS Code tunnels: https://code.visualstudio.com/docs/remote/tunnels
16. JetBrains remote development FAQ (through a search excerpt): https://www.jetbrains.com/help/go/2026.2/faq-about-remote-development.html
17. Zed remote development: https://zed.dev/docs/remote-development
18. Docker contexts: https://docs.docker.com/engine/manage-resources/contexts/
19. Kubernetes WebSocket streaming (body not readable today): https://kubernetes.io/blog/2024/08/20/websockets-transition/
20. E2B pricing and persistence: https://e2b.dev/pricing and https://docs.e2b.dev/sandbox/persistence
21. Modal pricing and Sandboxes guide: https://modal.com/pricing and https://modal.com/docs/guide/sandboxes
22. Fly Machines API and pricing: https://docs.fly.io/machines/api/machines-resource/ and https://docs.fly.io/about/pricing
23. Fly Sprites: https://fly.io/sprites and https://docs.fly.io/sprites
24. Cloudflare Sandbox and Containers pricing: https://developers.cloudflare.com/sandbox/ and https://developers.cloudflare.com/containers/pricing/
25. Morph Cloud: https://cloud.morph.so/docs/documentation/overview and https://cloud.morph.so/web/pricing
26. Runloop: https://www.runloop.ai/pricing and https://docs.runloop.ai/docs/devboxes/overview
27. boat: https://boat.dev
28. Vercel Sandbox pricing and limits (page updated 10 Sep 2026): https://vercel.com/docs/vercel-sandbox/pricing
29. Claude Code authentication: https://code.claude.com/docs/en/authentication
30. Claude Code legal and compliance: https://code.claude.com/docs/en/legal-and-compliance
31. Claude Code sessions: https://code.claude.com/docs/en/sessions
32. Claude Code cloud sessions: https://code.claude.com/docs/en/claude-code-on-the-web
33. Claude Code self-hosted environments: https://code.claude.com/docs/en/self-hosted-environments
34. Claude Code sandboxing and the sandbox runtime: https://code.claude.com/docs/en/sandboxing and https://github.com/anthropic-experimental/sandbox-runtime (v0.0.82, Apache-2.0)
35. Codex authentication: https://learn.chatgpt.com/docs/auth (redirect from https://developers.openai.com/codex/auth)
36. Codex `exec-server` README: https://github.com/openai/codex/blob/main/codex-rs/exec-server/README.md
37. Local checks on the laptop: `claude --version` (2.1.306), `codex --version` (0.153.4), `gh --version` (2.93.0), `--help` output of `claude`, `claude auth`, `claude setup-token`, `claude remote-control`, `codex`, `codex login`, `codex resume`, `codex exec-server`, `codex app-server`. Folder names under the Claude config directory and `~/.codex/sessions`. Field names (not content) of one transcript and one rollout. `ls -ld /tmp /opt /opt/homebrew`, `diskutil info /`, `swift --version`, `swift sdk list`
38. GitHub CLI login: https://cli.github.com/manual/gh_auth_login
39. AWS CLI `aws login` (through a search excerpt): https://docs.aws.amazon.com/cli/latest/reference/login/
40. Hetzner Cloud plans: https://www.hetzner.com/cloud/cost-optimized/ , https://www.hetzner.com/cloud/regular-performance/ , https://www.hetzner.com/cloud/general-purpose/
41. Hetzner price changes in 2026 (secondary): https://www.tomshardware.com/tech-industry/hetzner-to-raise-prices-by-up-to-37-percent-from-april-1 and https://webhosting.today/2026/05/29/hetzner-has-now-raised-prices-three-times-in-2026-this-one-is-different/
42. Contabo pricing: https://contabo.com/en/pricing/
43. OVHcloud VPS: https://www.ovhcloud.com/en/vps/
44. netcup VPS: https://www.netcup.com/en/server/vps
45. Scaleway (direct fetch returned 403, numbers from search excerpts of these pages): https://www.scaleway.com/en/pricing/apple-silicon/ and https://www.scaleway.com/en/pricing/virtual-instances/
46. Vantage instance pages: https://instances.vantage.sh/aws/ec2/c7g.2xlarge , https://instances.vantage.sh/aws/ec2/mac-m4.metal , https://instances.vantage.sh/azure/vm/f8s-v2 , https://instances.vantage.sh/azure/vm/b8als-v2
47. AWS Dedicated Hosts pricing (24-hour minimum for Mac): https://aws.amazon.com/ec2/dedicated-hosts/pricing/
48. GCP c4a-highcpu-8: https://gcloud-compute.com/c4a-highcpu-8.html
49. MacStadium pricing and price history: https://macstadium.com/pricing and https://pricingsaas.com/companies/macstadium
50. MacinCloud price (competitor page): https://www.greenmini.nl/compare/macincloud-alternative/
51. GitHub Actions runner pricing: https://docs.github.com/en/billing/reference/actions-runner-pricing
52. Apple `container`: https://github.com/apple/container (1.7.1, Apache-2.0)
53. Tart and Cirrus Labs: https://github.com/openai/tart (`LICENSE`), https://tart.run/licensing/ , https://cirruslabs.org/
54. Lume, UTM, Lima: https://github.com/trycua/cua , https://github.com/utmapp/UTM , https://github.com/lima-vm/lima
55. Apple, iCloud in macOS virtual machines: https://developer.apple.com/documentation/virtualization/using-icloud-with-macos-virtual-machines
56. macOS VM limit and lease terms (secondary): https://eclecticlight.co/2022/08/04/virtualisation-on-apple-silicon-macs-8-how-apple-limits-vms/ and https://9to5mac.com/2020/11/11/macos-big-sur-adds-leasing-terms-that-pull-hosting-services-like-macstadium-out-of-a-legal-gray-area/
57. Tailscale `tsnet`: https://tailscale.com/kb/1244/tsnet
58. Meta and Conductor (secondary): https://axios.com/2026/11/04/meta-acquires-ai-coding-startup-conductor
59. Codex sandbox internals (secondary): https://www.mintlify.com/openai/codex/concepts/sandboxing
