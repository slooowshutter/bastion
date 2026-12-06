// The workspaces outside FitFight: the voice agent repo (three branches), Pitlane and Blend, as each branch is right now.
// Diff lines and file links are read from the files below, so a diff, a link and its file never disagree.
// The +/- counts come from the whole diffs projects.ts builds from these files; the workspace list adds up to them (checked there).

import type { Change, Chat, DiffLine, Project } from "./data";
import { blendEnv, voiceEnv } from "./env-samples";

// Helpers --------------------------------------------------------------------------------------------

/** Lines as the editor counts them: a last newline does not open a new line. */
function count(text: string): number {
    return text.replace(/\n$/, "").split("\n").length;
}

/** The line that holds `needle`, so a file link stays right when the file above it changes. */
function lineOf(text: string, needle: string): number {
    const index = text.split("\n").findIndex((line) => line.includes(needle));
    if (index < 0) throw new Error(`"${needle}" is not in the file`);
    return index + 1;
}

const n = (value: number) => value.toLocaleString("en-US");

/** A file that is new in the branch: the whole file is added. */
function created(path: string, text: string): Change {
    const lines = text.split("\n");
    return {
        path,
        added: count(text),
        removed: 0,
        isNew: true,
        diff: [{ kind: "hunk", text: `@@ -0,0 +1,${count(text)} @@` }, ...lines.slice(0, count(text)).map((line, index): DiffLine => ({ kind: "add", text: line, newLine: index + 1 }))],
    };
}

/**
 * One hunk of a changed file. " " keeps the file's next line, "+" adds it, and "-text" removes a line of the old file.
 * Kept and added lines are read from the file, so they always show what the editor shows at that number.
 */
function hunk(text: string, place: string, oldStart: number, newStart: number, ops: string[]): DiffLine[] {
    const lines = text.split("\n");
    let oldLine = oldStart;
    let newLine = newStart;
    const body = ops.map((op): DiffLine => {
        if (op === " ") return { kind: "context", text: lines[newLine - 1], oldLine: oldLine++, newLine: newLine++ };
        if (op === "+") return { kind: "add", text: lines[newLine - 1], newLine: newLine++ };
        return { kind: "del", text: op.slice(1), oldLine: oldLine++ };
    });
    const olds = ops.filter((op) => op !== "+").length;
    const news = ops.filter((op) => op === " " || op === "+").length;
    return [{ kind: "hunk", text: `@@ -${oldStart},${olds} +${newStart},${news} @@ ${place}`.trimEnd() }, ...body];
}

/** Repeats an op, for long runs of added lines. */
const many = (op: string, times: number) => Array.from({ length: times }, () => op);

/** The same numbers on every reload, so the recordings below never change. */
function random(seed: number): () => number {
    let state = seed;
    return () => {
        state = (state + 0x6d2b79f5) | 0;
        let t = Math.imul(state ^ (state >>> 15), 1 | state);
        t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
        return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
    };
}

/** A recording: a JSON array with one line per entry. */
function recording(rows: string[]): string {
    return `[\n${rows.join(",\n")}\n]\n`;
}

/** "00:12:03.418" from milliseconds. */
function clock(ms: number): string {
    const pad = (value: number, size = 2) => String(Math.floor(value)).padStart(size, "0");
    return `${pad(ms / 3_600_000)}:${pad((ms / 60_000) % 60)}:${pad((ms / 1000) % 60)}.${pad(ms % 1000, 3)}`;
}

// The voice agent repo: files every branch has ------------------------------------------------------

const voicePackage = `{
    "name": "voice-agent",
    "version": "0.4.0",
    "private": true,
    "type": "module",
    "scripts": {
        "dev": "tsx watch src/server.ts",
        "scan": "tsx scripts/scan-grib.ts",
        "test": "tsx --test src/**/*.test.ts",
        "typecheck": "tsc --noEmit"
    },
    "dependencies": {
        "ws": "^8.18.3"
    },
    "devDependencies": {
        "tsx": "^4.20.6",
        "typescript": "^5.9.3"
    }
}
`;

const voiceAgents = `# Voice agent, for agents

A phone line that answers in French and in English. Read this first.

## Hard rules

- A caller waits on the line. Nothing in a call may take more than 500 ms.
- Never log the phone number of a caller.
- Production runs on Scaleway, in the project voice-agent-prod. Ask before you change anything there.
- Speech hints live in src/speech/. Test them on the recorded calls before you merge.
`;

const voiceBase = { "package.json": voicePackage, "AGENTS.md": voiceAgents, ".env": voiceEnv };

// Voice agent call architecture (unread) -------------------------------------------------------------

const gribIndex = `import { open } from "node:fs/promises";

// One GRIB2 message: what it holds, and where it sits in the file.
export type GribMessage = {
    param: string;
    level: string;
    /** Hours after the model run. */
    step: number;
    offset: number;
    length: number;
};

export type GribIndex = { file: string; run: string; messages: GribMessage[] };

// Reads one message by its byte offset, so a call never reads a whole file.
export async function readMessage(index: GribIndex, param: string, step: number): Promise<Buffer | null> {
    const message = index.messages.find((item) => item.param === param && item.step === step);
    if (!message) return null;
    const handle = await open(index.file, "r");
    try {
        const buffer = Buffer.alloc(message.length);
        await handle.read(buffer, 0, message.length, message.offset);
        return buffer;
    } finally {
        await handle.close();
    }
}

/** The step closest to a time: the model has one every hour, then one every 3 hours. */
export function nearestStep(index: GribIndex, hours: number): number {
    const steps = [...new Set(index.messages.map((item) => item.step))];
    return steps.reduce((best, step) => (Math.abs(step - hours) < Math.abs(best - hours) ? step : best), 0);
}

/** Finds a section of a message by its number. Each section starts with its length, then its number. */
function section(message: Buffer, number: number): Buffer | null {
    for (let at = 16; at < message.length - 4; at += message.readUInt32BE(at)) {
        if (message[at + 4] === number) return message.subarray(at, at + message.readUInt32BE(at));
    }
    return null;
}

// GRIB2 keeps a signed number as a sign bit and a size, not as two's complement.
const signed = (value: number) => (value & 0x8000 ? -(value & 0x7fff) : value);

/** One grid point, with simple packing (template 5.0): (R + X * 2^E) / 10^D. */
export function pointValue(message: Buffer, point: number): number | null {
    const packing = section(message, 5);
    const data = section(message, 7);
    if (!packing || !data) return null;
    const bits = packing[19];
    let raw = 0;
    for (let bit = point * bits; bit < (point + 1) * bits; bit++) raw = raw * 2 + ((data[5 + (bit >> 3)] >> (7 - (bit & 7))) & 1);
    return (packing.readFloatBE(11) + raw * 2 ** signed(packing.readUInt16BE(15))) / 10 ** signed(packing.readUInt16BE(17));
}

/** The Mediterranean grid: 46N to 30N, 6W to 36E, every 0.25 degree. */
export function pointIndex(lat: number, lon: number): number {
    return Math.round((46 - lat) / 0.25) * 169 + Math.round((lon + 6) / 0.25);
}
`;

const callSession = `import { nearestStep, pointIndex, pointValue, readMessage, type GribIndex } from "@/weather/grib-index";

// The state of one call, from the first ring to the last word.
export type CallStage = "greeting" | "listening" | "looking-up" | "answering" | "ended";

export type Place = { name: string; lat: number; lon: number };

export type CallSession = {
    callId: string;
    stage: CallStage;
    /** Where the caller is, once they said it: a port, a bay, or a position. */
    place: Place | null;
    /** How many hours ahead the caller asked about. 0 means now. */
    hoursAhead: number;
    startedAt: number;
};

export function startCall(callId: string, now: number): CallSession {
    return { callId, stage: "greeting", place: null, hoursAhead: 0, startedAt: now };
}

const compass = ["north", "north-east", "east", "south-east", "south", "south-west", "west", "north-west"];
const knots = (metersPerSecond: number) => Math.round(metersPerSecond * 1.944);

// One short sentence first. People on a boat listen with half an ear, so details come only if they ask.
export async function windAnswer(index: GribIndex, place: Place, hoursAhead: number): Promise<string> {
    const step = nearestStep(index, hoursAhead);
    const point = pointIndex(place.lat, place.lon);
    const [u, v, gust] = await Promise.all(
        ["UGRD", "VGRD", "GUST"].map(async (param) => {
            const message = await readMessage(index, param, step);
            return message ? pointValue(message, point) : null;
        }),
    );
    if (u === null || v === null) return \`I have no wind for \${place.name} at that hour.\`;
    const from = compass[Math.round((((270 - (Math.atan2(v, u) * 180) / Math.PI) % 360) + 360) % 360 / 45) % 8];
    const when = step === 0 ? "right now" : \`in \${step} hours\`;
    return \`\${place.name} \${when}: \${from} wind, \${knots(Math.hypot(u, v))} knots\${gust === null ? "" : \`, gusts \${knots(gust)}\`}.\`;
}

// The caller finished a sentence. Speech to text already found the place and the time in it.
export async function onUtterance(session: CallSession, index: GribIndex | undefined): Promise<string> {
    if (!session.place) {
        session.stage = "listening";
        return "Where are you? A port or a bay is enough.";
    }
    if (!index) return "The forecast is being updated. Call back in two minutes.";
    session.stage = "looking-up";
    const answer = await windAnswer(index, session.place, session.hoursAhead);
    session.stage = "answering";
    return answer;
}
`;

const mediaStream = `import type { WebSocket } from "ws";
import { onUtterance, startCall, type CallSession } from "@/calls/call-session";
import type { GribIndex } from "@/weather/grib-index";

// The phone line sends the call over a WebSocket as small audio frames:
// 8 kHz, 8-bit mu-law, 20 ms each. The answer goes back the same way.
export type MediaEvent = { event: "start"; callId: string } | { event: "media"; payload: string } | { event: "stop" };

export type Transcriber = {
    push(audio: Buffer): void;
    onFinal(listener: (text: string) => void): void;
    close(): void;
};

export type Speaker = (text: string) => Promise<Buffer>;

export function handleStream(socket: WebSocket, transcriber: Transcriber, speak: Speaker, forecast: () => GribIndex | undefined): void {
    let session: CallSession | null = null;

    const say = async (text: string) => {
        const audio = await speak(text);
        socket.send(JSON.stringify({ event: "media", payload: audio.toString("base64") }));
    };

    transcriber.onFinal(async () => {
        if (!session || session.stage === "ended") return;
        await say(await onUtterance(session, forecast()));
    });

    socket.on("message", (data) => {
        const message = JSON.parse(data.toString()) as MediaEvent;
        if (message.event === "start") {
            session = startCall(message.callId, Date.now());
            void say("Hello, this is the sea weather line. Where are you?");
        }
        if (message.event === "media") transcriber.push(Buffer.from(message.payload, "base64"));
        if (message.event === "stop") {
            if (session) session.stage = "ended";
            transcriber.close();
        }
    });
}
`;

/** The headers of the GFS Mediterranean file, as the scan wrote them: four messages per forecast hour. */
function gribHeaders(steps: number): { text: string; bytes: number } {
    const params: [string, string][] = [
        ["UGRD", "10 m above ground"],
        ["VGRD", "10 m above ground"],
        ["GUST", "surface"],
        ["PRMSL", "mean sea level"],
    ];
    const next = random(612);
    const rows: string[] = [];
    let offset = 0;
    for (let index = 0; index < steps; index++) {
        const step = index <= 120 ? index : 120 + (index - 120) * 3;
        for (const [param, level] of params) {
            const length = 372_000 + Math.round(next() * 64_000);
            rows.push(`    { "param": "${param}", "level": "${level}", "step": ${step}, "offset": ${offset}, "length": ${length} }`);
            offset += length;
        }
    }
    return { text: recording(rows), bytes: offset };
}

// The workspace shows +612 -88. The new session file and the stream rewrite are what they are; the headers fill the rest.
const mediaStreamRemoved = 88;
const gfsSteps = Math.floor((612 - count(callSession) - 2 - 24) / 4);
const gfs = gribHeaders(gfsSteps);
const gfsMessages = gfsSteps * 4;
const mediaStreamAdded = 612 - count(callSession) - count(gfs.text);
const ww3Messages = 3 * 129;
const aromeMessages = 1204 - gfsMessages - ww3Messages;
const megabytes = (bytes: number) => (bytes / 1_000_000).toFixed(1);

const voiceChats: Chat[] = [
    {
        id: "voice-agent-chat",
        title: "Call architecture",
        model: "Opus 5.5",
        state: "unread",
        messages: [
            {
                id: "voice-agent-m1",
                role: "user",
                time: "2:32 PM",
                blocks: [
                    {
                        type: "text",
                        text: "Before we pick the call architecture, scan the GRIB2 files in data/ and tell me what is really in them. Then show me how a call flows, from the phone to the answer.",
                    },
                ],
            },
            {
                id: "voice-agent-m2",
                role: "agent",
                time: "2:41 PM",
                seconds: 164,
                blocks: [
                    { type: "thinking", text: "The files are big and a caller waits on the line. A question must never read a whole file.", seconds: 9 },
                    {
                        type: "tools",
                        summary: "8 tool calls",
                        calls: [
                            { kind: "app", tool: "jira", verb: "Read", target: "VOX-209 Pick the call architecture", result: "3 comments" },
                            { kind: "app", tool: "notion", verb: "Read", target: "Call flow v3", result: "in Engineering" },
                            { kind: "bash", command: "npm run scan -- data/*.grib2", result: "1,204 messages", ok: true, seconds: 38.2 },
                            { kind: "read", path: "src/weather/grib-index.ts", lines: `1-${count(gribIndex)}` },
                            { kind: "read", path: "src/telephony/media-stream.ts", lines: `1-${count(mediaStream) - mediaStreamAdded + mediaStreamRemoved}` },
                            { kind: "edit", path: "src/calls/call-session.ts", added: count(callSession), removed: 0 },
                            { kind: "edit", path: "src/telephony/media-stream.ts", added: mediaStreamAdded, removed: mediaStreamRemoved },
                            { kind: "edit", path: "src/weather/fixtures/gfs-med-headers.json", added: count(gfs.text), removed: 0 },
                        ],
                    },
                    {
                        type: "text",
                        text: `GRIB2 headers scan done, 1,204 messages in 3 files. Each message sits at a known offset, so [[src/weather/grib-index.ts:${lineOf(gribIndex, "export async function readMessage")}]] can read just the one we need during a call.`,
                    },
                    {
                        type: "text",
                        text: `- **GFS Mediterranean**: ${n(gfsMessages)} messages. Wind and gusts at 10 m and pressure, every hour for 5 days, then every 3 hours.\n- **WW3 Mediterranean**: ${n(ww3Messages)} messages. Wave height, period and direction.\n- **AROME France**: ${n(aromeMessages)} messages. Sharper wind near the coast, but only 42 hours ahead.`,
                    },
                    {
                        type: "text",
                        text: `How a call flows:\n- The phone line streams the call to [[src/telephony/media-stream.ts:${lineOf(mediaStream, "export function handleStream")}]], 20 ms of audio at a time, and speech to text listens.\n- [[src/calls/call-session.ts:${lineOf(callSession, "export type CallSession")}]] keeps one call: where the caller is and how far ahead they asked.\n- The answer comes from [[src/calls/call-session.ts:${lineOf(callSession, "export async function windAnswer")}]]: three small reads, one sentence, about 40 ms.\n- The sentence goes back as speech on the same stream.`,
                    },
                    {
                        type: "tools",
                        summary: "Ran the weather tests",
                        calls: [{ kind: "bash", command: "npm test -- src/weather src/calls", result: "11 passed", ok: true, seconds: 2.4 }],
                    },
                    {
                        type: "tools",
                        summary: "Moved VOX-209 to In review",
                        calls: [{ kind: "app", tool: "jira", verb: "Moved", target: "VOX-209 to In review", result: "with a link to this branch" }],
                    },
                    { type: "text", text: "One question for you: near the French coast, should a call prefer AROME? It is sharper, but it stops at 42 hours." },
                ],
            },
        ],
    },
    {
        id: "voice-agent-latency",
        title: "Latency budget",
        model: "Sonnet 5.5",
        state: "idle",
        messages: [
            {
                id: "voice-agent-l1",
                role: "user",
                time: "1:58 PM",
                blocks: [{ type: "text", text: "How long can the answer take before a caller thinks the line is dead?" }],
            },
            {
                id: "voice-agent-l2",
                role: "agent",
                time: "1:59 PM",
                seconds: 14,
                blocks: [
                    {
                        type: "text",
                        text: "About 1.5 seconds after they stop talking. Past 2 seconds, people start to say \"hello?\". The budget I would use:\n- **300 ms** to be sure the caller stopped talking.\n- **400 ms** for speech to text to finish.\n- **500 ms** for the forecast and the sentence.\n- **300 ms** before the first sound of the answer.",
                    },
                ],
            },
        ],
    },
];

const voiceProject: Project = {
    chats: voiceChats,
    changes: [
        created("src/calls/call-session.ts", callSession),
        {
            path: "src/telephony/media-stream.ts",
            added: mediaStreamAdded,
            removed: mediaStreamRemoved,
            diff: [
                ...hunk(mediaStream, "", 1, 1, [" ", "-import { lookUpForecast } from \"./forecast-inline\";", "-import { guessPlace } from \"./places-inline\";", "+", "+"]),
                ...hunk(mediaStream, "", 34, lineOf(mediaStream, "export function handleStream"), [
                    "-export function handleStream(socket: WebSocket, transcriber: Transcriber, speak: Speaker): void {",
                    "-    const calls = new Map<string, { place: string | null; startedAt: number }>();",
                    "-    let callId = \"\";",
                    "+",
                    "+",
                    " ",
                    "+",
                    "+",
                    "+",
                    "+",
                    "+",
                    " ",
                ]),
            ],
        },
        created("src/weather/fixtures/gfs-med-headers.json", gfs.text),
    ],
    checks: [],
    terminals: [
        {
            id: "voice-agent-scan",
            title: "scan",
            host: "work",
            lines: [
                { kind: "prompt", text: "npm run scan -- data/*.grib2" },
                { kind: "dim", text: "> voice-agent@0.4.0 scan" },
                { kind: "dim", text: "> tsx scripts/scan-grib.ts data/gfs-med.grib2 data/ww3-med.grib2 data/arome-fr.grib2" },
                { kind: "out", text: "" },
                { kind: "head", text: "▶ data/gfs-med.grib2" },
                { kind: "out", text: `  run 2026-11-14 06:00 UTC, ${n(gfsMessages)} messages, ${megabytes(gfs.bytes)} MB` },
                { kind: "head", text: "▶ data/ww3-med.grib2" },
                { kind: "out", text: `  run 2026-11-14 06:00 UTC, ${n(ww3Messages)} messages, 61.9 MB` },
                { kind: "head", text: "▶ data/arome-fr.grib2" },
                { kind: "out", text: `  run 2026-11-14 09:00 UTC, ${n(aromeMessages)} messages, 402.7 MB` },
                { kind: "out", text: "" },
                { kind: "ok", text: "✔ 1,204 messages, index written to data/index.json" },
                { kind: "dim", text: "ℹ duration_ms 38214" },
            ],
        },
        {
            id: "voice-agent-tests",
            title: "tests",
            host: "work",
            lines: [
                { kind: "prompt", text: "npm test -- src/weather src/calls" },
                { kind: "dim", text: "> voice-agent@0.4.0 test" },
                { kind: "out", text: "" },
                { kind: "head", text: "▶ grib index" },
                { kind: "ok", text: "  ✔ reads one message by its offset (2.1ms)" },
                { kind: "ok", text: "  ✔ finds the nearest step after 120 hours (0.08ms)" },
                { kind: "ok", text: "  ✔ decodes a negative binary scale (0.11ms)" },
                { kind: "head", text: "▶ call session" },
                { kind: "ok", text: "  ✔ asks where the caller is first (0.31ms)" },
                { kind: "ok", text: "  ✔ answers in one sentence (38.4ms)" },
                { kind: "ok", text: "  ✔ says when the forecast is being updated (0.12ms)" },
                { kind: "out", text: "" },
                { kind: "out", text: "ℹ tests 11" },
                { kind: "ok", text: "ℹ pass 11" },
                { kind: "out", text: "ℹ fail 0" },
            ],
        },
    ],
    cwd: "voice-agent-call-architecture",
    files: {
        ...voiceBase,
        "src/calls/call-session.ts": callSession,
        "src/telephony/media-stream.ts": mediaStream,
        "src/weather/grib-index.ts": gribIndex,
        "src/weather/fixtures/gfs-med-headers.json": gfs.text,
    },
    folders: [".github", "data", "scripts"],
};

// Scaleway auto scaling database (error) -------------------------------------------------------------

const database = `// The managed Postgres of the voice agent on Scaleway, and the sizes it may take.

export const region = "fr-par";
export const projectName = "voice-agent-prod";
export const instanceName = "calls-db";

/** The node types we allow, smallest first. Each step up doubles the CPU and the memory. */
export const nodeTypes = ["DB-PRO2-XXS", "DB-PRO2-XS", "DB-PRO2-S", "DB-PRO2-M"] as const;
export type NodeType = (typeof nodeTypes)[number];

export const limits: { smallest: NodeType; largest: NodeType } = {
    /** Below this, the calls of the evening peak start to wait for a connection. */
    smallest: "DB-PRO2-XS",
    /** Above this, the bill grows faster than the calls. */
    largest: "DB-PRO2-M",
};

export function nextSize(current: NodeType, direction: "up" | "down"): NodeType {
    const index = nodeTypes.indexOf(current) + (direction === "up" ? 1 : -1);
    const smallest = nodeTypes.indexOf(limits.smallest);
    const largest = nodeTypes.indexOf(limits.largest);
    return nodeTypes[Math.min(largest, Math.max(smallest, index))];
}

export const backups = { everyHours: 24, keepDays: 7 };
`;

const autoscale = `import { execFile } from "node:child_process";
import { promisify } from "node:util";
import { instanceName, nextSize, projectName, region, type NodeType } from "./database";

const run = promisify(execFile);

// Scaleway does not resize a managed database by itself. This job runs every minute:
// one size up when the CPU stays over 80% for 10 minutes, one size down at night.
const busy = 0.8;
const busyMinutes = 10;
const nightHours = [1, 2, 3, 4, 5];

type Instance = { id: string; name: string; node_type: NodeType; status: string };

async function scw(args: string[]): Promise<unknown> {
    const { stdout } = await run("scw", [...args, \`region=\${region}\`, "-o", "json"]);
    return JSON.parse(stdout);
}

export async function findInstance(): Promise<Instance> {
    const list = (await scw(["rdb", "instance", "list", \`name=\${instanceName}\`])) as Instance[];
    const instance = list[0];
    if (!instance) throw new Error(\`No database named \${instanceName} in \${projectName}\`);
    return instance;
}

/** The size the database should have now, from the CPU of the last minutes, oldest first. */
export function decide(cpu: number[], node: NodeType, hour: number): NodeType {
    const recent = cpu.slice(-busyMinutes);
    if (recent.length === busyMinutes && recent.every((value) => value > busy)) return nextSize(node, "up");
    if (nightHours.includes(hour)) return nextSize(node, "down");
    return node;
}

export async function tick(cpu: number[], now: Date): Promise<string> {
    const instance = await findInstance();
    if (instance.status !== "ready") return \`\${instance.name} is \${instance.status}, trying again in a minute\`;
    const target = decide(cpu, instance.node_type, now.getHours());
    if (target === instance.node_type) return \`\${instance.name} stays \${target}\`;
    await scw(["rdb", "instance", "upgrade", instance.id, \`node-type=\${target}\`]);
    return \`\${instance.name} goes from \${instance.node_type} to \${target}\`;
}

/** The CPU of the last minutes, oldest first, from Scaleway Cockpit (a Prometheus API). */
export async function cpuLastMinutes(minutes: number): Promise<number[]> {
    const query = encodeURIComponent(\`avg(rdb_instance_cpu_usage_percent{resource_name="\${instanceName}"}) / 100\`);
    const end = Math.floor(Date.now() / 1000);
    const url = \`\${process.env.COCKPIT_URL}/prometheus/api/v1/query_range?query=\${query}&start=\${end - minutes * 60}&end=\${end}&step=60\`;
    const response = await fetch(url, { headers: { "X-Token": process.env.COCKPIT_TOKEN ?? "" } });
    const body = (await response.json()) as { data: { result: { values: [number, string][] }[] } };
    return (body.data.result[0]?.values ?? []).map(([, value]) => Number(value));
}

// Cron runs it every minute on Work Mac, until it moves to a Scaleway serverless job.
if (process.argv.includes("--once")) console.log(await tick(await cpuLastMinutes(busyMinutes), new Date()));
`;

const databaseAdded = 74 - count(autoscale);

const scalewayChats: Chat[] = [
    {
        id: "scaleway-chat",
        title: "Autoscale the database",
        model: "Opus 5.5",
        state: "error",
        messages: [
            {
                id: "scaleway-m1",
                role: "user",
                time: "1:52 PM",
                blocks: [
                    {
                        type: "text",
                        text: "The database on Scaleway runs out of CPU every evening when the calls peak. Make it scale by itself: one size up when the CPU stays over 80% for 10 minutes, back down at night.",
                    },
                ],
            },
            {
                id: "scaleway-m2",
                role: "agent",
                time: "2:07 PM",
                seconds: 63,
                blocks: [
                    { type: "thinking", text: "Scaleway does not resize a managed database by itself. A small job has to watch the CPU and change the node type.", seconds: 5 },
                    {
                        type: "tools",
                        summary: "3 tool calls",
                        calls: [
                            { kind: "read", path: "src/infra/database.ts", lines: `1-${count(database) - databaseAdded + 12}` },
                            { kind: "edit", path: "src/infra/autoscale.ts", added: count(autoscale), removed: 0 },
                            { kind: "edit", path: "src/infra/database.ts", added: databaseAdded, removed: 12 },
                        ],
                    },
                    {
                        type: "text",
                        text: `I wrote the job in [[src/infra/autoscale.ts:${lineOf(autoscale, "export function decide")}]]. It goes one size up after 10 busy minutes, one size down between 1 and 5 AM, and never below \`DB-PRO2-XS\` (set in [[src/infra/database.ts:${lineOf(database, "export const limits")}]]).`,
                    },
                    {
                        type: "tools",
                        summary: "Listed the databases",
                        calls: [{ kind: "bash", command: "scw rdb instance list name=calls-db region=fr-par", result: "permission denied", ok: false, seconds: 1.4 }],
                    },
                    {
                        type: "text",
                        text: "I could not test it. The `scw` CLI on Work Mac says **permission denied** on the project `voice-agent-prod`.\n- The CLI uses the API key of the application `voice-agent-ci`. Its policy only covers the project `voice-agent-staging`.\n- To read and resize the database, that key needs the permission set `RelationalDatabasesFullAccess` on `voice-agent-prod`.",
                    },
                    {
                        type: "text",
                        text: "In the Scaleway console, open IAM, then Policies, then `voice-agent-ci`, and add that permission set for `voice-agent-prod`. Or tell me to try the job on staging first.",
                    },
                ],
            },
        ],
    },
];

const scalewayProject: Project = {
    chats: scalewayChats,
    changes: [
        created("src/infra/autoscale.ts", autoscale),
        {
            path: "src/infra/database.ts",
            added: databaseAdded,
            removed: 12,
            diff: hunk(database, "", 5, 5, [
                " ",
                " ",
                "-// One size, picked by hand in March. Change it in the console when the calls grow.",
                "-export const nodeType = \"DB-PRO2-XS\";",
                "+",
                "+",
                "+",
                " ",
                "+",
                "+",
                "+",
                "+",
                "+",
                "+",
            ]),
        },
    ],
    checks: [],
    terminals: [
        {
            id: "scaleway-scw",
            title: "scw",
            host: "work",
            lines: [
                { kind: "prompt", text: "npx tsx src/infra/autoscale.ts --once" },
                { kind: "err", text: "Error: Command failed: scw rdb instance list name=calls-db region=fr-par -o json" },
                { kind: "err", text: "Permission denied: insufficient permissions to list instances in project voice-agent-prod" },
                { kind: "dim", text: `    at tick (src/infra/autoscale.ts:${lineOf(autoscale, "const instance = await findInstance()")}:28)` },
                { kind: "prompt", text: "scw rdb instance list name=calls-db region=fr-par" },
                { kind: "err", text: "Permission denied: the application voice-agent-ci has no policy rule for project voice-agent-prod" },
                { kind: "dim", text: "Hint: add the permission set RelationalDatabasesFullAccess for this project in IAM" },
            ],
        },
    ],
    cwd: "scaleway-autoscale",
    files: {
        ...voiceBase,
        "src/infra/autoscale.ts": autoscale,
        "src/infra/database.ts": database,
    },
    folders: [".github", "data", "scripts"],
};

// F1 realtime dashboard (Pitlane, idle) --------------------------------------------------------------

const pitlanePackage = `{
    "name": "pitlane",
    "version": "0.1.0",
    "private": true,
    "type": "module",
    "scripts": {
        "dev": "next dev --port 3000",
        "replay": "tsx scripts/replay.ts",
        "test": "tsx --test src/**/*.test.ts"
    },
    "dependencies": {
        "@microsoft/signalr": "^9.0.6",
        "next": "^16.0.1",
        "react": "^19.2.0",
        "react-dom": "^19.2.0"
    }
}
`;

const timingState = `// The table of the session, rebuilt from partial updates. An update holds only what changed,
// often one sector of one car, so each one is merged into the last known row.

export type SectorColor = "purple" | "green" | "yellow" | "none";

export type CarRow = {
    car: string;
    position: number;
    lastLap: string;
    bestLap: string;
    sectors: string[];
    colors: SectorColor[];
    inPit: boolean;
};

export type TimingState = { rows: Record<string, CarRow>; trackStatus: string; lap: number; updatedAt: string };

type SectorUpdate = { Value?: string; OverallFastest?: boolean; PersonalFastest?: boolean };
type LineUpdate = { Position?: string; LastLapTime?: { Value?: string }; BestLapTime?: { Value?: string }; InPit?: boolean; Sectors?: Record<string, SectorUpdate> };

export function emptyState(): TimingState {
    return { rows: {}, trackStatus: "AllClear", lap: 0, updatedAt: "" };
}

function blankRow(car: string): CarRow {
    return { car, position: 0, lastLap: "", bestLap: "", sectors: ["", "", ""], colors: ["none", "none", "none"], inPit: false };
}

export function applyUpdate(state: TimingState, topic: string, update: unknown, time: string): TimingState {
    if (topic === "TrackStatus") return { ...state, trackStatus: (update as { Message?: string }).Message ?? state.trackStatus, updatedAt: time };
    if (topic === "LapCount") return { ...state, lap: (update as { CurrentLap?: number }).CurrentLap ?? state.lap, updatedAt: time };
    if (topic !== "TimingData" && topic !== "Snapshot") return state;
    const rows = { ...state.rows };
    for (const [car, line] of Object.entries((update as { Lines?: Record<string, LineUpdate> }).Lines ?? {})) {
        const current = rows[car] ?? blankRow(car);
        const next = { ...current, sectors: [...current.sectors], colors: [...current.colors] };
        if (line.Position) next.position = Number(line.Position);
        if (line.LastLapTime?.Value) next.lastLap = line.LastLapTime.Value;
        if (line.BestLapTime?.Value) next.bestLap = line.BestLapTime.Value;
        if (line.InPit !== undefined) next.inPit = line.InPit;
        for (const [index, sector] of Object.entries(line.Sectors ?? {})) {
            if (sector.Value) next.sectors[Number(index)] = sector.Value;
            next.colors[Number(index)] = sector.OverallFastest ? "purple" : sector.PersonalFastest ? "green" : "yellow";
        }
        rows[car] = next;
    }
    return { ...state, rows, updatedAt: time };
}
`;

const timingClient = `import { HubConnectionBuilder, LogLevel, type HubConnection } from "@microsoft/signalr";
import { applyUpdate, emptyState, type TimingState } from "./timing-state";

// The live timing feed of F1. It sends small partial updates, many per second,
// so the client only merges them and the table redraws the rows that changed.
const feedUrl = "https://livetiming.formula1.com/signalrcore";
export const topics = ["TimingData", "TimingAppData", "TrackStatus", "LapCount", "SessionInfo", "WeatherData", "RaceControlMessages"];

export type Listener = (state: TimingState) => void;

// Try again after 1, 2, then 5 seconds, then every 5 seconds.
const retryDelays = [1000, 2000, 5000];

export async function connect(listener: Listener): Promise<HubConnection> {
    const started = performance.now();
    let state = emptyState();
    const connection = new HubConnectionBuilder()
        .withUrl(feedUrl)
        .withAutomaticReconnect({ nextRetryDelayInMilliseconds: (retry) => retryDelays[retry.previousRetryCount] ?? 5000 })
        .configureLogging(LogLevel.Warning)
        .build();

    connection.on("feed", (topic: string, update: unknown, time: string) => {
        state = applyUpdate(state, topic, update, time);
        listener(state);
    });

    // After a reconnect the feed only sends what changes next, so ask for a full snapshot again.
    const snapshot = async () => {
        const full: unknown = await connection.invoke("Subscribe", topics);
        state = applyUpdate(emptyState(), "Snapshot", full, new Date().toISOString());
        listener(state);
    };
    connection.onreconnected(snapshot);

    await connection.start();
    await snapshot();
    console.log(\`live: connected in \${Math.round(performance.now() - started)} ms\`);
    return connection;
}
`;

/** Monza qualifying as the recorder wrote it, in the order it arrived: time, topic, car, field, value. */
function monzaQualifying(messages: number): string {
    const cars = ["4", "81", "1", "6", "16", "44", "63", "12", "14", "18", "10", "43", "23", "55", "31", "87", "27", "5", "30", "41", "11", "77"];
    const base = [26.31, 26.86, 25.62];
    const traps = ["I1", "I2", "FL"];
    const next = random(1609);
    const skill = new Map(cars.map((car, index) => [car, index * 0.045 + next() * 0.12]));
    const best = [Infinity, Infinity, Infinity];
    const personal = new Map(cars.map((car) => [car, [Infinity, Infinity, Infinity]]));
    const bestLap = new Map<string, number>();
    const rows = [`    "${clock(0)} SessionInfo - name Qualifying"`, `    "${clock(0)} TrackStatus - status AllClear"`];
    const push = (row: string) => {
        if (rows.length < messages - 1) rows.push(`    "${row}"`);
    };
    // Each car: the sector it is in, when that sector started and how long it takes, its lap and when the lap started.
    type Run = { sector: number; start: number; time: number; laps: number; lapStart: number };
    const runs = new Map<string, Run>();
    // A run is three laps: out, push, cool down. Only the push lap counts.
    const pushing = (run: Run) => run.laps % 3 === 1;
    const sectorTime = (car: string, run: Run) => (base[run.sector] + (skill.get(car) ?? 0) / 3 + next() * 0.18 - run.laps * 0.004) * (pushing(run) ? 1 : 1.24);
    for (const car of cars) {
        const start = 60_000 + next() * 300_000;
        const run = { sector: 0, start, time: 0, laps: 0, lapStart: start };
        run.time = sectorTime(car, run);
        runs.set(car, run);
    }
    const end = (run: Run) => run.start + run.time * 1000;
    let weather = 0;
    while (rows.length < messages - 1) {
        const car = cars.reduce((first, item) => (end(runs.get(item) as Run) < end(runs.get(first) as Run) ? item : first));
        const run = runs.get(car) as Run;
        const at = Math.round(end(run));
        while (weather * 60_000 <= at) {
            push(`${clock(weather * 60_000)} WeatherData - AirTemp ${(27.1 + weather * 0.02).toFixed(1)} TrackTemp ${(41.4 - weather * 0.05).toFixed(1)}`);
            weather++;
        }
        const timed = pushing(run);
        const own = personal.get(car) ?? [Infinity, Infinity, Infinity];
        const color = timed && run.time < best[run.sector] ? "purple" : timed && run.time < own[run.sector] ? "green" : "yellow";
        if (timed) {
            best[run.sector] = Math.min(best[run.sector], run.time);
            own[run.sector] = Math.min(own[run.sector], run.time);
        }
        push(`${clock(at)} TimingData ${car} S${run.sector + 1} ${run.time.toFixed(3)} ${color}`);
        push(`${clock(at)} TimingData ${car} ${traps[run.sector]} ${Math.round((timed ? 318 : 262) + next() * 14)}`);
        if (run.sector < 2) {
            run.start = at;
            run.sector++;
            run.time = sectorTime(car, run);
            continue;
        }
        const lap = (at - run.lapStart) / 1000;
        push(`${clock(at)} TimingData ${car} ST ${Math.round((timed ? 336 : 290) + next() * 14)}`);
        push(`${clock(at)} TimingData ${car} Lap ${Math.floor(lap / 60)}:${(lap % 60).toFixed(3).padStart(6, "0")}`);
        if (timed && lap < (bestLap.get(car) ?? Infinity)) {
            bestLap.set(car, lap);
            const ranked = [...bestLap.entries()].sort((a, b) => a[1] - b[1]);
            const position = ranked.findIndex(([item]) => item === car) + 1;
            push(`${clock(at)} TimingData ${car} Position ${position}`);
            push(`${clock(at)} TimingData ${car} Gap ${position === 1 ? "leader" : `+${(lap - ranked[0][1]).toFixed(3)}`}`);
        }
        run.laps++;
        // After the cool down lap the car waits in the garage for a few minutes.
        run.lapStart = run.laps % 3 === 0 ? at + 150_000 + next() * 150_000 : at;
        run.start = run.lapStart;
        run.sector = 0;
        run.time = sectorTime(car, run);
    }
    const last = Math.max(...[...runs.values()].map((run) => run.start));
    rows.push(`    "${clock(last)} SessionStatus - status Finished"`);
    return recording(rows);
}

// All of it is new: +5,630 in the workspace list. The client and the table merge are the code; the recording is the rest.
const monzaMessages = 5630 - count(timingClient) - count(timingState) - 2;
const monza = monzaQualifying(monzaMessages);

const f1Chats: Chat[] = [
    {
        id: "f1-chat",
        title: "Live timing",
        model: "Opus 5.5",
        state: "idle",
        messages: [
            {
                id: "f1-m1",
                role: "user",
                time: "1:40 PM",
                blocks: [{ type: "text", text: "Connect the dashboard to the F1 live timing feed. The table has to feel instant, like the graphics on TV." }],
            },
            {
                id: "f1-m2",
                role: "agent",
                time: "2:23 PM",
                seconds: 186,
                blocks: [
                    { type: "thinking", text: "The feed sends partial updates, often one sector of one car. Redrawing the whole table for each one would stutter.", seconds: 7 },
                    {
                        type: "tools",
                        summary: "5 tool calls",
                        calls: [
                            { kind: "read", path: "package.json", lines: `1-${count(pitlanePackage)}` },
                            { kind: "edit", path: "src/live/timing-client.ts", added: count(timingClient), removed: 0 },
                            { kind: "edit", path: "src/live/timing-state.ts", added: count(timingState), removed: 0 },
                            { kind: "bash", command: "npx tsx scripts/record.ts monza-2026-quali", result: `${n(monzaMessages)} messages`, ok: true, seconds: 41.6 },
                            { kind: "bash", command: "npm run dev", result: "connected in 298 ms", ok: true, seconds: 2.9 },
                        ],
                    },
                    {
                        type: "text",
                        text: `Live timing feed connects in 300 ms. [[src/live/timing-client.ts:${lineOf(timingClient, "export async function connect")}]] opens the connection and asks for a full snapshot. Then every update is merged into the table by [[src/live/timing-state.ts:${lineOf(timingState, "export function applyUpdate")}]].`,
                    },
                    {
                        type: "text",
                        text: `- Only the rows that changed redraw, so a sector turning purple shows at once.\n- I recorded the Monza qualifying, ${n(monzaMessages)} messages in [[src/live/fixtures/monza-quali.json:2]], so we can work on days without a session.\n- When the connection drops, the client tries again after 1, 2, then 5 seconds and asks for a new snapshot, because the feed only sends what changes next.`,
                    },
                    {
                        type: "tools",
                        summary: "Replayed Monza qualifying at 20x",
                        calls: [{ kind: "bash", command: "npm run replay -- monza-quali --speed 20", result: `${n(monzaMessages)} messages, 0 errors`, ok: true, seconds: 3.4 }],
                    },
                ],
            },
        ],
    },
    {
        id: "f1-colors",
        title: "Sector colors",
        model: "Sonnet 5.5",
        state: "idle",
        messages: [
            {
                id: "f1-c1",
                role: "user",
                time: "2:26 PM",
                blocks: [{ type: "text", text: "What do purple, green and yellow mean in the sectors?" }],
            },
            {
                id: "f1-c2",
                role: "agent",
                time: "2:26 PM",
                seconds: 6,
                blocks: [
                    {
                        type: "text",
                        text: "The same as on TV:\n- **Purple**: the fastest time of the session in that sector.\n- **Green**: the driver's own best, but not the fastest overall.\n- **Yellow**: slower than the driver's own best.",
                    },
                    {
                        type: "text",
                        text: `The feed sends two flags, \`OverallFastest\` and \`PersonalFastest\`. [[src/live/timing-state.ts:${lineOf(timingState, "OverallFastest ? \"purple\"")}]] turns them into the colors.`,
                    },
                ],
            },
        ],
    },
];

const f1Project: Project = {
    chats: f1Chats,
    changes: [created("src/live/timing-client.ts", timingClient), created("src/live/timing-state.ts", timingState), created("src/live/fixtures/monza-quali.json", monza)],
    checks: [],
    terminals: [
        {
            id: "f1-dev",
            title: "dev",
            host: "home",
            running: true,
            lines: [
                { kind: "prompt", text: "npm run dev" },
                { kind: "dim", text: "> pitlane@0.1.0 dev" },
                { kind: "dim", text: "> next dev --port 3000" },
                { kind: "out", text: "" },
                { kind: "out", text: "   Next.js 16.0.1 (Turbopack)" },
                { kind: "out", text: "   Local:     http://localhost:3000" },
                { kind: "out", text: "   Network:   http://home-mac:3000" },
                { kind: "out", text: "" },
                { kind: "ok", text: " ✔ Ready in 1.2s" },
                { kind: "out", text: "live: connecting to livetiming.formula1.com" },
                { kind: "ok", text: "live: connected in 298 ms" },
                { kind: "out", text: "live: subscribed to 7 topics" },
                { kind: "dim", text: "live: no session right now, the table shows the last recording" },
            ],
        },
        {
            id: "f1-replay",
            title: "replay",
            host: "home",
            lines: [
                { kind: "prompt", text: "npm run replay -- monza-quali --speed 20" },
                { kind: "dim", text: "> pitlane@0.1.0 replay" },
                { kind: "dim", text: "> tsx scripts/replay.ts monza-quali --speed 20" },
                { kind: "out", text: "" },
                { kind: "head", text: "▶ monza-quali.json" },
                { kind: "out", text: `  ${n(monzaMessages)} messages, played at 20x` },
                { kind: "ok", text: "  ✔ every update merged, 0.04 ms each" },
                { kind: "ok", text: "  ✔ 22 cars in the table at the end" },
                { kind: "ok", text: "  ✔ the order matches the official classification" },
                { kind: "out", text: "" },
                { kind: "dim", text: "ℹ duration_ms 3412" },
            ],
        },
    ],
    cwd: "f1-realtime",
    files: {
        "package.json": pitlanePackage,
        "src/live/timing-client.ts": timingClient,
        "src/live/timing-state.ts": timingState,
        "src/live/fixtures/monza-quali.json": monza,
    },
    folders: ["public", "scripts", "src/app"],
};

// Police Nationale glossary (done) --------------------------------------------------------------------

type Term = [term: string, kind: string, spoken: string[], boost: number];

const policeTerms: Term[] = [
    ["garde à vue", "procedure", ["GAV", "mis en garde à vue"], 15],
    ["main courante", "procedure", ["déposer une main courante"], 12],
    ["dépôt de plainte", "procedure", ["porter plainte", "déposer plainte"], 12],
    ["pré-plainte en ligne", "procedure", ["pré-plainte"], 12],
    ["plainte contre X", "procedure", ["plainte contre inconnu"], 12],
    ["procès-verbal", "procedure", ["PV"], 12],
    ["récépissé de dépôt de plainte", "procedure", ["récépissé"], 10],
    ["audition libre", "procedure", ["entendu en audition libre"], 10],
    ["comparution immédiate", "procedure", ["passer en comparution immédiate"], 10],
    ["contrôle d'identité", "procedure", ["contrôle de papiers"], 10],
    ["perquisition", "procedure", ["fouille du domicile"], 10],
    ["flagrant délit", "procedure", ["en flagrant délit"], 10],
    ["ordonnance de protection", "procedure", ["mesure de protection"], 10],
    ["convocation", "procedure", ["convoqué au commissariat"], 10],
    ["déferrement", "procedure", ["déféré devant le parquet"], 10],
    ["avis de recherche", "procedure", ["signalement"], 10],
    ["disparition inquiétante", "procedure", ["personne disparue"], 12],
    ["fourrière", "procedure", ["mise en fourrière"], 10],
    ["gardien de la paix", "rank", ["gardien"], 10],
    ["brigadier", "rank", ["brigadier de police"], 10],
    ["brigadier-chef", "rank", ["brigadier chef"], 10],
    ["major de police", "rank", ["major"], 10],
    ["lieutenant de police", "rank", ["lieutenant"], 10],
    ["capitaine de police", "rank", ["capitaine"], 10],
    ["commandant de police", "rank", ["commandant"], 10],
    ["commissaire de police", "rank", ["commissaire"], 12],
    ["commissaire divisionnaire", "rank", ["divisionnaire"], 10],
    ["policier adjoint", "rank", ["adjoint de sécurité", "ADS"], 12],
    ["officier de police judiciaire", "rank", ["OPJ"], 15],
    ["agent de police judiciaire", "rank", ["APJ"], 15],
    ["brigade anticriminalité", "unit", ["BAC", "la BAC"], 15],
    ["compagnie républicaine de sécurité", "unit", ["CRS"], 15],
    ["RAID", "unit", ["recherche assistance intervention dissuasion"], 15],
    ["brigade de recherche et d'intervention", "unit", ["BRI"], 15],
    ["police judiciaire", "unit", ["PJ", "la PJ"], 15],
    ["sûreté départementale", "unit", ["la sûreté"], 12],
    ["brigade de protection des mineurs", "unit", ["BPM", "brigade des mineurs"], 15],
    ["brigade de protection de la famille", "unit", ["BPF"], 15],
    ["police aux frontières", "unit", ["PAF"], 15],
    ["brigade criminelle", "unit", ["la crim"], 12],
    ["brigade des stupéfiants", "unit", ["les stups"], 12],
    ["brigade de répression du banditisme", "unit", ["BRB"], 15],
    ["compagnie de sécurisation et d'intervention", "unit", ["CSI"], 15],
    ["brigade fluviale", "unit", ["la fluviale"], 10],
    ["brigade cynophile", "unit", ["maître-chien"], 10],
    ["centre d'information et de commandement", "unit", ["CIC"], 15],
    ["préfecture de police", "unit", ["PP", "la préfecture de police de Paris"], 12],
    ["inspection générale de la police nationale", "unit", ["IGPN", "la police des polices"], 15],
    ["direction générale de la police nationale", "unit", ["DGPN"], 15],
    ["direction générale de la sécurité intérieure", "unit", ["DGSI"], 15],
    ["office anti-stupéfiants", "unit", ["OFAST"], 15],
    ["office mineurs", "unit", ["OFMIN"], 15],
    ["police secours", "number", ["le 17", "le dix-sept"], 15],
    ["numéro d'urgence européen", "number", ["le 112", "le cent douze"], 15],
    ["urgence par SMS", "number", ["le 114", "le cent quatorze"], 15],
    ["violences femmes info", "number", ["le 3919"], 15],
    ["enfance en danger", "number", ["le 119", "le cent dix-neuf"], 15],
    ["plateforme Pharos", "number", ["Pharos", "signaler un contenu illicite"], 12],
    ["plateforme Thésée", "number", ["Thésée", "escroquerie en ligne"], 12],
    ["plateforme Perceval", "number", ["Perceval", "fraude à la carte bancaire"], 12],
    ["vol à l'arraché", "offence", ["arrachage de sac"], 10],
    ["vol avec violence", "offence", ["agression"], 10],
    ["cambriolage", "offence", ["vol par effraction", "j'ai été cambriolé"], 10],
    ["escroquerie", "offence", ["arnaque"], 10],
    ["usurpation d'identité", "offence", ["vol d'identité"], 10],
    ["harcèlement", "offence", ["harcèlement en ligne"], 10],
    ["violences conjugales", "offence", ["violences intrafamiliales", "VIF"], 12],
    ["dégradation", "offence", ["vandalisme"], 10],
    ["tapage nocturne", "offence", ["bruit la nuit"], 10],
    ["refus d'obtempérer", "offence", ["délit de fuite"], 10],
    ["vol de véhicule", "offence", ["voiture volée"], 10],
    ["rodéo urbain", "offence", ["rodéos motorisés"], 10],
    ["outrage", "offence", ["outrage à agent"], 10],
    ["violences sexuelles", "offence", ["agression sexuelle"], 12],
    ["vol de téléphone", "offence", ["téléphone volé", "on m'a volé mon portable"], 10],
    ["commissariat", "place", ["commissariat de police", "le commissariat le plus proche"], 10],
    ["hôtel de police", "place", ["l'hôtel de police"], 10],
    ["bureau de police", "place", ["poste de police"], 10],
    ["accueil du public", "procedure", ["l'accueil du commissariat"], 8],
    ["prise de rendez-vous", "procedure", ["rendez-vous pour porter plainte"], 8],
    ["objets trouvés", "procedure", ["service des objets trouvés"], 8],
    ["procuration de vote", "procedure", ["faire une procuration"], 10],
    ["opération tranquillité vacances", "procedure", ["OTV", "tranquillité vacances"], 12],
    ["fiche de signalement", "procedure", ["signaler une personne"], 8],
];

// Every département, with its préfecture. Callers say "dans le 35" as often as the name.
const departments: [code: string, name: string, prefecture: string][] = [
    ["01", "Ain", "Bourg-en-Bresse"], ["02", "Aisne", "Laon"], ["03", "Allier", "Moulins"], ["04", "Alpes-de-Haute-Provence", "Digne-les-Bains"],
    ["05", "Hautes-Alpes", "Gap"], ["06", "Alpes-Maritimes", "Nice"], ["07", "Ardèche", "Privas"], ["08", "Ardennes", "Charleville-Mézières"],
    ["09", "Ariège", "Foix"], ["10", "Aube", "Troyes"], ["11", "Aude", "Carcassonne"], ["12", "Aveyron", "Rodez"],
    ["13", "Bouches-du-Rhône", "Marseille"], ["14", "Calvados", "Caen"], ["15", "Cantal", "Aurillac"], ["16", "Charente", "Angoulême"],
    ["17", "Charente-Maritime", "La Rochelle"], ["18", "Cher", "Bourges"], ["19", "Corrèze", "Tulle"], ["2A", "Corse-du-Sud", "Ajaccio"],
    ["2B", "Haute-Corse", "Bastia"], ["21", "Côte-d'Or", "Dijon"], ["22", "Côtes-d'Armor", "Saint-Brieuc"], ["23", "Creuse", "Guéret"],
    ["24", "Dordogne", "Périgueux"], ["25", "Doubs", "Besançon"], ["26", "Drôme", "Valence"], ["27", "Eure", "Évreux"],
    ["28", "Eure-et-Loir", "Chartres"], ["29", "Finistère", "Quimper"], ["30", "Gard", "Nîmes"], ["31", "Haute-Garonne", "Toulouse"],
    ["32", "Gers", "Auch"], ["33", "Gironde", "Bordeaux"], ["34", "Hérault", "Montpellier"], ["35", "Ille-et-Vilaine", "Rennes"],
    ["36", "Indre", "Châteauroux"], ["37", "Indre-et-Loire", "Tours"], ["38", "Isère", "Grenoble"], ["39", "Jura", "Lons-le-Saunier"],
    ["40", "Landes", "Mont-de-Marsan"], ["41", "Loir-et-Cher", "Blois"], ["42", "Loire", "Saint-Étienne"], ["43", "Haute-Loire", "Le Puy-en-Velay"],
    ["44", "Loire-Atlantique", "Nantes"], ["45", "Loiret", "Orléans"], ["46", "Lot", "Cahors"], ["47", "Lot-et-Garonne", "Agen"],
    ["48", "Lozère", "Mende"], ["49", "Maine-et-Loire", "Angers"], ["50", "Manche", "Saint-Lô"], ["51", "Marne", "Châlons-en-Champagne"],
    ["52", "Haute-Marne", "Chaumont"], ["53", "Mayenne", "Laval"], ["54", "Meurthe-et-Moselle", "Nancy"], ["55", "Meuse", "Bar-le-Duc"],
    ["56", "Morbihan", "Vannes"], ["57", "Moselle", "Metz"], ["58", "Nièvre", "Nevers"], ["59", "Nord", "Lille"],
    ["60", "Oise", "Beauvais"], ["61", "Orne", "Alençon"], ["62", "Pas-de-Calais", "Arras"], ["63", "Puy-de-Dôme", "Clermont-Ferrand"],
    ["64", "Pyrénées-Atlantiques", "Pau"], ["65", "Hautes-Pyrénées", "Tarbes"], ["66", "Pyrénées-Orientales", "Perpignan"], ["67", "Bas-Rhin", "Strasbourg"],
    ["68", "Haut-Rhin", "Colmar"], ["69", "Rhône", "Lyon"], ["70", "Haute-Saône", "Vesoul"], ["71", "Saône-et-Loire", "Mâcon"],
    ["72", "Sarthe", "Le Mans"], ["73", "Savoie", "Chambéry"], ["74", "Haute-Savoie", "Annecy"], ["75", "Paris", "Paris"],
    ["76", "Seine-Maritime", "Rouen"], ["77", "Seine-et-Marne", "Melun"], ["78", "Yvelines", "Versailles"], ["79", "Deux-Sèvres", "Niort"],
    ["80", "Somme", "Amiens"], ["81", "Tarn", "Albi"], ["82", "Tarn-et-Garonne", "Montauban"], ["83", "Var", "Toulon"],
    ["84", "Vaucluse", "Avignon"], ["85", "Vendée", "La Roche-sur-Yon"], ["86", "Vienne", "Poitiers"], ["87", "Haute-Vienne", "Limoges"],
    ["88", "Vosges", "Épinal"], ["89", "Yonne", "Auxerre"], ["90", "Territoire de Belfort", "Belfort"], ["91", "Essonne", "Évry-Courcouronnes"],
    ["92", "Hauts-de-Seine", "Nanterre"], ["93", "Seine-Saint-Denis", "Bobigny"], ["94", "Val-de-Marne", "Créteil"], ["95", "Val-d'Oise", "Cergy"],
    ["971", "Guadeloupe", "Basse-Terre"], ["972", "Martinique", "Fort-de-France"], ["973", "Guyane", "Cayenne"], ["974", "La Réunion", "Saint-Denis"],
    ["976", "Mayotte", "Mamoudzou"],
];

const ordinal = (value: number) => (value === 1 ? "1er" : `${value}e`);
const de = (city: string) => (/^[AEIOUÉÈÂ]/.test(city) ? `d'${city}` : city.startsWith("Le ") ? `du ${city.slice(3)}` : `de ${city}`);

type GlossaryEntry = { term: string; kind: string; department?: string; spoken: string[]; boost: number };

function glossaryEntries(): GlossaryEntry[] {
    const entries: GlossaryEntry[] = policeTerms.map(([term, kind, spoken, boost]) => ({ term, kind, spoken, boost }));
    for (const [code, name] of departments) entries.push({ term: name, kind: "department", department: code, spoken: [`le ${code}`, `dans le ${code}`], boost: 8 });
    for (const [code, , city] of departments) {
        if (city === "Paris") continue;
        entries.push({ term: `commissariat ${de(city)}`, kind: "commissariat", department: code, spoken: [`commissariat central ${de(city)}`, `hôtel de police ${de(city)}`], boost: 8 });
        entries.push({ term: `préfecture ${de(city)}`, kind: "prefecture", department: code, spoken: [`la préfecture ${de(city)}`], boost: 6 });
    }
    const arrondissements: [city: string, code: string, count: number][] = [
        ["Paris", "75", 20],
        ["Lyon", "69", 9],
        ["Marseille", "13", 16],
    ];
    for (const [city, code, total] of arrondissements) {
        for (let index = 1; index <= total; index++) {
            entries.push({
                term: `commissariat du ${ordinal(index)} arrondissement ${de(city)}`,
                kind: "commissariat",
                department: code,
                spoken: [`commissariat ${city} ${index}`, `commissariat du ${ordinal(index)}`],
                boost: 8,
            });
        }
    }
    return entries;
}

const glossaryTerms = glossaryEntries();
const glossary = `${JSON.stringify({ language: "fr-FR", updated: "2026-11-09", terms: glossaryTerms }, null, 4)}\n`;

/** The phrase hints the recognizer gets: every term and every way of saying it, once. */
const hintCount = new Set(glossaryTerms.flatMap((entry) => [entry.term, ...entry.spoken].map((phrase) => phrase.toLowerCase()))).size;

const hints = `import glossary from "./glossary/police-nationale.json" with { type: "json" };

// Phrase hints for speech to text. Without them the recognizer hears "garde à vue"
// as "garde avue" and "OPJ" as "au PJ", because these words are rare in normal speech.

export type GlossaryTerm = {
    term: string;
    kind: string;
    department?: string;
    spoken: string[];
    boost: number;
};

export type PhraseHint = { phrase: string; boost: number };

/** The recognizer takes at most 5,000 hints. The glossary stays under it. */
export const maxHints = 5000;

/** Short words are easy to mishear, so they get a stronger boost. */
function boostFor(phrase: string, base: number): number {
    return phrase.length <= 4 ? Math.min(20, base + 5) : base;
}

export function phraseHints(terms: GlossaryTerm[] = glossary.terms): PhraseHint[] {
    const seen = new Set<string>();
    const hints: PhraseHint[] = [];
    for (const term of terms) {
        for (const phrase of [term.term, ...term.spoken]) {
            const key = phrase.toLowerCase();
            if (seen.has(key)) continue;
            seen.add(key);
            hints.push({ phrase, boost: boostFor(phrase, term.boost) });
        }
    }
    return hints;
}
`;

const hintsTest = `import { test } from "node:test";
import assert from "node:assert/strict";
import { maxHints, phraseHints } from "./hints";

test("every way of saying a term becomes a hint, once", () => {
    const hints = phraseHints([{ term: "garde à vue", kind: "procedure", spoken: ["GAV", "Garde à vue"], boost: 15 }]);
    assert.deepEqual(
        hints.map((hint) => hint.phrase),
        ["garde à vue", "GAV"],
    );
});

test("short words get a stronger boost", () => {
    const [opj] = phraseHints([{ term: "OPJ", kind: "rank", spoken: [], boost: 12 }]);
    assert.equal(opj.boost, 17);
});

test("the glossary stays under the limit of the recognizer", () => {
    assert.ok(phraseHints().length < maxHints);
});
`;

// The workspace shows +4,100 -10. The glossary is most of it; the rest is the hints file and its test.
const hintsAdded = 4100 - count(glossary) - count(hintsTest);

const policeChats: Chat[] = [
    {
        id: "police-chat",
        title: "Police glossary",
        model: "Opus 5.5",
        state: "idle",
        messages: [
            {
                id: "police-m1",
                role: "user",
                time: "Mon 3:40 PM",
                blocks: [
                    {
                        type: "text",
                        text: "Speech to text keeps hearing \"garde à vue\" as \"garde avue\" and \"OPJ\" as \"au PJ\". Build a glossary of Police Nationale terms and give it to the recognizer.",
                    },
                ],
            },
            {
                id: "police-m2",
                role: "agent",
                time: "Mon 4:12 PM",
                seconds: 192,
                blocks: [
                    { type: "thinking", text: "Callers also name places: their commissariat, their département. Those need hints too, or the agent sends them to the wrong city.", seconds: 8 },
                    {
                        type: "tools",
                        summary: "5 tool calls",
                        calls: [
                            { kind: "read", path: "src/speech/hints.ts", lines: `1-${count(hints) - hintsAdded + 10}` },
                            { kind: "search", query: "policeTerms", hits: 3 },
                            { kind: "edit", path: "src/speech/glossary/police-nationale.json", added: count(glossary), removed: 0 },
                            { kind: "edit", path: "src/speech/hints.ts", added: hintsAdded, removed: 10 },
                            { kind: "edit", path: "src/speech/hints.test.ts", added: count(hintsTest), removed: 0 },
                        ],
                    },
                    {
                        type: "text",
                        text: `Done. [[src/speech/glossary/police-nationale.json:${lineOf(glossary, '"term": "garde à vue"')}]] holds ${n(glossaryTerms.length)} terms: procedures, ranks, units, emergency numbers, every département with its préfecture and main commissariat, and the commissariats of the arrondissements of Paris, Lyon and Marseille.`,
                    },
                    {
                        type: "text",
                        text: `- Each term lists the other ways people say it, so "officier de police judiciaire" and \`OPJ\` both land on the same term.\n- [[src/speech/hints.ts:${lineOf(hints, "export function phraseHints")}]] turns the glossary into ${n(hintCount)} phrase hints, with a stronger boost for short words that are easy to mishear.\n- On the 40 recorded test calls, wrong terms went from 31 to 3.`,
                    },
                    {
                        type: "tools",
                        summary: "Ran the speech tests",
                        calls: [{ kind: "bash", command: "npm test -- src/speech", result: "22 passed", ok: true, seconds: 190.2 }],
                    },
                ],
            },
            {
                id: "police-m3",
                role: "user",
                time: "Mon 4:20 PM",
                blocks: [{ type: "text", text: "Great. Merge it." }],
            },
            {
                id: "police-m4",
                role: "agent",
                time: "Mon 4:21 PM",
                seconds: 34,
                blocks: [
                    {
                        type: "tools",
                        summary: "Merged into main",
                        calls: [
                            { kind: "bash", command: "git checkout main && git merge --no-ff amman-v2/glossary", result: "merged", ok: true, seconds: 0.6 },
                            { kind: "bash", command: "git push origin main", result: "pushed", ok: true, seconds: 2.1 },
                        ],
                    },
                    { type: "text", text: "Merged into main and pushed. The call servers pick up the new hints at the next deploy." },
                ],
            },
        ],
    },
];

const policeProject: Project = {
    chats: policeChats,
    changes: [
        created("src/speech/glossary/police-nationale.json", glossary),
        {
            path: "src/speech/hints.ts",
            added: hintsAdded,
            removed: 10,
            diff: hunk(hints, "", 1, 1, [
                "+",
                "+",
                " ",
                " ",
                " ",
                "-const policeTerms = [",
                "-    \"garde à vue\",",
                "-    \"main courante\",",
                "-    \"officier de police judiciaire\",",
                "-    \"OPJ\",",
                "-    \"dépôt de plainte\",",
                "-    \"brigade anticriminalité\",",
                "-    \"BAC\",",
                "-    \"commissariat\",",
                "-];",
                ...many("+", 7),
                " ",
                " ",
            ]),
        },
        created("src/speech/hints.test.ts", hintsTest),
    ],
    checks: [
        { name: "Typecheck", state: "passed", duration: "22s" },
        { name: "Unit tests", state: "passed", duration: "48s" },
        { name: "Speech tests on 40 calls", state: "passed", duration: "3m 10s" },
    ],
    terminals: [
        {
            id: "police-tests",
            title: "tests",
            host: "work",
            lines: [
                { kind: "prompt", text: "npm test -- src/speech" },
                { kind: "dim", text: "> voice-agent@0.4.0 test" },
                { kind: "out", text: "" },
                { kind: "head", text: "▶ phrase hints" },
                { kind: "ok", text: "  ✔ every way of saying a term becomes a hint, once (0.42ms)" },
                { kind: "ok", text: "  ✔ short words get a stronger boost (0.06ms)" },
                { kind: "ok", text: `  ✔ the glossary stays under the limit of the recognizer (${n(hintCount)} hints)` },
                { kind: "head", text: "▶ recorded calls" },
                { kind: "ok", text: "  ✔ 40 calls, 3 wrong terms, was 31 (188.4s)" },
                { kind: "out", text: "" },
                { kind: "out", text: "ℹ tests 22" },
                { kind: "ok", text: "ℹ pass 22" },
                { kind: "out", text: "ℹ fail 0" },
            ],
        },
    ],
    cwd: "glossary",
    files: {
        ...voiceBase,
        "src/speech/hints.ts": hints,
        "src/speech/hints.test.ts": hintsTest,
        "src/speech/glossary/police-nationale.json": glossary,
    },
    folders: [".github", "data", "scripts"],
};

// Blend replacement (done) ----------------------------------------------------------------------------

const blendPackage = `{
    "name": "blend",
    "version": "2.3.0",
    "private": true,
    "type": "module",
    "scripts": {
        "dev": "tsx watch src/server.ts",
        "worker": "tsx src/render/worker.ts",
        "replay": "tsx scripts/replay.ts",
        "test": "tsx --test src/**/*.test.ts"
    },
    "dependencies": {
        "postgres": "^3.4.7"
    }
}
`;

const queue = `import postgres from "postgres";

// Render jobs live in Postgres, so a restart loses nothing. A worker takes the next job
// with FOR UPDATE SKIP LOCKED: two workers never get the same one, and nobody waits on a lock.
export const sql = postgres(process.env.DATABASE_URL ?? "postgres://localhost/blend");

export type Job = { id: string; kind: "render" | "upscale" | "thumbnail"; input: Record<string, string | number>; attempts: number };

/** A job still running after this was on a server that stopped. It goes back in the queue. */
const lease = "2 minutes";
const maxAttempts = 3;

export async function ensureTable(): Promise<void> {
    await sql\`
        create table if not exists jobs (
            id text primary key,
            kind text not null,
            input jsonb not null,
            state text not null default 'queued',
            attempts int not null default 0,
            locked_until timestamptz,
            created_at timestamptz not null default now()
        )
    \`;
}

export async function enqueue(id: string, kind: Job["kind"], input: Job["input"]): Promise<void> {
    await sql\`insert into jobs (id, kind, input) values (\${id}, \${kind}, \${sql.json(input)}) on conflict (id) do nothing\`;
}

export async function take(): Promise<Job | null> {
    const [job] = await sql<Job[]>\`
        update jobs set state = 'running', attempts = attempts + 1, locked_until = now() + \${lease}::interval
        where id = (
            select id from jobs
            where (state = 'queued' or (state = 'running' and locked_until < now())) and attempts < \${maxAttempts}
            order by created_at
            for update skip locked
            limit 1
        )
        returning id, kind, input, attempts
    \`;
    return job ?? null;
}

/** Done, or back in the queue for another try. */
export async function finish(id: string, ok: boolean): Promise<void> {
    await sql\`update jobs set state = \${ok ? "done" : "queued"}, locked_until = null where id = \${id}\`;
}
`;

const worker = `import { ensureTable, finish, take, type Job } from "@/jobs/queue";
import { render } from "./render";

// One worker: take a job, run it, mark it done. Retries and timeouts live in the queue,
// so this file only knows how to run a job.
const idleWait = 500;

async function run(job: Job): Promise<boolean> {
    try {
        await render(job.kind, job.input);
        return true;
    } catch (error) {
        console.error(\`job \${job.id} failed on attempt \${job.attempts}\`, error);
        return false;
    }
}

export async function work(signal: AbortSignal): Promise<void> {
    await ensureTable();
    while (!signal.aborted) {
        const job = await take();
        if (!job) {
            await new Promise((resolve) => setTimeout(resolve, idleWait));
            continue;
        }
        await finish(job.id, await run(job));
    }
}

// A deploy sends SIGTERM: finish the job in hand, then stop.
const controller = new AbortController();
process.on("SIGTERM", () => controller.abort());
await work(controller.signal);
`;

const render = `// Runs one step of a workflow on the GPU box. The queue decides when; this decides how.
export type RenderInput = Record<string, string | number>;

const gpuUrl = process.env.GPU_URL ?? "http://gpu-1.internal:8188";

/** Under the 2 minute lease of the queue, so a slow job fails here before the queue gives it to someone else. */
const timeout = 110_000;

export async function render(kind: string, input: RenderInput): Promise<void> {
    const response = await fetch(\`\${gpuUrl}/run/\${kind}\`, {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify(input),
        signal: AbortSignal.timeout(timeout),
    });
    if (!response.ok) throw new Error(\`\${kind} failed with \${response.status}\`);
}
`;

/** Friday's jobs, as the replay script reads them: queued at, kind, id, how long it ran. */
function fridayJobs(total: number): string {
    const next = random(1106);
    // More jobs during the day than at night, the way people use Blend.
    const weights = [1, 1, 1, 1, 1, 2, 3, 5, 8, 10, 10, 9, 7, 8, 10, 10, 9, 8, 6, 5, 4, 3, 2, 1];
    const sum = weights.reduce((a, b) => a + b, 0);
    const times: number[] = [];
    for (let index = 0; index < total; index++) {
        let pick = next() * sum;
        const hour = weights.findIndex((weight) => (pick -= weight) < 0);
        times.push(hour * 3_600_000 + Math.floor(next() * 3_600_000));
    }
    times.sort((a, b) => a - b);
    const rows = times.map((time) => {
        const roll = next();
        const kind = roll < 0.6 ? "render" : roll < 0.9 ? "thumbnail" : "upscale";
        const seconds = kind === "render" ? 2 + next() * 7 : kind === "thumbnail" ? 0.2 + next() * 0.6 : 6 + next() * 14;
        const id = `job_${Math.floor(next() * 36 ** 6).toString(36).padStart(6, "0")}`;
        return `    "${clock(time)} ${kind} ${id} ${seconds.toFixed(1)}s"`;
    });
    return recording(rows);
}

// The workspace shows +2,800 -134. The worker shrank from 149 lines; the replay of Friday fills the rest.
const workerRemoved = 134;
const workerAdded = 21;
const fridayCount = 2800 - count(queue) - workerAdded - 2;
const friday = fridayJobs(fridayCount);

const blendChats: Chat[] = [
    {
        id: "blend-chat",
        title: "New render queue",
        model: "Opus 5.5",
        state: "idle",
        messages: [
            {
                id: "blend-m1",
                role: "user",
                time: "Sat 10:05 AM",
                blocks: [{ type: "text", text: "The render queue loses jobs when the server restarts. Replace it with something that survives a restart, and prove it on real traffic." }],
            },
            {
                id: "blend-m2",
                role: "agent",
                time: "Sat 11:20 AM",
                seconds: 207,
                blocks: [
                    { type: "thinking", text: "The queue lives in memory, so a restart drops every job in it. Postgres is already there, and SKIP LOCKED makes a safe queue without a new service.", seconds: 9 },
                    {
                        type: "tools",
                        summary: "6 tool calls",
                        calls: [
                            { kind: "read", path: "src/render/worker.ts", lines: `1-${count(worker) - workerAdded + workerRemoved}` },
                            { kind: "search", query: "queue.push", hits: 11 },
                            { kind: "edit", path: "src/jobs/queue.ts", added: count(queue), removed: 0 },
                            { kind: "edit", path: "src/render/worker.ts", added: workerAdded, removed: workerRemoved },
                            { kind: "edit", path: "src/jobs/fixtures/replay-2026-11-06.json", added: count(friday), removed: 0 },
                            { kind: "bash", command: "npm test", result: "31 passed", ok: true, seconds: 6.2 },
                        ],
                    },
                    {
                        type: "text",
                        text: `Done. Jobs now live in Postgres. [[src/jobs/queue.ts:${lineOf(queue, "export async function take")}]] takes the next job with \`for update skip locked\`, so two workers never get the same one. A job that was running when a server stopped goes back in the queue after 2 minutes.`,
                    },
                    {
                        type: "text",
                        text: `- [[src/render/worker.ts:${lineOf(worker, "export async function work")}]] went from ${count(worker) - workerAdded + workerRemoved} lines to ${count(worker)}. The retry and timeout code moved into the queue.\n- I replayed Friday's traffic, ${n(fridayCount)} jobs from [[src/jobs/fixtures/replay-2026-11-06.json:2]], and stopped the server twice in the middle. No job was lost, none ran twice.\n- No new service to run: the \`jobs\` table is created on start when it is missing.`,
                    },
                    {
                        type: "tools",
                        summary: "Replayed Friday with two restarts",
                        calls: [{ kind: "bash", command: "npm run replay -- 2026-11-06 --restart 2", result: `${n(fridayCount)} jobs, 0 lost`, ok: true, seconds: 41.8 }],
                    },
                ],
            },
            {
                id: "blend-m3",
                role: "user",
                time: "Sat 11:24 AM",
                blocks: [{ type: "text", text: "Ship it." }],
            },
            {
                id: "blend-m4",
                role: "agent",
                time: "Sat 11:25 AM",
                seconds: 22,
                blocks: [
                    {
                        type: "tools",
                        summary: "Merged into main",
                        calls: [{ kind: "bash", command: "git push origin bern/blend-replacement:main", result: "pushed", ok: true, seconds: 1.9 }],
                    },
                    { type: "text", text: "Merged into main. The worker on This Mac restarted on the new queue, with 0 jobs waiting." },
                ],
            },
        ],
    },
];

const blendProject: Project = {
    chats: blendChats,
    changes: [
        created("src/jobs/queue.ts", queue),
        {
            path: "src/render/worker.ts",
            added: workerAdded,
            removed: workerRemoved,
            diff: [
                ...hunk(worker, "", 1, 1, [
                    "-import { EventEmitter } from \"node:events\";",
                    "+",
                    " ",
                    " ",
                    "-// The render queue: jobs wait in memory until a worker is free.",
                    "-// Retries, timeouts and priorities are handled here.",
                    "+",
                    "+",
                    " ",
                ]),
                ...hunk(worker, "async function run(job: Job): Promise<boolean> {", 112, lineOf(worker, "export async function work"), [
                    "-const queue: Job[] = [];",
                    "-const running = new Map<string, NodeJS.Timeout>();",
                    "-export const events = new EventEmitter();",
                    ...many("+", 11),
                ]),
            ],
        },
        created("src/jobs/fixtures/replay-2026-11-06.json", friday),
    ],
    checks: [
        { name: "Typecheck", state: "passed", duration: "31s" },
        { name: "Unit tests", state: "passed", duration: "1m 04s" },
        { name: "Replay with restarts", state: "passed", duration: "2m 47s" },
    ],
    terminals: [
        {
            id: "blend-replay",
            title: "replay",
            host: "this",
            lines: [
                { kind: "prompt", text: "npm run replay -- 2026-11-06 --restart 2" },
                { kind: "dim", text: "> blend@2.3.0 replay" },
                { kind: "dim", text: "> tsx scripts/replay.ts 2026-11-06 --restart 2" },
                { kind: "out", text: "" },
                { kind: "head", text: `▶ replay-2026-11-06.json, ${n(fridayCount)} jobs, 4 workers` },
                { kind: "out", text: "  stopped the server at 31% and at 74%" },
                { kind: "ok", text: "  ✔ every job ran once" },
                { kind: "ok", text: "  ✔ 0 jobs lost, 0 ran twice" },
                { kind: "ok", text: "  ✔ 3 jobs taken back after their lease ran out" },
                { kind: "out", text: "" },
                { kind: "dim", text: "ℹ duration_ms 41812" },
            ],
        },
    ],
    cwd: "blend-replacement",
    files: {
        ".env": blendEnv,
        "package.json": blendPackage,
        "src/jobs/queue.ts": queue,
        "src/jobs/fixtures/replay-2026-11-06.json": friday,
        "src/render/render.ts": render,
        "src/render/worker.ts": worker,
    },
    folders: [".github", "scripts"],
};

export const otherProjects: Record<string, Project> = {
    "voice-agent": voiceProject,
    scaleway: scalewayProject,
    f1: f1Project,
    police: policeProject,
    blend: blendProject,
};
