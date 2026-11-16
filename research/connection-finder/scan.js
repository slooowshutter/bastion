// node scan.js [folders...]   Finds config files, runs the regex on every line, prints what it found.
// Values are masked: passwords, tokens and query strings never print.
//   --misses   also list lines that look like data but no branch caught (key and scheme only)
const fs = require("fs");
const path = require("path");
const os = require("os");
const { classify, mask } = require("./patterns.js");

const args = process.argv.slice(2);
const showMisses = args.includes("--misses");
const roots = args.filter((a) => !a.startsWith("--"));
if (!roots.length) roots.push(process.cwd());

const SKIP = new Set(["node_modules", ".git", ".next", "target", "dist", "build", ".build", ".venv", "venv", "DerivedData", "Pods", ".turbo", ".cache"]);
const WANT = /^(?:\.env.*|.*\.env|(?:docker-)?compose(?:\.[\w-]+)?\.ya?ml|schema\.prisma|drizzle\.config\.[jt]s|fly\.toml|render\.yaml|app\.yaml|serverless\.ya?ml|application(?:-[\w-]+)?\.(?:ya?ml|properties)|appsettings(?:\.[\w-]+)?\.json|knexfile\.[jt]s|ormconfig\.(?:json|[jt]s)|alembic\.ini|database\.yml|settings\.py)$/;
const files = [];
function walk(dir, depth) {
    if (depth > 7) return;
    let entries;
    try { entries = fs.readdirSync(dir, { withFileTypes: true }); } catch { return; }
    for (const e of entries) {
        const p = path.join(dir, e.name);
        if (e.isDirectory() && !SKIP.has(e.name)) walk(p, depth + 1);
        else if (e.isFile() && WANT.test(e.name) && !/\.(?:example|sample|template)$/.test(e.name)) files.push(p);
    }
}
for (const r of roots) walk(r, 0);

const byKind = {};
const misses = {};
let lines = 0;
const t0 = process.hrtime.bigint();
for (const file of files) {
    const text = fs.readFileSync(file, "utf8");
    for (const line of text.split(/\r?\n/)) {
        if (!line.trim() || /^\s*(?:#|\/\/)/.test(line)) continue;
        lines++;
        const hit = classify(line);
        if (hit) {
            (byKind[hit.kind] ||= []).push({ file, ...hit });
            continue;
        }
        // A miss worth a look: a non-web scheme, or a data word in the key.
        const m = /^[ \t]*(?:export[ \t]+)?["']?([A-Za-z_][A-Za-z0-9_.-]*)["']?[ \t]*[=:][ \t]*["']?([a-z][a-z0-9+.-]*:\/\/)?/i.exec(line);
        if (m && ((m[2] && !/^https?:\/\/$/i.test(m[2])) || /DB|DATABASE|SQL|POSTGRES|MYSQL|MONGO|REDIS|BUCKET|STORAGE|CACHE|SEARCH|VECTOR/i.test(m[1]))) {
            const k = `${m[1]}${m[2] ? `  ${m[2]}` : ""}`;
            misses[k] = (misses[k] || 0) + 1;
        }
    }
}
const ms = Number(process.hrtime.bigint() - t0) / 1e6;

const home = os.homedir();
const total = Object.values(byKind).reduce((n, l) => n + l.length, 0);
console.log(`${files.length} files, ${lines} lines, ${total} matches, ${ms.toFixed(0)} ms\n`);
for (const [kind, hits] of Object.entries(byKind).sort((a, b) => b[1].length - a[1].length)) {
    const keys = {};
    for (const h of hits) {
        const id = `${h.key} (${h.via})`;
        keys[id] ||= { n: 0, sample: h.via === "config" ? h.value : mask(h.key, h.value), file: h.file.replace(home, "~") };
        keys[id].n++;
    }
    console.log(`${kind}  ${hits.length}`);
    for (const [id, k] of Object.entries(keys).sort((a, b) => b[1].n - a[1].n)) {
        console.log(`    ${String(k.n).padStart(4)}  ${id.padEnd(48)} ${showMisses ? "" : k.sample}`);
    }
}
if (showMisses) {
    console.log(`\nNot caught (${Object.keys(misses).length} keys):`);
    for (const [k, n] of Object.entries(misses).sort((a, b) => b[1] - a[1])) console.log(`    ${String(n).padStart(4)}  ${k}`);
}
