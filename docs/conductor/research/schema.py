"""Print only schema definitions from the installed Conductor SQLite store."""
from contextlib import closing
from pathlib import Path
import sqlite3


def main():
    path = Path.home() / "Library/Application Support/com.conductor.app/conductor.db"
    with closing(sqlite3.connect(path.as_uri() + "?mode=ro", uri=True)) as db:
        db.execute("PRAGMA query_only = ON")
        definitions = db.execute("""
            SELECT sql FROM sqlite_schema
            WHERE sql IS NOT NULL AND name NOT GLOB 'sqlite_*'
            ORDER BY CASE type WHEN 'table' THEN 1 WHEN 'view' THEN 2
                               WHEN 'index' THEN 3 ELSE 4 END, name
        """).fetchall()
    print("-- Conductor for Mac. Definitions only. Load into an empty SQLite database.")
    print("BEGIN;")
    for (sql,) in definitions:
        print()
        print("\n".join(line.rstrip() for line in sql.strip().splitlines()) + ";")
    print("\nCOMMIT;")


if __name__ == "__main__":
    main()
