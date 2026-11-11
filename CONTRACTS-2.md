# Pitwall: contracts of part 2

Date: 12 Nov 2026. Part 2 is projects, workspaces, organizations and GitHub logins, and the Keeper (IMPLEMENTATION.md section 11). This file, `proto/`, `engine/migrations/`, the signature files and the acceptance tests are the contracts of part 2. They rank as `CONTRACTS.md` does, and every rule of `CONTRACTS.md` still holds unless a line here says that it changes.

Only the lead changes this file, in a commit of its own. A builder reads the sections that its card names. Every number that code needs is in section 10. Section 12 lists what the lead decided here that ARCHITECTURE.md section 22 and the owner decisions B1 to B22 left open.

## 1. Words

| Word | Meaning |
|---|---|
| Project | One git repository, or one plain folder, on one host |
| Main folder | The folder of the project that the owner chose: the main clone. Its absolute path is `main_path`. It never leaves the engine |
| Workspace | One worktree of a project on one branch, in `<root>/w/<workspace_id>` |
| Organization | A named group of projects, for example "Work". It has a GitHub login and a git identity |
| GitHub login | A name plus one folder of `gh` on this host, `state/gh/<git_login_id>/` |
| Folder token | An opaque text that stands for one folder of the host. Only the engine that made it can read it |
| Project file | `pitwall.json` in the main folder: the settings that travel with the repository (section 4) |
| The store | The SQLite database of the engine, `state/pitwall.db` |
| Intent | A row of the store, written before the engine changes something on disk, and closed after |
| Keeper | A small process that keeps one duplicate of each PTY master, so a terminal lives through an engine restart (section 8) |
| Tools | The programs `git` and `gh` that the engine runs. In a test, `gh` is a script |

## 2. The store

`state/pitwall.db`, mode 0600. SQLite from the crate `rusqlite` with its bundled SQLite (3.51.3 or later, ARCHITECTURE.md section 4.5). The engine opens it with:

```
PRAGMA journal_mode = WAL;
PRAGMA synchronous = NORMAL;
PRAGMA foreign_keys = ON;
PRAGMA busy_timeout = 5000;
```

- The schema is the files `engine/migrations/NNNN_<name>.sql`, in the order of their number. `PRAGMA user_version` holds the number of the last file that ran. A start runs every file with a higher number, each in one transaction with its `user_version`.
- A database with a `user_version` above the last file of this build stops the engine with an error. The engine never changes a database that a newer build wrote.
- A file that ran once is never changed. A change of the schema is a new file.
- One connection, owned by one thread. Every call of the store is a short blocking call, run with `tokio::task::spawn_blocking` or on a thread of its own. No SQL is written outside the crate `pitwall-store`.
- Lists (`copy_list`, `shared_folders`, `rebuildable`) are JSON arrays of text in one column.
- Times are milliseconds since 1970 UTC. IDs are the IDs of CONTRACTS.md section 3.

The tables of `0001_part2.sql`:

| Table | Holds | Notes |
|---|---|---|
| `organization` | `organization_id`, `name`, `git_login_id`, `git_name`, `git_email`, `created_ms` | `name` is unique |
| `agent_account` | `account_id`, `organization_id`, `agent`, `name`, `position` | The order is `position`, from 0 |
| `git_login` | `git_login_id`, `name`, `created_ms` | `name` is unique. The login itself stays inside `gh` |
| `project` | `project_id`, `name`, `organization_id`, `kind`, `origin_url`, `main_path`, the five settings, `branch_prefix`, `created_ms` | `main_path` is unique. `name` is unique |
| `used_name` | `project_id`, `name` | Every workspace name that the project ever used, so a name comes back as `-2` |
| `workspace` | `workspace_id`, `project_id`, `name`, `branch`, `start_ref`, `state`, `step`, `error_code`, `error_message`, `port_base`, `setup_terminal_id`, `checkpoint_seq`, `created_ms` | `port_base` is unique when it is not 0 |
| `terminal` | `terminal_id`, `workspace_id`, `name`, `folder`, `cols`, `rows`, `created_ms`, `restarts`, `state`, `pid`, `pid_start` | What `state/engine.json` held, plus the process |
| `command_result` | `command_id`, `at_ms`, `result` | The stored results of CONTRACTS.md 8.1 |
| `intent` | `intent_id`, `kind`, `subject_id`, `step`, `created_ms`, `done_ms` | `done_ms` is NULL while the work runs |
| `engine` | `key`, `value` | `host_id`, `starts` |

Not in part 2: chats, checkpoints and usage. Part 3 adds them with its own migration.

**The first start.** A new store gets one organization with the name "Personal". A store with no organization cannot exist.

**The move from the state file (P2.3).** When `state/engine.json` exists and the store has no `host_id`, the engine copies the host ID, the start count, the terminals and the stored results into the store in one transaction, and then renames the file to `engine.json.moved`. From then on the engine never reads it again.

## 3. Data

The messages are in `proto/pitwall/v1/pitwall.proto`, under "part 2". This section says what the schema cannot.

### 3.1 Names

| Thing | Rule |
|---|---|
| Organization name, GitHub login name, project name | 1 to 64 characters after trimming. No control character, no `/`. Compared without case for "unique" |
| Project folder name (for clone and create) | `[A-Za-z0-9._-]{1,64}`, not `.` or `..`, not starting with `.` or `-` |
| Repository | `owner/name`, each part `[A-Za-z0-9._-]{1,100}` |
| Branch prefix | Empty, or at most 32 characters of `[A-Za-z0-9._/-]`, with no `..`, not starting with `-` or `/` |
| A path of `copy_list`, `shared_folders` and `rebuildable` | Relative, with `/` between its parts. Not empty, no part that is `..` or `.` or empty, no leading `/`, no control character, at most 255 bytes. A path that breaks this is refused with `INVALID_ARGUMENT` |
| Workspace name | A city of the list, lower case, `[a-z-]+`, with `-2`, `-3`, ... when it was used before in the project |

### 3.2 A project

- `kind` is `GIT` when the main folder holds a `.git` entry (a folder or a file), else `FOLDER`. It is set when the project is added and never changes.
- `origin_url` is what `git remote get-url origin` prints, or empty.
- The default settings: `base_branch` is the branch that `HEAD` of the main folder names at the time the project is added (`main` when it names none), `copy_list` is `[".env*"]`, `shared_folders` is `[]`, `setup_command` is empty, `rebuildable` is `[]`.
- A project of kind `FOLDER` has exactly one workspace. The engine makes it when the project is added: its folder is the main folder, it has no branch and no port block, and its state is `READY`. It has terminals. `create_workspace` for such a project is `FAILED_PRECONDITION`.

### 3.3 A workspace

States: `CREATING` → `READY`, or `CREATING` → `FAILED` → (`retry_workspace`) `CREATING`. The other four states of the schema belong to parts 6 and 8.

- The folder of a workspace is `<root>/w/<workspace_id>`. It is never sent to a client.
- `step` is the step that runs, or the step that failed.
- A workspace that failed keeps what the steps before made: its name, its worktree, its port block.

### 3.4 The environment of a workspace

Every process that the engine starts in a workspace (a terminal, the setup command, and from part 3 an agent) gets these variables, on top of the environment of CONTRACTS.md 7.1. The four names with `PITWALL_` are a contract with the projects of the owner.

| Variable | Value |
|---|---|
| `PITWALL_PORT` | The first port of the block of the workspace, as a decimal number |
| `PITWALL_WORKSPACE` | The name of the workspace, for example `caracas` |
| `PITWALL_PROJECT_ROOT` | The absolute path of the main folder |
| `PITWALL_BASE_BRANCH` | The base branch of the project |
| `GH_CONFIG_DIR` | `<root>/state/gh/<git_login_id>`, when the organization of the project has a login |
| `GIT_CONFIG_GLOBAL` | `<root>/state/gh/<git_login_id>/gitconfig`, when the organization has a login (section 7) |

A workspace of a project of kind `FOLDER` gets `PITWALL_WORKSPACE` (the project name) and `PITWALL_PROJECT_ROOT` only, plus the two of the login.

## 4. The project file

The owner asked for this on 11 Nov (note 37): the settings of a project also live in one file that is committed in the project, and the app edits it. Private settings stay in the engine.

**The file** is `pitwall.json` at the top of the main folder:

```json
{
  "version": 1,
  "baseBranch": "main",
  "copyList": [".env*"],
  "sharedFolders": ["data"],
  "setupCommand": "npm install",
  "rebuildable": ["dist"]
}
```

| Rule | |
|---|---|
| What is in it | The five settings of `ProjectSettings`. Nothing else is read |
| What stays in the engine | The name of the project, its organization, its branch prefix, its main path, and every login |
| Which copy counts | The file in the main folder, as it is on disk there. Not the copy of a workspace, and not a copy on a branch |
| When it is read | When a project is added, before each `create_workspace` and `copy_again`, at each `update_project`, and at each engine start |
| A key that is missing | Its default of section 3.2. Not the old value of the engine |
| A key that the engine does not know | Kept with its value when the engine writes the file. It comes after the known keys, in the order of the names |
| A file that cannot be read (not JSON, not an object, a wrong type, a path that breaks 3.1, `version` above 1) | The project keeps the last good values, `settings_source` is `FILE_BROKEN`, and `settings_error` says why in one line. `create_workspace` still works, with the last good values |
| No file | The values of the store. `settings_source` is `ENGINE` |
| `update_project` | Writes the file (a new file beside it, then a rename), with the keys in the order above and 2 spaces of indent, and a line end at the end. It also writes the values to the store. It makes the file when there is none. It never runs `git add` or `git commit`: the owner or an agent commits it |
| `settings_source` | `FILE` when `git status --porcelain -- pitwall.json` of the main folder prints nothing, `FILE_CHANGED` when it prints a line. A project of kind `FOLDER` with a file: `FILE` |
| A project of kind `FOLDER` | Has a project file like any other. Only `rebuildable` has a use for it in part 2 |
| Size | At most `PROJECT_FILE_MAX_BYTES`. A bigger file is "cannot be read" |

A new workspace gets `pitwall.json` through git when the file is committed, like every other tracked file. The engine never copies it.

## 5. Commands

Every rule of CONTRACTS.md section 8.1 holds. The results of these commands are stored for 7 days, because a second run would do harm: `open_project`, `clone_project`, `create_project`, `remove_project`, `create_workspace`, `retry_workspace`, `discard_workspace`, `copy_again`, `create_organization`, `create_git_login`. Not stored: `list_folder`, `list_repos`, `update_project`, `update_organization`, `check_git_login`.

A command that changes a project, a workspace, an organization or a login sends the matching `*_upserted` or `*_removed` event on the `host` stream.

A command that runs `git` or `gh` can take a long time. It does not hold the commands of other connections. Its limit is `TOOL_TIMEOUT`, or `CLONE_TIMEOUT` for `clone_project`. At the limit the tool and its whole process group are killed, and the answer is `TOOL_FAILED`.

### 5.1 The table

| Command | Does | Result | Errors |
|---|---|---|---|
| `list_folder` | Lists the folders inside the folder of the token. An empty token is the home folder | `folder` | `NOT_FOUND`: a token that this engine did not make, or a folder that is gone. `INVALID_ARGUMENT`: the folder cannot be read |
| `open_project` | Registers the folder as a project (3.2). For kind `FOLDER` it also makes the one workspace | `project` | `NOT_FOUND` (token, organization). `ALREADY_EXISTS`: a project has this main folder, or this name. `FAILED_PRECONDITION`: the folder is inside `<root>`, or iCloud syncs it (5.4) |
| `list_repos` | `gh repo list` with the login, at most `REPO_LIST_MAX` | `repos` | `NOT_FOUND` (login). `FAILED_PRECONDITION`: logged out. `TOOL_FAILED` |
| `clone_project` | `gh repo clone <repo> <projects folder>/<name>`, then as `open_project`. `<name>` is the part of `repo` after the `/` | `project` | `INVALID_ARGUMENT` (repo). `NOT_FOUND` (login, organization). `FAILED_PRECONDITION`: logged out. `ALREADY_EXISTS`: the folder exists. `TOOL_FAILED`: the folder that the clone began is removed |
| `create_project` | Makes `<projects folder>/<name>`, runs `git init -b main`, writes `README.md` with one line (`# <name>`), commits it. With a login: `gh repo create <name> --source . --push`, with `--private` or `--public`. Then as `open_project` | `project` | `INVALID_ARGUMENT` (name). `NOT_FOUND`. `FAILED_PRECONDITION`: logged out. `ALREADY_EXISTS`: the folder exists. `TOOL_FAILED`: when `gh repo create` fails the local folder stays, the project is registered with no origin, and the error says so |
| `update_project` | Section 4. Also the name, the organization and the branch prefix | `project` | `NOT_FOUND`. `INVALID_ARGUMENT` (3.1). `ALREADY_EXISTS` (name) |
| `remove_project` | Removes the record. No file is touched | `done` | `NOT_FOUND`. `FAILED_PRECONDITION`: a project of kind `GIT` that has a workspace |
| `create_workspace` | Section 6 | `workspace`, in `CREATING` | `NOT_FOUND` (project, the other workspace). `FAILED_PRECONDITION`: a project of kind `FOLDER`. `LIMIT_EXCEEDED`: `WORKSPACES_CREATING_MAX` workspaces of this host are in `CREATING` |
| `retry_workspace` | Runs the steps again, from the step that failed | `workspace`, in `CREATING` | `NOT_FOUND`. `FAILED_PRECONDITION`: not `FAILED` |
| `discard_workspace` | Section 6.4 | `done` | `NOT_FOUND`. `FAILED_PRECONDITION`: not `FAILED` |
| `copy_again` | Runs the step COPY again, and replaces the files that it copied before | `workspace` | `NOT_FOUND`. `FAILED_PRECONDITION`: not `READY`, or kind `FOLDER` |
| `create_organization` | A new organization with the ID of the client | `organization` | `INVALID_ARGUMENT` (ID, name). `ALREADY_EXISTS` (name, ID) |
| `update_organization` | Replaces the name, the login, the git identity and the list of accounts | `organization` | `NOT_FOUND` (organization, login). `INVALID_ARGUMENT`. `ALREADY_EXISTS` (name) |
| `create_git_login` | Section 7 | `git_login`, `LOGGED_OUT`, with `terminal_id` | `INVALID_ARGUMENT`. `ALREADY_EXISTS` (name) |
| `check_git_login` | Asks `gh` again (section 7) | `git_login` | `NOT_FOUND` |
| `open_terminal` with `workspace_id` | A terminal in the folder of the workspace, with the environment of 3.4 | `terminal` | `NOT_FOUND`. `FAILED_PRECONDITION`: the workspace has no folder yet (before the end of the step WORKTREE). `INVALID_ARGUMENT`: more than one of `folder`, `workspace_id`, `folder_token` |
| `open_terminal` with `folder_token` | A terminal in that folder | `terminal` | `NOT_FOUND` (token) |

The projects folder of a host is `~/Documents/Code` when that folder exists, else `~/Code`, which the engine makes at the first clone or create. One setting of the engine can name another one: the line `projects_folder` of `state/settings.json`.

### 5.2 Folder tokens

- A token is 32 random bytes as 64 hex characters. The engine keeps a table from token to absolute path in memory.
- The same folder gets the same token again while the engine runs.
- The table holds at most `FOLDER_TOKENS_MAX` entries. Above that the oldest are dropped. A dropped token, a token of another engine and a token from before a restart all answer `NOT_FOUND`: the client lists again from the top.
- A token carries no right by itself. It only stands for a path that the engine showed to this user before.
- `list_folder` lists folders only, not files. It leaves out names that start with a dot, and it follows no symbolic link: a link to a folder is listed as a folder and resolved only when its token is used. The entries are sorted by name, without case. At most `FOLDER_LIST_MAX` entries: more is cut, never an error.
- `crumbs` holds the names from the top down. For the home folder of `marc` it is `["Users", "marc"]`. A client shows them. It never joins them into a path and never sends them back.

### 5.3 The leak test

No typed field of a message from the host holds an absolute path of the host. The test (card P2.9) runs the full set of commands of this section against an engine whose root, home folder and projects folder are under a folder with a random name, records every frame from the host, decodes it, and fails when any string field of any message holds that random name. Free text is excluded by name: `Error.message`, `Project.settings_error`, `GitState.fetch_error`, `TerminalInfo.title` and the terminal bytes. `TerminalInfo.folder` is the one field of part 1 that holds a path (CONTRACTS.md section 13, item 9). From part 2 it is empty for a terminal that was opened with `workspace_id` or `folder_token`.

### 5.4 Folders that are refused

`open_project`, `clone_project` and `create_project` refuse a main folder that iCloud syncs (ARCHITECTURE.md section 4.4). The check, on macOS only: the resolved path is inside `~/Library/Mobile Documents`, or it is inside `~/Documents` or `~/Desktop` while `defaults read com.apple.finder FXICloudDriveDocuments` or `FXICloudDriveDesktop` prints 1 for that folder. The error is `FAILED_PRECONDITION` and names the setting to switch off. They also refuse a folder inside the root of the engine.

## 6. Create a workspace

`create_workspace` checks its arguments, makes the workspace row in `CREATING` with the step `NAME`, writes an intent `create_workspace` for it, answers, and then runs the steps as a task of the engine. Each step first writes its number into the workspace row and into the intent, and sends `workspace_upserted`. A step that fails sets `FAILED` with the error, and closes the intent.

Workspaces of the same project run the steps NAME and WORKTREE one after the other, because git locks the repository. Every other step of one workspace runs beside the steps of the others.

### 6.1 The steps

| # | Step | Does | Fails with |
|---|---|---|---|
| 1 | `NAME` | Picks the name and the branch (6.2). Writes both into the row, and the name into `used_name` | `INTERNAL` only |
| 2 | `WORKTREE` | Finds the start (6.3). `git fetch origin <start>` when the project has an origin (a fetch that fails is not an error when the start exists in the clone: the step goes on, and the engine log says so). Then `git worktree add --relative-paths -b <branch> <root>/w/<id> <start_ref>` in the main folder | `TOOL_FAILED`. `NOT_FOUND`: the start does not exist |
| 3 | `COPY` | The copy list (card W2): each file of the main folder that matches a pattern of `copy_list` is copied to the same relative path of the worktree | `INTERNAL` (a file that cannot be read or written) |
| 4 | `SHARED` | The shared folders (card W3) | `FAILED_PRECONDITION`: git tracks the path. `INTERNAL` |
| 5 | `CONTEXT` | Makes `.context/` in the worktree, and adds the line `.context/` to the exclude file (6.5) | `INTERNAL` |
| 6 | `PORTS` | Takes the first free block of `PORT_BLOCK` ports from `PORT_FIRST` up: the lowest multiple that no workspace of this host has, except workspaces in `ARCHIVED` and `MOVED`. Writes `port_base` | `LIMIT_EXCEEDED`: no block is left under `PORT_LAST` |
| 7 | `SETUP` | When `setup_command` is not empty: opens a terminal with the name "Setup" in the worktree, with the environment of 3.4, and types the command and a line end into the login shell. The step does not wait for the command | `SPAWN_FAILED` |
| | | The state becomes `READY`. The intent is closed | |

- The setup command runs in the login shell of the owner, as if he typed it. So a command that fails shows in that tab and does not change the state of the workspace (ARCHITECTURE.md 22.2, step 7).
- Each step can run a second time with no harm: a retry starts at the step that failed. `WORKTREE` on a retry first removes a worktree folder that the failed try left (`git worktree remove --force`, then `git worktree prune`), and uses `-B` when the branch was made by that try.
- "Free port" means free in the store. The engine does not look at what listens.

**The copy list (step 3).**

- A pattern is a path of 3.1 in which `*` stands for any run of characters except `/`, and `?` for one. No other sign is special. A pattern with no `/` matches a file name in any folder of the main folder. A pattern with a `/` matches from the top of the main folder.
- Only plain files are copied. A folder is never copied as a whole, and a symbolic link is never copied and never followed.
- The search does not go into `.git`, into a shared folder, or into a folder whose name is in the rebuildable list (the default list of ARCHITECTURE.md 22.6 plus `rebuildable`).
- A file is not copied when git tracks its path in the worktree (`git ls-files --error-unmatch`).
- A file is not copied when its path in the worktree exists already. `copy_again` is the exception: it replaces a file that is there, but still never a tracked one.
- The copy keeps the mode of the file. Folders that are missing in the worktree are made.
- At most `COPY_FILES_MAX` files and `COPY_FILE_MAX_BYTES` for one file. A bigger file is left out, and the engine log names it. More files is an error.

**The shared folders (step 4).** For each entry of `shared_folders`:

1. The real folder is `<main folder>/<entry>`. The engine makes it when it is missing. When that path exists and is not a folder: `FAILED_PRECONDITION`.
2. When git tracks `<entry>` or anything under it in the worktree: `FAILED_PRECONDITION`, and the message names the path.
3. When `<worktree>/<entry>` exists as a real folder with nothing in it, it is removed. With something in it: `FAILED_PRECONDITION`.
4. A symbolic link `<worktree>/<entry>` that points at the real folder, as an absolute path. A link that is there already and points there is left alone.
5. The line `/<entry>` in the exclude file (6.5), with no slash at the end, because git sees a link as a file.

### 6.2 The name

- The list is `engine/work/src/cities.txt`: 250 lines, one city each, lower case ASCII, `[a-z-]+`, 3 to 16 characters, no line twice, in the order of the alphabet. It was written for this product from public data.
- The engine picks one line at random, with the same chance for each.
- When the project used that name before (`used_name`), or a branch `<prefix><name>` exists in the clone or on origin (`git show-ref` on `refs/heads/` and `refs/remotes/origin/`), the engine tries `<name>-2`, then `-3`, up to `-99`. Then it picks another city. After `NAME_TRIES` cities: `INTERNAL`.
- The branch is `<branch_prefix><name>`.
- No request to a model names anything.

### 6.3 The start

| `start` | `start_ref` | Fetch |
|---|---|---|
| None | `origin/<base_branch>` with an origin, else `<base_branch>` | `git fetch origin <base_branch>` |
| `branch` | `origin/<branch>` with an origin, else `<branch>` | `git fetch origin <branch>` |
| `pull_request` | `FETCH_HEAD` at the time of the fetch, written into `start_ref` as the commit ID | `git fetch origin pull/<n>/head`. With no origin: `FAILED_PRECONDITION` |
| `workspace_id` | The branch of that workspace | None |

### 6.4 Discard

`discard_workspace` is the one command of part 2 that removes work, and only work of a creation that failed. It runs `git worktree remove --force` on the folder when it exists, then `git worktree prune`, frees the port block and removes the row. The branch stays, and no remote branch is touched. The name stays in `used_name`. A workspace in `READY` cannot be removed in part 2: archive and delete are part 6.

### 6.5 The exclude file

`<common git folder>/info/exclude` of the project (`git rev-parse --git-common-dir` in the main folder). The engine adds a line only when the file does not have that exact line, and it keeps every other line. It writes a new file beside it and renames it. The `.gitignore` of the project is never touched.

### 6.6 At an engine start

1. Each workspace in `CREATING` becomes `FAILED` at the step of its row, with `INTERNAL` and the message "the engine stopped during this step". Its intent is closed. The owner sends `retry_workspace`.
2. Orphans: each folder of `<root>/w/` with no workspace row, and each workspace row in `READY` whose folder is missing, is written to the engine log as a warning and shown by `pitwall doctor` in the check `workspaces`. Nothing is deleted.
3. The Keeper: section 8.4.

## 7. GitHub logins

- `create_git_login` makes `state/gh/<git_login_id>/` with mode 0700 and the file `gitconfig` in it, and opens a terminal with the name "GitHub login" in the home folder, with `GH_CONFIG_DIR` set to that folder. The owner types `gh auth login` there. It is the flow of the vendor. The engine reads no token and writes none.
- `check_git_login` runs `gh auth status --hostname github.com` with `GH_CONFIG_DIR` set. Exit status 0: `LOGGED_IN`, and `account` is the name after "account " in what it printed. Else `LOGGED_OUT`. The engine also checks when the terminal of the login ends, and at each start.
- **`gitconfig`**, written again at each `update_organization` that names this login and at each start:

  ```
  [include]
      path = <home>/.gitconfig
  [user]
      name = <git_name of the organization>
      email = <git_email of the organization>
  [credential "https://github.com"]
      helper =
      helper = !gh auth git-credential
  ```

  The `[user]` block is left out when both values are empty, and one line of it when one is empty. The include comes first, so the lines after it win. When two organizations share one login, the identity is the one of the organization that was updated last: the app says so in the settings of the organization.
- A value of `git_name` or `git_email` with a line end or a control character is `INVALID_ARGUMENT`. The engine writes the values with the quoting of git config (a `"` and a `\` get a `\` before them, and the value stands in quotes).
- Every tool that the engine runs for a project (`git fetch`, `gh repo clone`, ...) gets `GH_CONFIG_DIR` and `GIT_CONFIG_GLOBAL` of the login of the organization of that project, and `GIT_TERMINAL_PROMPT=0`.
- A login belongs to one host.
- Not tested until the home Mac has two logins: ARCHITECTURE.md section 17, item 20.

## 8. The Keeper

ARCHITECTURE.md section 4.2. Test D5 proved the mechanism on 11 Nov under two LaunchAgents: 21 planned restarts with no lost byte, and 20 restarts with `kill -9` (`tests/d5/keeper-under-launchd.sh`).

### 8.1 The process

- The Keeper is the same program as the engine: `pitwalld --role keeper --root <dir>`. One fixed path and one signature for both.
- It listens on `state/keeper.sock`, mode 0600. It never reads or writes a PTY, opens no other file, and has no network.
- On macOS it is its own LaunchAgent: `dev.pitwall.keeper` for the stable engine of a host, `dev.pitwall.keeper.test` for the test engine, `dev.pitwall.local.keeper` for the Local engine of the app. `deploy/keeper.plist.template` has `KeepAlive` true and `AbandonProcessGroup` true.
- The deploy script starts the Keeper when it does not run, and never restarts one that runs. `deploy-host.sh --restart-keeper` does, and it says first that every terminal of that engine ends.
- A new build of the Keeper starts to run only at the next login or with `--restart-keeper`. So the wire format of 8.2 has a version, and an engine works with a Keeper of an older build.
- An engine that finds no `state/keeper.sock`, or gets no answer there in `KEEPER_WAIT`, runs as in part 1: its terminals end with it, and a start gives each one a new shell (CONTRACTS.md 7.7). The engine log says which of the two it is, and `welcome.features` holds `keeper` only with a Keeper.
- On Linux the Keeper is the same program. Its service file is part 8.

### 8.2 The wire

One connection carries requests one after the other. The engine keeps one connection open for as long as it runs. Numbers are big-endian.

```
request:   "PWK" 0x01 | op (1 byte) | id length (1 byte) | id bytes
response:  "PWK" 0x01 | status (1 byte) | count (2 bytes) | count times (id length (1 byte) | id bytes)
```

| Op | Name | Request | Response |
|---|---|---|---|
| 1 | `put` | An ID, and one descriptor as `SCM_RIGHTS` with the first byte | `ok`. The Keeper holds the descriptor under that ID. A second `put` of an ID replaces the first, and the old descriptor is closed |
| 2 | `take` | An ID | `ok`, and a duplicate of the descriptor as `SCM_RIGHTS` with the first byte. The Keeper keeps its own. `missing` when it has none |
| 3 | `drop` | An ID | `ok`, also when it has none. The Keeper closes its descriptor |
| 4 | `list` | No ID (length 0) | `ok`, `count`, and the IDs in the order of their bytes |

- Status: 0 `ok`, 1 `missing`, 2 `bad` (an unknown op, a `put` with no descriptor, an ID that is empty or longer than 64 bytes), 3 `full` (the Keeper holds `KEEPER_MAX` descriptors).
- A request with another fourth byte than `0x01` gets one response with status `bad` in the format of version 1, and the Keeper closes that connection.
- A descriptor that arrives with a request that takes none is closed at once.
- The Keeper serves several connections. It handles the requests of all of them one at a time.
- The Keeper does not check what a descriptor is. It ends only by a signal. On SIGTERM it closes everything and ends with status 0.

### 8.3 The engine with a Keeper

- **Open.** After a terminal starts, the engine sends `put` with a duplicate of the PTY master, before it reads the first byte. A `put` that fails (`full`, or no Keeper) leaves the terminal as a terminal of part 1, and the engine log says so.
- **The process.** The store holds the process of the terminal as its ID plus its start time (`pid`, `pid_start`).
- **Close and exit.** When a terminal ends or is closed, the engine sends `drop`.
- **The Keeper dies.** The engine sees its connection close. It connects again every `KEEPER_RETRY` and, when it is back, sends `put` for every terminal that runs.
- **The planned stop** (SIGTERM, SIGINT, the end of `--with-parent`) with a Keeper: the engine sends `goodbye`, stops reading every PTY, writes every byte that it read to the logs with the clean-stop marker, writes the store, and ends. It sends no signal to a terminal. Without a Keeper it stops every terminal, as in part 1.
- **`close_terminal`** runs the stop sequence as before.

### 8.4 Adoption, at an engine start

For each terminal of the store in the state `running`, in this order (ARCHITECTURE.md 4.2):

1. `take`. `missing`, or no Keeper: the terminal gets a new shell, as in part 1 (CONTRACTS.md 7.7).
2. Read the master until a read would block. These bytes are output like any other: they go to the log.
3. Check the process: the ID of the store still has the start time of the store.
   - It runs: the terminal goes on. After a planned stop (the log has its clean-stop marker) the epoch and the offsets go on, so a viewer resumes with a `delta`. After a crash (no marker) the terminal gets a new epoch and a gap mark in its log, and the engine changes the PTY size by one row and back after `REDRAW_PAUSE`, so a full-screen program draws again.
   - It is gone: the terminal is `EXITED` with the exit status `unknown`, and the engine sends `drop`.
4. The screen model is made again from the end of the log, as in CONTRACTS.md 7.7, step 2. No restart notice is written for a terminal that goes on.

Then the engine asks `list` and sends `drop` for every ID that the store does not have as a running terminal. A leaked descriptor would use up the PTYs of the whole Mac.

- **The exit of an adopted process.** The engine is not its parent, so it gets no exit status. It sees the end when a read of the master answers the end of the file or `EIO` and the process of the store is gone. The exit status is `unknown`. A terminal that the engine started itself in this run has its real status, as before.
- **Input and resize** of an adopted terminal work on the descriptor from the Keeper, as on one that the engine opened.

### 8.5 Test 5

`tests/keeper/test5.sh`, run by the lead on the laptop under LaunchAgents with labels that end in `.test`:

1. 20 planned restarts of the engine while a shell prints at full speed: the log holds every line one time, and a viewer that was connected resumes each time with a `delta`.
2. 20 restarts with `kill -9`: the shell is the same process at the end, each restart made a new epoch and a gap mark.
3. A shell that exits while the engine is down shows `EXITED` with the status `unknown`.
4. After every terminal is closed, `list` of the Keeper is empty.

## 9. The `git:` stream

`git:<workspace_id>` carries one `GitState`. It follows the rules of the `host` stream (CONTRACTS.md 6.4): a subscribe is always answered with `resume_reset` and the reason `SNAPSHOT_ONLY`, here with a `GitReset`, and each change is one `git_event` with the whole new state and `seq + 1`.

- `behind` and `ahead` come from `git rev-list --left-right --count origin/<base_branch>...HEAD` in the worktree. With no origin, both are 0.
- The engine runs `git fetch origin` for a project when a client subscribes to a `git:` stream of one of its workspaces and the last fetch is older than `FETCH_INTERVAL`, and then every `FETCH_INTERVAL` while at least one such subscription is open. One fetch for a project at a time.
- The state is computed again after each fetch, and when a client subscribes.
- A fetch that fails sets `fetch_error` to the last line that git printed. The numbers stay the old ones.
- Errors of the subscribe: `NOT_FOUND` for no such workspace, `FAILED_PRECONDITION` for a workspace of a project of kind `FOLDER` or one with no worktree yet.

## 10. Limits

The Rust names are in `engine/core/src/limits.rs`. All come from the lead (section 12), except where the last column names ARCHITECTURE.md.

| Name | Value | What | From |
|---|---|---|---|
| `PORT_FIRST` | 41000 | The first port of the first block | A 22.2 |
| `PORT_BLOCK` | 10 | Ports in the block of one workspace | A 22.2 |
| `PORT_LAST` | 65529 | The last port that a block may hold | L |
| `CITY_COUNT` | 250 | Lines of the city list | A 22.2 |
| `NAME_TRIES` | 50 | Cities that the name step tries | L |
| `WORKSPACES_CREATING_MAX` | 16 | Workspaces of one host in `CREATING` at one time | L |
| `COPY_FILES_MAX` | 1,000 | Files that one copy step copies | L |
| `COPY_FILE_MAX_BYTES` | 10,485,760 (10 MiB) | One file of the copy list | L |
| `PROJECT_FILE_MAX_BYTES` | 65,536 | `pitwall.json` | L |
| `FOLDER_TOKENS_MAX` | 10,000 | Folder tokens in memory | L |
| `FOLDER_LIST_MAX` | 2,000 | Entries of one `list_folder` | L |
| `REPO_LIST_MAX` | 1,000 | Repositories of one `list_repos` | L |
| `TOOL_TIMEOUT` | 120 seconds | One run of `git` or `gh` | L |
| `CLONE_TIMEOUT` | 1,800 seconds | `gh repo clone` | L |
| `TOOL_OUTPUT_MAX_BYTES` | 65,536 | What the engine keeps of the output of a tool. The end is kept | L |
| `FETCH_INTERVAL` | 600 seconds | Between two fetches of a project | A 22.5 |
| `KEEPER_MAX` | 1,024 | Descriptors that the Keeper holds | L |
| `KEEPER_ID_MAX` | 64 bytes | An ID in a Keeper request | L |
| `KEEPER_WAIT` | 2 seconds | The engine waits this long for an answer of the Keeper | L |
| `KEEPER_RETRY` | 1 second | Between two tries to reach a Keeper that died | L |

## 11. Paths on disk

Added to CONTRACTS.md section 9.1:

```
<root>/
  w/<workspace_id>/           the worktree of one workspace (mode 0755, as git makes it)
  state/
    pitwall.db                the store, with pitwall.db-wal and pitwall.db-shm
    settings.json             settings of this engine: {"projects_folder": "<path>"}. Optional
    keeper.sock               the socket of the Keeper
    keeper.log                the log of the Keeper
    gh/<git_login_id>/        GH_CONFIG_DIR of one login (mode 0700), with `gitconfig`
    engine.json.moved         the state file of part 1, after the move to the store
```

`pitwall doctor` gets three checks: `store` (the database opens and its version is the one of this build), `keeper` (the Keeper answers `list`, and the detail shows how many descriptors it holds), and `workspaces` (no orphan of 6.6).

The command line: `pitwalld --role keeper --root <dir>`.

## 12. What the lead decided in P2.0

The plan left these open. The owner can change any of them. Each change is one contract commit.

1. **The project file is `pitwall.json` at the top of the main folder, and the copy in the main folder is the one that counts** (section 4). A workspace on a branch with another `pitwall.json` does not change the settings of the project. Reason: one truth, and the owner sees it in the folder that he chose. The other choice was the file of the start branch at each creation.
2. **A key that the file does not have takes its default, not the value of the engine.** So the file alone says what a project does, for everyone who has the repository.
3. **The engine writes `pitwall.json` and never commits it.** The app shows "not committed" (`FILE_CHANGED`).
4. **The branch prefix is private** (in the engine), although decision B6 names it for a team repository: it belongs to the person, not to the repository.
5. **An organization is a record of one host, with an ID from the client.** The same organization on two hosts has the same ID, and the app makes it on each host. The default host of an organization is data of the app, not of an engine.
6. **The accounts of an organization are stored with their order and nothing more** in part 2. No process gets a variable from them before part 3.
7. **Folder tokens are random and live in memory.** They end with the engine. No secret and no signing is needed.
8. **A port is "free" when no workspace of the store has it.** The engine does not probe what listens.
9. **`discard_workspace` exists, for a workspace in `FAILED` only.** A `READY` workspace cannot be removed before part 6 has archive and delete.
10. **The setup command is typed into the login shell of a "Setup" terminal,** and the step does not wait for it. So the owner sees it and can type into it, and a setup that fails does not block the workspace (ARCHITECTURE.md 22.2, step 7).
11. **The Keeper is the program `pitwalld` with the role `keeper`,** not a second program: one fixed path and one signature.
12. **An adopted process that ends has the exit status `unknown`,** also when the engine runs at that moment. ARCHITECTURE.md 4.2 wants a kqueue process event for the status. That needs code that is not allowed without `unsafe`, for a number that the app only shows. Add it when a status of an adopted shell matters.
13. **Adoption needs one `unsafe` line** (`tokio::io::unix::AsyncFd::register`, or `pty_process::Pty::from_fd`): tokio has no safe way to watch a descriptor that it did not open. Test D5 showed it. It is allowed in the one file of the Keeper client, with its reason.
14. **A terminal that goes on after a planned restart keeps its epoch.** A viewer resumes with a `delta`, and sees no mark. After a crash it gets a new epoch and a gap mark.
15. **The store holds no chats yet.** IMPLEMENTATION.md P2.2 names them. Their columns come from the event model of part 3, so their table comes with P3.0.
16. **`open_terminal.folder` (a typed path) stays** for the tool `pitwall` on the local socket. The app uses `workspace_id` and `folder_token` from part 2. CONTRACTS.md section 13, item 12 still says when the path of the tool must close.
17. **The projects folder** is `~/Documents/Code` when it exists, else `~/Code`, or the line `projects_folder` of `state/settings.json`. No command sets it in part 2.
18. **The iCloud check** of section 5.4 is the Finder setting plus the path. ARCHITECTURE.md section 17, item 19 called it "not designed".
19. **`create_project` with a login that fails at GitHub keeps the local project.** The owner has a folder with git and a first commit, and the error says that the repository was not made.
20. **The `git:` stream fetches only while a client watches,** and at a subscribe when the last fetch is old. ARCHITECTURE.md 22.5 says "when a workspace opens, and every 10 minutes while a client is connected".
