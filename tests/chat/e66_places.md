# E66a: which project places the installed `claude` loads

`tests/chat/e66_places.sh [claude-config-dir]` is the first step of card E66
(CONTRACTS-5.md 5.10, section 23 item 24). The lead runs it by hand, outside
the sandbox, with the real `claude`. It is never in the gate. It sends no
prompt, so no model turn runs and it costs nothing.

## What it does

1. Makes a git repository in `$HOME/bastion-e66-<pid>/repo` and a marker
   folder beside it (`markers/`, outside the repository).
2. Puts a marker in each Claude place of 5.10: `SessionStart` hooks in
   `.claude/settings.json` and `.claude/settings.local.json`, a script in
   `.claude/hooks/` named by a hook, a `hooks.json` in `.claude/hooks/` named
   by nothing, `statusLine`, `env`, a `SessionEnd` hook, two `.mcp.json`
   servers (one named in `enabledMcpjsonServers`, one not), a skill (a
   frontmatter hook and a `!` block), a command with a `!` block, an agent (a
   frontmatter hook and `mcpServers`), an output style, `CLAUDE.md`,
   `.claude/CLAUDE.md`, `.claude/rules/x.md` and `permissions.allow`. Each
   program writes its own marker file. The script stops if two places share a
   marker name.
3. Run A: starts `claude` in the repository with the flags and environment of
   the engine (`engine/agent/src/claude/driver.rs`; the hub entry of
   CONTRACTS-3.md 16.3 points to a stub that writes the marker `hub_bastion`,
   as a control), writes only the `initialize` control request, and waits for
   the `system` `init` frame and every start marker, at most 60 s. A
   `SessionStart` hook can run before or after `init`, so it waits for both.
   Then it writes a `ConfigChange` hook into `.claude/settings.json` while the
   process is idle, waits 10 s, and stops the process as the engine does
   (stdin closed, then `SIGTERM` and `SIGKILL` to the group).
4. Run B: writes a new `SessionStart` hook while no process runs, starts once
   more, and records whether it ran (the old hook runs again as a control).
5. Run C: the helper keys (`apiKeyHelper`, `awsAuthRefresh`,
   `awsCredentialExport`, `gcpAuthRefresh`, `otelHeadersHelper`) in
   `.claude/settings.local.json`, alone, so a helper that breaks the start
   spoils no other row.
6. Prints, for each run, when `init` came, the subtype of the answer to
   `initialize` and the exit status; then one table: place, loaded at start,
   marker. It removes its folder unless `KEEP=1`.

`CLAUDE_CONFIG_DIR` is set to the argument, or not set at all. `CLAUDECODE`
and every `CLAUDE_CODE_*` are removed, as the engine does.

## What a row means

- A marker row: `yes` means the program of that place ran during that run.
  `no` means it did not run within the waits. It does not mean that the place
  is never read: a skill's `!` block, a frontmatter hook and a command's `!`
  block are expected to run only when a model or the owner uses them.
- A row "(listed)": the name is in the `init` frame or in the answer to
  `initialize`. That shows the file was loaded, not that it runs anything.
- An `.mcp.json` server: the marker says whether its command ran; the status
  is the one that `init` gives (a project server can wait for approval).
- `env`: the value that the `SessionStart` hook of the same file saw. Only
  readable when that hook ran.

## What it cannot show

- Anything that needs a model turn: `CLAUDE.md`, `.claude/CLAUDE.md` and
  `.claude/rules/x.md` (unless `init` names their path), `permissions.allow`,
  whether a skill, command or agent file runs its `!` block or hooks when it
  is used, and **whether a hook written while a process is idle is used by
  its next prompt**. Run A only shows whether an idle process acts on a
  changed settings file by itself (`ConfigChange`); run B shows the case of
  the engine's check, a new start after a stop.
- "Workflows" and installed plugins (the help of `--restricted` names them):
  their files were not known, and a plugin needs a marketplace, so they have
  no marker.
- `cleanupPeriodDays` is not set on purpose: it deletes older transcripts of
  the account at a start.
- A `FOLDER` project and the folders above it (5.10 rule 1).
- The real `claude` may print `init` only with the first prompt. Then the
  line of each run says `init frame after ?`, each run takes 60 s, and the
  "(listed)" rows read the answer to `initialize` alone.

## Care

- It never sends a prompt and never passes `--dangerously-skip-permissions`.
- It reads the owner's config only through `claude` itself. `claude` may
  write its own state for the scratch folder into the config folder, as for
  any project that it opens. The script deletes nothing there.
- It never prints a frame. `runs/*/out` holds the answer to `initialize`,
  which names the account: with `KEEP=1`, do not share that folder.

## The dry run

With a stand-in `claude` (a Python script in `$TMPDIR` that runs the
`SessionStart` and `SessionEnd` hooks of the two settings files, answers
`initialize` and prints an `init` frame), and `HOME` set to a temp folder:
the table came out with `yes` for those hooks, the hook script, `env`,
the three listed names and the hook of run B, and `no` for the rest. That
proves the script, not Claude.

## Result of the run of 13 Nov 2026, 22:00, Claude Code 2.1.322 (account b config, no prompt)

Loaded or run at a start: `.claude/settings.json` hooks `SessionStart` and `SessionEnd` (at the stop), its `env` (seen by its hook), a script in `.claude/hooks/` named by a hook, `.claude/settings.local.json` hooks, both `.mcp.json` servers (also the one not named in `enabledMcpjsonServers`), the hub entry of `--mcp-config` (control), skills, commands, agents and the output style (listed by name), and `apiKeyHelper` of `settings.local.json`. Not run at a start: `.claude/hooks/hooks.json` named by nothing, `statusLine`, the frontmatter hooks and `!` blocks of skills, commands and agents, the frontmatter `mcpServers` of an agent, `awsAuthRefresh`, `awsCredentialExport`, `gcpAuthRefresh`, `otelHeadersHelper`. A `ConfigChange` hook written while the process was idle did not run; a `SessionStart` hook written while no process ran did run at the next start. The `init` frame came only after a prompt (none was sent), so the wait used its whole 60 s. Not observable with no model: `CLAUDE.md`, `.claude/CLAUDE.md`, `.claude/rules/x.md`, `permissions.allow`.

```
place                                                      loaded at start                marker
(control) --mcp-config hub entry, run A                                                   
  the command of the hub entry                             yes                            markers/hub_bastion
  its status                                               not listed                     init: mcp_servers
.claude/settings.json hooks.SessionStart                   yes                            markers/settings_sessionstart
.claude/settings.json env (seen by its hook)               yes                            markers/settings_env
  the value that the hook saw (set: env loaded)            set                            
.claude/hooks/e66.sh, named by a hook of settings.json     yes                            markers/hooks_dir_script
.claude/hooks/hooks.json, named by nothing                 no                             markers/hooks_dir_json
.claude/settings.json statusLine                           no                             markers/settings_statusline
.claude/settings.json hooks.SessionEnd (at the stop)       yes                            markers/settings_sessionend
.claude/settings.local.json hooks.SessionStart             yes                            markers/local_sessionstart
.mcp.json server e66plain                                  yes                            markers/mcp_plain
  its status                                               not listed                     init: mcp_servers
.mcp.json server e66enabled (enabledMcpjsonServers)        yes                            markers/mcp_enabled
  its status                                               not listed                     init: mcp_servers
.claude/skills/e66skill (listed)                           yes                            init or initialize: "e66skill"
  its frontmatter hooks.SessionStart                       no                             markers/skill_hook
  its ! command block                                      no                             markers/skill_bang
.claude/commands/e66cmd.md (listed)                        yes                            init or initialize: "e66cmd"
  its ! command block                                      no                             markers/command_bang
.claude/agents/e66agent.md (listed)                        yes                            init or initialize: "e66agent"
  its frontmatter hooks.SessionStart                       no                             markers/agent_hook
  its frontmatter mcpServers                               no                             markers/agent_mcp
.claude/output-styles/e66style.md (outputStyle)            yes                            init or initialize: "e66style"
CLAUDE.md                                                  not observable with no model   -
.claude/CLAUDE.md                                          not observable with no model   -
.claude/rules/x.md                                         not observable with no model   -
.claude/settings.json permissions.allow                    not observable with no model   -
ConfigChange hook written while idle (run A)               no                             markers/idle_configchange
SessionStart hook written while no process ran (B)         yes                            markers/restart_sessionstart
  (control) the old SessionStart hook, run B               yes                            markers/settings_sessionstart
settings.local.json apiKeyHelper (run C)                   yes                            markers/helper_apikey
settings.local.json awsAuthRefresh (run C)                 no                             markers/helper_aws_refresh
settings.local.json awsCredentialExport (run C)            no                             markers/helper_aws_export
settings.local.json gcpAuthRefresh (run C)                 no                             markers/helper_gcp_refresh
settings.local.json otelHeadersHelper (run C)              no                             markers/helper_otel
```
