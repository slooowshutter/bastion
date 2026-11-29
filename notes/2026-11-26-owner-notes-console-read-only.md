# Owner notes, the database console that could write, from 26 Nov 2026

Word for word, as PLAN.md section 7 asks. Numbered ro-1, so that they do not collide with the notes of other workspaces. The contract is CONTRACTS-13.md 3.8 and section 8, decision 4.

## ro-1, 26 Nov 2026: close the hole of the Postgres console (part 13)

> Fix a security hole in the database browser (part 13): its Postgres console can write to the database.
>
> ## Where
> - Repo: ide (Bastion; the app's visible name is Bastion). Work on a new branch from origin/develop.
> - The code came in with PR #101, commit fd219dcd ("Part 13, the database browser: contract and cards (Postgres and SQLite, read only)").
> - Open the PR against develop: `gh pr create --base develop`.
> - Main file: engine/work/src/data/postgres.rs. The functions:
>   - `run_data_query`: the console. It calls `self.command(.., Role::Console, ..)`.
>   - `read_answer`: sends `format!("{prefix}{sql}")` as ONE simple query.
>   - `prefix`: "BEGIN READ ONLY; SET LOCAL statement_timeout = …; SET LOCAL standard_conforming_strings = on; ".
>   - `keywords`: splits a console text into statements the way Postgres does (quotes, quoted names, dollar quotes, comments) and returns the first keyword of each. Today it is only used for the tag and the notice.
>   - `console_answer`: builds the answer.
> - Tests: engine/work/tests/e1302_postgres.rs. It starts a real PostgreSQL in a temp folder.
> - Contract: CONTRACTS-13.md, sections 3.3 (sessions), 3.8 (the console) and section 8, decision 4.
>
> ## The bug
> The console text is sent after `BEGIN READ ONLY; …` in the same simple query. A text such as
> `COMMIT; DELETE FROM users` or `END; INSERT …` ends the read-only transaction. Postgres then runs the rest in a new implicit transaction that is read-write, so the write happens. The `ROLLBACK` sent afterwards does not undo it.
>
> Decision 4 of CONTRACTS-13.md accepted this ("A deliberate `COMMIT; DELETE …` typed in the console can pass it"). The owner now wants it closed.
>
> ## The fix (keep the shape of the code)
> 1. Before anything is sent to the server, check every statement of a console text with `keywords()`. Default: allow only statements whose first keyword is SELECT, WITH, VALUES, TABLE, EXPLAIN or SHOW. Refuse everything else, at least COMMIT, END, ROLLBACK, ABORT, BEGIN, START, SAVEPOINT, RELEASE, PREPARE, SET, RESET, DISCARD and COPY.
>    - A refused text sends nothing to the server.
>    - It answers a `pb::DataResult` with `error` set (`DataQueryError.message`), so the console shows it where a statement error goes. Plain wording, for example: "The console only reads. It runs SELECT, WITH, VALUES, TABLE, EXPLAIN and SHOW."
>    - Check every statement, not only the first.
> 2. Keep `BEGIN READ ONLY` in every command: it still stops writes inside allowed statements.
> 3. Do NOT add `default_transaction_read_only` or any `options` startup parameter by default. Decision 1 of section 8 requires the simple protocol so that Supabase's pooler (port 6543) and PgBouncer work. Decision 4 says a session setting does not hold through a transaction pooler, and some poolers refuse the `options` startup parameter. If you add it anyway, test that a pooled connection still opens.
> 4. `keywords()` is now a security check: if it splits a text differently from Postgres, a COMMIT can hide. Test it against tricky texts and fix any mismatch:
>    - lowercase and mixed case (`commit`, `End`);
>    - comments before the keyword (`/* x */ COMMIT`, `-- x` then a newline, nested `/* /* */ */`);
>    - semicolons inside '…', E'…\'…', "quoted;name", $$…$$ and $tag$…$tag$;
>    - U&'…' strings;
>    - leading parentheses;
>    - an empty statement (`;;`).
> 5. Check SQLite quickly (engine/work/src/data/sqlite.rs). It opens the file with SQLITE_OPEN_READ_ONLY, sets `PRAGMA query_only = ON` again before each console statement, and refuses ATTACH and VACUUM. No change should be needed; say so if you find otherwise.
>
> ## Tests
> - Add tests to engine/work/tests/e1302_postgres.rs, named with the prefix `e1302_`, on the real server. Each should:
>   - send `COMMIT; CREATE TABLE x (a int)`, `END; INSERT INTO t VALUES (1)` and `ROLLBACK; DELETE FROM t`;
>   - assert each is refused, then check on the server that nothing changed.
> - Keep the earlier tests passing. Never change or delete an existing test.
> - Add `keywords()` unit tests in the `#[cfg(test)] mod tests` of postgres.rs for the tricky texts of point 4.
> - Check that a plain `SELECT`, `WITH … SELECT`, `EXPLAIN SELECT` and `SHOW server_version` still work.
>
> ## Contract and notes
> - Update CONTRACTS-13.md: in 3.8, the list of allowed statements and the refusal. In decision 4, closed: the console refuses anything that is not a read.
> - Keep the remaining limit in decision 4: functions with side effects inside a SELECT (dblink, COPY … TO PROGRAM by a superuser) still need a read-only role, as decision 4 says, "set up when edits come".
> - Save the owner's ask word for word in a new file under notes/ (PLAN.md section 7).
>
> ## Rules of this repo
> - Read AGENTS.md first.
> - Use no new dependency.
> - Use no `unwrap()` or `expect()` on input.
> - Commit with explicit paths, never `git commit -a`.
> - Run `cargo fmt --all` and `cargo clippy --workspace --all-targets -- -D warnings` in engine/.
> - Run the Rust gate as `scripts/gate.sh --rust` in the foreground, through the Bash tool's `run_in_background` with a long timeout, never with `&`.
> - The Mac is often loaded by other workspaces. If an unrelated test fails, run it alone before blaming the change.
>
> ## Report
> Under **Done**, **Not done** and **Not sure**, give: the PR link, the tests added, and the commands you ran with their last lines.

Answer: the console refuses, before anything is sent, every statement that is not a read (CONTRACTS-13.md 3.8; decision 4 closed). Two changes to the ask, because tests that existed before must keep passing: `SET` and `RESET` still run, except of a transaction setting (`SET TRANSACTION READ WRITE` and `SET transaction_read_only = off` did turn the transaction read-write on PostgreSQL 16); and a first word that starts no statement of Postgres (`SELEC 1`) is sent, as Postgres then runs none of the text and shows the syntax error. The refusal answers SQLSTATE `25006`, as a write in the read-only transaction did. Found on the way: on a database with `standard_conforming_strings` off, `SELECT '\''; COMMIT; INSERT …; SELECT ''` hid a `COMMIT` from the old split, so the text is now split both ways.
