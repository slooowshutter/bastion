// node rust-check/compare.js [folders...]: the Rust `regex` crate and JavaScript must pick the same branch on every line.
// SET=1 runs Rust's RegexSet mode (what the engine should use) instead of the one regex with captures.
// Writes the regex to regex.txt (JavaScript, flag i) and regex.rust.txt (Rust, (?i) prefix).
const fs = require("fs");
const path = require("path");
const { execFileSync } = require("child_process");
const d = require("../patterns.js");

const dir = path.join(__dirname, "..");
fs.writeFileSync(path.join(dir, "regex.txt"), d.source + "\n");
fs.writeFileSync(path.join(dir, "regex.rust.txt"), d.rustSource + "\n");
fs.writeFileSync(path.join(dir, "regex.set.txt"), d.setSource() + "\n");

const lines = d.branches.map((b) => b.eg);
const SKIP = new Set(["node_modules", ".git", ".next", "target", "dist", "build", ".build", ".venv", "venv"]);
const WANT = /^(?:\.env.*|.*\.env|(?:docker-)?compose(?:\.[\w-]+)?\.ya?ml|schema\.prisma|drizzle\.config\.[jt]s|database\.yml|application(?:-[\w-]+)?\.(?:ya?ml|properties))$/;
(function walkAll(roots) {
    const walk = (p, n) => {
        if (n > 7) return;
        let es;
        try { es = fs.readdirSync(p, { withFileTypes: true }); } catch { return; }
        for (const e of es) {
            const q = path.join(p, e.name);
            if (e.isDirectory() && !SKIP.has(e.name)) walk(q, n + 1);
            else if (e.isFile() && WANT.test(e.name)) lines.push(...fs.readFileSync(q, "utf8").split(/\r?\n/).filter((l) => l.trim()));
        }
    };
    roots.forEach((r) => walk(r, 0));
})(process.argv.slice(2));

const t = process.hrtime.bigint();
const mode = process.env.SET ? [path.join(dir, "regex.rust.txt"), path.join(dir, "regex.set.txt")] : [path.join(dir, "regex.rust.txt")];
const rust = execFileSync(path.join(__dirname, "target/release/env-detect-check"), mode, {
    input: lines.join("\n") + "\n",
    maxBuffer: 64 << 20,
    stdio: ["pipe", "pipe", "inherit"],
}).toString().trim().split("\n");
const ms = Number(process.hrtime.bigint() - t) / 1e6;

let diff = 0;
lines.forEach((line, i) => {
    const js = d.classify(line);
    const want = js ? js.name : "-";
    if (rust[i] !== want) {
        diff++;
        if (diff <= 20) console.log(`differs: key ${(js && js.key) || line.split(/[=:]/)[0].trim()}: js ${want}, rust ${rust[i]}`);
    }
});
console.log(`${lines.length} lines, Rust ${ms.toFixed(0)} ms (compile included), ${diff} differences`);
process.exit(diff ? 1 : 0);
