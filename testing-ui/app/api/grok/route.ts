// The bridge between the mirror page and Grok Bot. GET reads the whole window through the accessibility
// tree; POST clicks, toggles or types in it. Both run the `agent-desktop` CLI, headless: no focus taken,
// no mouse moved. This route drives the owner's signed-in app, so it is off unless the server was started
// with `npm run grok`, which listens on 127.0.0.1 only. The Host and Origin checks below only stop DNS
// rebinding and other pages in the browser: they are headers, so they prove nothing on their own.

import { execFile } from "node:child_process";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { findControl, findSafeTarget, findTarget, mergeEntries, readGrok, scrollTargets, type AxNode, type Entry, type Envelope, type Grok } from "../../grok/map";

export const dynamic = "force-dynamic";

const APP = "Grok Bot";
const REF = /^@[a-z0-9]+:e\d+$/;
const OPS = new Set(["click", "toggle", "expand", "collapse", "type", "clear", "send", "show", "older"]);

// ponytail: the history of each chat lives in memory, for the life of the server. Ceiling: a restart forgets the
// older pages, and a scroll up loads them again. Upgrade path: the engine's database.
const history = new Map<string, Entry[]>();
let olderAt = 0;

function agentDesktop(args: string[], timeout = 15_000): Promise<Envelope> {
    return new Promise((resolve) => {
        execFile("agent-desktop", args, { timeout, maxBuffer: 64 << 20 }, (error, stdout) => {
            try {
                resolve(JSON.parse(stdout) as Envelope);
            } catch {
                resolve({ ok: false, error: { code: "NO_OUTPUT", message: error ? error.message : "agent-desktop printed nothing." } });
            }
        });
    });
}

// ponytail: one queue for every call, so a read never runs in the middle of a click. Ceiling: one Grok Bot, one page.
let queue: Promise<unknown> = Promise.resolve();
function serial<T>(job: () => Promise<T>): Promise<T> {
    const next = queue.then(job, job);
    queue = next.catch(() => undefined);
    return next;
}

const snapshot = (interactive = false) =>
    agentDesktop(["snapshot", "--app", APP, "--compact", "--max-depth", "50", ...(interactive ? ["-i"] : [])]);

const treeOf = (env: Envelope) => (env.data as { tree?: AxNode } | undefined)?.tree;

/** Only this Mac may drive Grok Bot: the host must be loopback, and a POST must come from this page. */
function local(request: Request, post: boolean) {
    const host = request.headers.get("host") ?? "";
    if (!/^(127\.0\.0\.1|localhost|\[::1\])(:\d+)?$/.test(host)) return false;
    const origin = request.headers.get("origin");
    if (!post) return true;
    try {
        return origin !== null && new URL(origin).host === host;
    } catch {
        return false;
    }
}

// `npm run dev` listens on every interface, so the bridge must not answer there. Only `npm run grok` turns it on.
const ENABLED = process.env.GROK_BRIDGE === "on";

const reply = (body: unknown, status = 200) => Response.json(body, { status, headers: { "cache-control": "no-store" } });
const refused = () =>
    ENABLED
        ? reply({ ok: false, code: "NOT_LOCAL", message: "The Grok Bot bridge answers only to this Mac." }, 403)
        : reply({ ok: false, code: "BRIDGE_OFF", message: "The Grok Bot bridge is off. Start this folder with npm run grok, which listens on this Mac only." }, 403);

export async function GET(request: Request) {
    if (!ENABLED || !local(request, false)) return refused();
    const started = Date.now();
    const env = await serial(() => snapshot());
    if (!env.ok || !env.data) return reply({ ok: false, code: env.error?.code ?? "UNKNOWN", message: env.error?.message ?? "No answer." });
    const grok = readGrok(env.data as { snapshot_id?: string; tree?: AxNode }, Date.now() - started);
    if (grok.ok) withHistory(grok);
    return reply(grok);
}

/** Adds what this read shows to the chat's history, and gives the page the whole history. */
function withHistory(grok: Grok) {
    const merged = mergeEntries(history.get(grok.open.name) ?? [], grok.entries, Date.now() - olderAt < 5000).slice(-800);
    history.set(grok.open.name, merged);
    grok.entries = merged;
}

const firstId = (grok: Grok | null) => grok?.entries.find((e) => e.kind !== "day")?.id ?? null;

async function readNow(): Promise<Grok | null> {
    const env = await snapshot();
    const grok = env.ok && env.data ? readGrok(env.data as { snapshot_id?: string; tree?: AxNode }, 0) : null;
    return grok && grok.ok ? grok : null;
}

/**
 * Asks Grok Bot for older messages: it loads them when its own chat scrolls up. Three ways, the first that works wins:
 * bring the first entry into view, scroll the chat's area, or, last, a real wheel event over the chat. The wheel does
 * not take focus, but it is real input: it may move the pointer, and it needs Grok Bot's chat visible at that point.
 * "Worked" means the first entry changed.
 */
async function older(): Promise<Envelope & { via?: string; added?: number }> {
    const before = await readNow();
    if (!before) return { ok: false, error: { code: "NOT_READ", message: "Grok Bot could not be read." } };
    withHistory(before);
    const was = firstId(before);
    const tree = treeOf(await agentDesktop(["snapshot", "--app", APP, "--compact", "--max-depth", "50", "-i", "--include-bounds"]));
    const { area, first, point } = tree ? scrollTargets(tree) : { area: null, first: null, point: null };
    const ways: [string, string[]][] = [];
    if (first) ways.push(["scroll-to", ["scroll-to", first, "--timeout-ms", "1500"]]);
    if (area) ways.push(["scroll", ["scroll", area, "--direction", "up", "--amount", "15", "--timeout-ms", "1500"]]);
    if (point) ways.push(["wheel", ["--headed", "mouse-wheel", "--x", String(point.x), "--y", String(point.y), "--dy", "40"]]);
    for (const [via, args] of ways) {
        olderAt = Date.now();
        await agentDesktop(args);
        for (let i = 0; i < 5; i++) {
            await pause(300);
            const now = await readNow();
            if (now && firstId(now) !== was) {
                const count = history.get(now.open.name)?.length ?? 0;
                withHistory(now);
                return { ok: true, via, added: (history.get(now.open.name)?.length ?? 0) - count };
            }
        }
    }
    return { ok: true, via: "none", added: 0 };
}

type Body = { op?: string; ref?: string; role?: string; name?: string; text?: string };

/** Runs one action on a ref. A ref from an older read can go stale: then read again, find the control by its role and name, and try once more. */
async function act(op: string, ref: string, role: string, name: string, extra: string[] = []): Promise<Envelope> {
    const first = await agentDesktop([op, ref, ...extra]);
    const code = first.error?.code ?? "";
    if (first.ok || !["STALE_REF", "SNAPSHOT_NOT_FOUND", "ELEMENT_NOT_FOUND"].includes(code)) return first;
    const fresh = await snapshot(true);
    const tree = treeOf(fresh);
    // Found again only when it is the one control with that role and name, and not one that only the owner clicks.
    const again = tree ? findSafeTarget(tree, role, name) : null;
    return again ? agentDesktop([op, again, ...extra]) : first;
}

function run(command: string, args: string[], input?: string): Promise<string> {
    return new Promise((resolve) => {
        const child = execFile(command, args, { timeout: 15_000, maxBuffer: 256 << 20 }, (error, stdout) => {
            if (error) console.error(`[grok] ${command} failed: ${error.message.split("\n")[0]}`);
            resolve(error ? "" : stdout);
        });
        if (input !== undefined) child.stdin?.end(input);
    });
}

const pause = (ms: number) => new Promise((resolve) => setTimeout(resolve, ms));

async function readPrompt() {
    const tree = treeOf(await snapshot(true));
    const prompt = tree ? findControl(tree, "textfield", "Prompt") : undefined;
    return { prompt, value: (prompt?.value ?? "").replace(/\n$/, ""), send: tree ? findTarget(tree, "button", "Send message") : null };
}

/** True once Grok Bot holds the text and shows its own Send button: the only sign that its editor took the text, not just the accessibility value. */
async function landed(text: string) {
    for (let i = 0; i < 6; i++) {
        const now = await readPrompt();
        if (now.send && now.value.includes(text.trim().slice(0, 40))) return true;
        await pause(250);
    }
    return false;
}

// The clipboard, every item and every type (text, HTML, image, files), saved to a private file and put back after a paste.
// JavaScript for Automation, which ships with macOS, so no helper to build.
const SAVE_CLIPBOARD = `ObjC.import("AppKit");
function run(argv) {
    const items = $.NSPasteboard.generalPasteboard.pasteboardItems, out = [];
    for (let i = 0; i < items.count; i++) {
        const item = items.objectAtIndex(i), types = item.types, kinds = {};
        for (let j = 0; j < types.count; j++) {
            const type = types.objectAtIndex(j).js, data = item.dataForType(type);
            if (data) kinds[type] = data.base64EncodedStringWithOptions(0).js;
        }
        out.push(kinds);
    }
    $(JSON.stringify(out)).writeToFileAtomicallyEncodingError(argv[0], true, $.NSUTF8StringEncoding, null);
}`;
const RESTORE_CLIPBOARD = `ObjC.import("AppKit");
function run(argv) {
    const saved = JSON.parse($.NSString.stringWithContentsOfFileEncodingError(argv[0], $.NSUTF8StringEncoding, null).js);
    const board = $.NSPasteboard.generalPasteboard;
    board.clearContents;
    const items = saved.map((kinds) => {
        const item = $.NSPasteboardItem.alloc.init;
        for (const type in kinds) item.setDataForType($.NSData.alloc.initWithBase64EncodedStringOptions(kinds[type], 0), type);
        return item;
    });
    if (items.length) board.writeObjects($(items));
}`;

/** Runs `job` with `text` on the clipboard, then puts the owner's clipboard back exactly as it was. */
async function withClipboard<T>(text: string, job: () => Promise<T>): Promise<T> {
    const dir = await mkdtemp(join(tmpdir(), "grok-clip-"));
    const file = join(dir, "clipboard.json");
    try {
        await run("osascript", ["-l", "JavaScript", "-e", SAVE_CLIPBOARD, file]);
        await run("pbcopy", [], text);
        return await job();
    } finally {
        await run("osascript", ["-l", "JavaScript", "-e", RESTORE_CLIPBOARD, file]);
        await rm(dir, { recursive: true, force: true });
    }
}

/**
 * Puts the text in Grok Bot's prompt, replacing any draft. `type` does not reach Grok Bot's editor (14 Nov), so:
 * 1. Write the value through accessibility. No focus, no keys.
 * 2. Else paste it: focus the box, then Cmd-A and Cmd-V go to Grok Bot's process only. Its window does not come forward.
 */
async function fill(text: string): Promise<Envelope & { via?: string }> {
    const first = await readPrompt();
    if (!first.prompt?.ref_id) return { ok: false, error: { code: "NO_PROMPT", message: "Grok Bot shows no prompt box." } };
    await agentDesktop(["set-value", first.prompt.ref_id, "--", text]);
    if (await landed(text)) return { ok: true, via: "value" };

    const again = await readPrompt();
    if (!again.prompt?.ref_id) return { ok: false, error: { code: "NO_PROMPT", message: "Grok Bot shows no prompt box." } };
    const ref = again.prompt.ref_id;
    // The clipboard goes back only after Grok Bot shows the text, or Grok Bot could paste the owner's clipboard instead.
    const ok = await withClipboard(text, async () => {
        await agentDesktop(["focus", ref]);
        await agentDesktop(["press", "--app", APP, "cmd+a"]);
        await agentDesktop(["press", "--app", APP, "cmd+v"]);
        return landed(text);
    });
    return ok ? { ok: true, via: "paste" } : { ok: false, error: { code: "PROMPT_REFUSED", message: "Grok Bot's box did not take the text, written or pasted." } };
}

/** Puts the text in Grok Bot's prompt and presses its Send button. The owner typed it in the mirror, so it goes out as the owner, with no tag (TODO 29). */
async function send(text: string): Promise<Envelope & { via?: string }> {
    const filled = await fill(text);
    if (!filled.ok) return filled;
    const button = (await readPrompt()).send;
    if (!button) return { ok: false, error: { code: "SEND_NOT_READY", message: "The text is in Grok Bot's box, but its Send button is gone." } };
    const clicked = await agentDesktop(["click", button]);
    return { ...clicked, via: filled.via };
}

/** `clear` empties the box but reports a failure (13 and 14 Nov), so the box itself decides. */
async function clear(ref: string): Promise<Envelope> {
    await agentDesktop(["clear", ref]);
    await pause(200);
    const now = await readPrompt();
    return now.value.trim() ? { ok: false, error: { code: "NOT_CLEARED", message: "Grok Bot's box still holds text." } } : { ok: true };
}

export async function POST(request: Request) {
    if (!ENABLED || !local(request, true)) return refused();
    let body: Body;
    try {
        body = (await request.json()) as Body;
    } catch {
        return reply({ ok: false, code: "BAD_JSON", message: "The request is not JSON." }, 400);
    }
    const op = body.op ?? "";
    const ref = body.ref ?? "";
    const text = typeof body.text === "string" ? body.text : "";
    if (!OPS.has(op)) return reply({ ok: false, code: "BAD_OP", message: `Unknown action "${op}".` }, 400);
    if (!["send", "show", "older"].includes(op) && !REF.test(ref)) return reply({ ok: false, code: "BAD_REF", message: "The control reference is not valid." }, 400);
    if (text.length > 20_000) return reply({ ok: false, code: "TOO_LONG", message: "The text is longer than 20,000 characters." }, 400);
    if ((op === "send" || op === "type") && !text.trim()) return reply({ ok: false, code: "EMPTY", message: "There is no text to send." }, 400);

    const started = Date.now();
    const env = await serial(async (): Promise<Envelope & { via?: string; added?: number }> => {
        // Bringing the window back is the one action that takes focus: a hidden or other-Space window cannot be read.
        if (op === "show") return new Promise((resolve) => execFile("open", ["-a", APP], (error) => resolve(error ? { ok: false, error: { code: "OPEN_FAILED", message: error.message } } : { ok: true })));
        if (op === "send") return send(text);
        if (op === "older") return older();
        if (op === "clear" && body.name === "Prompt") return clear(ref);
        if (op === "type" && body.name === "Prompt") return fill(text);
        // "--" ends the options, so typed text that starts with a dash stays text.
        return act(op, ref, body.role ?? "", body.name ?? "", op === "type" ? ["--", text] : []);
    });
    // The server log says which way the text went in, so a failure can be traced.
    if (["send", "type", "clear", "older"].includes(op)) console.log(`[grok] ${op} ${env.ok ? "ok" : env.error?.code} via=${env.via ?? "-"} added=${env.added ?? "-"} ${Date.now() - started}ms`);
    return reply({ ok: env.ok, ms: Date.now() - started, via: env.via, added: env.added, code: env.error?.code, message: env.error?.message });
}
