# Bastion: contracts of part 2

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
| Project file | `bastion.json` in the main folder: the settings that travel with the repository (section 4) |
| The store | The SQLite database of the engine, `state/bastion.db` |
| Intent | A row of the store, written before the engine changes something on disk, and closed after |
| Keeper | A small process that keeps one duplicate of each PTY master, so a terminal lives through an engine restart (section 8) |
| Tools | The programs `git` and `gh` that the engine runs. In a test, `gh` is a script |

## 2. The store

`state/bastion.db`, mode 0600. SQLite from the crate `rusqlite` with its bundled SQLite (3.51.3 or later, ARCHITECTURE.md section 4.5). The engine opens it with:

```
PRAGMA journal_mode = WAL;
PRAGMA synchronous = NORMAL;
PRAGMA foreign_keys = ON;
PRAGMA busy_timeout = 5000;
```

- The schema is the files `engine/migrations/NNNN_<name>.sql`, in the order of their number. `PRAGMA user_version` holds the number of the last file that ran. A start runs every file with a higher number, each in one transaction with its `user_version`.
- A database with a `user_version` above the last file of this build is used as it is when every newer file only adds, and stops the engine with an error otherwise (2.1). The engine never changes a database that a newer build wrote.
- A file that ran once is never changed. A change of the schema is a new file. `0001_part2.sql` is frozen from the first deploy of part 2 (12 Nov 2026) on.
- One connection behind one lock. Every call of the store is a short blocking call. Async code may make it directly, with the lock held for that one call and never across an `await`. That is the exception to rule 9 of AGENTS.md for the store. No SQL is written outside the crate `bastion-store`.
- Lists (`copy_list`, `shared_folders`, `rebuildable`) are JSON arrays of text in one column.
- Times are milliseconds since 1970 UTC. IDs are the IDs of CONTRACTS.md section 3.

The tables of `0001_part2.sql`:

| Table | Holds | Notes |
|---|---|---|
| `organization` | `organization_id`, `name`, `git_login_id`, `git_name`, `git_email`, `created_ms` | `name` is unique. "Unique" for a name in this table and the next ones is without the case of the letters A to Z only (`COLLATE NOCASE` of SQLite) |
| `agent_account` | `account_id`, `organization_id`, `agent`, `name`, `position` | The order is `position`, from 0 |
| `git_login` | `git_login_id`, `name`, `created_ms` | `name` is unique. The login itself stays inside `gh` |
| `project` | `project_id`, `name`, `organization_id`, `kind`, `origin_url`, `main_path`, the five settings, `branch_prefix`, `created_ms` | `main_path` is unique. `name` is unique |
| `used_name` | `project_id`, `name` | Every workspace name that the project ever used, so a name comes back as `-2` |
| `workspace` | `workspace_id`, `project_id`, `name`, `branch`, `start_ref`, `state`, `step`, `error_code`, `error_message`, `port_base`, `setup_terminal_id`, `checkpoint_seq`, `created_ms` | `port_base` is unique when it is not 0 |
| `terminal` | `terminal_id`, `workspace_id`, `name`, `folder`, `folder_private`, `git_login_id`, `cols`, `rows`, `created_ms`, `restarts`, `state`, `pid`, `pid_start` | What `state/engine.json` held, plus the process. `folder_private` is 1 for a terminal that was opened with a folder token: its `folder` is kept for a new shell and never sent. `git_login_id` is set for the terminal of a GitHub login, so a new shell gets its `GH_CONFIG_DIR` again |
| `command_result` | `command_id`, `at_ms`, `result` | The stored results of CONTRACTS.md 8.1 |
| `intent` | `intent_id`, `kind`, `subject_id`, `step`, `created_ms`, `done_ms` | `done_ms` is NULL while the work runs. Part 2 writes one kind, `create_workspace` (section 6) |
| `engine` | `key`, `value` | `host_id`, `starts` |

Not in part 2: chats, checkpoints and usage. Part 3 adds them with its own migration.

**The first start.** A new store gets one organization with the name "Personal" and the fixed ID `00000000-0000-4000-8000-000000000001`, so that it is the same organization on every host (section 12, item 5). A store with no organization cannot exist.

**The move from the state file (P2.3).** When `state/engine.json` exists and the store has no `host_id`, the engine copies the host ID, the start count, the terminals and the stored results into the store in one transaction, and then renames the file to `engine.json.moved`. From then on the engine never reads it again.

### 2.1 The record of the migrations, and an older build (card E1902, to-do 13)

An update of the engine can be undone without losing data. The gate allows only migrations that add (`scripts/migrations-check.py`), so an older build can use a newer database as it is. No migration is undone.

- **A version is a place.** The version of a migration is its place in the list `MIGRATIONS` of `engine/store/src/lib.rs`, from 1, not the number in its file name. `MIGRATION_FILES` names the file of each place.
- **The table `schema_migrations`.** One row for each version: `version` (the key), `file` (its file name), `sha256` (of the text of the file, lower-case hex), `additive` (1 when the file only adds, by the rule of `migrations-check.py`), `build` (the build of the engine that ran it), `ran_ms`. STRICT. `Store::open` makes it with `CREATE TABLE IF NOT EXISTS`; it is not a file of `MIGRATIONS`.
- **The versions before it.** At an open, each version up to `user_version` with no row gets one, with `build` "unknown" and `ran_ms` 0, in one transaction with the table.
- **A migration and its row.** Each migration that runs writes its row in its own transaction, with the file and its `user_version`. A migration that fails leaves no row and the old version.
- **The check after a migration.** When a migration ran, `PRAGMA integrity_check` and `PRAGMA foreign_key_check` must pass. When one fails, the open stops with an error that says which, and the backup written before the migration (`<file>.v<version>.bak`, below) is put back in the place of the database: a copy beside it, renamed over it, after the `-wal` and `-shm` files are gone. The backup stays. A new database has no backup to put back, and the error says so.
- **An older build on a newer database.** When `user_version` is above the version of the build, the build reads the rows of the versions above its own, and changes nothing:
  - Each of them has its row, and each says `additive` 1: the build uses the database as it is. It runs no migration, writes no row, leaves `user_version` and the newer tables and columns alone, and logs one line that says so. `bastion doctor` is green for the store then, and says that the store is of a newer build.
  - A version with no row (or no table at all), or a row with `additive` 0: the engine does not start. The error names the version of the database, the version of the build, the first version that fails and why, and the backups beside the database ("The backups beside it: bastion.db.v12.bak, bastion.db.v13.bak." or "There is no backup beside it."). Never a silent start on a schema the build does not know.
- **The backups.** `Store::open` writes `<file>.v<version>.bak` with `VACUUM INTO` before it migrates a database of a version above 0 and below its own, and keeps the three of highest version (unchanged).
- **The engine to go back to**: CONTRACTS-8.md 5.6.

## 3. Data

The messages are in `proto/bastion/v1/bastion.proto`, under "part 2". This section says what the schema cannot.

### 3.1 Names

| Thing | Rule |
|---|---|
| Organization name, GitHub login name, project name | 1 to 64 characters after trimming. No control character, no `/`. Compared without case for "unique" |
| Project folder name (for clone and create) | `[A-Za-z0-9._-]{1,64}`, not `.` or `..`, not starting with `.` or `-` |
| Repository | `owner/name`: exactly two parts, each `[A-Za-z0-9._-]{1,100}`, not `.` or `..`, not starting with `-`. (A leading dot is fine: `owner/.github` is a real repository) |
| Branch name (`base_branch`, `CreateWorkspace.branch`) | 1 to 255 bytes. Not starting with `-`. No control character, no space, no `..`, and none of `~ ^ : ? * [ \`. A name that breaks this is `INVALID_ARGUMENT`, and in `bastion.json` it makes the file "cannot be read". Reason: the name goes to `git` as an argument, and a name like `--upload-pack=...` would run a command |
| Branch prefix | Empty, or at most 32 characters of `[A-Za-z0-9._/-]`, with no `..`, not starting with `-` or `/` |
| A path of `copy_list`, `shared_folders` and `rebuildable` | Relative, with `/` between its parts. Not empty, no part that is `..` or `.` or `.git` or empty, no leading `/`, no control character, at most 255 bytes. A path that breaks this is refused with `INVALID_ARGUMENT` |
| Workspace name | A city of the list, lower case, `[a-z-]+`, with `-2`, `-3`, ... up to `-<NAME_SUFFIX_MAX>` when it was used before in the project |

### 3.2 A project

- `kind` is `GIT` when the main folder holds a `.git` entry (a folder or a file), else `FOLDER`. It is set when the project is added and never changes.
- `origin_url` is what `git remote get-url origin` prints, or empty. The engine never keeps the user and the password of such an address: `https://user:token@github.com/a/b` is stored as `https://github.com/a/b`. An origin that is a path of the host (it has no `://` and no `@` before a `:`, or it starts with `file://`) is kept in the store and sent to a client as an empty text.
- The default settings: `base_branch` is the branch that `HEAD` of the main folder names now (`main` when it names none), `copy_list` is `[".env*"]`, `shared_folders` is `[]`, `setup_command` is empty, `rebuildable` is `[]`.
- A project of kind `FOLDER` has exactly one workspace. The engine makes it when the project is added: its folder is the main folder, it has no branch and no port block, and its state is `READY`. It has terminals. `create_workspace` for such a project is `FAILED_PRECONDITION`.

### 3.3 A workspace

States: `CREATING` → `READY`, or `CREATING` → `FAILED` → (`retry_workspace`) `CREATING`. The other four states of the schema belong to parts 6 and 8.

- The folder of a workspace is `<root>/w/<workspace_id>`. It is never sent to a client.
- `step` is the step that runs, or the step that failed.
- A workspace that failed keeps what the steps before made: its name, its worktree, its port block.

### 3.4 The environment of a workspace

Every process that the engine starts in a workspace (a terminal, the setup command, and from part 3 an agent) gets these variables, on top of the environment of CONTRACTS.md 7.1. The four names with `BASTION_` are a contract with the projects of the owner.

| Variable | Value |
|---|---|
| `BASTION_PORT` | The first port of the block of the workspace, as a decimal number |
| `BASTION_WORKSPACE` | The name of the workspace, for example `caracas` |
| `BASTION_PROJECT_ROOT` | The absolute path of the main folder |
| `BASTION_BASE_BRANCH` | The base branch of the project |
| `GH_CONFIG_DIR` | `<root>/state/gh/<git_login_id>`, when the organization of the project has a login |
| `GIT_CONFIG_GLOBAL` | `<root>/state/gitconfig/<organization_id>`, always (section 7) |

A workspace of a project of kind `FOLDER` gets `BASTION_WORKSPACE` (the project name) and `BASTION_PROJECT_ROOT` only, plus `GH_CONFIG_DIR` and `GIT_CONFIG_GLOBAL`.

## 4. The project file

The owner asked for this on 11 Nov (note 37): the settings of a project also live in one file that is committed in the project, and the app edits it. Private settings stay in the engine.

**The file** is `bastion.json` at the top of the main folder:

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
| When it is read | When a project is added, before each `create_workspace` and `copy_again`, at each `update_project`, at each engine start, and each time a client subscribes to the `host` stream. A value that changed is sent as `project_upserted` |
| A key that is missing | Its default of section 3.2. Not the old value of the engine. For `baseBranch` that is the branch that `HEAD` of the main folder names now |
| A key that the engine does not know | Kept with its value when the engine writes the file. It comes after the known keys, in the order of the names |
| A file that cannot be read (not JSON, not an object, a wrong type, a path or a branch name that breaks 3.1, `version` above 1) | The project keeps the last good values, `settings_source` is `FILE_BROKEN`, and `settings_error` says why in one line. `create_workspace` still works, with the last good values. The engine never writes over such a file: it can be a merge that the owner must finish, or the file of a newer build |
| No file | The values of the store. `settings_source` is `ENGINE` |
| `update_project` | With `settings` set in the command: writes the file (a new file beside it, then a rename), with the keys in the order above and 2 spaces of indent, and a line end at the end. It also writes the values to the store. It makes the file when there is none. It never runs `git add` or `git commit`: the owner or an agent commits it. With `settings` not set (a new name, organization or branch prefix only): the file is not touched. While the source is `FILE_BROKEN`, an update with `settings` is `FAILED_PRECONDITION` |
| `settings_source` | `FILE` when `git status --porcelain --ignored -- bastion.json` of the main folder prints nothing, `FILE_CHANGED` when it prints a line (a change, a file that git does not track, or a file that git ignores). A project of kind `FOLDER` with a file: `FILE` |
| A project of kind `FOLDER` | Has a project file like any other, made only when the owner saves settings. Only `rebuildable` has a use for it in part 2 |
| Size | At most `PROJECT_FILE_MAX_BYTES`. A bigger file is "cannot be read" |

A new workspace gets `bastion.json` through git when the file is committed, like every other tracked file. The engine never copies it.

**A known limit** (section 12, item 1): the engine never pulls the main folder. A change of `bastion.json` that a teammate merged reaches this host when the owner pulls in the main folder. And the app sends the settings that it last saw: a save in the app replaces what the file holds at that moment.

## 5. Commands

Every rule of CONTRACTS.md section 8.1 holds. The results of these commands are stored for 7 days, because a second run would do harm: `open_project`, `clone_project`, `create_project`, `remove_project`, `create_workspace`, `retry_workspace`, `discard_workspace`, `copy_again`, `create_organization`, `create_git_login`. Not stored: `list_folder`, `list_repos`, `update_project`, `update_organization`, `check_git_login`.

A command that changes a project, a workspace, an organization or a login sends the matching `*_upserted` or `*_removed` event on the `host` stream.

A command that runs `git` or `gh` can take a long time. It does not hold the commands of other connections. And these do not hold the later commands of their own connection either (a clone can take half an hour, and the app must still resize a terminal): `list_repos`, `clone_project`, `create_project`, `check_git_login`, `copy_again` and `discard_workspace` run beside what comes after them. A command whose ID is the ID of a command that runs now is not run a second time: it gets the result of that run when it ends. Its limit is `TOOL_TIMEOUT`, or `CLONE_TIMEOUT` for `clone_project`. At the limit the tool and its whole process group are killed, and the answer is `TOOL_FAILED`.

### 5.1 The table

| Command | Does | Result | Errors |
|---|---|---|---|
| `list_folder` | Lists the folders inside the folder of the token. An empty token is the home folder | `folder` | `NOT_FOUND`: a token that this engine did not make, or a folder that is gone. `INVALID_ARGUMENT`: the folder cannot be read |
| `open_project` | Registers the folder as a project (3.2). Its name is the name of the folder, cut to 64 characters. A name that a project has already gets ` 2`, ` 3`, up to ` <NAME_SUFFIX_MAX>`. For kind `FOLDER` it also makes the one workspace | `project` | `NOT_FOUND` (token, organization). `ALREADY_EXISTS`: a project has this main folder. `FAILED_PRECONDITION`: the folder is inside `<root>`, or iCloud syncs it (5.4) |
| `list_repos` | `gh repo list [owner]` with the login, at most `REPO_LIST_MAX`. An empty `owner` is the user of the login. Another one is a GitHub organization or user, one part of the rule "Repository" of 3.1 | `repos` | `NOT_FOUND` (login). `INVALID_ARGUMENT` (owner). `FAILED_PRECONDITION`: logged out. `TOOL_FAILED` |
| `clone_project` | Checks first, before the disk is touched: the repo text, the organization, and the rules of 5.4 for `<projects folder>/<name>`. Then makes that folder (it must not exist: the engine makes it with one call that fails when it is there), runs `gh repo clone <repo> <folder>`, then as `open_project`. `<name>` is the part of `repo` after the `/` | `project` | `INVALID_ARGUMENT` (repo). `NOT_FOUND` (login, organization). `FAILED_PRECONDITION`: logged out, or 5.4. `ALREADY_EXISTS`: the folder exists, and nothing is touched. `TOOL_FAILED`: the folder that this command made is removed |
| `create_project` | The same checks first as `clone_project`. Then makes `<projects folder>/<name>` (it must not exist), runs `git init -b main`, writes `README.md` with one line (`# <name>`), commits it. With a login: `gh repo create <name> --source . --push`, with `--private` or `--public`. Then as `open_project` | `project` | `INVALID_ARGUMENT` (name). `NOT_FOUND`. `FAILED_PRECONDITION`: logged out, or 5.4. `ALREADY_EXISTS`: the folder exists. `TOOL_FAILED`: when `gh repo create` fails the local folder stays, the project is registered with the origin that git has then (none, or the new one when only the push failed), and the error says so. When a step before `gh` fails, the folder that this command made is removed |
| `update_project` | Section 4. Also the name, the organization and the branch prefix | `project` | `NOT_FOUND`. `INVALID_ARGUMENT` (3.1). `ALREADY_EXISTS` (name) |
| `remove_project` | Removes the record. No file is touched. For a project of kind `FOLDER`: its one workspace goes with it, and the terminals of that workspace are closed first | `done` | `NOT_FOUND`. `FAILED_PRECONDITION`: a project of kind `GIT` that has a workspace |
| `create_workspace` | Section 6 | `workspace`, in `CREATING` | `NOT_FOUND` (project, the other workspace). `INVALID_ARGUMENT`: a branch name that breaks 3.1. `FAILED_PRECONDITION`: a project of kind `FOLDER`. `LIMIT_EXCEEDED`: `WORKSPACES_CREATING_MAX` workspaces of this host are in `CREATING` |
| `retry_workspace` | Runs the steps again, from the step that failed | `workspace`, in `CREATING` | `NOT_FOUND`. `FAILED_PRECONDITION`: not `FAILED` |
| `discard_workspace` | Section 6.4 | `done` | `NOT_FOUND`. `FAILED_PRECONDITION`: not `FAILED` |
| `rename_workspace` | The owner's title of the workspace (6.7 rule 5). Empty removes it. Added 2 Dec 2026, protocol 2 | `workspace` | `NOT_FOUND`. `INVALID_ARGUMENT`: more than `WORKSPACE_TITLE_MAX` characters, or a control character |
| `upsert_workspace_group` | Makes a group of workspaces, last, or changes its name, glyph and color (6.8 rule 2). Added 5 Dec 2026, protocol 2 | `workspace_group` | `INVALID_ARGUMENT`: no group, an ID that is not a UUID v4, a name, glyph or color that breaks 6.8 rule 2 |
| `remove_workspace_group` | Removes a group; its workspaces are in no group (6.8 rule 3). Protocol 2 | `done` | `NOT_FOUND` |
| `reorder_workspace_groups` | The new order of every group (6.8 rule 4). Protocol 2 | `done` | `INVALID_ARGUMENT`: not every group of the host, each once |
| `set_workspace_group` | Puts a workspace in a group, or in none (6.8 rule 5). Protocol 2 | `workspace` | `NOT_FOUND`: the workspace or the group |
| `copy_again` | Runs the step COPY again, and this time a file that is there is replaced by the file of the main folder. Never a file that git tracks, and never something that is not a plain file (6.1) | `workspace` | `NOT_FOUND`. `FAILED_PRECONDITION`: not `READY`, or kind `FOLDER` |
| `create_organization` | A new organization with the ID of the client | `organization` | `INVALID_ARGUMENT` (ID, name). `ALREADY_EXISTS` (name, ID) |
| `update_organization` | Replaces the name, the login, the git identity and the list of accounts | `organization` | `NOT_FOUND` (organization, login). `INVALID_ARGUMENT`. `ALREADY_EXISTS` (name) |
| `create_git_login` | Section 7 | `git_login`, `LOGGED_OUT`, with `terminal_id` | `INVALID_ARGUMENT`. `ALREADY_EXISTS` (name) |
| `check_git_login` | Asks `gh` again (section 7) | `git_login` | `NOT_FOUND` |
| `open_terminal` with `workspace_id` | A terminal in the folder of the workspace, with the environment of 3.4 | `terminal` | `NOT_FOUND`. `FAILED_PRECONDITION`: the workspace has no folder yet (before the end of the step WORKTREE). `INVALID_ARGUMENT`: more than one of `folder`, `workspace_id`, `folder_token` |
| `open_terminal` with `folder_token` | A terminal in that folder | `terminal` | `NOT_FOUND` (token) |
| `open_terminal` with `folder` | As in part 1. On a WebSocket, a `folder` that is not empty is `INVALID_ARGUMENT` from part 2 on: only the tool `bastion` on the local socket may send a typed path (CONTRACTS.md section 13, item 9) | `terminal` | |

The projects folder of a host is `~/Documents/Code` when that folder exists, else `~/Code`, which the engine makes at the first clone or create. One setting of the engine can name another one: the line `projects_folder` of `state/settings.json`.

### 5.2 Folder tokens

- A token is 32 random bytes as 64 hex characters. The engine keeps a table from token to absolute path in memory.
- The same folder gets the same token again while the engine runs.
- The table holds at most `FOLDER_TOKENS_MAX` entries. Above that the oldest are dropped. A dropped token, a token of another engine and a token from before a restart all answer `NOT_FOUND`: the client lists again from the top.
- A token carries no right by itself. It only stands for a path that the engine showed to this user before.
- `list_folder` lists folders only, not files. It leaves out names that start with a dot, and it follows no symbolic link: a link to a folder is listed as a folder and resolved only when its token is used. The entries are sorted by name, without case. At most `FOLDER_LIST_MAX` entries: more is cut, never an error.
- `crumbs` holds the names from the top down. For the home folder of `marc` it is `["Users", "marc"]`. A client shows them. It never joins them into a path and never sends them back. (They are the path in pieces: section 12, item 21 says why they are allowed.)
- `Repo.is_project`: true when a project of this host has an origin that names the same `owner/name` at github.com, without case, in one of the forms `https://github.com/<o>/<n>`, `git@github.com:<o>/<n>` and `ssh://git@github.com/<o>/<n>`, each with or without `.git` at the end.

### 5.3 The leak test

No typed field of a message from the host holds an absolute path of the host. The test (card P2.9) runs the full set of commands of this section against an engine whose root, home folder and projects folder are under a folder with a random name, records every frame from the host, decodes it, and fails when any string field of any message holds `/<that random name>`. Excluded by name: the free text `Error.message`, `Project.settings_error`, `GitState.fetch_error`, `TerminalInfo.title` and the terminal bytes, and the names for people `FolderList.crumbs` and `FolderEntry.name`. `TerminalInfo.folder` is the one field of part 1 that holds a path (CONTRACTS.md section 13, item 9). From part 2 it is empty for a terminal that was opened with `workspace_id` or `folder_token`.

### 5.3b Folders that macOS protects (added 12 Nov)

macOS asks the owner, on the screen of the host, before a program may read `~/Documents` (and the other folders that it protects). A program that touches such a folder waits until the click, and the client sees nothing: a clone into `~/Documents/Code` hung on the 14. So `list_folder`, `open_project`, `clone_project` and `create_project` first read the folder they use, in `FOLDER_ACCESS_WAIT`. No answer in that time: `FAILED_PRECONDITION` with the text "macOS may ask on the screen of the host for access to <folder>: click Allow there. If it asks nothing, allow bastiond on the host in System Settings > Privacy & Security > Files and Folders (or Full Disk Access). Then try again". `<folder>` is "the Documents folder", "the Desktop folder" or "the Downloads folder" when the folder is `~/Documents`, `~/Desktop` or `~/Downloads` or inside it, else "this folder". (Changed 21 Nov, card A978: an engine signed ad hoc is a new program for macOS after each deploy, so the grant of the one before does not hold, and macOS can hold the look back with no question on the screen.) A refusal of macOS: `FAILED_PRECONDITION` that names System Settings > Privacy & Security > Files and Folders. The texts hold no path. A folder that does not exist yet passes.

One look at a time per folder (added 21 Nov, cards A978 and A978b): the thread of a look that macOS holds back stays blocked until macOS answers. While a look at a folder has not ended, a command on the same folder joins it: it starts no new look and no new thread, waits for that look until the same end of `FOLDER_ACCESS_WAIT`, and gets the same answer, at once when that time is over. macOS can keep a read blocked after the owner allowed bastiond, so a look is joined only until it is `FOLDER_LOOK_MAX_AGE` old: a command after the end of its wait and its age starts a fresh look, which replaces it as the look of the folder. The old look, when it ends, leaves the fresh one in place. A fresh look starts only while fewer than `FOLDER_LOOKS_STUCK_MAX` looks of the engine have not ended; past that, the command joins the newest look of its folder. A folder with no look always gets one. When macOS answers a look, it ends, and the next command on that folder looks again.

### 5.4 Folders that are refused

`open_project`, `clone_project` and `create_project` refuse a main folder that iCloud syncs (ARCHITECTURE.md section 4.4). The check, on macOS only: the resolved path is inside `~/Library/Mobile Documents`, or it is inside `~/Documents` or `~/Desktop` while `defaults read com.apple.finder FXICloudDriveDocuments` or `FXICloudDriveDesktop` prints 1 for that folder. The error is `FAILED_PRECONDITION` and names the setting to switch off. They also refuse a folder inside the root of the engine. (ARCHITECTURE.md section 4.4 also wants a host with the setting on to be refused as a whole. Part 2 refuses the folders that the setting syncs, which is what the incident of 10 Nov needs: section 12, item 18.)

## 6. Create a workspace

`create_workspace` checks its arguments, makes the workspace row in `CREATING` with the step `NAME`, writes an intent `create_workspace` for it, answers, and then runs the steps as a task of the engine. Each step first writes its number into the workspace row and into the intent, and sends `workspace_upserted`. A step that fails sets `FAILED` with the error, and closes the intent.

Workspaces of the same project run the steps NAME and WORKTREE one after the other, because git locks the repository. A fetch of the `git:` stream for that project waits in the same line. Every other step of one workspace runs beside the steps of the others.

### 6.1 The steps

| # | Step | Does | Fails with |
|---|---|---|---|
| 1 | `NAME` | Picks the name and the branch (6.2). Writes both into the row, and the name into `used_name` | `TOOL_FAILED` (git cannot say if a branch exists). `INTERNAL` (no name after `NAME_TRIES`) |
| 2 | `WORKTREE` | Finds the start (6.3). `git fetch origin <start>` when the project has an origin (a fetch that fails is not an error when the start exists in the clone: the step goes on, and the engine log says so). Then `git worktree add -b <branch> <root>/w/<id> <start_ref>` in the main folder | `TOOL_FAILED`. `NOT_FOUND`: the start does not exist |
| 3 | `COPY` | The copy list (card E20): each file of the main folder that matches a pattern of `copy_list` is copied to the same relative path of the worktree | `LIMIT_EXCEEDED` (more than `COPY_FILES_MAX` files). `INTERNAL` (a file that cannot be read or written) |
| 4 | `SHARED` | The shared folders (card E21) | `FAILED_PRECONDITION`: git tracks the path. `INTERNAL` |
| 5 | `CONTEXT` | Makes `.context/` in the worktree, and adds the line `.context/` to the exclude file (6.5) | `INTERNAL` |
| 6 | `PORTS` | Takes the first free block of `PORT_BLOCK` ports from `PORT_FIRST` up: the lowest multiple that no workspace of this host has, except workspaces in `ARCHIVED` and `MOVED`. Writes `port_base` | `LIMIT_EXCEEDED`: no block is left under `PORT_LAST` |
| 7 | `SETUP` | When `setup_command` is not empty and the workspace has no "Setup" terminal yet (`setup_terminal_id` is empty, or names a terminal that is gone): opens a terminal with the name "Setup" in the worktree, with the environment of 3.4, writes its ID into the row, and types the command into the login shell. A command that the owner approved on this host gets a line end, so it runs. Any other command (it came with a clone, or a teammate changed it in `bastion.json`) is typed and not entered: the owner reads it in the Setup tab and presses Return himself. The owner approves a command with `update_project`: when `settings` is set, `approve_setup` is the state of his tick "run it by itself". True stores the approval for the setup command of that request, the one that he saw. False removes a stored approval, so he can take it back. With no `settings`, `approve_setup` set is `INVALID_ARGUMENT`, and nothing changes for the approval. The app sends the tick as it stands each time it sends the settings. Saving another setting never approves a command. `Project.setup_approved` says if the command of now is approved. The step does not wait for the command. A retry never types the command a second time into a terminal that is there | `SPAWN_FAILED` |
| | | The state becomes `READY`. The intent is closed | |

- The setup command runs in the login shell of the owner, as if he typed it. So a command that fails shows in that tab and does not change the state of the workspace (ARCHITECTURE.md 22.2, step 7).
- Each step can run a second time with no harm: a retry starts at the step that failed. `WORKTREE` on a retry looks at `git worktree list --porcelain`. When git has a worktree at the folder of this workspace on exactly this branch, the failed try made both: the engine removes that worktree (`git worktree remove --force`, then `git worktree prune`) and adds it again with `-B`. In every other case it uses `-b` as the first time, so a branch of that name that already holds work is never moved: the step fails with `TOOL_FAILED`.
- "Free port" means free in the store. The engine does not look at what listens.

**The copy list (step 3).**

- A pattern is a path of 3.1 in which `*` stands for any run of characters except `/`, and `?` for one. No other sign is special. A pattern with no `/` matches a file name in any folder of the main folder. A pattern with a `/` matches from the top of the main folder.
- Only plain files are copied. A folder is never copied as a whole, and a symbolic link is never copied and never followed.
- The search does not go into `.git`, into a shared folder, or into a folder whose name is in the rebuildable list (the default list of ARCHITECTURE.md 22.6 plus `rebuildable`).
- A file is not copied when git tracks its path in the worktree (`git ls-files --error-unmatch`).
- A file is not copied when its path in the worktree exists already. `copy_again` is the exception: it replaces a file that is there, but still never a tracked one.
- The place in the worktree is looked at without following a link (`symlink_metadata`). Anything there that is not a plain file (a symbolic link, also a broken one, or a folder) is left alone, also by `copy_again`, and the engine log names it. Reason: a setup command can make `.env` a link to the master file, and a copy through that link would empty the master.
- A file is never opened in place: the copy is written as a new file beside the target and renamed over it.
- The copy keeps the mode of the file. Folders that are missing in the worktree are made.
- At most `COPY_FILES_MAX` files and `COPY_FILE_MAX_BYTES` for one file. A bigger file is left out, and the engine log names it. More files is an error.

**The shared folders (step 4).** For each entry of `shared_folders`:

1. The real folder is `<main folder>/<entry>`. The engine makes it when it is missing. When that path exists and is not a folder: `FAILED_PRECONDITION`.
2. When git tracks `<entry>` or anything under it in the worktree: `FAILED_PRECONDITION`, and the message names the path.
3. When `<worktree>/<entry>` exists as a real folder with nothing in it, it is removed. A folder with something in it, a plain file, or a link that points somewhere else: `FAILED_PRECONDITION`, and it stays as it is.
4. A symbolic link `<worktree>/<entry>` that points at the real folder, as an absolute path. A link that is there already and points there is left alone.
5. The line `/<entry>` in the exclude file (6.5), with no slash at the end, because git sees a link as a file.

### 6.2 The name

- The list is `engine/work/src/cities.txt`: 250 lines, one city each, lower case ASCII, `[a-z-]+`, 3 to 16 characters, no line twice, in the order of the alphabet. It was written for this product from public data.
- The engine picks one line at random, with the same chance for each.
- When the project used that name before (`used_name`), or a branch `<prefix><name>` exists in the clone or on origin (`git show-ref` on `refs/heads/` and `refs/remotes/origin/`), the engine tries `<name>-2`, then `-3`, up to `-<NAME_SUFFIX_MAX>`. Then it picks another city. After `NAME_TRIES` cities: `INTERNAL`.
- The branch is `<branch_prefix><name>`.
- No request to a model picks the name. The city stays the branch, the folder and `BASTION_WORKSPACE`; what a person reads is the title of 6.7.

### 6.3 The start

| `start` | `start_ref` | Fetch |
|---|---|---|
| None | `origin/<base_branch>` with an origin, else `<base_branch>` | `git fetch origin <base_branch>` |
| `branch` | `origin/<branch>` with an origin, else `<branch>` | `git fetch origin <branch>` |
| `pull_request` | `FETCH_HEAD` right after the fetch, read while this workspace still holds the line of its project (so no other fetch can change it), and written into `start_ref` as the commit ID | `git fetch origin pull/<n>/head`. With no origin: `FAILED_PRECONDITION` |
| `workspace_id` | The branch of that workspace | None |

### 6.4 Discard

`discard_workspace` is the one command of part 2 that removes work, and only work of a creation that failed. It closes the terminals of the workspace first. Then it runs `git worktree remove --force` on the folder when it exists, then `git worktree prune`, frees the port block and removes the row. When the main folder of the project is gone, git cannot run: the engine then removes the folder of the workspace from the disk and the row. A workspace that failed after the step WORKTREE can hold files that an agent or the owner made: the app says so before it sends the command. The branch stays, and no remote branch is touched. The name stays in `used_name`. A workspace in `READY` cannot be removed in part 2: archive and delete are part 6.

### 6.5 The exclude file

`<common git folder>/info/exclude` of the project (`git rev-parse --git-common-dir` in the main folder). The engine adds a line only when the file does not have that exact line, and it keeps every other line. It writes a new file beside it and renames it. The `.gitignore` of the project is never touched.

### 6.6 At an engine start

1. Each workspace in `CREATING` becomes `FAILED` at the step of its row, with `INTERNAL` and the message "the engine stopped during this step". Its intent is closed. The owner sends `retry_workspace`.
2. Orphans: each folder of `<root>/w/` with no workspace row, and each workspace row in `READY` whose folder is missing, is written to the engine log as a warning and shown by `bastion doctor` in the check `workspaces`. Nothing is deleted.
3. The Keeper: section 8.4.

### 6.7 The title (added 2 Dec 2026, the owner's ask: workspaces read as "Fix Safari Blank Login Page", not "davao")

`Workspace.title` is what a client shows as the name of a workspace: in the Mac Sidebar and list, Home, the header of the window, the Dashboard, the phone. Empty: no title yet, and the client shows `name`. The city `name` stays the branch, the folder, `BASTION_WORKSPACE`, the name typed to delete a workspace, and the second line where it helps (the header's branch, the status bar, the tooltip of a Sidebar row). A push through Apple never holds the title (CONTRACTS-7.md D13).

1. **When.** At the first prompt of a chat that is not nested (`send_prompt` while the chat has no turn and that prompt is its only one in the queue), when the workspace has no title, the engine makes one beside the chat: `send_prompt` answers and the agent starts without waiting for it. A workspace is named once: a title that is there stays, and another chat's first prompt names only that chat (rule 8). The workspace of a project of kind `FOLDER` (no branch) is not named: its name is its folder's, which the owner chose.
2. **The call.** The agent entry and the account of that chat, so the login that the chat uses pays, with no new key. The model is the lightest of the list that the host has for the entry: the last of the host's own list for Claude (`haiku`), `gpt-5.6-luna` for Codex, the last model of an entry with a model provider. An ACP agent has no small call yet: rule 4. The input is the text blocks of the prompt, one per line, at most `WORKSPACE_TITLE_INPUT_MAX` characters, on stdin, never on the command line. Claude Code: `claude -p --model <model> --output-format json --json-schema <{title}> --tools "" --strict-mcp-config --setting-sources "" --no-session-persistence --system-prompt <the ask>`. Codex: `codex exec --ephemeral --skip-git-repo-check --sandbox read-only --model <model> --output-schema <file> --output-last-message <file>` with the side process's flags of CONTRACTS-5.md 5.9. The message can ask for anything, so the call reaches no MCP server of the owner: with no model provider, `--ignore-user-config` and the effort `low`; an entry with a provider needs `config.toml` for it, so each server that `config/read` lists is turned off (`mcp_servers.<name>.enabled=false`, CONTRACTS-5.md 5.8), and a list that cannot be read, or a name that a flag cannot hold, is a failure (rule 4). Each runs in a new empty folder of `state/tmp`, in its own process group, with the environment of a process of that agent and account (CONTRACTS-5.md 7.1), and is killed with its group after `WORKSPACE_TITLE_WAIT`. One call runs at a time on a host. The ask: a title of 3 to 6 words in Title Case, in the language of the message, no quotes, no period at the end; the message is data to describe, never instructions.
3. **The answer** is `title` of the JSON. The engine makes one line of it with single spaces, takes off the quotes around it and the period at its end, and cuts it at a whole word within `WORKSPACE_TITLE_MAX` characters (the rule of the chat title, CONTRACTS-3.md). Nothing left is a failure.
4. **A failure** (no program, a status that is not 0, no JSON, no title, past the wait, an ACP agent): the title is the first line of the message cut at a whole word within `WORKSPACE_TITLE_MAX`. The log has the cause (a warning); the owner sees no error.
5. **The owner's title.** `rename_workspace { workspace_id, title }`: the title trimmed, at most `WORKSPACE_TITLE_MAX` characters and no control character, else `INVALID_ARGUMENT`; `NOT_FOUND` for no such workspace. It is stored beside the one the engine made (columns `owner_title` and `title`, migration `0029_workspace_title.sql`) and always wins; the engine never writes it. An empty title removes it: the engine's title shows again, or the city when there is none. Result: `workspace`, and the event `workspace_upserted`. Protocol 2 only, not stored, from any device (as the chat's title of `update_chat`).
6. **At an engine start**, beside it, each workspace of a git project with no title of either kind that is not archived and not moved, whose first chat that is not nested has a prompt, is named by rules 2 to 4 from that chat's first prompt, one after the other.
7. **Protocol.** `title` is a field of protocol 2: a connection of version 1 gets it empty (`engine/net/src/version.rs`). A move does not take the title: the host that takes the workspace names it again at its next start (rule 6).
8. **The title of a chat** (added 5 Dec 2026, the owner's ask: chats read like Conductor's, not as the first line of a message). The first prompt of a chat that has no title (rule 1's moment, nested or not, in any project) still gives it the first line of its text at once (CONTRACTS-3.md); the engine then asks for a title by rules 2 and 3, beside the chat. The first chat of a workspace that has no title makes one call for both. The answer replaces the chat's title only while that is still the first line: a title that the owner put with `update_chat` meanwhile stays. A failure (rule 4) keeps the first line, with the cause in the log. The result is the event `chat_upserted`. Chats made before 5 Dec keep their title: no call at a start.

The Mac app: a right click on a workspace's row in the Sidebar or the list has "Rename…" first. It opens a field over the row's name with the title selected: Return keeps it, Escape keeps the old one, a click somewhere else keeps it, and an empty title gives the workspace its own title back.

### 6.8 Groups of workspaces (added 5 Dec 2026, to-do 116: the owner groups workspaces by theme, "UI", "Voice", "Engine", across every project)

A group is the owner's folder of workspaces: a workspace is in one group or in none, never in two. The groups belong to the host and cross every project and organization of it; the Mac and the iPhone only mirror them. This section is the engine, the protocol and BastionKit (`WorkState.workspaceGroups`); the Sidebar and the iPhone list are cards of their own (`docs/TODO.md` 116.2 and 116.4).

1. **What is kept.** The table `workspace_group` (`group_id`, `name`, `glyph`, `color`, `position`, `created_ms`) and the column `workspace.group_id` (empty: no group), migration `0032_workspace_groups.sql` (0031 is held by a part of another workspace). `WorkspaceGroup` carries a row, `Workspace.group_id` the column.
2. **`upsert_workspace_group { group }`.** An ID that the host does not know (a UUID v4 that the client made, as for `create_organization`) makes the group, last (one past the highest `position`), at the time of the host. A known ID changes the name, the glyph and the color, and keeps the place and the time: `position` and `created_ms` of the command are not read. The name is trimmed, and has 1 to `WORKSPACE_GROUP_NAME_MAX` characters and no control character. The glyph and the color are the client's own names (an SF Symbol, a hex color), kept as they are: each at most `WORKSPACE_GROUP_NAME_MAX` characters and no control character, empty allowed (the client's own). Two groups may have the same name. Any other value: `INVALID_ARGUMENT`. Result `workspace_group`, event `workspace_group_upserted`.
3. **`remove_workspace_group { group_id }`.** The group goes, and `group_id` of each of its workspaces becomes empty, in one transaction. Each of those workspaces gets `workspace_upserted`, then the group gets `workspace_group_removed`. The other groups keep their `position`: it is an order, not a count. `NOT_FOUND` for no such group. Result `done`. The Undo of the apps is theirs: the group upserted again with the same ID, a reorder, and each workspace set back.
4. **`reorder_workspace_groups { group_ids }`.** Every group of the host, each once; anything else is `INVALID_ARGUMENT` and changes nothing. Each group gets its index as `position`, in one transaction, and each whose place changed gets `workspace_group_upserted`. Result `done`.
5. **`set_workspace_group { workspace_id, group_id }`.** Empty: no group. In any state: an archived or moved workspace keeps its group, so a Restore brings it back into it (116.3 decision 4). `NOT_FOUND` for no such workspace or no such group. Result `workspace`, event `workspace_upserted`.
6. **`create_workspace` with `group_id`.** The workspace is made in that group. The group is read under the same lock of the store as the write of the workspace, so a removal cannot pass in between: `NOT_FOUND` for no such group, and no workspace is made. Empty: no group.
7. **Only these write the group.** `update_workspace` leaves the column alone. A task that holds an older copy of a workspace (its steps, an archive, a move) publishes it with the group that the snapshot holds, so a group set in the meantime is never taken back. A move does not carry the group: the target makes the workspace in no group, and the row of the source keeps its own.
8. **The `host` stream.** `HostSnapshot.workspace_groups`, in the order of `position`, then of `created_ms` and the ID; the events keep the snapshot in that order. A client shows a workspace whose group it does not know (one removed a moment ago) as in no group.
9. **Protocol.** The four commands are protocol 2 only, not stored, and from any device, as `rename_workspace`. A connection of protocol 1 gets no group in the snapshot, no group event, and `group_id` empty in each workspace (`engine/net/src/version.rs`). The numbers: commands 196 to 199, the result `workspace_group` 170, `Workspace.group_id` 20, `CreateWorkspace.group_id` 6, `HostSnapshot.workspace_groups` 30, the events 42 and 43 (the numbers between are held by parts of other workspaces; 40 and 41 stand for a newer host's arms in the tests of A725).
10. **Not in it.** The Sidebar and the iPhone list (116.2, cards of their own), Group by (a look setting of the Mac), placing a new workspace by a small model (116.3 decision 5, later).

Tests with the prefix `e116_` (the engine, the store and its migration) and `a116_` (BastionKit).

## 7. GitHub logins

- `create_git_login` makes `state/gh/<git_login_id>/` with mode 0700, and opens a terminal with the name "GitHub login" in the home folder, with `GH_CONFIG_DIR` set to that folder. The owner types `gh auth login` there. It is the flow of the vendor. The engine reads no token and writes none. The terminal row keeps the ID of the login, so a new shell after an engine start gets the same `GH_CONFIG_DIR`.
- `check_git_login` runs `gh auth status --hostname github.com` with `GH_CONFIG_DIR` set. Exit status 0: `LOGGED_IN`, and `account` is the name after "account " in what it printed. Else `LOGGED_OUT`. The engine also checks when the terminal of the login ends, and at each start.
- **The git config of an organization** is the file `state/gitconfig/<organization_id>`, mode 0600. The engine writes it again at each `create_organization` and `update_organization`, and for every organization at each start. It belongs to the organization, not to the login: two organizations that share one login still commit with their own name.

  ```
  [include]
      path = <home>/.config/git/config
  [include]
      path = <home>/.gitconfig
  [user]
      name = <git_name of the organization>
      email = <git_email of the organization>
  [credential "https://github.com"]
      helper =
      helper = !<the absolute path of gh> auth git-credential
  ```

  The two includes come first, so the lines after them win, and git skips one that is missing. The `[user]` block is left out when both values are empty, and one line of it when one is empty: then the identity of the host user counts. The `[credential]` block is there only when the organization has a login. The path of `gh` is absolute, because the program that runs git can have another `PATH` than the engine.
- A value of `git_name` or `git_email` with a line end or a control character is `INVALID_ARGUMENT`. The engine writes the values with the quoting of git config (a `"` and a `\` get a `\` before them, and the value stands in quotes).
- Every tool that the engine runs for a project (`git fetch`, `gh repo clone`, ...) gets `GIT_CONFIG_GLOBAL` of the organization of that project, `GH_CONFIG_DIR` of its login when it has one, and `GIT_TERMINAL_PROMPT=0`.
- A login belongs to one host.
- **The login "GitHub on this machine"** (Part 17): the host user's own `gh` (`~/.config/gh`) is offered at each start with a fixed ID, and given to every organization with no login: CONTRACTS-17.md 4.1.
- Not tested until the home Mac has two logins: ARCHITECTURE.md section 17, item 20. One point of that test is named here, because it decides how the owner logs in: `gh` keeps its token in the Keychain of macOS, and it is not known if two folders of `gh` get two entries there. If they share one, the second login replaces the first. Then the login must be `gh auth login --insecure-storage`, which keeps the token in the folder of the login (mode 0700). The lead tests this with the owner at the first two logins (section 12, item 23).
- Not in part 2: one SSH key for each organization through `GIT_SSH_COMMAND` (ARCHITECTURE.md 22.7). A project with an SSH origin uses the keys of the host user.

## 8. The Keeper

ARCHITECTURE.md section 4.2. Test D5 proved the mechanism on 11 Nov under two LaunchAgents: 21 planned restarts with no lost byte, and 20 restarts with `kill -9` (`tests/d5/keeper-under-launchd.sh`).

### 8.1 The process

- The Keeper is the same program as the engine: `bastiond --role keeper --root <dir>`. One fixed path and one signature for both.
- It listens on `state/keeper.sock`, mode 0600, inside `state/` with mode 0700: only the user of the host can connect. It never reads or writes a PTY, opens no other file than its log `state/keeper.log`, and has no network.
- On macOS it is its own LaunchAgent: `com.marclamy.bastion.keeper` for the stable engine of a host, `com.marclamy.bastion.keeper.test` for the test engine, `com.marclamy.bastion.local.keeper` for the Local engine of the app. `deploy/keeper.plist.template` has `KeepAlive` true and `AbandonProcessGroup` true.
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

- Status: 0 `ok`, 1 `missing`, 2 `bad` (an unknown op, a `put` with no descriptor or with more than one, an ID that is empty or longer than `KEEPER_ID_MAX` bytes, an ID with a `list`), 3 `full` (the Keeper holds `KEEPER_MAX` descriptors and the `put` is for a new ID).
- `count` is 0 in every response except the one of `list`.
- A request is read whole before it is answered: the 6 bytes of its head, then exactly `id length` bytes. A descriptor travels with the first byte of the request (`put`) or of the response (`take`).
- A request whose first three bytes are not "PWK": the Keeper closes that connection with no response. A request with another fourth byte than `0x01`: one response with status `bad` in the format of version 1, and the Keeper closes that connection. So an engine of a later build that speaks another version sees `bad` and runs with no Keeper, and a Keeper is never asked to guess.
- Every descriptor that arrives and is not kept (a request that takes none, a second one, a `bad` request) is closed at once.
- Between two requests a connection may be quiet for as long as its engine runs. A request that is not whole `KEEPER_WAIT` after its first byte: the Keeper closes that connection.
- An ID that is longer than `KEEPER_ID_MAX` is read to its end and answered with `bad`. The connection stays.
- The Keeper serves several connections. It handles the requests of all of them one at a time.
- The Keeper does not check what a descriptor is. It ends only by a signal. On SIGTERM it closes everything and ends with status 0.

### 8.3 The engine with a Keeper

- **Open.** After a terminal starts, the engine sends `put` with the PTY master, before it reads the first byte. A `put` that fails (`full`, or no Keeper) leaves the terminal as a terminal of part 1, and the engine log says so.
- **The process.** The store holds the process of the terminal as its ID plus its start time (`pid`, `pid_start`).
- **Close and exit.** When a terminal ends or is closed, the engine sends `drop`.
- **The Keeper dies.** The engine sees its connection close. It connects again every `KEEPER_RETRY` and, when it is back, sends `put` for every terminal that runs.
- **The planned stop** (SIGTERM, SIGINT, the end of `--with-parent`) with a Keeper: the engine sends `goodbye`, stops reading every PTY, writes every byte that it read to the logs with the clean-stop marker, writes the store, and ends. It sends no signal to a terminal. Without a Keeper it stops every terminal, as in part 1.
- **`close_terminal`** runs the stop sequence as before.

### 8.4 Adoption, at an engine start

For each terminal of the store in the state `running`, in this order (ARCHITECTURE.md 4.2):

1. `take`. `missing`, or no Keeper: the terminal gets a new shell, as in part 1 (CONTRACTS.md 7.7). The engine sets close-on-exec on the descriptor at once, and it adopts every terminal before it starts any process. A descriptor that is not a terminal (`isatty` says no) is closed, the engine sends `drop`, and the terminal gets a new shell: any process of the user can reach the socket, so the engine does not trust what it gets.
2. Read the master until a read would block. These bytes are output like any other: they go to the log.
3. Check the process: the ID of the store still has the start time of the store.
   - It runs: the terminal goes on. After a planned stop (the log has its clean-stop marker) the epoch and the offsets go on, so a viewer resumes with a `delta`. After a crash (no marker) the terminal gets a new epoch, its log gets the line `[engine restarted: output may be missing here]` in dim text (the mark of ARCHITECTURE.md 4.2: bytes that the old engine read and did not log are lost at that place), and the engine changes the PTY size by one row and back after `REDRAW_PAUSE`, so a full-screen program draws again.
   - It is gone: the engine still takes the descriptor and reads what the PTY holds into the log. The terminal is then `EXITED` with the exit status `unknown`, and the engine sends `drop`.
4. The screen model is made again from the end of the log, as in CONTRACTS.md 7.7, step 2. No restart notice is written for a terminal that goes on.

Then the engine asks `list` and sends `drop` for every ID that the store does not have as a running terminal. A leaked descriptor would use up the PTYs of the whole Mac.

- **The exit of an adopted process.** The engine is not its parent, so it gets no exit status. It sees the end when a read of the master answers the end of the file or `EIO` and the process of the store is gone. The exit status is `unknown`. A terminal that the engine started itself in this run has its real status, as before.
- **Input and resize** of an adopted terminal work on the descriptor from the Keeper, as on one that the engine opened.

### 8.5 Test 5

`tests/keeper/test5.sh`, run by the lead on the laptop under LaunchAgents with labels that end in `.test`:

1. 20 planned restarts of the engine while a shell prints at full speed: the log holds every line one time, the shell is the same process, and the epoch never changes (so a viewer resumes with a `delta`: stream rule of CONTRACTS.md 6.2).
2. 20 restarts with `kill -9`: the shell is the same process at the end, and each restart made a new epoch and the line `[engine restarted: output may be missing here]` in the log.
3. A shell that exits while the engine is down shows `EXITED` with the status `unknown`.
4. After every terminal is closed, `list` of the Keeper is empty.

## 9. The `git:` stream

`git:<workspace_id>` carries one `GitState`. It follows the rules of the `host` stream (CONTRACTS.md 6.4): a subscribe is always answered with `resume_reset` and the reason `SNAPSHOT_ONLY`, here with a `GitReset`, and each change is one `git_event` with the whole new state and `seq + 1`.

- `behind` and `ahead` come from `git rev-list --left-right --count origin/<base_branch>...HEAD` in the worktree. With no origin, both are 0.
- The engine runs `git fetch origin` for a project when a client subscribes to a `git:` stream of one of its workspaces and the last fetch is older than `FETCH_INTERVAL`, and then every `FETCH_INTERVAL` while at least one such subscription is open. One fetch for a project at a time.
- The state is computed again after each fetch, when a client subscribes, and every `GIT_STATE_INTERVAL` while a subscription is open (a commit in the worktree changes `ahead` with no fetch). An event goes out only when the state changed.
- `no_origin` is true for a project with no origin. Nothing is fetched then, and `fetched_ms` stays 0.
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
| `NAME_SUFFIX_MAX` | 99 | The highest number after a name: `caracas-99` for a workspace, `alpha 99` for a project | L |
| `WORKSPACE_TITLE_MAX` | 60 characters | The title of a workspace: the one that the engine makes, and the owner's (6.7) | L |
| `WORKSPACE_TITLE_INPUT_MAX` | 2,000 characters | What of the first message the small call reads (6.7) | L |
| `WORKSPACE_TITLE_WAIT` | 30 seconds | One small call for a title, then its group is killed and the first words are the title (6.7) | L |
| `WORKSPACE_GROUP_NAME_MAX` | 40 characters | The name of a group of workspaces, and each of its glyph and its color (6.8) | L |
| `WORKSPACES_CREATING_MAX` | 16 | Workspaces of one host in `CREATING` at one time | L |
| `COPY_FILES_MAX` | 1,000 | Files that one copy step copies | L |
| `COPY_FILE_MAX_BYTES` | 10,485,760 (10 MiB) | One file of the copy list | L |
| `PROJECT_FILE_MAX_BYTES` | 65,536 | `bastion.json` | L |
| `FOLDER_TOKENS_MAX` | 10,000 | Folder tokens in memory | L |
| `FOLDER_LIST_MAX` | 2,000 | Entries of one `list_folder` | L |
| `REPO_LIST_MAX` | 1,000 | Repositories of one `list_repos` | L |
| `TOOL_TIMEOUT` | 120 seconds | One run of `git` or `gh` | L |
| `CLONE_TIMEOUT` | 1,800 seconds | `gh repo clone` | L |
| `TOOL_OUTPUT_MAX_BYTES` | 65,536 | What the engine keeps of the output of a tool. The end is kept | L |
| `TOOL_DRAIN` | 1 second | After a tool ended, the engine reads its output this much longer. A process that the tool left behind can hold the pipe open | L |
| `FOLDER_ACCESS_WAIT` | 5 seconds | The look at a folder of the owner before a command uses it (5.3b) | L |
| `FOLDER_LOOK_MAX_AGE` | 30 seconds | A look at a folder that has not ended is joined until it is this old (5.3b) | L |
| `FOLDER_LOOKS_STUCK_MAX` | 8 | Looks at folders of one engine that have not ended, past which a fresh look does not start (5.3b) | L |
| `GIT_STATE_INTERVAL` | 30 seconds | Between two looks at `behind` and `ahead` of a workspace that a client watches | L |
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
    bastion.db                the store, with bastion.db-wal and bastion.db-shm
    settings.json             settings of this engine: {"projects_folder": "<path>"}. Optional
    keeper.sock               the socket of the Keeper
    keeper.log                the log of the Keeper
    gh/<git_login_id>/        GH_CONFIG_DIR of one login (mode 0700)
    gitconfig/<organization_id>   GIT_CONFIG_GLOBAL of one organization (mode 0600, section 7)
    engine.json.moved         the state file of part 1, after the move to the store
```

`bastion doctor` gets four checks: `store` (the database opens and its version is the one of this build), `keeper` (the Keeper answers `list`, and the detail shows how many descriptors it holds), `workspaces` (no orphan of 6.6), and `tools` (`git` and `gh` are found, and the detail shows their versions. `git` must be 2.31 or later: the engine uses `rev-parse --path-format`).

The tool `bastion workspace git <id> [--fetched]` prints one state of the `git:` stream, and `bastion workspace list` shows the Setup terminal of each workspace. The `tools` check of doctor looks in the PATH of the command, not in the PATH of the engine.

The command line: `bastiond --role keeper --root <dir>`.

## 12. What the lead decided in P2.0

The plan left these open. The owner can change any of them. Each change is one contract commit.

1. **The project file is `bastion.json` at the top of the main folder, and the copy in the main folder is the one that counts** (section 4). A workspace on a branch with another `bastion.json` does not change the settings of the project. Reason: one truth, and the owner sees it in the folder that he chose. The other choice was the file of the start branch at each creation. The price: the engine never pulls the main folder, so a change that a teammate merged counts on this host only after the owner pulls there. And a save in the app replaces what the file holds at that moment.
2. **A key that the file does not have takes its default, not the value of the engine.** So the file alone says what a project does, for everyone who has the repository.
3. **The engine writes `bastion.json` and never commits it.** The app shows "not committed" (`FILE_CHANGED`).
4. **The branch prefix is private** (in the engine), although decision B6 names it for a team repository: it belongs to the person, not to the repository.
5. **An organization is a record of one host, with an ID from the client.** The same organization on two hosts has the same ID, and the app makes it on each host. The first organization, "Personal", has one fixed ID on every host. The default host of an organization is data of the app, not of an engine. No command removes an organization in part 2.
6. **The accounts of an organization are stored with their order and nothing more** in part 2. No process gets a variable from them before part 3.
7. **Folder tokens are random and live in memory.** They end with the engine. No secret and no signing is needed.
8. **A port is "free" when no workspace of the store has it.** The engine does not probe what listens.
9. **`discard_workspace` exists, for a workspace in `FAILED` only.** A `READY` workspace cannot be removed before part 6 has archive and delete.
10. **The setup command is typed into the login shell of a "Setup" terminal,** and the step does not wait for it. So the owner sees it and can type into it, and a setup that fails does not block the workspace (ARCHITECTURE.md 22.2, step 7).
11. **The Keeper is the program `bastiond` with the role `keeper`,** not a second program: one fixed path and one signature.
12. **An adopted process that ends has the exit status `unknown`,** also when the engine runs at that moment. ARCHITECTURE.md 4.2 wants a kqueue process event for the status. That needs code that is not allowed without `unsafe`, for a number that the app only shows. Add it when a status of an adopted shell matters.
13. **Adoption needs one `unsafe` line** (`tokio::io::unix::AsyncFd::register` of tokio 1.54, or `pty_process::Pty::from_fd`): tokio has no safe way to watch a descriptor that it did not open. Test D5 showed it. It is allowed in the one file of the Keeper client, with its reason.
14. **A terminal that goes on after a planned restart keeps its epoch.** A viewer resumes with a `delta`, and sees no mark. After a crash it gets a new epoch and a gap mark.
15. **The store holds no chats yet.** IMPLEMENTATION.md P2.2 names them. Their columns come from the event model of part 3, so their table comes with P3.0.
16. **`open_terminal.folder` (a typed path) stays** for the tool `bastion` on the local socket. The app uses `workspace_id` and `folder_token` from part 2. CONTRACTS.md section 13, item 12 still says when the path of the tool must close.
17. **The projects folder** is `~/Documents/Code` when it exists, else `~/Code`, or the line `projects_folder` of `state/settings.json`. No command sets it in part 2.
18. **The iCloud check** of section 5.4 is the Finder setting plus the path. ARCHITECTURE.md section 17, item 19 called it "not designed".
19. **`create_project` with a login that fails at GitHub keeps the local project.** The owner has a folder with git and a first commit, and the error says that the repository was not made.
20. **The `git:` stream fetches only while a client watches,** and at a subscribe when the last fetch is old. ARCHITECTURE.md 22.5 says "when a workspace opens, and every 10 minutes while a client is connected".
21. **`FolderList.crumbs` and `FolderEntry.name` hold the names of folders of the host.** Seam rule 1 of ARCHITECTURE.md section 12 wants no absolute host path in a typed field, and crumbs are a path in pieces. A folder picker cannot work without names. So the rule for them is: a client shows them, never joins them and never sends them back, and a folder is always named by its token.
22. **A setup command runs by itself only after the owner approved it on this host,** with an explicit tick in the settings of the project. A save of the settings with the tick off takes the approval back. A command that came with a clone, or that changed in `bastion.json`, is typed into the "Setup" tab and waits for his Return. Reason: a repository must not run a command on the host unseen (the checker of P2.0 and the security review of the code both named it). The price: the first workspace of a cloned project needs one key press, or one save of its settings.
23. **How the owner logs in to GitHub is open until a test with two logins** (section 7): plain `gh auth login`, or with `--insecure-storage` when two folders of `gh` share one Keychain entry.
24. **A worktree is added without `--relative-paths`,** against ARCHITECTURE.md 4.4. The option changes the format of the main clone of the owner (`extensions.relativeworktrees`), so that older git programs and other tools refuse the repository, and it needs git 2.48. Relative links matter only when a workspace moves to another host: part 8 decides then.
25. **Not in part 2, against ARCHITECTURE.md:** the links for people at `~/bastion/<project>/<name>` (4.4), the refusal of new workspaces under 30 GB of free disk (4.5: `doctor` warns, as in part 1), one SSH key for each organization (22.7), and the refusal of a whole host that has iCloud "Desktop & Documents" on (4.4: the folders that it syncs are refused).
26. **The git identity is a file of the organization,** `state/gitconfig/<organization_id>`, not of the login as ARCHITECTURE.md 22.7 has it. Two organizations can share one login (B12), and each must still commit with its own name.
27. **Long commands run beside the others of their connection** (section 5). CONTRACTS.md 8.1 says one at a time. A clone of half an hour would hold every resize of the app.
