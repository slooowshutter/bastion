// Three branches of this repo (Bastion) as git has them: every changed file, its whole diff, and the file as the
// branch left it. Bigger and odder than any hand-written workspace, on purpose: 163 files, an 11,000-line diff,
// renames, renames with edits, a deleted file, binary files, Rust, Swift, SQL, TOML, Python and protobuf.
// The data comes from scripts/snapshot-branches.mjs, which `npm run dev` runs first.

import type { Change, Chat, Check, DiffLine, Project, TermLine, Terminal, ToolCall } from "./data";
import part4 from "./snapshots/part-4-build.json";
import part5 from "./snapshots/part-5-cards.json";
import protoCompat from "./snapshots/proto-compat.json";

type Snapshot = {
    files: Record<string, string>;
    changes: { path: string; status: string; patch: string; oldPath?: string; bytes?: number }[];
};

/** A unified diff's hunks as diff lines, numbered as git numbers them. */
export function linesOf(patch: string): DiffLine[] {
    const lines: DiffLine[] = [];
    let oldLine = 0;
    let newLine = 0;
    for (const line of patch ? patch.split("\n") : []) {
        const hunk = line.match(/^@@ -(\d+)(?:,\d+)? \+(\d+)(?:,\d+)? @@/);
        if (hunk) {
            oldLine = Number(hunk[1]);
            newLine = Number(hunk[2]);
            lines.push({ kind: "hunk", text: line });
        } else if (line.startsWith("+")) lines.push({ kind: "add", text: line.slice(1), newLine: newLine++ });
        else if (line.startsWith("-")) lines.push({ kind: "del", text: line.slice(1), oldLine: oldLine++ });
        else if (!line.startsWith("\\")) lines.push({ kind: "context", text: line.slice(1), oldLine: oldLine++, newLine: newLine++ });
    }
    return lines;
}

function changesOf(snapshot: Snapshot): Change[] {
    return snapshot.changes.map(({ path, status, patch, oldPath, bytes }) => {
        const diff = linesOf(patch);
        return {
            path,
            oldPath,
            bytes,
            isNew: status === "A",
            isDeleted: status === "D",
            added: diff.filter((line) => line.kind === "add").length,
            removed: diff.filter((line) => line.kind === "del").length,
            diff,
        };
    });
}

/** The tests a branch adds, by their names in its Rust test files, as `cargo test` prints them. */
function cargoTest(files: Record<string, string>, failing: string[] = []): TermLine[] {
    const lines: TermLine[] = [{ kind: "prompt", text: "cargo test --workspace" }];
    let passed = 0;
    for (const [path, text] of Object.entries(files)) {
        const names = [...text.matchAll(/#\[(?:tokio::)?test[^\]]*\]\s*(?:#\[[^\]]*\]\s*)*(?:async\s+)?fn\s+(\w+)/g)].map((match) => match[1]);
        if (!path.endsWith(".rs") || !names.length) continue;
        lines.push({ kind: "out", text: "" }, { kind: "dim", text: `     Running ${path.replace(/^engine\//, "")} (target/debug/deps/${path.split("/").pop()?.replace(".rs", "")}-4f1e9a)` }, { kind: "out", text: `running ${names.length} tests` });
        for (const name of names) {
            const failed = failing.includes(name);
            lines.push({ kind: failed ? "err" : "out", text: `test ${name} ... ${failed ? "FAILED" : "ok"}` });
            if (!failed) passed++;
        }
    }
    const failed = lines.filter((line) => line.text.endsWith("FAILED")).length;
    lines.push({ kind: "out", text: "" }, { kind: failed ? "err" : "ok", text: `test result: ${failed ? "FAILED" : "ok"}. ${passed} passed; ${failed} failed; 0 ignored; finished in 48.21s` });
    return lines;
}

/** The biggest changes first, as an agent reports what it edited. */
function edits(changes: Change[], max = changes.length): ToolCall[] {
    return [...changes]
        .sort((a, b) => b.added + b.removed - (a.added + a.removed))
        .slice(0, max)
        .map((change) => ({ kind: "edit", path: change.path, added: change.added, removed: change.removed }));
}

function project(id: string, snapshot: Snapshot, cwd: string, chats: (changes: Change[]) => Chat[], checks: Check[], terminals: (files: Record<string, string>) => Terminal[]): [string, Project] {
    const changes = changesOf(snapshot);
    return [id, { cwd, files: snapshot.files, changes, checks, chats: chats(changes), terminals: terminals(snapshot.files) }];
}

// Part 4: PR #12, the biggest branch there is -------------------------------------------------------

const part4Checks: Check[] = [
    { name: "cargo fmt --check", state: "passed", duration: "6s" },
    { name: "cargo clippy --workspace -- -D warnings", state: "passed", duration: "1m 48s" },
    { name: "cargo test -p bastion-agent", state: "passed", duration: "2m 11s" },
    { name: "cargo test -p bastion-net (OAuth, MCP over HTTP, TLS with a self-signed certificate)", state: "passed", duration: "3m 02s" },
    { name: "cargo test -p bastion-work", state: "failed", duration: "4m 37s" },
    { name: "cargo test -p bastion-store", state: "passed", duration: "58s" },
    { name: "cargo test -p bastion-protocol", state: "passed", duration: "12s" },
    { name: "cargo deny check", state: "passed", duration: "21s" },
    { name: "Proto compat against the frozen schema", state: "passed", duration: "4s" },
    { name: "swift build BastionKit", state: "passed", duration: "2m 40s" },
    { name: "swift test BastionKit", state: "running", duration: "3m" },
    { name: "xcodebuild BastionMac (macOS 26)", state: "running", duration: "6m" },
    { name: "xcodebuild BastionMac UI tests", state: "skipped", duration: "" },
    { name: "Contracts: every card has its tests", state: "passed", duration: "3s" },
    { name: "xfail ledger matches the failing tests", state: "passed", duration: "1s" },
    { name: "Bugbot review", state: "skipped", duration: "" },
];

const part4Project = project(
    "part-4-build",
    part4,
    "bastion",
    (changes) => [
        {
            id: "part-4-chat",
            title: "Part 4 skeleton",
            model: "Opus 5.5",
            state: "unread",
            messages: [
                {
                    id: "part-4-m1",
                    role: "user",
                    time: "Fri 2:27 PM",
                    blocks: [{ type: "text", text: "The contract of part 4 passed its checker. Write the skeleton of part 4, engine and app, and its tests, then merge main in and open the PR." }],
                },
                {
                    id: "part-4-m2",
                    role: "agent",
                    time: "Fri 11:49 PM",
                    seconds: 1860,
                    blocks: [
                        { type: "thinking", text: "Main moved under this branch (part 5 step 0). The generated Swift protobuf file conflicts on almost every line, so it gets regenerated after the merge instead of merged by hand.", seconds: 14 },
                        { type: "tools", summary: `Wrote the skeleton, ${changes.length} files`, calls: edits(changes) },
                        {
                            type: "tools",
                            summary: "Ran the tests",
                            calls: [
                                { kind: "bash", command: "buf generate && swift build --package-path apple/BastionKit", result: "Build complete", ok: true, seconds: 162 },
                                { kind: "bash", command: "cargo test --workspace", result: "1 failed", ok: false, seconds: 277 },
                            ],
                        },
                        {
                            type: "text",
                            text: "The PR is open: #12, 163 files. One test fails that should pass, `e419_start_connects_enabled_servers` in [[engine/work/tests/e419_wiring.rs:1]]: it waits 2 s for the servers and they take 2.4 s on this Mac. The rest of [[CONTRACTS-4.md:1]] passes. The diff of [[apple/BastionKit/Sources/BastionKit/Proto/bastion.pb.swift:1]] is generated, 11,460 lines; you can skip it.",
                        },
                    ],
                },
            ],
        },
    ],
    part4Checks,
    (files) => [{ id: "part-4-cargo", title: "cargo test", host: "this", lines: cargoTest(files, ["e419_start_connects_enabled_servers"]) }],
);

// Part 5 cards: renames, renames with edits, a deleted file ----------------------------------------------

const part5Project = project(
    "part-5-cards",
    part5,
    "bastion",
    (changes) => [
        {
            id: "part-5-chat",
            title: "Cards A37 to E64",
            model: "Fable 5.2",
            state: "working",
            messages: [
                {
                    id: "part-5-m1",
                    role: "user",
                    time: "7:45 PM",
                    blocks: [{ type: "text", text: "Move the cards out of p5-out/ into tasks/, merge A37 and A38 when their reviews pass, then write the engine cards E50 to E58 and E64." }],
                },
                {
                    id: "part-5-m2",
                    role: "agent",
                    time: "8:25 PM",
                    seconds: 1490,
                    blocks: [
                        { type: "tools", summary: "Moved 5 cards, removed the old list", calls: edits(changes.filter((change) => change.oldPath || change.isDeleted)) },
                        { type: "tools", summary: `Wrote ${changes.filter((change) => change.isNew).length} files`, calls: edits(changes.filter((change) => change.isNew), 12) },
                        { type: "text", text: "A37 and A38 are merged. The engine cards are in tasks/ and in [[tasks/xfail.txt:1]] until they merge. Writing the checker of [[CONTRACTS-5.md:1]] section 16 now." },
                    ],
                },
            ],
        },
    ],
    [
        { name: "cargo test --workspace", state: "running", duration: "2m" },
        { name: "xfail ledger matches the failing tests", state: "passed", duration: "1s" },
        { name: "Contracts: every card has its tests", state: "failed", duration: "3s" },
    ],
    (files) => [{ id: "part-5-cargo", title: "cargo test", host: "home", running: true, lines: cargoTest(files).slice(0, -2) }],
);

// The schema check: binary files a builder committed by mistake --------------------------------------------

const protoProject = project(
    "proto-compat",
    protoCompat,
    "bastion",
    () => [
        {
            id: "proto-chat",
            title: "Card E710",
            model: "Opus 5.5",
            state: "error",
            messages: [
                {
                    id: "proto-m1",
                    role: "user",
                    time: "3:42 PM",
                    blocks: [{ type: "text", text: "Build card E710: check the schema and the recorded frames against the frozen schema." }],
                },
                {
                    id: "proto-m2",
                    role: "agent",
                    time: "3:51 PM",
                    seconds: 540,
                    blocks: [
                        { type: "tools", summary: "Ran the check", calls: [{ kind: "bash", command: "python3 scripts/proto-compat.py --frozen proto/frozen", result: "exit 1", ok: false, seconds: 3.2 }] },
                        {
                            type: "text",
                            text: "The check runs, but I committed two `__pycache__` files with it, in [[tests/proto-compat/__pycache__/proto-compat.cpython-315.pyc:1]]. They are binary and should not be in the branch. Remove them and add `__pycache__/` to .gitignore?",
                        },
                    ],
                },
            ],
        },
    ],
    [
        { name: "Proto compat against the frozen schema", state: "failed", duration: "4s" },
        { name: "cargo test -p bastion-protocol", state: "passed", duration: "12s" },
    ],
    () => [
        {
            id: "proto-zsh",
            title: "zsh",
            host: "this",
            lines: [
                { kind: "prompt", text: "python3 scripts/proto-compat.py --frozen proto/frozen" },
                { kind: "out", text: "frozen schema: proto/frozen/bastion.v1.binpb (412 messages, 37 enums)" },
                { kind: "out", text: "current schema: proto/bastion/v1/bastion.proto" },
                { kind: "err", text: "bastion.v1.ChatEvent.tool_output: field 14 changed type, string -> bytes" },
                { kind: "err", text: "1 breaking change" },
            ],
        },
    ],
);

export const historyProjects: Record<string, Project> = Object.fromEntries([part4Project, part5Project, protoProject]);

