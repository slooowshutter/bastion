// Real branches from this repo's history, for the stress workspaces: every changed file, its diff as git
// computed it, and the file as the branch left it. Written to app/shared/snapshots/ (ignored by git, a few MB);
// `npm run dev` and `npm run typecheck` run this first. A snapshot already written is kept.

import { execFileSync } from "node:child_process";
import { existsSync, mkdirSync, writeFileSync } from "node:fs";

/** Workspace id -> [base, head]. History never changes, so neither do these. */
const branches = {
    "part-4-build": ["cb086150^1", "cb086150"], // PR #12: 163 files, a generated 11,000-line diff
    "part-5-cards": ["5b677687^", "770aac4c"], // renames, renames with edits, a deleted file
    "proto-compat": ["b32084e5^", "48b6fc46"], // binary files
};

const here = new URL(".", import.meta.url);
const out = new URL("../app/shared/snapshots/", import.meta.url);
const git = (...args) => execFileSync("git", ["-c", "core.quotePath=false", ...args], { cwd: here, encoding: "utf8", maxBuffer: 1 << 28 });

mkdirSync(out, { recursive: true });
for (const [id, [base, head]] of Object.entries(branches)) {
    const target = new URL(`${id}.json`, out);
    if (existsSync(target)) continue;
    const files = {};
    // ponytail: paths split on " b/", fine for this repo (no path holds " b/"); use --name-status -z if one ever does.
    const changes = git("diff", "-M", "--no-color", "--no-ext-diff", "-U3", base, head)
        .split(/^diff --git /m)
        .slice(1)
        .map((section) => {
            const [, oldPath, path] = section.slice(0, section.indexOf("\n")).match(/^a\/(.+) b\/(.+)$/);
            const start = section.search(/^@@/m);
            const header = start < 0 ? section : section.slice(0, start);
            const status = /^new file mode/m.test(header) ? "A" : /^deleted file mode/m.test(header) ? "D" : /^rename from/m.test(header) ? "R" : "M";
            const binary = /^Binary files /m.test(header);
            const change = { path, status, patch: start < 0 ? "" : section.slice(start).replace(/\n$/, "") };
            if (status === "R") change.oldPath = oldPath;
            if (binary) change.bytes = Number(git("cat-file", "-s", `${status === "D" ? base : head}:${status === "D" ? oldPath : path}`));
            if (status !== "D") files[path] = binary ? "" : git("show", `${head}:${path}`);
            return change;
        });
    writeFileSync(target, JSON.stringify({ base, head, files, changes }));
    console.log(`snapshot ${id}: ${changes.length} files`);
}
