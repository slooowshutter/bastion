# Connection finder: the prototype of docs/TODO.md section 12.12

One regex says which data store a config line points to. Background only, not a card: the engine does not use this code yet.

| File | What it is |
|---|---|
| `patterns.js` | The 345 branches, in priority order, and the regex built from them. Loads in node and in the browser |
| `test.js` | `node test.js`: each branch catches its own example line, and 69 real lines give the right kind |
| `scan.js` | `node scan.js <folders> [--misses]`: runs the regex on every config file found. Values are masked |
| `playground.html` | Open it in a browser: paste or drop a file, see each line's match, edit any branch live, copy the full regex |
| `rust-check/` | `cargo build --release` there, then `node rust-check/compare.js <folders>` (add `SET=1` for the RegexSet mode): Rust and JavaScript must pick the same branch on every line |
| `shot.py`, `interact.py` | Screenshots and a click-through of the playground with Playwright for Python |
| `shots/` | The playground on 16 Nov |

`compare.js` writes `regex.txt` (JavaScript, flag `i`), `regex.rust.txt` (Rust, `(?i)` prefix) and `regex.set.txt` (one branch per line, for a `RegexSet`).
