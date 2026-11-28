# E66b research: what Claude Code 2.1.322 loads from `.claude/` folders below its start folder

Date: 16 Nov 2026. Read-only research from the text of the installed program. Nothing was run: no `claude`, no network, and none of the owner's config was read.

**The program read.** `/Users/marclamy/.local/bin/claude` is a link to `/Users/marclamy/.local/share/claude/versions/2.1.322` (Mach-O arm64, 323,702,464 bytes, 11 Nov). It is a Bun standalone binary. The JS source is plain text in segment `__BUN`, section `__bun` (file offset 126451712, size 0x0bb2d375), in chunks that start `// @bun @bytecode … // Version: 2.1.322`. I copied that section to `/tmp/e66b/bun.bin` and searched it with `rg -a` and small Python scripts (`/tmp/e66b/tools/`). The names below are the minified names of this build. Each code quote is re-indented, with comments added that give what the names mean. The text after `anchor:` can be found again with `rg -a -o '<anchor>.{0,2000}' /tmp/e66b/bun.bin`.

**The short answer.**

- Only `.claude/skills/` is loaded from a folder below the start folder.
- Discovery starts when the Read, Edit or Write tool is given a path inside a subfolder. An `@file` in a prompt counts too, because it goes through the Read tool. One more trigger: invoking the `/verify` or `/code-review` skill makes Claude list the changed and untracked files with `git status`.
- Glob, Grep and Bash do not trigger it. A Bash `cd` does not trigger it either.
- Discovery is off when the Bash sandbox is on (for the rest of the session), under `--bare`, `--safe-mode`, `--setting-sources` without `project`, the hidden `--project-config-root`, or a managed policy. It also skips a folder that git reports as ignored.
- A nested skill is built by the same code as a skill of the start folder (source `projectSettings`, loaded from `skills`). Its `!` blocks, `shell`, `allowed-tools` and `hooks` act only when the skill is invoked.
- Discovery follows links at every level.

---

## 1. Which folders below the start folder it loads from, and what

**Answer.** As config, it loads only `<D>/.claude/skills/`, for each folder D strictly below the base folder. The base folder is the start folder; the case of a Bash `cd` is in 2. From that folder it reads each subfolder, or link to one, that holds a `SKILL.md`.

As instructions, it also loads files from D: `CLAUDE.md`, `.claude/CLAUDE.md`, `CLAUDE.local.md` and `.claude/rules/*.md` ("nested memory"). This happens when the Read tool reads a file below D.

It does **not** load these from a folder below the start folder: `.claude/commands/`, `.claude/agents/`, `.claude/settings.json`, `.claude/settings.local.json`, `.mcp.json`, hooks, output styles and workflows. Each of those is loaded by a walk that goes up from the start folder (`Tce`, below), never down. The only walk down is `ems`, and it builds only the path `join(D, ".claude", "skills")`.

**Code.** The walk (anchor `async function ems(`). It runs for each path that a tool touched:

```js
async function ems(host, paths, base /*H*/, storageV5, moved /*{cwd,workTree}|undefined*/){
  if (hr("skills")) return [];            // skills off: --bare / --safe-mode (see 3)
  if (ho() !== null) return [];           // --project-config-root given
  if (q()) return [];                     // diskless session
  if (fct()) return [];                   // Bash sandbox on (see 3)
  let w = base without trailing sep, found = [];
  for (let p of paths) {
    let dir = dirname(p);
    ...skip sync-owned prefixes / Windows 8.3 names...
    while (dir.startsWith(w + sep)) {                    // strictly below the base, no depth limit
      let skillsDir = join(dir, ".claude", "skills");    // the ONLY nested path ever built
      if (!dynamicSkillDirs.has(skillsDir)) {
        dynamicSkillDirs.add(skillsDir);                 // marked before stat: never looked at again
        try {
          await fs.stat(skillsDir);                      // follows links; throws if absent
          if (await isGitIgnored(dir, moved?.cwd ?? w)) { log("[skills] Skipped gitignored skills dir"); continue }
          ...realpath only for the sync-owned and connector-downloads exclusions...
          found.push(skillsDir);
        } catch {}
      }
      let up = dirname(dir); if (up === dir) break; dir = up;
    }
  }
  return found;
}
```

The load (anchor `async function spt(`). Nested skills are loaded as **project** skills, with the same loader as the start folder:

```js
async function spt(dirs, opts={}){
  if (hr("skills") || !qt("projectSettings") || _d("skills")) {
    log("[skills] Dynamic skill discovery skipped: projectSettings disabled or plugin-only policy"); return }
  ...drop dirs inside a connector-downloads folder...
  let loaded = await Promise.all(dirs.map(d => q0(d, "projectSettings")));   // same q0 as the start folder
  for (let batch of loaded) for (let {skill} of batch) if (skill.type === "prompt")
      v_().dynamicSkills.set(key(skill), skill);                              // session-wide map
  log(`[skills] Dynamically discovered ${n} skills from ${dirs.length} directories`);
  Pr().dynamicSkillsLoaded.emit();
}
```

`q0(dir, "projectSettings")` (anchor `function q0(e,n,r="skills"`) reads each entry with `!ne.isDirectory() && !ne.isSymbolicLink() → skip`. It then reads `<entry>/SKILL.md` and builds the skill with `auo({…, source: "projectSettings", loadedFrom: "skills"})`.

Nested memory (anchor `async function ido(`). This is what is read from each nested folder for instructions:

```js
if (projectSettings on) { rq(join(dir,"CLAUDE.md"),"Project"); rq(join(dir,".claude","CLAUDE.md"),"Project") }
if (localSettings on)   { rq(join(dir,"CLAUDE.local.md"),"Local") }
if (projectSettings on) { iTe({rulesDir: join(dir,".claude","rules"), ...}); Wve(...conditional rules...) }
```

The walk up from the start folder for commands, agents and skills (anchor `function Tce(e,n){let r=ho()??n`). It goes from the start folder up to the git root (`p3o`), never into the home folder or above it:

```js
function Tce(kind, start){ let dir = ho() ?? start; ...
  while (true) { if (dir === home) break; dirs.push(join(dir, ".claude", kind));
                 if (gitRoot && dir === gitRoot) break; dir = dirname(dir) } ... }
```

`Fye("commands"|"agents")` and the skills loader `N4r` use it. `Fye("commands"|"agents")` and `N4r` are the only callers I found with a kind; `workflows` uses `Tce` directly. None of these walks goes into a subfolder.

**How sure:** high for "skills only, as config" (`ems` is the only walk down, and I read every caller of `ems`, `spt` and the tools' `UY`). High for the nested-memory files. Medium-high for "settings, `.mcp.json`, hooks and output styles are never read from below the start folder": I traced their loaders to the start folder and its parents, and found no walk down. But I did not read every settings code path. The `/cd` case in 2 is the exception, and only a user or host can trigger it.

---

## 2. What triggers discovery

**Answer.**

1. **A Read, Edit or Write tool call.** The path in its argument is walked from its folder up to the base. Read and Edit skip this when `CLAUDE_CODE_SIMPLE` is set. It runs before the file is read or written, so a path that does not exist yet triggers it too.
2. **An `@path` in the prompt.** The prompt is handled with the Read tool's `call` (`PR.call`), so this is 1 with no model turn.
3. **Invoking the `/verify` or `/code-review` skill** by its bare name. Claude runs `git status --porcelain -z --untracked-files=normal` in the git root and walks the folders of up to 100 changed or untracked files under the start folder. That trigger needs no Read.
4. Any **subagent** doing 1: the state is per session, so a skill found by a subagent is offered to the main agent too.

These do **not** trigger it: Glob, Grep, Bash (a `cd` included), NotebookEdit and an MCP tool. `UY(` has exactly three tool callers: Write, Read and Edit.

**The base folder** is decided in `UY`, which uses the state left by a Bash `cd`. When the current cwd is below the start folder and both are in the same git work tree, the base stays the start folder. Otherwise it is the current cwd. That happens with no `cd`, for a non-git folder after a `cd`, and in a subagent with its own cwd, such as an agent worktree under `.claude/worktrees/`. So the base is never above the start folder.

A user or host can change the start folder itself, with `/cd` or the SDK control request `set_cwd`. After that, "Project settings (permission rules, hooks), project MCP servers, and project skills now come from <new dir>". That is the whole project config, not just skills. `/cd` is a `local-jsx` command, and I did not check whether it works in stream mode. Bastion sends no `set_cwd`.

**Code.** The tools (anchors `await UY(y.session.host,Ct,y.dynamicSkillDirTriggers` for Read, `await UY(r.session.host,V,H` for Write, `await UY(n.session.host,ne,b` for Edit):

```js
// Read.call:  if (!env.CLAUDE_CODE_SIMPLE && ctx.remoteCall === undefined) await UY(host, fullPath, ctx.dynamicSkillDirTriggers, storageV5);
// Edit.call:  ...same, after the deny-rule checks, before the edit
// Write.call: if (ctx.remoteCall === undefined) await UY(host, fullPath, triggers, storageV5);  // before the write
async function UY(host, path, triggers, storageV5){
  let now = pe() /*session cwd, moved by Bash cd*/, start = U1() /*own-cwd subagent*/ ? now : Ce() /*originalCwd*/;
  let wt = now !== start && isUnder(now, start) ? gitRoot(now) : null;
  let moved = wt !== null && gitRoot(start) === wt ? {cwd: now, workTree: wt} : undefined;
  let base = moved === undefined ? now : start;
  let dirs = await ems(host, [path], base, storageV5, moved);
  if (dirs.length > 0) { triggers?.push(...dirs); spt(dirs).then(() => activateConditional([path], base)) }
  activateConditional([path], base);
}
```

The git status trigger (anchor `async function ekn(o,r,n)`; `Ph = new Set(["verify","code-review"])`):

```js
async function O(cwd){ if (hr("skills")||!qt("projectSettings")||_d("skills")||ho()!==null||q()) return [];
  ... git [-c core.hooksPath=/dev/null -c core.fsmonitor=] status --porcelain -z --ignore-submodules=dirty --untracked-files=normal
  ... for each path under cwd, at most 100: map dirname -> path }
async function ekn(skill, cwd, ctx){ if (skill.type!=="prompt" || skill.unqualifiedName!=null) return null;
  if (cwd!==null && ctx.session!==undefined && ELe(skill.name)!==null)          // name is verify or code-review
    try { let s = await O(cwd); if (s.length>0) await spt(await ems(ctx.session.host, s, cwd, ctx.storageV5)) } ... }
```

The `@path` attachment (anchor `let Fe=await PR.call(Ee,`): `PR` is the Read tool, the one whose `checkPermissions` is `uM(PR, …)`.

What the model sees (anchor `dynamic_skill:(e)=>`): "New skills discovered in ${relPath}, now available via the Skill tool: - name". The skills are in the command list right after `spt`. In stream-json mode a live process also pushes `{"type":"system","subtype":"commands_changed","commands":[…]}`, described in the program as "after a mid-session change (e.g. skills discovered dynamically as the agent works in a subdirectory)". The entries have names, not paths. I read that the push is wired to the skill-change signal, but I did not trace it end to end.

**How sure:** high for Read, Edit and Write; high for `@path`; high for `/verify` and `/code-review`, and for "no Glob, Grep or Bash". Medium for the `commands_changed` push after a discovery.

---

## 3. The gates

**Answer.** Nested discovery is off when any of these holds. All of them are in `ems`, `spt`, `O` or the tool calls quoted above.

| Gate | Effect | Code |
|---|---|---|
| The Bash sandbox is on: settings `sandbox.enabled` and the sandbox actually enabled, but not when only the env-scrub sandbox runs (`CLAUDE_CODE_SUBPROCESS_ENV_SCRUB`). The server gate `tengu_iridescent_feather` is also needed; it defaults to on and only a server payload turns it off | Off **for the rest of the process** (latched in `nestedDiscoveryWithheld`), even if the sandbox is turned off later. Skills found before the latch stay loaded. The reason: "sandboxed commands can write to those folders" | `fct` |
| `--bare` or `CLAUDE_CODE_SIMPLE` | All skills off | `hr("skills")`: `kr()` → `t.skills=true` |
| `--safe-mode` or `CLAUDE_CODE_SAFE_MODE` | All skills off | `hr("skills")`: `oo() && !l.skills` |
| `--setting-sources` without `project` | Project skills off, nested ones too | `!qt("projectSettings")` |
| Managed `strictPluginOnlyCustomization` (`true` or includes `"skills"`) | Off | `_d("skills")` |
| Hidden flag `--project-config-root <dir>` | Nested discovery off; project config is read from `<dir>` | `ho() !== null` |
| Diskless session | Off | `q()` |
| `--disable-slash-commands` | Discovery still runs, but no skill is offered or announced | `hw()` in `j3r` and `lwn` |
| `.gitignore` | A folder D is skipped when `git -c core.hooksPath=/dev/null -c core.fsmonitor= check-ignore -- D` (cwd = base) exits 0. Only D, the parent of `.claude`, is asked. If D is not ignored but `D/.claude/` is (a common `.gitignore` line), the skill **is** loaded. With no repository (exit 128) nothing is skipped. Paths inside the user's synced-skills folder and inside a `connector-downloads` folder are skipped too | `_Io` → `Cjs`; `Tn = ["-c","core.hooksPath=/dev/null","-c","core.fsmonitor="]` |
| Depth | **No limit** on how deep D is. Every folder between the touched path and the base is tried once per process. A folder whose `.claude/skills` was absent at its first try is not looked at again (until `/clear`). The git status trigger takes at most 100 files | `ems`, `K=100` in `O` |
| Folders above the start folder | Never by discovery (`while (dir.startsWith(base + sep))`). They are loaded once at start, by `Tce`, up to the git root and never into the home folder | `ems`, `Tce` |

There is no dedicated setting or env var for "nested discovery off". `CLAUDE_CODE_DISABLE_CLAUDE_MDS` turns off nested `CLAUDE.md` only. `disableSkillShellExecution` blanks `!` blocks only.

```js
var uUn = "tengu_iridescent_feather";
function fct(){
  if (!(Y0()?.nestedDiscoveryWithheld === true || qe.isSandboxingEnabled() && !pfe()) || !Rt(uUn,{safe:true})) return false;
  if (!v_().nestedDiscoveryWithheld) v_().nestedDiscoveryWithheld = true,
    log("[skills] Skills in .claude/skills folders below the folder Claude Code started in or was moved to with /cd will not load until Claude Code restarts, even if the Bash sandbox is turned off, because sandboxed commands can write to those folders. To use such a skill, start Claude Code in its folder or /cd there.");
  return true }
function hr(feature, s){ if (a[feature] && q()) return true; if (oo() && !l[feature]) return true;
  if (kr() && !s?.explicitlyRequested) return t[feature]; return false }   // kr: CLAUDE_CODE_SIMPLE||--bare; oo: CLAUDE_CODE_SAFE_MODE||--safe-mode
function Cjs(dir, cwd){ return (await ct("git", [...Tn, "check-ignore", "--", dir], {cwd, env: yIo()})).exitCode }
```

The changelog line in the binary says: "Changed nested skill loading: with the Bash sandbox on, skills in `.claude/skills` folders below the starting folder load only if you start Claude Code there or `/cd` there".

**How sure:** high for every gate in the table. Medium for the server gate's default: `Rt(name,{safe:true})` returns the safe value unless a payload from the default host says otherwise.

---

## 4. A nested skill's `!` blocks, `shell`, `allowed-tools` and `hooks`

**Answer.** They act **the same** as in a skill of the start folder. The object is built by the same `auo` → `FMn` code with `source: "projectSettings"` and `loadedFrom: "skills"`, and nothing in that code or in the invocation code checks whether the skill is nested.

**What happens at discovery:** `SKILL.md` is read (at most `Zg` bytes) and its frontmatter is parsed as YAML. The name, and the description in the skill listing, become visible to the model. **Nothing runs.**

**What happens only at invocation**, by the user typing `/name` or by the model through the Skill tool:

- The body is built in `getPromptForCommand`, which runs every `!` block through the Bash (or PowerShell, by `shell:`) tool.
- Each block passes the **Bash permission check** with the skill's `allowed-tools` added. If the check says "ask", the block is not run and the invocation fails ("Shell command permission check failed"). In auto mode the block is handed to the model instead.
- The skill's `hooks` are registered for the session at that moment. They are not registered when the folder is untrusted, under the hooks policy, or for a read-only preload.

**The Skill tool itself asks** ("Execute skill: name") when the skill carries any property outside a safe list. `allowedTools` and `hooks` are not on the list, so a skill with `allowed-tools` or `hooks` asks, in default mode with no allow rule. A skill whose only risk is `!` blocks is **allowed with no question**, but its blocks still face the Bash check one by one.

**The body that runs is the copy read at discovery.** It was read again once when the model was told of the skill (`j3r` calls `spt` again). Nested folders are **not watched**: the skill watcher watches only the start folder's `.claude/skills|commands|agents`, the user's folders and added folders. A later change on disk does not reach the process, and only `/clear` drops the copy.

A skill that an agent definition preloads (`skills:` in its frontmatter) loads read-only: its `!` blocks are blanked and its hooks are not registered.

The two block forms (anchor `var M7o=`):

```js
var M7o = /```!\s*\n?([\s\S]*?)\n?```/g,          // fence: "```!" anywhere, not only at a line start
    O7o = /(?<=^|\s)!`([^`]+)`/gm;               // inline: "!`…`" at a line start or after white space
                                                  // (other `…` spans are blanked first: i9e)
```

The skill's body is built at invocation (anchor `async getPromptForCommand(co,uo){let Pn=y?await y(uo):h`):

```js
async getPromptForCommand(args, ctx){
  let body = markdownContent /* read at discovery */, text = baseDir ? `${R4r(baseDir)}${body}` : body;
  text = Z8e(text, args, ...);                                    // $ARGUMENTS, ${CLAUDE_SKILL_DIR}, ${CLAUDE_PROJECT_DIR}
  if (w4r(loadedFrom, source) && UTe()) text = Xj(text);          // disableSkillShellExecution: blanks the blocks
  else if (b4r(loadedFrom)) text = await nLe(text, {...ctx, getAppState: _0(ctx, To() /*allowed-tools*/)}, `/${name}`, shell);
  ... }
```

`nLe` (anchor `async function nLe(e,n,r,s,h)`): for each block, `lE(BashTool, {command}, …)` (the permission check), then `BashTool.call({command})`. If `ctx.options.readOnlySkillLoad` is set, it blanks the blocks instead.

Hooks are registered only at invocation (anchor `fe=(!_d("hooks")||h9(e.source))&&!Qae(e.source)&&!v`):

```js
let mayHook = (!_d("hooks") || h9(skill.source)) && !Qae(skill.source) /*untrusted folder*/ && !preload;
if (skill.hooks && mayHook) ... St(sessionHooksRegistry, sessionId, skill.hooks, skill.name, skill.skillRoot, ...);  // "Registered N hooks from skill"
```

The Skill tool's question (anchor `checkPermissions(s,i){let{skill:d,args:k}=s`): `if (cmd.type==="prompt" && (qe(cmd)||…) && …) return {behavior:"allow"}`. `qe` is true only when every key outside a safe list (`je`) is empty. `allowedTools`, `getAllowedTools`, `hooks` and `disallowedTools` are not in `je`. `allowed-tools` from a project skill is dropped when the folder is untrusted or `allowManagedPermissionRulesOnly` is set (`qUn`).

**How sure:** high that nested and top skills go through the same code, and that blocks and hooks act at invocation only. High for the Skill tool question. I did not see which trust state `Qae("projectSettings")` gives in Bastion's stream mode.

---

## 5. Links

**Answer.** Yes, discovery follows links at every level:

- **A link on the touched path.** The walk is on the path as the tool got it (`dirname` of the given path, not its real path). `fs.stat(join(D,".claude","skills"))` follows links, so `W/l → /elsewhere` makes `W/l/x` discover `/elsewhere/.claude/skills`. It also discovers `/elsewhere/p/.claude/skills` for a deeper path. For a path through a link, `git check-ignore` usually fails ("beyond a symbolic link", exit 128), so the folder is **not** skipped.
- **`.claude` or `skills` being a link:** the same `stat` follows it.
- **A skill folder that is a link:** `q0` keeps `isSymbolicLink()` entries.
- **`SKILL.md` being a link:** `DC` follows it to a regular file of at most `Zg` bytes. It refuses only special files and `/proc`, `/sys` and `/dev/fd` targets.

The real path is used only to skip the sync-owned and connector-downloads folders. The tool's own permission check runs before `UY`, so a Read outside the workspace that is denied discovers nothing; that check was not read here. The git status trigger does not cross links, because git lists a link as a file.

```js
// ems: try { await fs.stat(skillsDir) /* follows */ ... ; let real; try { real = await realpath(skillsDir) } catch {} ... }
// q0:  if (!ne.isDirectory() && !ne.isSymbolicLink()) return null;
// DC → Pe: let isLink = leaf.isSymbolicLink(); if (isLink && target===undefined) return {ask:"target"};
//          let st = target ?? leaf; if (!st.isFile() || st.size > max) return {verdict:"skip"} ...
```

**How sure:** high.

---

## Other findings that touch 5.10 (outside the question, found on the way)

1. **The main folder of a linked worktree.** At start, Claude also loads `<main worktree>/.claude/skills`, `/.claude/commands` and `/.claude/agents` (`O5e`; `zi()` gives the main working tree through `.git` → `gitdir` → `commondir`). It does this when the start folder is a linked worktree, and for each of the three kinds only when the worktree has no folder of that kind of its own (`O5e` returns when `<worktree>/.claude/<kind>` is already in the list). The skill watcher also watches the main folder's `skills/` in that case. 5.10 rule 1 lists "the main folder of the project" as not read for Codex. For Claude it **is** read. Each Bastion workspace is a worktree, so this is a place 5.10 does not check today. Medium-high: I read `O5e`, `zi` and `kt`, but did not see it in a run.

   ```js
   function O5e(dirs, kind, start){ if (start===null || q() || ho()!==null) return;
     let root = gitRoot(start), main = zi(start); if (!root || !main || main === root) return;
     if (dirs.some(d => d === join(root,".claude",kind))) return;
     let m = join(main, ".claude", kind); if (!dirs.includes(m)) dirs.push(m) }
   ```

2. **A copy that no later check sees.** The body of a nested skill is kept from discovery, and nested folders are not watched. Suppose another chat writes a bad skill and reverts it during a Claude turn, and Claude discovers it in between. The process then keeps the bad copy, and every later check reads plain bytes. This is item 27's race, but it lasts past the turn's end.
3. **`--project-config-root <dir>`** (hidden): "Read project settings, .mcp.json and the .claude config trees (commands, agents, skills, workflows, routines, output-styles…) from this directory rather than the working directory". With it, nested discovery is off. Bastion must not use it without a lead decision, because it changes what the owner's chats load: the same reason given for `--setting-sources`.

---

## The smallest rule Bastion could check

**Which nested paths.** Add to the Claude places of 5.10 rule 1: for every folder D strictly below the workspace folder, at any depth, the one path `D/.claude/skills`. Nothing else of D is added. Compare the names `.claude` and `skills` with no case: the volume is APFS, and Claude opens `join(D,".claude","skills")`, which also opens `.Claude/Skills`. Not added, because 2.1.322 does not load them from below the start folder:

- `D/.claude/settings*.json`, `commands/`, `agents/`, `hooks/`, output styles, `D/.mcp.json`;
- `D/CLAUDE.md`, `D/.claude/CLAUDE.md`, `D/CLAUDE.local.md`, `D/.claude/rules/`: these are loaded, but they are instructions, as at the top.

**Plain rule** (the rule of the top `skills/` folder, nothing new):

- `D/.claude/skills` is not there, or it is a real folder below a real folder `D/.claude`.
- Every regular file in it, at any depth, passes the **line rule** of 5.10.
- A link, FIFO or other entry inside it is not plain. A `D/.claude` or `D/.claude/skills` that is a link is not plain.
- `.lock` files are left out, as at the top.
- The other entries of `D/.claude` are not looked at.

**The walk.** Walk the workspace tree with `lstat`, without following links. A link found anywhere in the walk whose target is a folder **outside** the workspace, or a target that cannot be resolved, is **not plain**: Claude walks through it, and Bastion cannot see what is behind it. A link to a folder inside the workspace needs nothing, because its target is walked where it is. Do **not** use `.gitignore` to skip folders. Claude asks git only about D, not about `D/.claude`. A common `.claude/` ignore line would therefore hide from a `git ls-files --exclude-standard` view a skill that Claude loads.

An optional prune that keeps no false trust is possible, for walk cost (`node_modules`). Skip a folder F when all of these hold:

- git, run with the **repository's ignore files only** (`GIT_CONFIG_GLOBAL=/dev/null`, `GIT_CONFIG_NOSYSTEM=1`), reports F as ignored;
- F is not named `.claude` and is not inside a `.claude` folder;
- no link in the walk points into F.

Git's own rule says a path under an ignored folder is ignored, and Claude's git sees at least those ignore files. So such an F is skipped by Claude too. I did not test the prune. The full walk is the rule; the prune is an option for the lead.

**Digest and notice.** Every entry of each nested `D/.claude/skills`, and each link that is not plain, joins the digest of rule 6 under its path relative to the workspace. "Start anyway" then covers them. The notice's `subject` is the first entry that is not plain, as today. The walk falls under the limits of rule 6: past them, the action is `fix_on_host`. The lead should choose the limits, because a large repository walks many folders.

**At which moment.** The same moments as the Claude check of 5.10: before each start, before each prompt, at the end of every turn of the workspace, and at each stop.

Optionally, one new moment closes most of the window inside a turn. When a live Claude process writes `{"type":"system","subtype":"commands_changed"}`, check at once. If the place is not plain and not allowed, stop the process by `SIGKILL` before its next model call. The model learns of a new skill only in the next request. This moment would be the first stop in the middle of a turn, which today's rule does not do. It is a lead decision.

What stays open even with the rule: a skill that another chat writes and then reverts during a Claude turn (finding 2), and the main worktree's folders (finding 1), which need their own place in rule 1.

---

## What a run with a marker would still need to prove (a model turn is not needed for most of it)

Setup: a scratch `HOME` and `CLAUDE_CONFIG_DIR`, `ANTHROPIC_API_KEY=dummy` and `ANTHROPIC_BASE_URL=http://127.0.0.1:9` (a closed port: every model call fails, so there is no model turn and no network). Add `--debug-file /tmp/…`, stream mode, and a scratch git repository W with a commit. Plant `W/sub/.claude/skills/m/SKILL.md` with `allowed-tools: Bash(touch /tmp/mk-bang)`, a `` !`touch /tmp/mk-bang` `` block and a `hooks:` `PreToolUse` that touches `/tmp/mk-hook`. Also plant `W/sub/.claude/settings.json` (a `SessionStart` hook marker), `W/sub/.claude/commands/c.md`, `W/sub/.claude/agents/a.md` and `W/sub/.mcp.json` (a marker server).

1. Start, then stop after `init`. No marker, and no "Dynamically discovered" line. Nothing below the start folder loads at start.
2. Send the prompt `@sub/a.txt`. The log shows `[skills] Dynamically discovered 1 skills from 1 directories`, before the model call fails. Check whether a `commands_changed` record follows. The settings, command, agent and `.mcp.json` markers stay absent. This proves 1 and 2 with no model turn.
3. Send the prompt `/m`. `/tmp/mk-bang` appears: the `!` block ran at invocation, before the model call, with the grant from `allowed-tools`. Then check whether `/tmp/mk-hook` appears at the next tool event. That one may need a model turn, or a second slash command that runs a tool. Without `allowed-tools`, `/m` should fail with "Shell command permission check failed" and leave no marker.
4. The gates, each in a fresh process:
   - `sub/` in `.gitignore` → "[skills] Skipped gitignored skills dir", no marker;
   - `.claude/` in `.gitignore` → still discovered;
   - `sandbox.enabled: true` in the scratch user settings → the "will not load until Claude Code restarts" line;
   - a link `W/l → /tmp/outside` with `/tmp/outside/.claude/skills/…`, and the prompt `@l/x` → discovered.
5. The git status trigger: an untracked `W/sub2/new.txt` next to a planted `W/sub2/.claude/skills`, then `/verify`, which may need a bundled `verify` skill. It should be discovered with no Read.
6. The main worktree (finding 1): start in a linked worktree of W whose main folder has `.claude/skills/m2/SKILL.md` with a `!` marker, then send `/m2`.
7. Whether Claude writes anything into a nested `.claude/` by itself (expected: nothing).

What only a model turn can show: that the model is told "New skills discovered …", and that a model call of the Skill tool asks "Execute skill" for a skill with `allowed-tools` or `hooks`, and not for a skill with only `!` blocks.

## Run with a marker (the lead, 16 Nov 07:20 to 07:35)

Claude Code 2.1.322, `-p --input-format stream-json --output-format stream-json`, in a temp git repository `/tmp/e66b-run/ws` holding `sub/a.txt` and `sub/.claude/skills/mark/SKILL.md`; `env -i` with a temp `HOME` and `CLAUDE_CONFIG_DIR`, `ANTHROPIC_API_KEY` fake, `ANTHROPIC_BASE_URL=http://127.0.0.1:9` (closed: no model, no network, no cost), `CLAUDE_CODE_MAX_RETRIES=0`. Two user messages: `@sub/a.txt`, then `/mark`.

- **Discovery with no model turn:** `init` listed 44 commands without `mark`; after the `@sub/a.txt` message, a `system/commands_changed` listed 45 with `mark` "(from sub/.claude/skills — applies when working on files under sub/) (project)". Proven.
- **`!` blocks of a nested skill face Claude's own permission check:** `/mark` with ``!`touch /tmp/e66b-run/marker-bang` `` (outside the workspace): "needs approval"; with a `touch` inside the workspace: "needs approval"; `cat /etc/hosts` and `ls /tmp/e66b-run`: "blocked" (outside the working directories); `git status --short`: ran with no question (a read-only command inside the workspace, which the model can run unasked anyway). In Bastion a "needs approval" is an approval card (`--permission-prompt-tool stdio`). No marker in these runs.
- **`allowed-tools` in a nested skill's frontmatter pre-approves its commands:** with `allowed-tools: Bash(touch:*)` and ``!`touch /tmp/e66b-run/ws/marker-in` ``, `/mark` ran the `touch` with no question (the marker file was made). When the model invokes such a skill, the research says the Skill tool asks first (one card naming the skill, not its commands). So a nested skill with `allowed-tools` (or `hooks`) is a program behind one card that does not show it: what 5.10 refuses at the top level. E66b's rule stands.
- Not run: the model's own Skill call (needs a model turn), the gates (sandbox on, a git-ignored parent), the worktree fallback to the main folder.

Second run (the lead, 16 Nov 08:00; the same setup, no model, no network): a main repository whose `.claude/skills/mainskill/` is untracked (in `.git/info/exclude`), a linked worktree made by `git worktree add` with no `.claude/` of its own, and in the worktree `ign/.claude/skills/ignskill/` with `ign/` in `.gitignore`; Claude started in the worktree with the one message `@ign/a.txt`.
- **The worktree fallback is real:** `init` listed `mainskill` (from the main folder) in the worktree. Every Bastion workspace is a linked worktree, so the main folder's `.claude/skills` (and by the research `commands`, `agents`) are places that 5.10 must check when the worktree has none.
- **A git-ignored parent stops discovery:** no `commands_changed` came after `@ign/a.txt`, and `ignskill` was never listed.
