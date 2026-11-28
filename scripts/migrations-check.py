#!/usr/bin/env python3
"""The check of the migration files: they only add.

A migration file that ran once is never changed (engine/store/src/lib.rs), and
a new file must not take a table or a column away. Two commands, standard
library only:

    migrations-check.py check [--base REF]
    migrations-check.py selftest

`check` compares engine/migrations/*.sql with REF (default: the first of
origin/main and main that git knows). (a) A file that exists at REF must be
there and byte-identical. (b) A file that is not at REF must not contain
DROP TABLE, ALTER TABLE .. DROP, or ALTER TABLE .. RENAME. One line on
standard output per problem; status 1 for a problem, 0 for none, 2 for a
wrong use or a failed git call.
"""
import os
import re
import subprocess
import sys
import tempfile

MIGRATIONS = "engine/migrations"
MAX_SHOWN = 100

NAME = r"(?:[A-Za-z_][\w$]*)(?:\s*\.\s*[A-Za-z_][\w$]*)?"
FORBIDDEN = [
    (re.compile(r"\bDROP\s+TABLE\b", re.I), "DROP TABLE"),
    (re.compile(r"\bALTER\s+TABLE\s+" + NAME + r"\s+DROP\b", re.I), "ALTER TABLE .. DROP"),
    (re.compile(r"\bALTER\s+TABLE\s+" + NAME + r"\s+RENAME\b", re.I), "ALTER TABLE .. RENAME"),
]


class UseError(Exception):
    pass


def clean(sql):
    """The SQL without comments; strings become '', quoted names ("x", `x`, [x]) become qq."""
    out = []
    i, n = 0, len(sql)
    while i < n:
        c = sql[i]
        two = sql[i:i + 2]
        if two == "--":
            end = sql.find("\n", i)
            i = n if end < 0 else end
            out.append(" ")
        elif two == "/*":
            end = sql.find("*/", i + 2)
            i = n if end < 0 else end + 2
            out.append(" ")
        elif c in "'\"`":
            i += 1
            while i < n:
                if sql[i] == c:
                    if sql[i + 1:i + 2] == c:  # a doubled quote is a quote
                        i += 2
                        continue
                    break
                i += 1
            i += 1
            out.append("''" if c == "'" else " qq ")
        elif c == "[":  # a name in brackets, as SQLite takes from MS Access: no quote inside
            end = sql.find("]", i + 1)
            i = n if end < 0 else end + 1
            out.append(" qq ")
        else:
            out.append(c)
            i += 1
    return "".join(out)


def rule_problems(sql):
    """The forbidden statements of one file, as short texts."""
    found = []
    for statement in clean(sql).split(";"):
        flat = " ".join(statement.split())
        for pattern, label in FORBIDDEN:
            if pattern.search(flat):
                found.append("%s: %s" % (label, flat[:120]))
                break
    return found


def git(root, *args):
    run = subprocess.run(["git", *args], cwd=root, capture_output=True)
    return run


def default_base(root):
    for ref in ("origin/main", "main"):
        if git(root, "rev-parse", "--verify", "--quiet", ref + "^{commit}").returncode == 0:
            return ref
    return None


def sql_files(directory):
    try:
        return sorted(name for name in os.listdir(directory) if name.endswith(".sql"))
    except FileNotFoundError:
        return []


def check(root, base):
    """The list of problems. Raises UseError when git cannot answer."""
    if base is None:
        base = default_base(root)
        if base is None:
            raise UseError("no main to compare with")
    listing = git(root, "ls-tree", "--name-only", base, MIGRATIONS + "/")
    if listing.returncode != 0:
        raise UseError("git cannot list %s at %s" % (MIGRATIONS, base))
    at_base = sorted(
        os.path.basename(line) for line in listing.stdout.decode().splitlines() if line.endswith(".sql")
    )
    directory = os.path.join(root, MIGRATIONS)
    problems = []
    for name in at_base:
        old = git(root, "show", "%s:%s/%s" % (base, MIGRATIONS, name))
        if old.returncode != 0:
            raise UseError("git cannot read %s at %s" % (name, base))
        try:
            with open(os.path.join(directory, name), "rb") as handle:
                now = handle.read()
        except FileNotFoundError:
            problems.append("%s/%s: exists at %s and is gone" % (MIGRATIONS, name, base))
            continue
        if now != old.stdout:
            problems.append("%s/%s: differs from %s; a file that ran is never changed" % (MIGRATIONS, name, base))
    for name in sql_files(directory):
        if name in at_base:
            continue
        with open(os.path.join(directory, name), "rb") as handle:
            text = handle.read().decode("utf-8", "replace")
        for found in rule_problems(text):
            problems.append("%s/%s: a migration only adds; %s" % (MIGRATIONS, name, found))
    return problems


def repo_root():
    run = subprocess.run(["git", "rev-parse", "--show-toplevel"], capture_output=True)
    if run.returncode != 0:
        raise UseError("not inside a git repository")
    return run.stdout.decode().strip()


def cmd_check(args):
    base = None
    if args == ["--base"] or (args and args[0] != "--base") or len(args) > 2:
        raise UseError("usage: check [--base REF]")
    if args:
        base = args[1]
    problems = check(repo_root(), base)
    for line in problems[:MAX_SHOWN]:
        print(line)
    if len(problems) > MAX_SHOWN:
        print("and %d more" % (len(problems) - MAX_SHOWN))
    return 1 if problems else 0


# ------------------------------------------------------------------ selftest

BAD = [
    "DROP TABLE chat;",
    "drop table chat;",
    "DROP\n  TABLE IF EXISTS chat;",
    'drop table "chat";',
    "DROP TABLE main.chat;",
    "ALTER TABLE chat DROP COLUMN title;",
    "alter table chat drop title;",
    "ALTER\nTABLE\tchat\nDROP\nCOLUMN title;",
    'ALTER TABLE "chat" DROP COLUMN title;',
    "ALTER TABLE `chat` DROP COLUMN title;",
    "ALTER TABLE main.chat DROP COLUMN title;",
    'ALTER TABLE main."chat" DROP COLUMN title;',
    "ALTER TABLE [chat] DROP COLUMN title;",
    "ALTER TABLE main.[chat] DROP COLUMN title;",
    "ALTER TABLE [main].[chat] DROP COLUMN [title];",
    "ALTER TABLE chat RENAME TO conversation;",
    "alter table chat rename to conversation;",
    "ALTER TABLE chat\n  RENAME\n  TO conversation;",
    'ALTER TABLE "chat" RENAME TO "conversation";',
    "ALTER TABLE [chat] RENAME TO [conversation];",
    "ALTER TABLE `chat` RENAME COLUMN `title` TO `name`;",
    "ALTER TABLE chat RENAME COLUMN title TO name;",
    "alter table chat rename title to name;",
    "ALTER TABLE chat RENAME COLUMN \"title\" TO 'name';",
    "SELECT 1; /* ok */ DROP TABLE chat;",
    "CREATE TRIGGER t AFTER INSERT ON a BEGIN DROP TABLE b; END;",
]
GOOD = [
    "",
    "CREATE TABLE chat (id TEXT) STRICT;",
    "ALTER TABLE chat ADD COLUMN title TEXT NOT NULL DEFAULT '';",
    "alter table main.chat add column title text;",
    "CREATE INDEX i ON chat (id);",
    "DROP INDEX i;",
    "DROP TRIGGER t;",
    "DROP VIEW v;",
    "DROP INDEX IF EXISTS i; CREATE VIEW v AS SELECT 1;",
    "-- DROP TABLE chat;\nCREATE TABLE a (x TEXT);",
    "/* ALTER TABLE chat DROP COLUMN title; */ CREATE TABLE a (x TEXT);",
    "/* a\nDROP TABLE chat;\n*/ SELECT 1;",
    "INSERT INTO a VALUES ('DROP TABLE chat;');",
    "INSERT INTO a VALUES ('it''s; DROP TABLE chat; ok');",
    'CREATE TABLE a ("DROP TABLE x" TEXT);',
    "CREATE TABLE a (`ALTER TABLE x RENAME TO y` TEXT);",
    "CREATE TABLE a ([DROP TABLE x] TEXT, [ALTER TABLE y DROP z] TEXT);",
    "ALTER TABLE [a] ADD COLUMN [rename] TEXT;",
    "CREATE TABLE dropped_table (rename TEXT, drop_x TEXT);",
    "ALTER TABLE a ADD COLUMN rename_to TEXT; -- ALTER TABLE a RENAME TO b",
]


def expect(condition, message):
    if not condition:
        raise AssertionError(message)


def selftest_rules():
    for sql in BAD:
        expect(rule_problems(sql), "not found: %r" % sql)
        expect(rule_problems(sql.upper()), "not found in upper case: %r" % sql)
        expect(rule_problems(sql.lower()), "not found in lower case: %r" % sql)
    for sql in GOOD:
        expect(not rule_problems(sql), "found in an allowed text: %r -> %r" % (sql, rule_problems(sql)))


def run(root, *args):
    done = subprocess.run(
        ["git", "-c", "user.name=t", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false",
         "-c", "core.hooksPath=/dev/null", *args],
        cwd=root, capture_output=True,
    )
    expect(done.returncode == 0, "git %s: %s" % (" ".join(args), done.stderr.decode()))


def write(root, name, text):
    with open(os.path.join(root, MIGRATIONS, name), "w") as handle:
        handle.write(text)


def selftest_git():
    with tempfile.TemporaryDirectory() as root:
        run(root, "init", "-q")
        os.makedirs(os.path.join(root, MIGRATIONS))
        write(root, "0001_a.sql", "CREATE TABLE a (x TEXT) STRICT;\n")
        run(root, "add", ".")
        run(root, "commit", "-q", "-m", "base")
        expect(check(root, "HEAD") == [], "a clean tree must pass")

        write(root, "0002_b.sql", "CREATE TABLE b (y TEXT) STRICT;\nALTER TABLE a ADD COLUMN z TEXT;\n")
        expect(check(root, "HEAD") == [], "an added file must pass")

        write(root, "0003_c.sql", "ALTER TABLE a RENAME COLUMN x TO w;\n")
        found = check(root, "HEAD")
        expect(len(found) == 1 and "0003_c.sql" in found[0] and "RENAME" in found[0], "a new rename: %r" % found)
        os.remove(os.path.join(root, MIGRATIONS, "0003_c.sql"))
        write(root, "0003_c.sql", "-- DROP TABLE a;\nCREATE TABLE c (v TEXT) STRICT;\n")
        expect(check(root, "HEAD") == [], "a comment must pass")
        os.remove(os.path.join(root, MIGRATIONS, "0003_c.sql"))
        os.remove(os.path.join(root, MIGRATIONS, "0002_b.sql"))

        write(root, "0001_a.sql", "CREATE TABLE a (x TEXT) STRICT; \n")
        found = check(root, "HEAD")
        expect(len(found) == 1 and "0001_a.sql" in found[0], "a changed file: %r" % found)

        os.remove(os.path.join(root, MIGRATIONS, "0001_a.sql"))
        found = check(root, "HEAD")
        expect(len(found) == 1 and "0001_a.sql" in found[0] and "gone" in found[0], "a removed file: %r" % found)

        # No origin/main and no main: an error, not a pass.
        run(root, "branch", "-q", "-m", "trunk")
        try:
            check(root, None)
            expect(False, "no main must be an error")
        except UseError as error:
            expect(str(error) == "no main to compare with", "text: %s" % error)


def selftest():
    try:
        selftest_rules()
        selftest_git()
    except AssertionError as error:
        print("migrations-check: selftest failed: %s" % error, file=sys.stderr)
        return 1
    print("migrations selftest ok")
    return 0


def main(argv):
    try:
        if len(argv) >= 2 and argv[1] == "check":
            return cmd_check(argv[2:])
        if len(argv) == 2 and argv[1] == "selftest":
            return selftest()
        raise UseError("usage: migrations-check.py check [--base REF] | selftest")
    except UseError as error:
        print("migrations-check: %s" % error, file=sys.stderr)
        return 1 if str(error) == "no main to compare with" else 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
