# Pitwall: contract of Search (the v11 port)

Date: 18 Nov 2026, first version, by the lead of the v11 port (PR #64). Search is the panel `search` of the web's dock (`testing-ui/app/variants/v11-graphite-dock.tsx`, `SearchPanel`; `testing-ui/app/shared/code.ts`, `searchProject`; picture `testing-ui/shots/v11-search.png`): one field, every line of the workspace that holds the text, grouped by file, a click opens the line. This file and `proto/pitwall/v1/pitwall.proto` are its contracts. They rank as `CONTRACTS.md` to `CONTRACTS-8.md` do, and every rule of those files still holds. Only the lead changes this file.

The protocol rules come from part 8's lead (18 Nov): take the next free arms (`Command` 98, `CommandResult` 65), add them at the end of their `oneof`, add only to protocol 2 (CONTRACTS-7.md 6.5), give the version table its row (CONTRACTS-7.md 2.4, `engine/net/src/version.rs`), and pull main right before the PR.

## 1. The command

| Command | Result | Stored | Beside | Refused in these workspace states (`FAILED_PRECONDITION`) |
|---|---|---|---|---|
| `search_files` (arm 98) | `search_results` (arm 65) | no | yes | every state but `READY` |

### 1.1 `search_files { workspace_id, query }`

1. `query` is the text to find, as typed. It is refused with `INVALID_ARGUMENT` when it is above `SEARCH_QUERY_MAX_BYTES`, or holds a NUL, a line end (`\n`, `\r`) or another control character. A query of fewer than `SEARCH_QUERY_MIN_CHARS` characters after trimming the spaces at both ends gives an empty `search_results` with `complete` true and runs nothing (the web: `needle.length < 2`).
2. The trimmed query is found as plain text, with no regard to case (rule 5), in every text file of the workspace that the Files tab lists as a file of its git (section 2), never in `.git`.
3. Gives `search_results { files, match_count, line_count, file_count, complete }`:
   - `files`: in the byte order of the paths, each `{ path, lines }`; `lines` in line order, each `{ line, text, ranges, cut }`. `line` counts from 1. `text` is the whole line without its line end, cut at `SEARCH_LINE_MAX_BYTES` at a character boundary (then `cut` is true). `ranges` are the matches in `text`, each `{ start, end }` in bytes of `text` (UTF-8), `end` not included, in order, not overlapping (the next match starts after the end of the one before, as the web's `indexOf(needle, from + needle.length)`). A match that does not end inside the cut text is not in `ranges`.
   - At most `SEARCH_LINES_MAX` lines in all, and at most `SEARCH_RESULT_BYTES` of encoded `files`: the engine stops adding lines at the first that would pass either, so a file can come with only its first lines.
   - `match_count`, `line_count`, `file_count`: every match, matching line and file with a match that the search counted, also those after the lines it gives. The app shows "<match_count> results in <file_count> files" and, when `line_count` is above the lines it got, "<n> more lines match. Type more to narrow the search."
   - `complete`: false when the count stopped before the end: at `SEARCH_COUNT_MAX` matching lines, or at `SEARCH_TIMEOUT` (the run is stopped, and what was found until then is the answer). The app then shows the counts with a "+".
4. A path that is not valid UTF-8 is left out, and not counted.
5. **No regard to case**: a character of the query matches a character of the line when both are equal after `char::to_lowercase` gives each exactly one character; a character whose lowercase is more than one character (for example `İ`) matches only itself. So every range covers whole characters of the line, and its byte length can differ from the query's.
6. Only the first `SEARCH_LINE_SCAN_MAX_BYTES` bytes of a line are scanned for matches (a minified file can have a line of megabytes); a line whose only matches are after them is not counted.
7. A file that git calls binary (a NUL in its first 8,000 bytes, git's rule; `-I`) is not searched.
8. The result fits in a message frame (CONTRACTS.md 2.1) by `SEARCH_RESULT_BYTES`; a result that does not is `INTERNAL`, never silence (CONTRACTS-3.md 11.1).

## 2. How the engine finds the lines

### 2.1 A project of kind `GIT`

One run of git in the folder of the workspace, with the environment of the project and the tools of `Tools`, as `list_files` runs git (`engine/work/src/files.rs`, `list_git`):

`git -c core.quotePath=false grep --no-color --no-column -I -n -z -i -F --untracked --exclude-standard --no-recurse-submodules -e <query> --`

- `--untracked --exclude-standard`: the tracked files and the untracked ones that git does not ignore, as `list_files` rule 1. The roots of `list_files` rule 2 (`.context/`, the shared folders, the copied files) are not searched: git ignores them, and so does a search in VS Code by default.
- `-i -F`: plain text with no regard to case for git's own choice of lines; the engine then finds the ranges by rule 1.1.5 and drops a line where it finds none (git's `-i` and rule 1.1.5 differ only for a few characters outside ASCII).
- `--no-column`: a repository's own config can set `grep.column`, and an agent can write that config; with it each line would carry a column field (E901 round 1).
- `-z`: each output line is `<path>\0<line number>\0<text>\n`. The output is read as it comes (a pipe read to its end, never a blocked pipe, AGENTS.md), parsed, and counted; reading stops at `SEARCH_COUNT_MAX` matching lines (the process is then stopped).
- Exit status 1 with no output: no match (an empty result, `complete` true). Any other failure: `TOOL_FAILED` with the fixed text `git could not search` (CONTRACTS-6.md section 2: what git printed goes to the log of the engine only).
- `SEARCH_TIMEOUT` after the start, the process (and what it started) is stopped; the answer is what was read until then, with `complete` false.

### 2.2 A project of kind `FOLDER`

No git runs (CONTRACTS-6.md 3.2 rule 6). The files are those that `list_files` gives for that project, from one walk (`walk_folder` itself, not page by page: links not followed, `.git`, `REBUILD_FOLDERS` and the project's `rebuildable` left out, at most `FILE_LIST_MAX`), in path order; each is opened with the rules of `read_file` (CONTRACTS-6.md 3.1: `O_NOFOLLOW`, the inode check), skipped when its first `BINARY_SNIFF_BYTES` hold a NUL or when it is above `FILE_READ_MAX_BYTES`, and its lines are found by rule 1.1.5 off the runtime. `SEARCH_COUNT_MAX` and `SEARCH_TIMEOUT` hold as in 2.1.

## 3. Protocol 2 only

Rows for the table of CONTRACTS-7.md 2.4:

| New in 2 | On a connection of version 1 |
|---|---|
| `Command` arm 98 `search_files`, `CommandResult` arm 65 `search_results`, and every field of their messages | A client never sends them. A host answers `INVALID_ARGUMENT` "This command needs protocol 2." |

The Mac app on a host of version 1: the Search tab shows "Update Bastion on <host name> to search its files." in place of the field.

## 4. The app (card A923)

1. **The Search tab** of the dock (today a placeholder) is the web's `SearchPanel`, in the web's look: the field ("Search in all files", the search glyph, a ring when focused), the line of counts under it, then each file (its glyph, its name in `text`, its folder in `mute`) and its lines (the number in `faint`, right-aligned in the width of the file's last number; the text in the code font in `soft`, the ranges on a light wash in `text`), the note of the lines that match beyond those shown. It takes the keyboard when it comes forward.
2. **When it asks.** `SEARCH_DEBOUNCE` after the last key, for the selected workspace. An answer of an older query (or of another workspace) is dropped. A query below `SEARCH_QUERY_MIN_CHARS` asks nothing and clears the list. A change of workspace keeps each workspace's query, and asks again for the new one.
3. **A click on a line** opens the file at that line, as a click on a line of the diff does (`ReviewController.openFile(_:line:)`, card A917).
4. **Keys.** ⇧⌘F brings the Search tab forward (it is opened where the layout keeps it when it was closed) and selects the field's text. The command bar (A922) gets "Search: Find in files" (⇧⌘F).
5. **Errors.** A refused or failed search shows its text under the field in `mute`, and keeps the last list.

## 5. Numbers

The lead writes each in `engine/core/src/limits.rs` and `apple/PitwallKit/Sources/PitwallKit/Limits.swift` (AGENTS.md rule 8), through card E901.

| Name | Value | What |
|---|---|---|
| `SEARCH_QUERY_MAX_BYTES` | 1,024 | A query, in UTF-8 |
| `SEARCH_QUERY_MIN_CHARS` | 2 | Characters of a trimmed query before a search runs (the web's) |
| `SEARCH_LINES_MAX` | 500 | Lines of one `search_results` (the web's) |
| `SEARCH_LINE_MAX_BYTES` | 1,000 | The text of one line in a result |
| `SEARCH_LINE_SCAN_MAX_BYTES` | 65,536 | What of one line is scanned for matches |
| `SEARCH_RESULT_BYTES` | 786,432 | Encoded `files` of one result (as `FILE_LIST_PAGE_BYTES`) |
| `SEARCH_COUNT_MAX` | 50,000 | Matching lines counted before the count stops |
| `SEARCH_TIMEOUT` | 10 s | One search |
| `SEARCH_DEBOUNCE` | 250 ms | The app: from the last key to the search (app only) |

## 6. Cards

| Card | What | Writer |
|---|---|---|
| E901 | The schema (arms 98 and 65 and their messages), the numbers of section 5 in both files, the row of section 3 in `version.rs`, `is_stored` (no) and `beside` (yes), the command in the engine by section 2, `pitwall.pb.swift` made again, and the tests `e901_` | Opus |
| A923 | `Connection.searchFiles` in PitwallKit, the Search tab by section 4, ⇧⌘F, the command of the bar, the tests `a923_` | Opus |

## 7. Decisions of the lead

1. **`git grep`, not the crates `ignore` and `grep-searcher`** that ARCHITECTURE.md section 9 names: the engine already runs git for `list_files` with the same rules of what a workspace's files are, and no dependency is added (AGENTS.md rule 4). A project of kind `FOLDER` has no git, and is searched in the engine (2.2).
2. **Plain text with no regard to case only**, as the web's Search tab. A regular expression, whole words and case are later options, each a field of `SearchFiles` (a new field only adds, CONTRACTS-7.md 6.5).
3. **One answer, no pages.** The web shows the first 500 lines and asks the owner to type more; so does the app. Paging would add a cursor for little.
4. **The roots are not searched** (2.1): VS Code does the same by default, and `.context/` holds the agents' scratch files.
5. **Case outside ASCII follows git's locale** in a project of kind `GIT`: when the engine has no UTF-8 locale, git's `-i` folds ASCII letters only, so "É" does not find "é" there (a project of kind `FOLDER` folds them, rule 1.1.5). Accepted for now (E901 round 1); a later card can give git a UTF-8 locale when the host has one.
