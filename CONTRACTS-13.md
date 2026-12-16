# Bastion: contract of part 13, the database browser (Postgres and SQLite, read only)

Date: 22 Nov 2026, first version, by the lead of part 13. (First written as part 11; renamed on 23 Nov because two other workspaces took parts 11 and 12, their card IDs and their protocol numbers: the voice agent version 2, `Command` 106 to 110 and `CommandResult` 71 to 74, and the start of a chat, `Command` 111 to 120 and `CommandResult` 75 to 80. This part's arms come after theirs.) The owner's ask is `docs/TODO.md` section 12, and his words of 22 Nov are in `notes/2026-11-22-owner-notes-data.md`. This file and `proto/bastion/v1/bastion.proto` (the block "part 13") are the contracts. They rank as `CONTRACTS.md` to `CONTRACTS-12.md` do, and every rule of those files still holds. Only the lead changes this file.

**What it builds.** The Mac app's Data tab, ported from the web's Data area (`testing-ui/app/data-area/`): the databases that the engine finds in a workspace, the tables of one, their rows, their structure, and a SQL console. Postgres (any host: local, Supabase, Neon, any other) and SQLite files. Beside it, the web's `.env` view in the Mac app's file tabs.

**The owner's rules (22 Nov), which every card follows.**

1. **Read only, everywhere.** Part 13 has no edit, no write path, no "Add row", no "Delete". A later part adds edits for Local connections first.
2. **Nothing runs that the owner did not ask for.** Opening a connection reads its schema (one round trip). Opening a table reads its first page. Everything else (an exact count, the full value of a cell, a console statement) runs only on a click. No prefetch, no background refresh, no connection at all before the owner opens one.
3. **No "rows that point here".** The row panel shows the row's own values only (`docs/TODO.md` 12.10).
4. **Not in part 13:** Redis, S3 and every other kind of store. When Redis comes, nothing is read before the owner presses Run (`docs/TODO.md` 12.6).

**Cards.** E1301 (the schema, the numbers, the finder, the commands' frame), then E1302 (Postgres) and E1303 (SQLite) side by side, A1301 (the `.env` view, any time: it needs no engine change), A1302 (the Data tab: connections, tables, rows) after E1301, A1303 (structure and console) after A1302. No two cards change the same file.

**Protocol rules** (as parts 9 and 10): the arms `Command` 121 to 127 and `CommandResult` 81 to 84, at the end of their `oneof`, protocol 2 only (CONTRACTS-7.md 6.5), with their row in the version table (section 9). On a connection of version 1 a host answers `INVALID_ARGUMENT` "This command needs protocol 2."

## 1. Limits

Written once in `engine/core/src/limits.rs` and once in `apple/BastionKit/Sources/BastionKit/Limits.swift` (both by E1301), each with its doc comment and this section. The walk of the finder uses `FILE_LIST_MAX`, and a file it reads uses `FILE_READ_MAX_BYTES`: they exist, and are not written again.

| Name | Value | For |
|---|---|---|
| `DATA_CONNECTIONS_MAX` | 50 | connections in one `data_connections` |
| `DATA_ENV_FILES_MAX` | 50 | env files that the finder reads in one workspace |
| `DATA_SQLITE_FILES_MAX` | 50 | SQLite files that the finder keeps in one workspace |
| `DATA_SCHEMA_OBJECTS_MAX` | 5000 | tables, views and materialized views in one `data_schema` |
| `DATA_FINDING_PERCENT` | 10 | inclusive lower percentage for Often missing and Often null among the eligible parent objects of a loaded JSON field (Documents, Shape design D) |
| `DATA_RESULT_BYTES` | 786432 | encoded connections, namespaces, structure or rows of one answer (as `SEARCH_RESULT_BYTES`) |
| `DATA_PAGE_ROWS` | 200 | rows of one `read_data_rows` page |
| `DATA_QUERY_ROWS_MAX` | 1000 | rows of one console result |
| `DATA_PLAN_ESTIMATE_FACTOR` | see CONTRACTS.md §5 | visual comparison of reported actual rows per loop with estimated rows, never for a skipped step |
| `DATA_CELL_MAX_BYTES` | 4096 | the text of one cell in a page or a console result |
| `DATA_CELL_FULL_MAX_BYTES` | 524288 | the text of one cell read with `read_data_cell` |
| `DATA_SQL_MAX_BYTES` | 65536 | one console statement |
| `DATA_FILTERS_MAX` | 10 | filters of one `read_data_rows` |
| `DATA_FILTER_VALUE_MAX_BYTES` | 1024 | the value of one filter |
| `DATA_CONNECT_TIMEOUT` | 10 s | opening one session |
| `DATA_QUERY_TIMEOUT` | 30 s | one statement (from `docs/TODO.md` 12.3) |
| `DATA_IDLE_CLOSE` | 300 s | a session with no command is closed |
| `DATA_SQLITE_BUSY_TIMEOUT` | 2 s | SQLite waits this long for a writer's lock |
| `DATA_HISTORY_MAX` | 100 | the app: console statements kept for each connection (app only) |

## 2. The finder (E1301)

The finder runs on the machine of the workspace (the host), on the workspace's own folder: the copies of the `.env*` files that the copy list made (ARCHITECTURE.md 22.2), and the files the agents and the project made since. It reads files only. It never opens a network connection.

### 2.1 One walk

One walk of the workspace folder with the rules of `walk_folder` (`engine/work/src/files.rs`: links not followed, `.git`, `REBUILD_FOLDERS` and the project's `rebuildable` not entered), stopping at `FILE_LIST_MAX` entries, off the runtime (`spawn_blocking`). It keeps, in walk order (byte order of the paths):

1. **Env files.** A file named `.env` or whose name starts with `.env.`, except names that end in `.example`, `.sample`, `.template` or `.dist`. At most `DATA_ENV_FILES_MAX`. One above `FILE_READ_MAX_BYTES` is skipped, and the log says so with its path.
2. **`supabase/config.toml`**, at any depth.
3. **SQLite files.** A file whose name ends (with no regard to case) in `.db`, `.sqlite`, `.sqlite3` or `.db3`, and whose first 16 bytes are `SQLite format 3` and a NUL. At most `DATA_SQLITE_FILES_MAX`.

Each file is opened with the open rules of `read_file` (CONTRACTS-6.md 3.1: `O_NOFOLLOW`, the inode check). A file that cannot be read is skipped and logged with its path and cause.

### 2.2 Reading an env file

The subset of dotenv that real files use. Lines end at `\n`; a `\r` before it is removed.

1. A blank line, and a line whose first character that is not a space is `#`, is skipped.
2. An optional `export ` at the start is dropped.
3. The key is `[A-Za-z_][A-Za-z0-9_.-]*`, then optional spaces, `=`, optional spaces. A line without it is skipped.
4. The value:
   - starts with `'`: everything up to the next `'`, which may be on a later line, as it is;
   - starts with `"`: everything up to the next `"` not after a `\`, which may be on a later line; `\n`, `\r`, `\t`, `\"` and `\\` become their character; `${NAME}` is expanded (rule 5);
   - else: up to the end of the line or the first ` #` (a space, then `#`), trimmed; `${NAME}` is expanded.
   - A quote that never closes: the line is skipped, and the reading goes on at the next line.
5. `${NAME}` is the value of `NAME` given earlier in the same file, else in the file `.env` of the same folder, else empty. Nothing else is expanded (no `$NAME`, no command). The values of one file, expanded, hold at most `FILE_READ_MAX_BYTES` in all; a key whose expansion would pass it is left out (`B=${A}${A}`, `C=${B}${B}`… doubles at each line, and a file of a cloned project must not fill the host's memory; lead, 23 Nov).
6. A key given twice: the later value wins.

### 2.3 What is a Postgres connection

1. **A URL in any key.** A value (after rule 2.2) that starts, with no regard to case, with `postgres://`, `postgresql://` or `postgresql+<driver>://` (`<driver>` is `[a-z0-9_]+`, for example `postgresql+asyncpg://` of Python). The key's name does not matter: `OLD_POSTGRES_URL` and `beta2_URL` count. It is read by 3.4; a value that does not read is skipped, and the log has the file and the key, never the value.
2. **The set of libpq.** A file with `PGHOST` is one connection made of `PGHOST`, `PGPORT`, `PGUSER`, `PGPASSWORD`, `PGDATABASE` and `PGSSLMODE` of that file, with the defaults of 3.4.
3. **A local Supabase.** Each `supabase/config.toml`: the `port` of its `[db]` table (54322 when the table or the key is missing), as `postgres://postgres:postgres@127.0.0.1:<port>/postgres`: the fixed login of every local Supabase. Read line by line: inside `[db]`, a line `port = <digits>`.

### 2.4 Merging

The same database often appears many times (Vercel writes one database as five to seven keys).

1. Connections with the same host (lower case), port, database and user are one. Its sources are every file and key where it was found, in walk order, and its password is the first source's.
2. A pooled address and a direct address of the same database are one, and the direct address is kept, when both were found: Neon (the host's first label ends in `-pooler`: the same host without it) and Supabase (user `<user>.<ref>` at a host that ends in `.pooler.supabase.com`, and user `<user>` at `db.<ref>.supabase.co`). The pooled source joins the sources of the direct one.

### 2.5 SQLite

Each file of 2.1 rule 3 is one connection. Its address is its path relative to the workspace.

### 2.6 The tag

| Tag | When |
|---|---|
| `PRODUCTION` | The path or the key of any source holds `prod`, with no regard to case (`.env.production`, `PROD_DATABASE_URL`) |
| `LOCAL` | Else: the host is `localhost`, `127.0.0.1` or `::1`, or a Unix socket folder; and every SQLite file |
| `REMOTE` | Else |

Every tag is read only in part 13. The tag tells the owner where the data lives, and `PRODUCTION` puts the red frame of the web around the Data tab (5.2).

### 2.7 What leaves the engine

- `connection_id`: the first 16 hex digits of the SHA-256 of `postgres`, NUL, host, NUL, port, NUL, database, NUL, user (or `sqlite`, NUL, the relative path). The same database gets the same ID in every run, so the app can remember the last one opened.
- `address`: `postgres://<user>:••••@<host>:<port>/<database>`, with no query string; the user, the host and the database back in percent form for `%`, `@`, `:`, `/`, `?`, `#`, `[`, `]`, a space, a control character and every byte above ASCII (the `:` of an IPv6 host and the `/` of a socket folder kept), so a decoded user like `admin@trusted.example.com` never makes the owner read another host (lead, 23 Nov); `postgres://<user>@<host>:<port>/<database>` when there is no password; a Unix socket folder in brackets as the host. A SQLite file: its relative path.
- `name`: the database's name; for SQLite, the file's name.
- **Never:** a password, a query string, or any other value of an env file. Not in an answer, an error or a log. The finder's answer, with the passwords, stays in the engine's memory for the workspace (3.2).

## 3. The commands (E1301 the frame, E1302 Postgres, E1303 SQLite)

| Command (arm) | Result (arm) | What |
|---|---|---|
| `list_data_connections` (121) | `data_connections` (81) | The finder (section 2) |
| `read_data_schema` (122) | `data_schema` (82) | The namespaces, tables, views and their columns (3.5) |
| `read_data_structure` (123) | `data_structure` (83) | Everything about one table or view (3.6) |
| `read_data_rows` (124) | `data_result` (84) | One page of a table or view (3.7) |
| `run_data_query` (125) | `data_result` (84) | One console statement (3.8) |
| `read_data_cell` (126) | `data_result` (84) | The full value of one cell (3.9) |
| `stop_data_run` (127) | `done` | Stops a run (3.10) |

### 3.1 Rules of every data command

1. From the device `cli`: refused with `FAILED_PRECONDITION` "Use the app." (an agent speaks as `cli`; it already has the project's files, and the owner's browser is not its tool).
2. Not stored as a command result (`is_stored` no: the answers hold the owner's data). All are `beside`.
3. The workspace must be `READY`, else `FAILED_PRECONDITION`, as `search_files` (`engine/work/src/review.rs`). `stop_data_run` has no workspace and no such check.
4. `connection_id` that the workspace's last finder answer does not have: the finder runs once more; still unknown: `NOT_FOUND` "The connection is not in this workspace any more. Refresh the list."
5. `run_id`: a UUID in lower case (CONTRACTS.md section 3), else `INVALID_ARGUMENT`. A `run_id` that is running: `INVALID_ARGUMENT`.
6. A failure to open a session: `TOOL_FAILED` "Could not connect to <address>: <reason>." `<reason>` is the driver's text (for example `password authentication failed for user "app"`), which never holds the password, and `<address>` is that of 2.7. A failure of a statement is not an error of the command: it is `DataResult.error` (3.11).
7. Every answer fits in a frame by `DATA_RESULT_BYTES`; one that does not is `INTERNAL`, never silence (CONTRACTS-3.md 11.1).

### 3.2 `list_data_connections { workspace_id }`

Runs the finder, keeps its answer for the workspace in the engine's memory (it replaces the one before; a session whose connection is no longer in it is closed), and answers `data_connections { connections, cut }`: Postgres connections in the walk order of their first source, then SQLite files in path order; at most `DATA_CONNECTIONS_MAX` (then `cut` true). It opens no session.

### 3.3 Sessions

**Postgres** (E1302).

- At most two sessions for each workspace and connection: **browse** (schema, structure, rows, cell) and **console** (`run_data_query`), so a long console statement never freezes the grid. A session opens at the first command that needs it, within `DATA_CONNECT_TIMEOUT`, with `application_name` `bastion`, and runs one command at a time (the next waits its turn).
- **Only the simple query protocol** (`simple_query` and `simple_query_raw` of `tokio-postgres`). Every value comes as Postgres's own text, for every type, and no statement is prepared, so a transaction pooler works (Supabase's port 6543, PgBouncer). No command of part 13 uses `prepare`, `query` or `query_typed`.
- **Each command is one transaction that is never committed.** It is sent as one string: `BEGIN READ ONLY; SET LOCAL statement_timeout = <DATA_QUERY_TIMEOUT in ms>; SET LOCAL standard_conforming_strings = on; <the statements>`, then `ROLLBACK` as its own query once the results are read, also after an error (a `ROLLBACK` with no transaction is a warning, ignored). Because the `SET` is `LOCAL`, it holds through a transaction pooler.
- Closed after `DATA_IDLE_CLOSE` with no command, after a console run stopped at its cap (3.8), when its connection leaves the finder's answer, and when the engine stops.

**SQLite** (E1303). One connection for each workspace and file, opened by `rusqlite` with `SQLITE_OPEN_READ_ONLY`, `SQLITE_OPEN_NO_MUTEX` and `SQLITE_OPEN_NOFOLLOW`, then `PRAGMA query_only = ON` (set again before each console statement) and a busy timeout of `DATA_SQLITE_BUSY_TIMEOUT`. The console refuses `ATTACH` and `VACUUM` by their first word with SQLite's read-only error: `query_only` lets `ATTACH` open any SQLite file of the host, and `VACUUM INTO` makes a file. A `BEGIN` of the console is rolled back at the end of its run. The path is resolved by the path rule of the workspace (no link out of it). All of its work runs off the runtime (`spawn_blocking`); a run longer than `DATA_QUERY_TIMEOUT` is stopped with the connection's interrupt. Closed as a Postgres session is.

### 3.4 A Postgres address (E1301 reads it, E1302 connects)

The engine reads the URL itself, in the finder (2.3 needs the host, port, database and user to merge and name a connection): the parser of `tokio-postgres` refuses unknown parameters (Prisma's `schema` and `pgbouncer`, Neon's `options`) and the `sslmode` values `verify-ca` and `verify-full`.

- `postgres[ql][+driver]://[user[:password]@][host][:port][/database][?params]`, percent-decoded. The user and password part runs to the **last** `@` of the whole URL when the text before its first `@` holds a `:`, else to the last `@` before the first `?` or `#`; the password is everything after its first `:`. So a password written with a raw `/`, `@`, `?` or `#` is read whole (ceiling: a URL with a password and an `@` in a query value no longer reads its host, and fails to open; such a URL is rare, and the reading never leaks) and never shows in `address`, `name` or a log (lead, 23 Nov). A host in brackets is IPv6. Several hosts (`h1,h2`): the first. The `host` parameter, when it starts with `/`, is a Unix socket folder.
- Defaults: port 5432; database: the user's name. No user: the connection is skipped by the finder (the log says why).
- Parameters read: `sslmode`, `channel_binding`, `host`, `port`, `user`, `password`, `dbname`. Others are dropped. `sslcert`, `sslkey` or `sslrootcert` present: opening fails with `TOOL_FAILED` "This address needs a certificate file (sslcert, sslkey or sslrootcert), which Bastion cannot use yet."
- **TLS**, as libpq does it:

| `sslmode` | The engine |
|---|---|
| `disable` | No TLS |
| `allow`, `prefer`, or none | TLS when the server offers it, else none; the certificate not checked; a TLS handshake that fails is tried once more without TLS, as libpq does |
| `require` | TLS; the certificate not checked |
| `verify-ca` | TLS; the chain checked against the system's roots (`rustls-native-certs`) |
| `verify-full` | TLS; the chain and the host name checked |
| anything else | Opening fails with `TOOL_FAILED` "Unknown sslmode <value>." |

  TLS goes through `tokio-rustls` with the engine's provider (`ring`), by an adapter of `tokio-postgres`'s `MakeTlsConnect` in the engine (no other crate). "Not checked" still checks the handshake's signatures. `channel_binding` `require` (Neon's addresses carry it) uses `tls-server-end-point` (RFC 5929 section 4.1: the hash of the server's certificate by its signature's hash algorithm, SHA-256 for MD5 and SHA-1); `prefer` uses it when TLS is on; `disable` never.

### 3.5 `read_data_schema { workspace_id, connection_id, refresh }`

Kept for the connection until `refresh` is true or the connection leaves the finder's answer (not when an idle session closes); a kept schema answers with no query.

- **Postgres:** one round trip on the catalog (`pg_namespace`, `pg_class`, `pg_attribute`, `format_type`, `pg_attrdef`, `pg_constraint`, `pg_enum`, `pg_description`), as one simple query of several `SELECT`s, plus `server_version`.
  - Namespaces: all but `pg_catalog`, `information_schema`, `pg_toast`, and names that start with `pg_temp_` or `pg_toast_temp_`. `public` first, then by name.
  - Objects: tables (`relkind` `r` and `p`), views (`v`), materialized views (`m`), foreign tables (`f`); a partition (`relispartition`) is left out, its parent stays. By name. `row_estimate` is `reltuples` when it is 0 or more (`has_estimate` true); -1 (never analyzed) gives `has_estimate` false. **Never a `count`.**
  - Columns: `attnum` above 0, not dropped, in `attnum` order: name, type (`format_type`), nullable, default (`pg_get_expr`), position in the primary key (0 when not in it), comment.
  - Enums of each namespace with their labels in order (the type of a column can be one).
  - `server`: `PostgreSQL <server_version>`.
- **SQLite:** one namespace `main`; objects from `sqlite_schema` (`table` and `view`, not names that start with `sqlite_`); columns from `pragma_table_xinfo` (hidden columns left out); the declared type as written (may be empty); `has_estimate` false; no enums; `server`: `SQLite <sqlite_version()>`.
- At most `DATA_SCHEMA_OBJECTS_MAX` objects and `DATA_RESULT_BYTES`: the engine stops adding at the first object that would pass either, and sets `cut`.

### 3.6 `read_data_structure { workspace_id, connection_id, namespace, name }`

The object must be in the kept schema, else `NOT_FOUND` "No table <namespace>.<name>. Refresh the schema." One round trip (Postgres: one simple query of several `SELECT`s).

| Field | Postgres | SQLite |
|---|---|---|
| `object` | As in the schema, with its columns | Same |
| `primary_key_name` | The constraint's name | Empty |
| `keys_out`, `keys_in` | `pg_constraint` `f` from this table, and to it from any table: name, from and to (namespace, name, columns), `on_update`, `on_delete` as SQL words (`CASCADE`, `NO ACTION`…) | `pragma_foreign_key_list` of this table; to it: that of every table |
| `indexes` | Name, `pg_get_indexdef`, unique, primary | `pragma_index_list` with the `sql` of `sqlite_schema` (empty for an automatic index) |
| `index_activity` | Join the same indexes by OID to `pg_am` and `pg_stat_user_indexes`. Each has its exact index name, access method and ordered key expressions, without INCLUDE columns. For ordinary indexes report bytes and, with track_counts on and statistics available, scans. A missing measurement stays absent. Zero scans covers only the statistics period and says nothing about whether an index is needed. | None |
| `view_sources` | Namespaces and names of the distinct visible relations on which the view or materialized view’s return rule directly depends. No recursion through other views, system or partition tables. Empty also when unavailable. The app links only exact matches in the current schema. | None |
| `checks` | `pg_constraint` `c`: name, `pg_get_constraintdef` | None (they are in `definition`) |
| `triggers` | `pg_trigger`, not internal: name, `pg_get_triggerdef` | `sqlite_schema` `trigger` of this table: name, `sql` |
| `row_security`, `row_security_forced`, `policies` | `relrowsecurity`, `relforcerowsecurity`, `pg_policy`: name, permissive, command, roles, `using`, `with_check` (`pg_get_expr`) | False, none |
| `has_size`, `total_bytes`, `table_bytes`, `index_bytes` | `pg_total_relation_size`, `pg_relation_size`, `pg_indexes_size` (true for tables and materialized views) | False |
| `definition` | A view's or a materialized view's `pg_get_viewdef` | The `CREATE` statement from `sqlite_schema` |

### 3.7 `read_data_rows { workspace_id, connection_id, run_id, namespace, name, sort_column, descending, filters, offset }`

The object and every column named must be in the kept schema (else `NOT_FOUND` as 3.6, or `INVALID_ARGUMENT` for a column). The engine writes one `SELECT`; nothing else of the request becomes SQL text but through rules 4 and 5:

1. `SELECT <every column> FROM <namespace>.<name> [WHERE <filters, joined by AND>] ORDER BY <order> LIMIT <DATA_PAGE_ROWS + 1> OFFSET <offset>`.
2. Order: `sort_column` when given (`DESC` when `descending`), then the primary key's columns in key order as the tie-break. No `sort_column`: the primary key. No primary key: no `ORDER BY` (Postgres), `rowid` (a SQLite table with a rowid), none (a SQLite view).
3. Filters, at most `DATA_FILTERS_MAX`, each `{ column, op, value }`; `value` at most `DATA_FILTER_VALUE_MAX_BYTES`, no NUL (else `INVALID_ARGUMENT`); `IS_NULL` and `NOT_NULL` ignore it:

| `op` | Postgres | SQLite (the value bound as a parameter `?`) |
|---|---|---|
| `EQUAL`, `NOT_EQUAL`, `LESS`, `GREATER` | `<col> = <lit>` (`<>`, `<`, `>`), the literal untyped, so Postgres reads it as the column's type; a value that does not read (`abc` for an integer) is a statement error (3.11) | `<col> = ?` (`<>`, `<`, `>`) |
| `CONTAINS` | `strpos(lower(<col>::text), lower(<lit>)) > 0` | `instr(lower(<col>), lower(?)) > 0` |
| `STARTS_WITH` | `left(<col>::text, char_length(<lit>)) = <lit>` | `substr(<col>, 1, length(?)) = ?` |
| `IS_NULL`, `NOT_NULL` | `<col> IS NULL`, `IS NOT NULL` | Same |

4. **Names** come from the kept schema only, each in `"…"` with every `"` doubled.
5. **Postgres literals** are `E'…'` with every `\` and every `'` doubled. An `E` string reads `\` as an escape whatever `standard_conforming_strings` says, so the literal is safe on every server. (Not `'…'` relying on the `SET LOCAL` of 3.3: Postgres lexes the whole text of a simple query before it runs its first statement, so that `SET` cannot change how the same text is read; on a server, database or role with `standard_conforming_strings = off`, `\'` would end the literal early. Review of E1302, 24 Nov.) The test of E1302 proves it on a database with `standard_conforming_strings = off`, with a value that holds `'`, `\`, `\'`, `\'; COMMIT; DELETE FROM t; --` and `'; DROP TABLE x; --`.
6. Answer: `columns` (name and type from the schema), at most `DATA_PAGE_ROWS` rows, `more` true when the extra row came, `elapsed_ms`. A first row that alone passes `DATA_RESULT_BYTES` is `INTERNAL` (3.1 rule 7), never an empty page with `more`, which the app would ask again forever. The engine stops adding rows at the first that would take the encoded rows above `DATA_RESULT_BYTES` (200 rows of 4 KB cells would) and then sets `more`; so a page can hold fewer than `DATA_PAGE_ROWS` rows, and the next page starts at `offset` plus the rows received, never plus 200.

### 3.8 `run_data_query { workspace_id, connection_id, run_id, sql }` (the console)

- `sql`: 1 to `DATA_SQL_MAX_BYTES` bytes after trimming, no NUL, else `INVALID_ARGUMENT`. In both drivers an `offset` above `i64::MAX` in 3.7 is `INVALID_ARGUMENT`.
- **Postgres, what runs:** only reads. Before anything is sent, the engine splits the text as Postgres's lexer does (quotes, `E'…'`, `B'…'`, `X'…'`, `U&'…'`, quoted names, dollar quotes, nested comments, a quote continued over a newline) and looks at the first keyword of every statement, not only the first. It runs `SELECT`, `WITH`, `VALUES`, `TABLE`, `EXPLAIN` and `SHOW`, and `SET` and `RESET` of a setting that is not the transaction's. It refuses the first keyword of every other statement of Postgres (`ABORT`, `ALTER`, `ANALYZE`, `BEGIN`, `CALL`, `COMMIT`, `COPY`, `CREATE`, `DELETE`, `DISCARD`, `DO`, `DROP`, `END`, `INSERT`, `PREPARE`, `RELEASE`, `ROLLBACK`, `SAVEPOINT`, `START`, `UPDATE` and the rest of `gram.y`), and a `SET` or `RESET` with a word or quoted name that holds `TRANSACTION`, or a `U&"…"` name (`SET TRANSACTION READ WRITE` and `SET transaction_read_only = off` turn the transaction read-write before its first query). The text is split twice, with `standard_conforming_strings` on and off, and refused if either finds such a statement: Postgres reads the whole text with the session's own setting before the `SET LOCAL` of 3.3 runs, and a database can have it off. A statement whose first word is no keyword of a statement is a syntax error, so Postgres runs none of the text: it is sent, and the console shows Postgres's error and position.
- **The refusal:** nothing is sent, and no session opens. The answer is `data_result` with `error { code: "25006", message: "The console only reads, in a read-only transaction. It runs SELECT, WITH, VALUES, TABLE, EXPLAIN, SHOW, SET and RESET.", detail: "<KEYWORD> is refused, so nothing was sent to the database." }` (for a `SET` or `RESET`: "SET of a transaction setting is refused, …"), shown where a statement error goes.
- **Postgres, a read:** the text goes as it is inside the transaction of 3.3, on the console session. Rows are read as they come (`simple_query_raw`), at most `DATA_QUERY_ROWS_MAX` and `DATA_RESULT_BYTES`; at the cap the engine stops reading, sets `more`, sends a cancel request (`cancel_token`, with the session's TLS mode), and closes the session (the rest of the result cannot be skipped), so the next run opens a new one. When the text holds several statements, the answer is the first that gives rows (or the last command's tag when none does), and `notice` says "Only the first result is shown." `columns` have names only: the simple protocol gives no type through the driver (decision 1). `tag` is the first keyword of the statement that gave the answer, in capitals, with the row count after it when it gave rows (`SELECT 200`, `EXPLAIN 12`): the driver's simple protocol gives the count, not the server's tag text.
- **SQLite:** one statement: a text with more than one (more than spaces and comments after the first) is `INVALID_ARGUMENT` "Run one statement at a time." `columns` carry the declared type when SQLite knows it. `tag` is `SELECT <n>` or the first word of the statement.
- **Read only.** On Postgres a statement that is not a read is refused before it is sent, and `BEGIN READ ONLY` still stops a write inside a read (`WITH … DELETE`, `EXPLAIN ANALYZE INSERT`, `SELECT … INTO`): both answer SQLSTATE `25006`. On SQLite a write fails with "attempt to write a readonly database". The console shows each as a statement error. What a read can still do through a function with side effects needs a role with read rights only (decision 4).

### 3.9 `read_data_cell { workspace_id, connection_id, run_id, namespace, name, column, key }`

The full text of one cell, for "open in full" and JSON. The object needs a primary key, else `FAILED_PRECONDITION` "This table has no primary key."; `key` holds the text of each key column in key order (the count must match, else `INVALID_ARGUMENT`). `SELECT <column> FROM <object> WHERE <key col> = <lit> AND …` (rules 3.7.4 and 3.7.5; SQLite binds). Answer: one column; one row (none when the row is gone); the cell cut at `DATA_CELL_FULL_MAX_BYTES`.

### 3.10 `stop_data_run { run_id }`

A run of `read_data_rows`, `run_data_query` or `read_data_cell` with that ID: Postgres sends a cancel request; SQLite interrupts. Answers `done` at once; the run answers on its own, with the statement error. An unknown or ended `run_id`: `done`.

### 3.11 Values and statement errors

- A cell is `{ text, is_null, cut, bytes }`. `text` is cut at a character boundary to `DATA_CELL_MAX_BYTES` (`DATA_CELL_FULL_MAX_BYTES` for `read_data_cell`), `cut` then true, and `bytes` is always the full length. `NULL` is `is_null` true and `text` empty, so an empty string and `NULL` differ.
- **Postgres:** the server's text form of every type (`bytea` as `\x…`, JSON as written, times as the session's `DateStyle`); a value that is not UTF-8 becomes one U+FFFD with `cut` true and `bytes` 0, and never ends the session (the driver gives no raw bytes of a simple-query field, so the valid part cannot be kept; Postgres 16 sends such bytes only after the console changed `client_encoding`; a column name or tag that is not UTF-8 still ends the session, inside the driver).
- **SQLite:** `INTEGER` as decimal; `REAL` as Rust's shortest form of the `f64`; `TEXT` as it is (bytes that are not UTF-8 become U+FFFD); `BLOB` as `x'<hex>'` of its first `DATA_CELL_MAX_BYTES / 2` bytes, `cut` when longer.
- **A statement that fails** answers `data_result` with `error { message, detail, hint, position, code }`: Postgres's fields (`position`: 1-based character in the statement, 0 when none; `code`: the SQLSTATE); SQLite's message and its extended code in `code`. The timeout: Postgres's own `57014` "canceling statement due to statement timeout"; SQLite "The statement ran longer than 30 seconds and was stopped." A stop: Postgres's `57014` "canceling statement due to user request"; SQLite "Stopped."

## 4. The schema (E1301)

The block "part 13" of `proto/bastion/v1/bastion.proto`, each message and field with a comment in the style of the file (what it holds, its limit, the section of this file).

```proto
// Command arms
ListDataConnections list_data_connections = 121;
ReadDataSchema read_data_schema = 122;
ReadDataStructure read_data_structure = 123;
ReadDataRows read_data_rows = 124;
RunDataQuery run_data_query = 125;
ReadDataCell read_data_cell = 126;
StopDataRun stop_data_run = 127;
// CommandResult arms
DataConnectionList data_connections = 81;
DataSchema data_schema = 82;
DataStructure data_structure = 83;
DataResult data_result = 84;

message ListDataConnections { string workspace_id = 1; }
message ReadDataSchema { string workspace_id = 1; string connection_id = 2; bool refresh = 3; }
message ReadDataStructure { string workspace_id = 1; string connection_id = 2; string namespace = 3; string name = 4; }
message ReadDataRows { string workspace_id = 1; string connection_id = 2; string run_id = 3; string namespace = 4; string name = 5;
  string sort_column = 6; bool descending = 7; repeated DataFilter filters = 8; uint64 offset = 9; }
message RunDataQuery { string workspace_id = 1; string connection_id = 2; string run_id = 3; string sql = 4; }
message ReadDataCell { string workspace_id = 1; string connection_id = 2; string run_id = 3; string namespace = 4; string name = 5;
  string column = 6; repeated string key = 7; }
message StopDataRun { string run_id = 1; }

enum DataKind { DATA_KIND_UNSPECIFIED = 0; DATA_KIND_POSTGRES = 1; DATA_KIND_SQLITE = 2; }
enum DataTag { DATA_TAG_UNSPECIFIED = 0; DATA_TAG_LOCAL = 1; DATA_TAG_REMOTE = 2; DATA_TAG_PRODUCTION = 3; }
enum DataObjectKind { DATA_OBJECT_KIND_UNSPECIFIED = 0; DATA_OBJECT_KIND_TABLE = 1; DATA_OBJECT_KIND_VIEW = 2;
  DATA_OBJECT_KIND_MATERIALIZED_VIEW = 3; DATA_OBJECT_KIND_FOREIGN_TABLE = 4; }
enum DataFilterOp { DATA_FILTER_OP_UNSPECIFIED = 0; DATA_FILTER_OP_EQUAL = 1; DATA_FILTER_OP_NOT_EQUAL = 2; DATA_FILTER_OP_LESS = 3;
  DATA_FILTER_OP_GREATER = 4; DATA_FILTER_OP_CONTAINS = 5; DATA_FILTER_OP_STARTS_WITH = 6; DATA_FILTER_OP_IS_NULL = 7;
  DATA_FILTER_OP_NOT_NULL = 8; }

message DataConnectionList { repeated DataConnection connections = 1; bool cut = 2; }
message DataConnection { string connection_id = 1; DataKind kind = 2; string name = 3; string address = 4; DataTag tag = 5;
  repeated DataSource sources = 6; }
message DataSource { string path = 1; string key = 2; }   // key empty for a SQLite file and supabase/config.toml

message DataSchema { string server = 1; repeated DataNamespace namespaces = 2; bool cut = 3; }
message DataNamespace { string name = 1; repeated DataObject objects = 2; repeated DataEnum enums = 3; }
message DataObject { string name = 1; DataObjectKind kind = 2; bool has_estimate = 3; uint64 row_estimate = 4; string comment = 5;
  repeated DataColumn columns = 6; }
message DataColumn { string name = 1; string type = 2; bool nullable = 3; string default_value = 4; uint32 key_position = 5;
  string comment = 6; }
message DataEnum { string name = 1; repeated string labels = 2; }

message DataStructure { DataObject object = 1; string primary_key_name = 2; repeated DataForeignKey keys_out = 3;
  repeated DataForeignKey keys_in = 4; repeated DataIndex indexes = 5; repeated DataNamedText checks = 6;
  repeated DataNamedText triggers = 7; bool row_security = 8; bool row_security_forced = 9; repeated DataPolicy policies = 10;
  bool has_size = 11; uint64 total_bytes = 12; uint64 table_bytes = 13; uint64 index_bytes = 14; string definition = 15;
  repeated DataIndexActivity index_activity = 16; repeated DataViewSource view_sources = 17; }
message DataViewSource { string namespace = 1; string name = 2; }
message DataIndexActivity { string name = 1; string access_method = 2; optional uint64 bytes = 3;
  optional uint64 scans = 4; repeated string keys = 5; }
message DataForeignKey { string name = 1; string from_namespace = 2; string from_name = 3; repeated string from_columns = 4;
  string to_namespace = 5; string to_name = 6; repeated string to_columns = 7; string on_update = 8; string on_delete = 9; }
message DataIndex { string name = 1; string definition = 2; bool unique = 3; bool primary = 4; }
message DataNamedText { string name = 1; string definition = 2; }
message DataPolicy { string name = 1; bool permissive = 2; string command = 3; repeated string roles = 4; string using = 5;
  string with_check = 6; }

message DataFilter { string column = 1; DataFilterOp op = 2; string value = 3; }
message DataResult { repeated DataResultColumn columns = 1; repeated DataRow rows = 2; bool more = 3; uint32 elapsed_ms = 4;
  string tag = 5; DataQueryError error = 6; string notice = 7; }
message DataResultColumn { string name = 1; string type = 2; }
message DataRow { repeated DataCell cells = 1; }
message DataCell { string text = 1; bool is_null = 2; bool cut = 3; uint64 bytes = 4; }
message DataQueryError { string message = 1; string detail = 2; string hint = 3; uint32 position = 4; string code = 5; }
```

## 5. The app

### 5.1 The `.env` view (A1301)

The web's `testing-ui/app/variants/v11-env.tsx` with its parser and masks in `testing-ui/app/shared/env-file.ts`, in the Mac app: a file tab whose file is an env file (`.env`, `.env.*`, `*.env`) and not binary shows it in place of the editor, as the web does (`v11-graphite-dock.tsx` 815 to 852). It reads and writes through the commands that exist (`read_file`, `write_file`): no engine change. Organized (the default) and Raw (the editor, at a line); groups by service or by the file's headings; each line's key, comment, masked value (Show and Hide, "N chars"), its tags (Missing, Commented out, Replaced, Public); the keys missing against the file's template (`.env.example` and the others of `templateOf`); add-only editing (a new key and value, written through `write_file`); a filter. The masks are the web's (`shown`): the value of a key never shows until the owner clicks Show, and nothing of a value goes to a log. **Stricter than the web where the web leaks** (lead, 23 Nov, from a security review of A1301): (a) in a URL, the user and password part is everything between `://` and an `@`: the **last** `@` of the whole value when the text before its first `@` holds a `:` (a password, which may hold `/`, `@`, `?` or `#`), else the last `@` before the first `?` or `#`; everything after the first `:` of that part is masked; (c) a value of more than one line (a trailing line break counts) is masked whole, as "•••• N lines": URL rules read one line, and a multi-line value is a key, a certificate or JSON; (b) a key that matches the web's secret-key list is masked even when its value is a number (`REDIS_PASSWORD=123456`); only `true`, `false`, `yes`, `no`, `on`, `off` and a path stay shown for it. Masking too much is accepted; masking too little is a bug. The web keeps its own rules (it shows made-up data, and `testing-ui/` is never changed).

### 5.2 The Data tab (A1302, A1303)

One dock tab, `data`, per window, for the selected workspace, in the web's look. The owner picked **Inspector** on 22 Nov for the two pages that have one (the home's variant d, the rows' variant e). Structure and console have no Inspector, and port their variant a until the owner picks another:

| Page | The web | Card |
|---|---|---|
| Connections (the tab's home) | `data-area/pages/home/variant-d.tsx` ("Inspector") with `logic.ts` and `parts.tsx`, pictures `testing-ui/shots/data/home/d-*.png` | A1302 |
| Table rows | `data-area/pages/sql-rows/variant-e.tsx` ("Inspector") and `parts.tsx`, picture `shots/data/sql-rows/e-1512.png` | A1302 |
| Table structure | `data-area/pages/sql-structure/variant-a.tsx` ("Reading view") and `parts.tsx`, pictures `shots/data/sql-structure/a-*.png` | A1303 |
| SQL console | `data-area/pages/sql-console/variant-a.tsx` ("Stacked"), `panes.tsx`, `console.tsx`, `output.tsx`, pictures `shots/data/sql-console/a-*.png` | A1303 |

1. **How it opens.** A button with the database glyph and the count, in the title bar's right row (`DockWindow`'s `headerRight`), shown only when the selected workspace has a connection, as the web's (`v11-graphite-dock.tsx` 1669 to 1681). The command bar gets "Data: Open the databases". The app asks `list_data_connections` once for each workspace when it is first selected in a run, and again on the home's Refresh; it caches the answer. That reads files on the host and opens no database (owner's rule 2).
2. **Home** (Inspector). A dense grid of the connections: Name, Kind, Tag, State, Holds, Found in (the first source, `.env.local · DATABASE_URL`, "+ N more" when it has more). Above it: the filter, the tag switch (All, Local, Remote, Production, each with its count) and the kind menu. Kind is read from the address by the app: "Supabase Postgres" (a host in `supabase.co` or `pooler.supabase.com`, or the source `supabase/config.toml`), "Neon" (`neon.tech`), "Postgres", "SQLite". State is "Not opened" until the owner opens it in this run, then "Open", or "Could not connect" with the reason in the side panel and Try again. Holds and Server come from the kept schema once it was opened ("9 tables, 2 views", "PostgreSQL 16.4"), empty before. The side panel of the selected row: glyph, name, kind, **Open its tables**, Holds, Server, Found in (every source), Address, Runs on (the workspace's machine), Edits ("Off: read only for now"), the tag (shown, not changeable in part 13). A double-click or Return opens it too. No "Add a connection", no "Start", no "Enter password", no "Connection settings" in part 13.
3. **The browser** of one connection: the sidebar of the web's rows page (the connection, its tag and source, a menu to switch connection or go back home; "Filter by name…"; the namespaces with Tables, Views, Materialized views and Enums, each with its row estimate, "—" when there is none). The page: Rows, Structure and Console (no SQL tab, no "Add row", no "Send to agent", no Export in part 13).
4. **Rows** (A1302, Inspector): the grid of the web: column names with their type under them, `NULL` in grey italics, a cut cell ends with "…", a key glyph on key columns, click a header to sort (again for descending), "More" on scroll asks the next page (`offset` plus the rows received); the filter bar (⌘F): rows of column, operator and value as the ops of 3.7, Apply; "About N rows" from the estimate, and **Count**, which runs `SELECT count(*) FROM <object>` as a console statement only on click. The side panel follows the selected cell: first the cell's value (its column and type over it; JSON formatted; a cut value shows its first 4 KB and **Show all**, which reads `read_data_cell` only on click), then its row as names and values. Not in part 13: Set to NULL, Send to agent, Delete row, Rows that point here, image previews.
5. **Structure** (A1303): the web's reading view: header (kind and namespace, name, comment, "About N rows", size on disk, row level security), then Columns, Keys, Indexes, Checks, Triggers, Policies, Size, and, for a view or a SQLite table, its definition in the code font; the section list on the right with counts; a column whose type is an enum links to it; a foreign key column says "Points to <table>.<column>" and the link opens that table.
6. **Console** (A1303): the web's stacked page: the connection's title and tag, the server, Run (⌘↩) and Stop; the editor (the app's code view with SQL colors); Results under it as the grid of 4 (read only, no paging: "First 1,000 rows" when `more`), the time and the tag; a statement error in place of the results with its message, detail, hint, and the position marked in the editor; History: the last `DATA_HISTORY_MAX` statements of the connection, kept by the app in its Application Support, newest first, a click puts one in the editor. Run sends the statement under the cursor (the text between the blank lines around it), or the selection. Not in part 13: completion (12.7), "Ask in words", Explain, the dialect menu, Plan, Export, Send to agent.
7. **Production** connections draw the web's red frame (`ProductionFrame`) around the whole tab.
8. **Errors.** A refused or failed command shows its text in place of what it would fill, in `mute`, and keeps what was there.
9. **Protocol 1 host:** the button is hidden, and the command says "Update Bastion on <host name> to browse its databases."

## 6. Tests that need a database

- **SQLite:** files made in a temp folder by the test.
- **Postgres:** a real server started by the test in a temp folder: `initdb`, then `pg_ctl start` with `-c listen_addresses=''` and a Unix socket in the temp folder (TLS tests: `listen_addresses='127.0.0.1'`, a free port, `ssl=on` with a key and certificate made by `/usr/bin/openssl` in the test), stopped at the end. The binaries are found on `PATH`, else in `/opt/homebrew/opt/postgresql@16/bin`. The gate's Mac has PostgreSQL 16 (Homebrew); a missing binary fails the test with "install PostgreSQL 16: brew install postgresql@16", never a skip (AGENTS.md rule 3).
- No test reaches a database outside its temp folder, and none reads the owner's `.env` files.

## 7. Cards

| Card | What | Needs | Writer |
|---|---|---|---|
| E1301 | Sections 1, 2, 3.1, 3.2, the reading of an address in 3.4 (not the TLS), the register of runs that 3.10 stops (for both kinds), 4 and 9; the dependencies of decision 8; the routing of every command to `data/postgres.rs` and `data/sqlite.rs`, whose functions it writes with their final signatures and `not_built("E1302")` or `not_built("E1303")`; tests `e1301_` | Nothing | Opus |
| E1302 | Postgres: 3.3, 3.4, 3.5 to 3.9 and 3.11; tests `e1302_` | E1301 | Opus |
| E1303 | SQLite: the same sections; tests `e1303_` | E1301 | Opus |
| A1301 | The `.env` view (5.1); tests `a1301_` | Nothing | Opus |
| A1302 | BastionKit's data commands; the Data tab's frame, home, browser and rows (5.2 rules 1 to 4, 7 to 9); tests `a1302_` | E1301, A1301 (both change `main.swift`) | Opus |
| A1303 | Structure and console (5.2 rules 5 and 6); tests `a1303_` | A1302 | Opus |

## 8. Decisions of the lead

1. **The simple query protocol only** (3.3). Every type comes as Postgres's own text, so the engine has no type decoding; no prepared statement, so Supabase's pooler on port 6543 and PgBouncer work. Cost: a console result has column names and no types (the table grid has them, from the schema).
2. **The engine reads the address and makes the TLS itself** (3.4). `tokio-postgres`'s parser refuses Prisma's and Neon's extra parameters and `verify-full`; the TLS adapter is about 100 lines on `tokio-rustls`, which the engine has, instead of a second new crate.
3. **`sslmode` as libpq.** `require` encrypts and does not check the certificate: Supabase signs with its own authority, which no system trusts, and psql does the same. `verify-full` checks.
4. **Read only by `BEGIN READ ONLY` in each command, and a console that refuses anything that is not a read** (3.3, 3.8). `BEGIN READ ONLY` holds through a transaction pooler, where a session setting does not, so there is no `default_transaction_read_only` and no `options` startup parameter (some poolers refuse it). It stopped mistakes only: a `COMMIT; DELETE …`, `END; INSERT …` or `ROLLBACK; …` typed in the console ended the transaction and the rest ran in a new one that could write, and `SET TRANSACTION READ WRITE` turned it read-write. **Closed on 26 Nov (owner):** the console refuses every statement that is not a read before anything is sent (3.8). The check is the engine's split of the text, which follows Postgres's lexer (`scan.l`); on 26 Nov it split 24 tricky texts as PostgreSQL 16 does. A test compares the refused keywords with the statements of the test's own server, so a Postgres that adds a statement fails the gate until its keyword is listed. **Still open:** a function with side effects inside a read (`dblink`, a superuser's file and program functions, an extension that calls out) runs in the read-only transaction; the wall against that is a role with read rights only, set up when edits come.
5. **Two sessions for each connection** (3.3), so a long console statement never blocks the grid.
6. **`OFFSET` paging** (3.7). Page n reads n × 200 rows on the server. Ceiling: a scroll of thousands of pages gets slow; keyset paging on the primary key is the upgrade if the owner meets it.
7. **A narrow finder** (section 2): Postgres and SQLite, the two kinds the browser opens. The 85 kinds of `docs/TODO.md` 12.12 (the big regex) come with the stores that use them.
8. **Two dependencies.** `tokio-postgres` 0.7.18 (`default-features = false`, `features = ["runtime"]`), approved by the owner on 22 Nov. It brings `unicode-normalization` and `unicode-properties` (through `stringprep`, used by SCRAM passwords), whose license is "(MIT or Apache 2.0) and Unicode 3.0": the first crates outside the list of ARCHITECTURE.md section 3 whose code ships in the engine. Unicode 3.0 is permissive (OSI approved, keep the notice). The owner said yes on 22 Nov: E1301 adds both to `engine/deny.toml` as exceptions and to `LICENSES.md` (the notice is kept there). And `rusqlite`, already in the engine (`bastion-store`), added to `bastion-work`. Checked on 22 Nov with `cargo deny check licenses` on a probe crate: these two crates are the only findings.
9. **A folder swapped for a link between the path check and SQLite's open is accepted** (security review of E1303, 23 Nov). `SQLITE_OPEN_NOFOLLOW` covers the file, not the folders above it, so a process that swaps a folder at that moment makes the engine open a SQLite file outside the workspace, read only, and show it to the owner. Only a process of the owner's user on the host can do that, and it can read that file itself already (ARCHITECTURE.md section 11: such a process has full control). The fix, if the threat model changes: open each folder with `O_NOFOLLOW` relative to the one before (`openat`) and hand SQLite the file by `/dev/fd/N`.
10. **No new number in two places:** the walk reuses `FILE_LIST_MAX` and the reads `FILE_READ_MAX_BYTES`.

## 9. Protocol 2 only

Row for the table of CONTRACTS-7.md 2.4 (the lead adds it there; E1301 adds it to `engine/net/src/version.rs`):

| New in 2 | On a connection of version 1 |
|---|---|
| `Command` arms 121 to 127 (`list_data_connections` to `stop_data_run`), `CommandResult` arms 81 to 84 (`data_connections` to `data_result`), and every field and enum of their messages (CONTRACTS-13.md) | A client never sends them. A host answers `INVALID_ARGUMENT` "This command needs protocol 2." |

## 10. Not in part 13

Edits of any kind (`docs/TODO.md` 12.3), the rows that point to a row (owner, 22 Nov), Redis, S3 and the other stores (12.5, 12.6, 12.8), compose files and ORM configs in the finder, a tag changed by the owner, "Add a connection" by pasting an address, "Enter password", the system namespaces, functions and sequences in the sidebar, the SQL tab of a Postgres table (its `CREATE`), completion (12.7), EXPLAIN as a button and the plan, Export, "Send to agent" (12.4), images in cells (section 16), keyset paging, the iPhone app.
