# Notebooks in Pitwall: a Rust Jupyter server in the engine? (19 Nov 2026)

Question from the owner: could we write a faster Jupyter server in Rust, inside the engine, so an agent can work in `.ipynb` cells? Does the Jupyter project have tests and benchmarks we can reuse to learn how it works and to check our version?

Tags: VERIFIED means I read the source or ran the measurement today (19 Nov 2026). UNVERIFIED means memory, inference or an estimate. Source numbers [S1] etc. are in section 6.

## 1. Recommendation (10 lines)

1. Do not clone `jupyter_server`. Build a small kernel supervisor inside the engine that speaks the kernel wire protocol (ZeroMQ, five channels) straight to `ipykernel`. The Swift client never sees Jupyter's REST or WebSocket API, only Pitwall's one WebSocket.
2. Speed is not the reason. Measured today: 2.0 ms per execute round trip over ZeroMQ, about 0.6 s from kernel launch to ready, 0.64 s to import numpy and pandas. The time is in Python, which Rust cannot touch. The real wins: outputs survive a closed laptop, one protocol, agent tools in the hub, no Python server to run.
3. Build on `jupyter-protocol` 2.0.3 (BSD-3-Clause) and `zeromq` 0.7.0 (MIT, pure Rust). Write launch and supervision yourselves (about 1,500 to 2,500 lines). `jupyter-zmq-client` 3.0.1 would save about 1,000 lines, but it pulls `option-ext` (MPL-2.0), which fails `engine/deny.toml`.
4. Use the IPC transport (Unix sockets), not TCP. That means no port races and no other process can connect. nteract does this for Python kernels.
5. Find Python in this order: the worktree `.venv`, then `uv run --with ipykernel`, then kernelspecs, then conda environments. Never use the system Python.
6. The engine is the only writer of the notebook. No CRDT. Agents read, edit and run cells through hub MCP tools. Turning off Claude's `NotebookEdit` for those chats is an option.
7. Widgets (`tqdm.auto`, ipywidgets) and JavaScript outputs (plotly, altair, bokeh) need a WKWebView renderer. Ship the text fallback first, then add widgets.
8. Tests to reuse: nbformat's test notebooks and schemas, `jupyter_kernel_test`'s scenarios and `msgspec_v5`, runtimed `kernel-testbed` (23 tests), the fixture kernels in `jupyter_client`, and runtimed's Rust `TestKernel`. `jupyter_server`'s own test suite does not fit.
9. Cost (estimate): engine 5,000 to 8,000 lines plus 3,000 to 5,000 lines of tests. Swift notebook view 6,000 to 10,000 lines. Widgets another 2,000 to 4,000.
10. Prototype first: a 1 to 2 day spike against ipykernel 7.4.0 that measures round trip, interrupt, restart, a 10 MB output, and reattach after `kill -9` of the engine (section 5).

## 2. Findings with evidence

### 2.1 How Jupyter is built today

| Piece | Job | Version (date) | License | Tag |
|---|---|---|---|---|
| `jupyter_server` | Tornado web server. REST API for contents, sessions, kernels, kernelspecs and terminals, plus one WebSocket per kernel that forwards the five ZeroMQ channels. About 20,600 lines of Python. Dependencies include `tornado>=6.2.0`, `pyzmq>=24`, `jupyter_client>=7.4.4`, `nbformat`, `nbconvert` and `terminado` [S1] | 2.21.1 (15 Sep 2026) | BSD-3-Clause | VERIFIED |
| `jupyter_client` | Launches kernels (`KernelManager`, `LocalProvisioner`), writes connection files, finds kernelspecs, signs messages (`Session`, HMAC), runs the restarter and the client channels. About 9,800 lines of Python [S2] | 8.10.0 (28 Aug 2026) | BSD-3-Clause | VERIFIED |
| `ipykernel` | The Python kernel. Binds the five sockets, runs user code in IPython, publishes outputs. Requires Python 3.11 or later. Depends on `debugpy`, `pyzmq`, `tornado`, `jupyter_client>=8.9.0` [S3] | 7.4.0 (29 Sep 2026) | BSD-3-Clause | VERIFIED |
| `nbformat` | The `.ipynb` JSON schema (v4.0 to v4.5), reader, writer, validator, upgrade from v3. The writer uses `indent=1`, `sort_keys=True`, `ensure_ascii=False`, splits multiline strings into lists, and adds a final newline [S4] | 5.11.1 (17 Aug 2026), schema 4.5 | BSD-3-Clause | VERIFIED |
| `nbclient` | Runs a whole notebook without a UI (used by `nbconvert --execute` and papermill) [S5] | 0.11.0 (5 Jun 2026) | BSD-3-Clause | VERIFIED |
| `jupyter-collaboration` (`jupyter-server-ydoc` 3.0.4) | Real-time collaboration: Y documents in the server, sync over WebSocket rooms [S6] | 5.0.4 (20 Sep 2026) | BSD-3-Clause | VERIFIED |
| `jupyter_ydoc` | Y document models: `YNotebook`, `YUnicode`, `YBlob` [S7] | 4.2.1 (2 Nov 2026) | BSD-3-Clause | VERIFIED |
| `pycrdt` | Python bindings to `yrs`, the Rust port of Yjs. Collaboration in Jupyter already runs on Rust [S8] | 0.14.13 (2 Nov 2026) | MIT | VERIFIED |
| Kernel Gateway | Headless REST and WebSocket access to kernels. No notebook editing. Last release March 2024 [S9] | 3.0.1 (12 Mar 2024) | BSD-3-Clause | VERIFIED |
| Messaging protocol | Shell (ROUTER), IOPub (XPUB since 5.5), stdin, control, heartbeat (REP). Wire format: identities, `<IDS|MSG>`, HMAC hex digest, header, parent_header, metadata, content, then binary buffers [S10] | Spec doc says 5.5 | BSD-3-Clause | VERIFIED |

Protocol details that matter for us (all VERIFIED in [S10] [S11] [S12] [S50] [S51]):
- The HMAC is the hex digest of `key` over the four serialized dicts, in order. The default scheme is `hmac-sha256`. An empty key turns signing off.
- Kernelspec locations on macOS: `~/Library/Jupyter/kernels`, `{sys.prefix}/share/jupyter/kernels`, `/usr/local/share/jupyter/kernels`, `/usr/share/jupyter/kernels`, plus `JUPYTER_PATH`. `kernel.json` has `argv` (with `{connection_file}`), `display_name`, `language`, an optional `interrupt_mode` (`signal` by default, or `message`), `env` and `metadata`.
- IPC endpoints are `ipc://{ip}-{port}`. The `ip` field holds a path prefix and the ports are small integers (`jupyter_client/connect.py`, `_make_url`).
- `jupyter_client` starts kernels with `start_new_session=True` and interrupts with `os.killpg(pgid, SIGINT)`. It sets `JPY_PARENT_PID` unless the kernel is "independent". `ipykernel` then polls that parent and exits when it dies.
- The restarter polls every `time_to_dead` = 3.0 s, with `restart_limit` = 5.
- The `ipykernel` heartbeat is `zmq.device(zmq.QUEUE, ...)` in its own thread. It keeps answering while user code holds the GIL, so it only catches a dead or frozen process.
- ipykernel 7.4.0 sends `iopub_welcome` from an XPUB socket. Older kernels do not.
- Version numbers do not agree. The spec document says 5.5. `jupyter_client` 8.10.0 says `protocol_version_info = (5, 4)`. ipykernel 7.4.0 says `kernel_protocol_version_info = (5, 3)` but still reports `"kernel subshells"` and `"debugger"` in `supported_features`. Detect features. Never check version numbers.
- New in 2026, all optional:
  - CurveZMQ transport encryption (`jupyter_client` 8.9 and later, `transport_encryption = "disabled"` by default), used only if the kernelspec declares `supported_encryption: ["curve"]` [S12].
  - A "registration file" handshake, documented as protocol 5.6, where the kernel picks its own ports [S11]. Neither `jupyter_client` main nor ipykernel 7.4.0 implements it: a grep for "registration" finds nothing in either.

### 2.2 Where the time actually goes

I measured on the M4 Pro laptop (VERIFIED, 19 Nov 2026). The versions were the ones already installed there: Python 3.13.2 (miniconda), ipykernel 6.29.5, jupyter_client 8.6.3, pyzmq 26.4.0, jupyter_server 2.16.0. The client was `jupyter_client`'s blocking client in Python, so these are upper bounds for a Rust client. The home Mac (M1 Max) will be somewhat slower (UNVERIFIED).

| What | Measured | Note |
|---|---|---|
| `import jupyter_server.serverapp` | 0.22 to 0.35 s | An issue reports "over 2 seconds" on WSL2 [S15] |
| `import ipykernel.kernelapp` | 0.21 to 0.22 s | An ipykernel maintainer cut startup from 220 ms to 170 ms in Aug 2026 by deferring `debugpy` and `psutil`. Still open [S20] |
| Kernel launch to ready (`wait_for_ready`) | median 0.59 s (0.44 to 0.68) | 5 runs |
| First `1+1` after ready | 6.9 ms | |
| Execute `pass`, round trip over ZeroMQ | median 2.01 ms | Matches the "~2 ms per round trip" reported in [S14] |
| `print` of 10 MB in one call | 53 ms end to end, 4 IOPub messages | The transport is not the problem |
| 100,000 separate `print(i)` | 1,005 ms, 12 IOPub messages | The time is in the kernel. ipykernel batches stream output |
| 1,000 `display()` calls | 244 ms, 1,003 IOPub messages | 0.24 ms per message including the Python client |
| One 5 MB `image/png` display | 17 ms | |
| `import numpy, pandas` in the kernel | 640 ms | User code |
| Interrupt (`SIGINT`) to `execute_reply` | 8 to 83 ms | 3 runs |
| Graceful restart to ready | 0.52 to 0.57 s | 3 runs |

Evidence from the Jupyter projects (all VERIFIED):
- **Kernel WebSocket latency.** `jupyter_server` never calls `set_nodelay(True)`, so Nagle's algorithm delays the small `status`/reply/`status` messages. A widget round trip takes about 45 ms through the server, 4.5 ms with nodelay, and about 2 ms over ZeroMQ directly (issue #1721, opened 4 Nov 2026, still open) [S14].
- **Per-message Python work.** With the default WebSocket protocol, the server deserializes every kernel message (checking the HMAC) and serializes it again with `json.dumps` (`channels.py`, `handle_outgoing_message`). The optional `v1.kernel.websocket.jupyter.org` binary subprotocol skips this and forwards raw parts [S13] [S19].
- **IOPub rate limiter.** On by default: `iopub_msg_rate_limit` = 1000 messages/s, `iopub_data_rate_limit` = 1,000,000 bytes/s (stream output only), over a `rate_limit_window` of 3 s. Above the limit the server drops output and sends the "IOPub data rate exceeded" notice [S19]. My 10 MB `print` would trip it.
- **Big notebooks.**
  - Sending a 33 MB notebook through the Python server took about 30 s. The same file served straight by nginx took about 100 ms (`jupyter_server` #312) [S17].
  - For notebooks of "high 100s MB", a collaboration maintainer wrote that "the time before frontend receives say 100s MB over websocket for the largest notebooks can be dozens of seconds" (jupyter-collaboration #552, closed Aug 2026 by streaming cells) [S21].
  - `jupyter-server-documents` (Jupyter AI contrib) moves outputs out of the Y document "to reduce YDoc memory usage and improve loading times" [S22].
- **Frontend.** The JupyterLab benchmarks "root causes" deck puts the slowness in the browser: "Forced Layout on each CodeMirror addition", "Lumino Panel slows down". The fixes were a virtual notebook and stripped outputs [S23]. That work belongs to our Swift client, not the engine.
- **Restart stalls.** One report has restart taking "exactly 60s" behind a 180 ms network: the `kernel_info` handshake in `channels.py` hits its timeout (`jupyter_server` #1552) [S16].
- **Lost outputs.** The most famous Jupyter complaint is not about speed. With the browser tab closed, a running cell's later output is lost. jupyter/jupyter#83 ran from Dec 2015 to Dec 2023, with 93 comments and 68 participants, and was closed without a fix [S24]. Two 2026 extensions exist mainly to fix this: `jupyter-server-nbmodel` ("Stop losing your outputs to session timeouts or network loss") and `jupyter-server-documents` [S40] [S22].
- **A Rust daemon is not fast by itself.** nteract's Rust daemon measured 405 ms of IOPub-reader time for 100 `display_data` outputs of 256 bytes, all spent writing its Automerge document. Moving the writes to a worker cut that to 0.24 ms, with the same total work [S29]. Storage design matters more than the language.

| Cost | Does a Rust engine help? |
|---|---|
| Python server import and startup (0.2 to 2 s) | Yes. There is no server at all. It is a one-time cost, though |
| Kernel startup (about 0.6 s) | No. It is Python importing ipykernel. The engine can prewarm one kernel per workspace instead (nteract prewarms environments) [S28] |
| User code and imports | No |
| Round trip over ZeroMQ (2 ms) | Hardly. It is already fast |
| WebSocket hop latency (45 ms with Nagle) | Only because of the bug. Pitwall must set `TCP_NODELAY` on its own socket: a grep of `engine/*/src` finds no `set_nodelay` today (VERIFIED, `engine/net/src/ws.rs` accepts with `TcpListener::accept` then hyper `http1`). Whether this hurts Pitwall's own traffic is UNVERIFIED |
| Re-serializing each message and the rate limiter | Yes, cheap in Rust. Bounded memory is still needed |
| Huge output streams, many displays | Kernel side: no. Engine side: yes, if outputs go to a blob store and the client fetches them lazily |
| Opening big `.ipynb` files | Yes for parsing (serde_json) and for streaming cells first and outputs later. Most of the visible time is rendering, which is client work |
| Outputs while nobody watches | Yes, by design. The engine stays subscribed to IOPub and logs each message with a sequence number. This is the biggest user-visible win |
| Collaboration | No CRDT needed. The engine is the single writer, and `pycrdt` is already Rust |

### 2.3 Existing Rust work

| Project | What it is | Maintainer, license | Maturity and size (VERIFIED today) | Use for Pitwall |
|---|---|---|---|---|
| `jupyter-protocol` 2.0.3 | Typed Jupyter messages (`JupyterMessage`, `ExecuteRequest`, ...), `ConnectionInfo`, media types. No transport [S25] [S26] | runtimed org, Kyle Kelley (Anaconda), 765 of the repo's commits. BSD-3-Clause | 4,515 lines (`messaging.rs` 2,837). 660,670 downloads. Used by Zed, nteract and nb-cli | **Take it.** All dependencies pass `deny.toml` |
| `jupyter-zmq-client` 3.0.1 (was `runtimelib`, now a deprecated shim at 5.0.0) | Kernelspec discovery, Jupyter dirs, connection files, the five socket helpers, HMAC with `ring` or `aws-lc-rs`, `wait_for_iopub_welcome`, `peer_identity_for_session`, and a mock `TestKernel` [S25] | Same, BSD-3-Clause | 2,750 lines (928 of them the test kernel). Majors 1.0 to 3.0 between May and Oct 2026. PR #332 (28 Oct 2026) fixed a panic on truncated multipart messages before HMAC checking [S27] | Read it, copy its patterns, or depend on it with an exception. `cargo tree` shows 1 crate outside our list: `option-ext` 0.2.0 (MPL-2.0) via `dirs` 6.0.0 and `dirs-sys` 0.5.0 (VERIFIED). It does not launch or supervise processes |
| `nbformat` 3.0.0 (crate) | Parse and write `.ipynb` v4.5. Keeps a "legacy" type for 4.1 to 4.4 and repairs "quirks". Sorts keys and indents by 1 like Python [S25] | Same, BSD-3-Clause | 2,859 lines. `tests/conformance.rs` (1,488 lines) uses the Python nbformat test notebooks | Take it. It refuses to serialize legacy 4.1 to 4.4 notebooks, so those must be upgraded to 4.5 (this adds cell ids) |
| `jupyter-websocket-client` 3.0.1 | Client for a running `jupyter_server` [S25] | Same, BSD-3-Clause | 835 lines | Only if Pitwall must attach to someone else's Jupyter server |
| `zeromq` 0.7.0 (zmq.rs) | Pure Rust ZMTP. TCP and IPC. REQ, REP, DEALER, ROUTER, PUB, SUB, XPUB, XSUB, PUSH, PULL. Runs on tokio [S36] | zeromq org, co-authored by Kyle Kelley. MIT | 8,686 lines, 49 open issues, active (commits on 15 Nov 2026). README: "does not implement all of ZeroMQ's feature set". No CURVE (issue #131, open since 2021). A fork, `rustzmq2`, claims CURVE, PLAIN and ZAP, but its GitHub repo and crate were not found today | **Take it.** Dependencies pass `deny.toml`: `scc`/`sdd`/`saa` are Apache-2.0, `asynchronous-codec` is MIT |
| `zmq` 0.10.0 (rust-zmq) | Bindings to the C libzmq [S37] | MIT/Apache-2.0, but libzmq is MPL-2.0 | Last release 4 Nov 2022. libzmq 4.3.5 (Oct 2023) | No. C build, and MPL-2.0 |
| Zed REPL (`crates/repl`) | REPL in the editor, plus a notebook view behind `NotebookFeatureFlag`. Uses `jupyter-protocol`, `jupyter-zmq-client`, `jupyter-websocket-client` and `nbformat`. Has native, remote, SSH and WSL kernels [S30] | GPL-3.0-or-later: documentation only | About 460 KB of source. `native_kernel.rs` is 460 lines on top of the crates. Renders HTML by converting it to Markdown (`outputs/html.rs`), so JavaScript outputs do not work. No widgets in its docs | Shows how small the kernel side can be on top of the crates |
| nteract (desktop app and `runtimed` daemon) | Local-first notebooks. A Rust daemon owns kernels, environments, execution and outputs. Desktop, CLI, MCP and agents work on one live notebook. Automerge documents (`NotebookDoc`, `RuntimeStateDoc`, `CommsDoc`) [S28] | nteract, BSD-3-Clause | Very active (release v2.10.1, 16 Nov 2026). `runtimed` crate is 150,189 lines. `jupyter_kernel.rs` is 4,152 lines, `launch_kernel.rs` 3,091, `kernel-env` (uv, conda via rattler, pixi) 8,414. Uses IPC for Python kernels on Unix | The closest prior art to "an agent works in the cells, a daemon owns the kernel". Read its ADRs and `docs/measurements`. Too big, with its own document model, to embed |
| Kallichore (Positron) | Headless kernel supervisor and MCP server in Rust. HTTP plus a WebSocket per session, ZeroMQ to kernels, durable sessions, execution history, a login-shell wrapper for the environment, and the registration handshake [S31] [S32] | Posit. **Elastic License 2.0**: not on our list, documentation only | 0.1.75 (Positron pins `"kallichore": "0.1.75"`). `kcserver` source is 18,868 lines, plus a 15,321-line generated API crate. Uses `zeromq` 0.4.1 | Read its kernel session state machine and how it handles disconnects |
| Ark / Amalthea (Positron) | R kernel. Amalthea is a Rust kernel-side framework [S33] | MIT | Uses the `zmq` C bindings | Kernel side, not needed |
| Deno's kernel | In June 2026 (PR #34083) Deno **dropped** `zeromq`, `runtimelib` and `jupyter-protocol` for a JavaScript ZMTP 3.1 kernel of about 800 lines (now 1,209). Its tests use a hand-written ZMTP client [S34] | MIT | Later fixes: register the stdin peer only after the ZMTP handshake (#35585), keep the kernel alive across peer disconnects (#34550), send `transient: {}` so nbclient does not crash (#34483) | Proof that the subset of ZMTP that Jupyter needs is small. A fallback if `zeromq` fails us |
| evcxr | Rust kernel [S35] | MIT OR Apache-2.0 | 0.22.0 (18 Aug 2026), uses `zeromq` 0.6 | Kernel side, not needed |
| VS Code Jupyter | Local kernels are "raw kernels": it speaks ZeroMQ directly through `zeromq` (npm) 6, with no Jupyter server. Widgets render in a webview with a proxy kernel and widget scripts from a CDN or local files [S38] | MIT | `src/kernels/raw`, `src/webviews/webview-side/ipywidgets` | The model for widgets in WKWebView |
| `nb-cli` (Jupyter AI contrib) | Rust CLI for agents: a sentinel Markdown format (`@@cell`, `@@output`), local execution "directly with kernels via ZeroMQ using native Rust" [S39] | BSD-3-Clause, authors "Project Jupyter" | 0.0.11, created Mar 2026. Uses `runtimelib` 3, `nbformat` 3, `jupyter-protocol` 2 | Good input for what the agent should read. Project Jupyter itself bypasses `jupyter_server` here |
| `runtimed/kernel-testbed` | Rust conformance suite: 23 tests in 4 tiers that produce scorecards per kernel [S42] | BSD-3-Clause | Created Feb 2026 | Reuse its test list (section 2.5) |

Other 2026 work found by a GitHub search for "jupyter language:Rust" (VERIFIED as listed, not read in depth): `samox73/jotter` (Apache-2.0, TUI), `wurli/jet` (MIT, terminal client), `Subbok/CellForge` (AGPL-3.0, Rust and React). Agent-facing servers: `datalayer/jupyter-mcp-server` (BSD-3-Clause, 1,328 stars) and nteract's `nteract mcp`. nteract's MCP tool names (VERIFIED in `crates/runt-mcp`): `create_cell`, `set_cell`, `get_cell`, `get_all_cells`, `execute_cell`, `run_all_cells`, `move_cell`, `delete_cell`, `interrupt_kernel`, `restart_kernel`, `add_dependency`.

### 2.4 The architecture for Pitwall: engine to kernel directly

```
Swift client ──(Pitwall WebSocket, protobuf, seq numbers)── engine ──(ZeroMQ over IPC, HMAC)── ipykernel
agents (claude, codex) ──(hub MCP tools)──┘           └── .ipynb on disk (single writer, revision)
```

Minimum the engine must do. "Who does it" names the existing code to read.

| Part | What exactly | Who does it today |
|---|---|---|
| Find Python | 1) `<worktree>/.venv/bin/python` (uv default). 2) `uv run --with ipykernel python -m ipykernel_launcher -f {connection_file}`. uv 0.11.7 help: "these dependencies will be layered on top of the project environment in a separate, ephemeral environment" (VERIFIED locally), so the project's `pyproject.toml` stays untouched. 3) Kernelspecs from the dirs in 2.1. 4) Conda environments. The engine runs under launchd with a short `PATH`, so resolve `uv` and `conda` paths explicitly. Kallichore uses a login-shell wrapper; nteract sets conda activation variables itself. Zed: "On macOS, your system Python will not work" | Zed docs [S30], uv docs [S47], nteract `kernel-env`, Kallichore `shell_wrapper.rs` |
| Launch | `argv` from the kernelspec, or `[python, "-m", "ipykernel_launcher", "-f", path]`. New session (`setsid`), working directory = the worktree. Do **not** set `JPY_PARENT_PID`, so the kernel survives an engine restart. Keep stderr (last 50 lines) for crash messages. Connection file mode 0600 | `jupyter_client/launcher.py` [S50], nteract `jupyter_kernel.rs` |
| Connection | `"transport": "ipc"`, `"ip": "<short dir>/k<id>"`, ports 1 to 5, `"signature_scheme": "hmac-sha256"`, random key. macOS limits `sun_path` to 104 bytes (VERIFIED in the SDK's `sys/un.h`), so use a short directory with mode 0700 | nteract uses exactly this layout (VERIFIED) |
| Sign | HMAC-SHA256 with `ring` (already in the engine). Check signatures in constant time. Reject truncated multiparts before checking (runtimed #332) | [S10], [S27] |
| Five channels | shell DEALER, control DEALER, stdin DEALER **with the same identity as shell**, IOPub SUB subscribed to everything, heartbeat REQ | `peer_identity_for_session` [S25]; Deno #35585 |
| Ready | Wait for `iopub_welcome` (ipykernel 7). For older kernels, send `kernel_info_request` until IOPub shows a `status` | [S10], `jupyter_client` `wait_for_ready` |
| Execute | `execute_request` with `allow_stdin`. Track `busy`/`idle` by `parent_header.msg_id`. Handle `stream` (including `\r` progress lines), `display_data`, `update_display_data` (by `transient.display_id`), `execute_result`, `error`, `clear_output(wait)` | [S10] |
| stdin | `input_request` (with `password`) to the client, `input_reply` back. If no client is connected, the agent or the UI must answer, or the engine sends an interrupt | [S10] |
| Interrupt | `interrupt_mode` `signal`: `killpg(pgid, SIGINT)`. `message`: `interrupt_request` on control | [S11] [S50] |
| Restart and shutdown | `shutdown_request` on control (`restart: true` or `false`), wait, `SIGTERM`, then `SIGKILL`. `jupyter_client` waits up to `shutdown_wait_time` | [S50] |
| Crash | `tokio::process::Child::wait` sees exit at once. The heartbeat only catches a frozen process, not busy user code | `heartbeat.py` [S51] |
| Comms | `comm_open`, `comm_msg`, `comm_close`, `comm_info_request`. Without a widget frontend, close unknown targets (spec: "immediately reply with a comm_close") | [S10] |
| Durability | Log every IOPub message with a Pitwall sequence number. Reconnecting clients catch up from the log. After an engine restart, reconnect to the kernel from the saved connection file and record a gap: ZeroMQ PUB drops messages while nobody is subscribed | Pitwall Keeper design (ARCHITECTURE.md 4.2) |
| Outputs | Decode base64 images into binary blobs. Store large outputs by content hash and fetch them lazily. Keep memory bounded per execution (Kallichore keeps 4 KiB per execution in its history; nteract has an inline threshold and a blob store) | [S28] [S31] |
| Notebook file | Read and write with the `nbformat` crate, using byte-identical Jupyter formatting. Save with a revision, the existing Pitwall rule. Watch for outside edits (`notify`) | [S4] |
| Agents | Hub tools such as `notebook_read` (compact text like nb-cli's `@@cell`), `cell_set`, `cell_insert`, `cell_run`, `kernel_interrupt`, `kernel_restart`. The user sees the same live outputs. Claude Code 2.1.322 has `--disallowedTools` (VERIFIED locally) if chats in notebook workspaces should not write `.ipynb` behind the engine's back with `NotebookEdit` | ARCHITECTURE.md section 19 (tool hub), [S39] [S40] |

**What breaks without comms and widgets (VERIFIED in source):**
- ipywidgets sends `text/plain` (cut at 110 characters) plus `application/vnd.jupyter.widget-view+json` [S48]. A client with no widget manager shows only the text repr.
- `tqdm.autonotebook` picks the widget progress bar whenever `ipykernel.zmqshell` is loaded, unless `QT_API` or `SPYDER*` is in the environment [S49].
- Hugging Face `transformers` uses `from tqdm import auto` and `huggingface_hub` uses `tqdm.auto`, so every model download progress bar would print as a widget repr. This also applies to the ipympl backend (`%matplotlib widget`), plotly `FigureWidget` and anywidget (UNVERIFIED for those three).
- JavaScript outputs (plotly, altair, bokeh `text/html` with scripts) need a web view even without comms. Zed loses them by converting HTML to Markdown [S30].

### 2.5 Tests and benchmarks to reuse

| Asset | What it checks | Can it run against our Rust code? | License |
|---|---|---|---|
| `jupyter_kernel_test` 0.7.0 [S41] | A `unittest` base class that tests a **kernel** through `jupyter_client`: kernel_info, stdout, stderr, completion, is_complete, pager, error, execute_result, display_data, history, inspect, clear_output, iopub_welcome (13 tests). `msgspec_v5.py` (430 lines) validates every message type | Not directly: it is the client. Port the 13 scenarios into Rust tests against real ipykernel, and port the `msgspec_v5` rules into a Rust validator that checks every message our client receives | BSD-3-Clause |
| `runtimed/kernel-testbed` [S42] | A Rust client with 23 tests in 4 tiers: heartbeat, kernel_info, execute, status lifecycle, shutdown, completion, inspection, is_complete, history, comm_info, errors, display_data, execute_result, stdin, comms lifecycle, interrupt, execution count, parent_header correlation | Yes as a model. It is written as a client on `runtimelib`, which is exactly our side. Run it once against our ipykernel to see what the kernel supports | BSD-3-Clause |
| `jupyter_client` tests (5,386 lines) [S2] | `test_session.py` (signing, serialization), `test_kernelmanager.py`, `test_restarter.py`, `test_provisioning.py`, `test_transport_security.py`. Fixture kernels `signalkernel.py` (child processes and signals, `NO_SIGTERM_REPLY`, `NO_SHUTDOWN_REPLY`) and `problemkernel.py` | The Python tests do not run against us. **The fixture kernels do**: they are ordinary kernels, so our engine can launch them to test interrupt, ignored SIGTERM, no shutdown reply and crash. `test_session.py` gives HMAC test vectors | BSD-3-Clause |
| runtimed `TestKernel` (`test-kernel` feature) [S25] | A mock kernel in Rust, "no Python, no ipykernel", echo mode and canned responses | Yes. Fast deterministic engine tests in `cargo test`. Copy the idea, or depend on it only in dev-dependencies | BSD-3-Clause |
| `pytest-jupyter` 0.11.0 [S43] | Fixtures (`jp_serverapp`, `jp_fetch`, `jp_ws_fetch`, `jp_start_kernel`) and a tiny `echo_kernel.py` | The server fixtures run an in-process Tornado app, so no. `echo_kernel.py` is a usable fixture kernel | BSD-3-Clause |
| `jupyter_server` tests (13,587 lines) and `services/api/api.yaml` [S44] | The REST API (Swagger 2.0, 18 paths: contents, checkpoints, sessions, kernels, interrupt, restart, kernelspecs, config, terminals, me, status) and the kernel WebSocket | Only matters if Pitwall ever exposes a Jupyter-compatible server so JupyterLab or VS Code can attach. The tests depend on in-process fixtures and would need rewriting | BSD-3-Clause |
| nbformat test notebooks and schemas [S4] | `tests/*.ipynb` (v1 to v4.5, invalid ones, many tracebacks, custom metadata) and `nbformat.v4.0` to `v4.5` JSON schemas | Yes. The Rust `nbformat` crate already uses them. Add byte-for-byte round-trip tests against Python `nbformat.write` | BSD-3-Clause |
| JEP 105 and JEP 106 schemas [S46] | `kernelspec.schema.json` and `connectionfile.schema.json` (transport `tcp`, `ipc` or `inproc`, signature schemes `hmac-md5`, `hmac-sha256`, `hmac-sha512`) | Yes. Validate the files we write in tests | BSD-3-Clause |
| `jupyterlab/benchmarks` [S23] | Browser UI timings (open, switch, search, debugger, close) and memory leaks. Generators and ready notebooks: `codeNotebook`, `mdNotebook`, `largePlotly`, `longOutput`, `manyOutputs`, `errorOutputs` (`50000-errors.ipynb`), `fixedDataTable`, `generated-1000cells` | The browser harness, no. **The notebooks, yes**, as load fixtures for the Swift view and the engine parser. Last push June 2023 | BSD-3-Clause |
| Galata (now in `jupyterlab/jupyterlab/galata`) [S45] | Playwright UI tests and benchmarks for JupyterLab | No, it drives a browser. Ideas only | BSD-3-Clause |
| nteract `docs/measurements` and `output_commit_measure` [S29] | Output commit cost at N = 100, 500 and 1000, notebook open milestones (first cell, all cells, synced) | Copy the method. Their numbers are a baseline to beat | BSD-3-Clause |
| Protocol fuzzers | None found (GitHub searches for "jupyter protocol fuzz" and "jupyter kernel conformance" found only `kernel-testbed`) | Write our own `cargo fuzz` target for the multipart decoder. runtimed #332 shows malformed input is a real bug class | n/a |

### 2.6 Rough cost

Size comparisons (VERIFIED line counts today):

| Code | Lines |
|---|---|
| `jupyter-protocol` | 4,515 |
| `jupyter-zmq-client` (with a 928-line mock kernel) | 2,750 |
| `nbformat` crate (with 1,488 lines of tests) | 2,859 |
| `zeromq` | 8,686 |
| Zed `native_kernel.rs` (on top of the crates) | 460 |
| Kallichore kernel core (`kernel_session/*`, `zmq_ws_proxy.rs`, `heartbeat.rs`, `wire_message.rs`, `kernel_state.rs`, `client_session.rs`, `execution_history.rs`) | about 6,000 |
| nteract `jupyter_kernel.rs` plus `launch_kernel.rs` | 7,243 |
| Python `jupyter_client` | 9,803 |
| Python `jupyter_server` | 20,628 |

Estimate for Pitwall (UNVERIFIED):

| Part | Lines (estimate) |
|---|---|
| Kernel layer on `jupyter-protocol` and `zeromq`: launch, IPC, HMAC, channels, state, interrupt, restart, crash, reattach | 1,500 to 2,500 |
| Finding Python and kernelspecs, launchd `PATH` | 500 to 1,000 |
| Notebook model on the `nbformat` crate, revisions, outside edits | 1,000 to 1,500 |
| Output log, blob store, catch-up, stream coalescing | 1,000 to 2,000 |
| Protobuf messages and hub tools for agents | 800 to 1,500 |
| **Engine total** | **about 5,000 to 8,000**, plus 3,000 to 5,000 lines of tests |
| Swift notebook view: lazy cells with the code editor, ANSI text, images, Markdown, HTML in WKWebView, JSON and tables, keyboard model | 6,000 to 10,000 |
| ipywidgets in WKWebView with a comm bridge (VS Code model) | 2,000 to 4,000, plus a JavaScript bundle (`@jupyter-widgets/html-manager`) |

## 3. Options compared

| Option | What | For | Against | Size |
|---|---|---|---|---|
| A. Stock `jupyter_server` on the host, engine as a proxy | `uv tool run jupyter server` per host. The engine forwards REST and the kernel WebSocket | Least code. Extensions, terminals and contents for free | A Python server to install and keep running. Tokens and ports. A second protocol behind ours. Outputs are still lost unless the engine also subscribes. Nagle (#1721) and the rate limiter. Two layers of state | 1,000 to 2,000 lines |
| **B. Engine speaks the kernel protocol (recommended)** | `jupyter-protocol` 2.0.3 plus `zeromq` 0.7.0, our own launch and supervision code, IPC transport | One protocol and one WebSocket. Durable outputs. Hub tools. All licenses on our list. The same code works on a Linux host. VS Code, Zed, Positron and nteract all do this locally | We own edge cases: stdin identity, slow IOPub joiners, restart races, wrappers like `uv run`. Comms and widgets are our job | 5,000 to 8,000 lines in the engine |
| C. B, but with `jupyter-zmq-client` 3.0.1 | Its kernelspec, dirs and socket helpers | About 1,000 fewer lines. A Rust mock kernel included | Fails `cargo deny` (`option-ext`, MPL-2.0) without an exception that the owner must approve. One main maintainer. Three major versions in 6 months | 4,000 to 7,000 lines |
| D. Full Rust clone of `jupyter_server` | REST (`api.yaml`), kernel WebSocket (both subprotocols), contents, sessions | JupyterLab, VS Code or `nb-cli` could attach to a Pitwall host | Large. The Swift client does not need it. Can be added on top of B later, the way Kallichore did | 15,000 lines or more |
| E. Sidecar: nteract `runtimed` | Run their daemon on the host | Kernels, environments, widgets state and MCP already done | 150,000 lines with its own Automerge document model, sync protocol and installer. Duplicates Pitwall's engine | n/a |
| E2. Sidecar: Kallichore | Posit's supervisor | Mature and durable | Elastic License 2.0: not allowed | n/a |
| F. B with our own ZMTP instead of `zeromq` | About 800 lines, as Deno did | Fewest dependencies, full control | Interop bugs are ours (Deno #35585) | +800 lines |

## 4. Risks and unknowns

1. **Widgets and JavaScript outputs (high).** Without a WKWebView renderer, `tqdm.auto` (so every Hugging Face progress bar), ipywidgets, ipympl, plotly, altair and bokeh show text or nothing. VS Code solved it with a webview and a proxy kernel [S38]. Plan the WKWebView output renderer early, even before widgets, because pandas `text/html` and plotly need it anyway.
2. **Protocol versions lie.** The spec says 5.5, `jupyter_client` says 5.4, ipykernel 7.4.0 says 5.3. Use `supported_features` and timeouts. The 5.6 registration handshake is not implemented by ipykernel. CurveZMQ is optional and `zeromq` lacks it, so a kernelspec that requires `"curve"` cannot start (UNVERIFIED how common; probably none today).
3. **Engine restart.** A kernel survives if launched in its own session without `JPY_PARENT_PID`, and the engine can reconnect from the saved connection file. IOPub output during the gap is lost. Show a gap mark, as the Keeper does for terminals. Not tested yet.
4. **Wrappers and signals.** With `uv run --with ipykernel`, the process group holds both `uv` and `python`. What `uv` does on `SIGINT` is UNVERIFIED. Test it, or find the ephemeral interpreter path first and launch `python` directly.
5. **launchd environment.** A short `PATH`, no conda activation, no shell profile. Kallichore runs kernels through a login shell for this reason. Decide per workspace and show the chosen interpreter in the UI.
6. **Notebook file fidelity.** Keys, indent and newline match Python (VERIFIED). Float formatting may not: Python writes `1e-05`, serde_json writes `1e-5` (UNVERIFIED for nbformat output). Legacy 4.1 to 4.4 notebooks must be upgraded to 4.5, which adds cell ids and changes git diffs.
7. **Agents writing `.ipynb` on disk.** `NotebookEdit` can change cells under a running kernel and under the user's unsaved edits. Revisions catch it. Routing agents through hub tools avoids it.
8. **Output volume.** A cell can print gigabytes. Bound memory per execution, spill large outputs to disk, and summarize for the client and for the agent (nb-cli externalizes large outputs to files).
9. **Dependency bus factor.** The runtimed crates and much of `zeromq` come from one maintainer (765 commits in runtimed). Pin exact versions. B only needs `jupyter-protocol`, which is mostly plain data types, easy to fork.
10. **Unix socket paths.** 104 bytes on macOS. Use a short directory owned by the engine user with mode 0700, and clean up stale sockets (nteract's `cleanup_ipc_sockets`).
11. **Nagle on Pitwall's own WebSocket.** No `set_nodelay` call in the engine today (VERIFIED by grep). Whether it adds latency to small round trips (the jupyter_server #1721 effect) is UNVERIFIED. A one-line fix if it does.
12. **Security.** A kernel is arbitrary code execution as the host user. Keep the key out of logs. Keep connection files at 0600 and socket directories at 0700. Never bind TCP on a non-loopback address.

## 5. What to prototype first

A throwaway spike, outside the repository or as an engine `examples/` binary that is not merged. Allow 1 to 2 days.

1. **Setup on the home Mac.** Run `uv venv /tmp/pwk && uv pip install --python /tmp/pwk/bin/python ipykernel==7.4.0 numpy pandas tqdm ipywidgets`.
2. **Spike binary.** Dependencies: `jupyter-protocol = "=2.0.3"`, `zeromq = { version = "=0.7.0", default-features = false, features = ["tokio-runtime", "ipc-transport"] }`, and the engine's `ring`, `tokio`, `serde_json`, `uuid`. It does this:
   - Write an IPC connection file (`transport: "ipc"`, `ip: "/tmp/pwk/s/k1"`, ports 1 to 5).
   - Spawn `/tmp/pwk/bin/python -m ipykernel_launcher -f <file>` with `process_group(0)` and no `JPY_PARENT_PID`.
   - Connect the five sockets, with shell and stdin sharing one identity.
   - Wait for `iopub_welcome`, then run the cases from section 2.2.
3. **Pass criteria**, against today's Python numbers (section 2.2):
   - Execute round trip of 2 ms or less.
   - Interrupt in under 100 ms.
   - Restart in under 1 s.
   - A 10 MB `print` and 100,000 prints with engine RSS bounded (say under 50 MB growth).
   - `input()` answered through stdin.
   - `kill -9` of the spike, a restart, and reattachment from the connection file with the kernel's variables still there.
4. **Edge cases.** Launch `signalkernel.py` and `problemkernel.py` from `jupyter_client/tests` to check an ignored `SIGTERM`, no shutdown reply, and a kernel that dies at start. Repeat the interrupt test through `uv run --with ipykernel`.
5. **Licenses.** Run `cargo deny check licenses` with `engine/deny.toml` on the spike's lock file. Expected: pass for B, and fail on `option-ext` for C.
6. **nbformat round trip.** Read and write every notebook in `nbformat/tests` and `jupyterlab/benchmarks/docker/notebooks` with the `nbformat` crate. Diff the bytes against `python -c "import nbformat; nbformat.write(nbformat.read(p, 4), out)"`. List every difference, floats first.
7. **Fallback check.** Run `from tqdm.auto import tqdm`, an `IntSlider`, a plotly figure and a pandas `DataFrame` with only `text/plain` rendering. Record what the user would see. This decides when the WKWebView renderer is needed.
8. **Then write the cards:** the kernel layer (B), the output log with catch-up, the notebook model, the hub tools, then the Swift view.

## 6. Sources

| Id | Source |
|---|---|
| S1 | jupyter_server repository, `pyproject.toml`, releases: https://github.com/jupyter-server/jupyter_server , https://pypi.org/project/jupyter-server/ |
| S2 | jupyter_client repository, `_version.py`, `tests/`: https://github.com/jupyter/jupyter_client |
| S3 | ipykernel v7.4.0 `_version.py`, `kernelbase.py`, `pyproject.toml`: https://github.com/ipython/ipykernel/tree/v7.4.0 |
| S4 | nbformat (`v4/nbjson.py`, `v4/nbformat.v4.5.schema.json`, `tests/`): https://github.com/jupyter/nbformat |
| S5 | nbclient: https://github.com/jupyter/nbclient , https://pypi.org/project/nbclient/ |
| S6 | jupyter-collaboration: https://github.com/jupyterlab/jupyter-collaboration |
| S7 | jupyter_ydoc: https://github.com/jupyter-server/jupyter_ydoc |
| S8 | pycrdt: https://github.com/y-crdt/pycrdt |
| S9 | Kernel Gateway: https://github.com/jupyter-server/kernel_gateway |
| S10 | Messaging spec: https://github.com/jupyter/jupyter_client/blob/main/docs/messaging.rst and https://jupyter-client.readthedocs.io/en/latest/messaging.html |
| S11 | Kernels, connection files, kernelspecs, handshake: https://github.com/jupyter/jupyter_client/blob/main/docs/kernels.rst |
| S12 | CurveZMQ transport security: https://github.com/jupyter/jupyter_client/blob/main/docs/security.rst |
| S13 | Kernel WebSocket protocols: https://jupyter-server.readthedocs.io/en/latest/developers/websocket-protocols.html |
| S14 | jupyter_server #1721, TCP_NODELAY: https://github.com/jupyter-server/jupyter_server/issues/1721 |
| S15 | jupyter_server #1559, import time: https://github.com/jupyter-server/jupyter_server/issues/1559 |
| S16 | jupyter_server #1552, 60 s restart: https://github.com/jupyter-server/jupyter_server/issues/1552 |
| S17 | jupyter_server #312, network performance: https://github.com/jupyter-server/jupyter_server/issues/312 |
| S18 | jupyter_server #658, one set of ZMQ channels per kernel: https://github.com/jupyter-server/jupyter_server/issues/658 |
| S19 | IOPub rate limits and re-serialization: https://github.com/jupyter-server/jupyter_server/blob/main/jupyter_server/services/kernels/connection/channels.py |
| S20 | ipykernel startup work: https://github.com/ipython/ipykernel/pull/1543 , https://github.com/ipython/ipykernel/pull/1542 |
| S21 | jupyter-collaboration #552, loading big notebooks: https://github.com/jupyterlab/jupyter-collaboration/issues/552 |
| S22 | jupyter-server-documents: https://github.com/jupyter-ai-contrib/jupyter-server-documents |
| S23 | JupyterLab benchmarks and root-causes deck: https://github.com/jupyterlab/benchmarks , https://github.com/jupyterlab/benchmarks/blob/master/decks/root-causes/root-causes.mdx |
| S24 | Lost outputs after closing the page: https://github.com/jupyter/jupyter/issues/83 , https://github.com/jupyter/notebook/issues/1647 |
| S25 | runtimed crates (source read at commit 334b059e, 7 Nov 2026): https://github.com/runtimed/runtimed |
| S26 | crates.io: https://crates.io/crates/jupyter-protocol , https://crates.io/crates/jupyter-zmq-client , https://crates.io/crates/runtimelib , https://crates.io/crates/nbformat , https://crates.io/crates/zeromq , https://crates.io/crates/option-ext |
| S27 | runtimed PR #332, truncated multipart fix: https://github.com/runtimed/runtimed/pull/332 |
| S28 | nteract monorepo (README, `crates/runtimed`, `crates/kernel-env`, `crates/runt-mcp`): https://github.com/nteract/nteract |
| S29 | nteract measurements: https://github.com/nteract/nteract/blob/main/docs/measurements/output-commit-measurements.md , https://github.com/nteract/nteract/blob/main/docs/measurements/og-ipynb-load-performance.md , https://github.com/nteract/nteract/blob/main/docs/measurements/runtime-output-optimization.md |
| S30 | Zed REPL: https://github.com/zed-industries/zed/tree/main/crates/repl , https://zed.dev/docs/repl |
| S31 | Kallichore (README, LICENSE.txt, `crates/kcserver`): https://github.com/posit-dev/kallichore |
| S32 | Positron supervisor pin: https://github.com/posit-dev/positron/blob/main/extensions/positron-supervisor/package.json |
| S33 | Ark and Amalthea: https://github.com/posit-dev/ark |
| S34 | Deno JS kernel: https://github.com/denoland/deno/pull/34083 , https://github.com/denoland/deno/blob/main/cli/js/jupyter_kernel.js |
| S35 | evcxr: https://github.com/evcxr/evcxr/blob/main/evcxr_jupyter/Cargo.toml |
| S36 | zmq.rs: https://github.com/zeromq/zmq.rs , https://github.com/zeromq/zmq.rs/issues/131 , https://github.com/zeromq/zmq.rs/issues/240 |
| S37 | rust-zmq and libzmq: https://github.com/erickt/rust-zmq , https://github.com/zeromq/libzmq |
| S38 | VS Code Jupyter raw kernels and widgets: https://github.com/microsoft/vscode-jupyter/tree/main/src/kernels/raw , https://github.com/microsoft/vscode-jupyter/blob/main/.github/instructions/ipywidgets.instructions.md |
| S39 | nb-cli: https://github.com/jupyter-ai-contrib/nb-cli |
| S40 | Datalayer: https://github.com/datalayer/jupyter-mcp-server , https://github.com/datalayer/jupyter-server-nbmodel |
| S41 | jupyter_kernel_test: https://github.com/jupyter/jupyter_kernel_test |
| S42 | kernel-testbed: https://github.com/runtimed/kernel-testbed |
| S43 | pytest-jupyter: https://github.com/jupyter-server/pytest-jupyter |
| S44 | jupyter_server REST spec: https://github.com/jupyter-server/jupyter_server/blob/main/jupyter_server/services/api/api.yaml |
| S45 | Galata: https://github.com/jupyterlab/jupyterlab/tree/main/galata |
| S46 | JEP 105 and 106: https://github.com/jupyter/enhancement-proposals/tree/master/105-kernelspec-spec , https://github.com/jupyter/enhancement-proposals/tree/master/106-connectionfile-spec |
| S47 | uv and Jupyter: https://docs.astral.sh/uv/guides/integration/jupyter/ ; `uv help run` (uv 0.11.7, local) |
| S48 | ipywidgets `_repr_mimebundle_`: https://github.com/jupyter-widgets/ipywidgets/blob/main/python/ipywidgets/ipywidgets/widgets/widget.py |
| S49 | tqdm autonotebook: https://github.com/tqdm/tqdm/blob/master/tqdm/autonotebook.py ; transformers `utils/logging.py`: https://github.com/huggingface/transformers/blob/main/src/transformers/utils/logging.py |
| S50 | `jupyter_client` `launcher.py`, `restarter.py`, `provisioning/local_provisioner.py`, `connect.py`: https://github.com/jupyter/jupyter_client/tree/main/jupyter_client |
| S51 | ipykernel `heartbeat.py`, `iostream.py` at v7.4.0: https://github.com/ipython/ipykernel/tree/v7.4.0/ipykernel |
| S52 | Jupyverse (FastAPI rewrite of the server): https://github.com/jupyter-server/jupyverse |
| S53 | Local measurements, 19 Nov 2026, M4 Pro laptop: Python scripts with `jupyter_client.manager.KernelManager` (5 starts; 50 `pass` executes per start; the output cases; 3 interrupts; 3 restarts) and `/usr/bin/time` on imports |
| S54 | This repository: `engine/deny.toml`, `ARCHITECTURE.md` sections 3, 4.2 and 19, `engine/net/src/ws.rs` |
| S55 | macOS SDK `usr/include/sys/un.h` (`char sun_path[104]`) |
