// Security: known holes in the packages of every project (TODO.md section 54). The engine on Home Mac reads each lock
// file and asks OSV.dev, every hour and when a lock file changes; only names and versions leave the Mac.
//
// Every advisory here is real: its id, title, severity, date and fixed version come from OSV.dev, "exploited in the
// wild" from CISA's KEV catalog (20 Nov 2026), and the EPSS chance from FIRST (22 Nov 2026). Bastion's packages are
// real too: this repository's lock files, asked of OSV.dev on 23 Nov 2026. The other projects' versions, files and
// lines are made up, and so is what the agent found in their code.

import { ago } from "../data";

export type Severity = "critical" | "high" | "moderate" | "low";
export type Reach = "reached" | "not-reached" | "unknown";
/** Where the package runs: on a server that faces the internet, only while building, or in the phone app. */
export type Runs = "server" | "build" | "client";

export type Advisory = {
    /** The GitHub advisory id, the one OSV.dev lists under. */
    id: string;
    cve?: string;
    severity: Severity;
    title: string;
    /** Day it was published, YYYY-MM-DD. */
    published: string;
    /** First version of this package's line that fixes it. */
    fixed: string;
    /** FIRST's EPSS: the chance of an exploit in the next 30 days, and its rank among every CVE. Only with a CVE. */
    epss?: { chance: number; percentile: number };
    /** On CISA's list of holes exploited in the wild. */
    kev?: { cve: string; added: string; ransomware: boolean; name?: string };
};

export type Place = { file: string; line: number; code: string; /** Only in a workspace, not on main. */ workspace?: string };

export type Alert = {
    id: string;
    /** The repo id of the project, as in the Sidebar. */
    project: string;
    lockFiles: string[];
    pkg: string;
    from: string;
    to: string;
    bump: "patch" | "minor" | "major";
    /** A package the project does not list itself: who brings it. */
    via?: string;
    runs: Runs;
    /** Worst first. */
    advisories: Advisory[];
    /** The advisories not listed, by severity. */
    more?: Partial<Record<Severity, number>>;
    found: number;
    /** When its urgency went up, and why. */
    raised?: { at: number; why: string };
    /** When it was pushed to the iPhone and the Mac. */
    notified?: number;
    reach: { state: Reach; text: string; places: Place[] };
    /** What an attacker gets, in one sentence. */
    gets: string;
    fix: {
        /** The guess of lines in the project's own code; a lock file does not count. */
        lines: [number, number];
        files: number;
        text: string;
        touches: string;
        tests: string;
        workaround?: { text: string; code: string };
        /** The change, when it is not only the lock file. */
        change?: { file: string; before?: string[]; after: string[] };
        /** Other alerts this update closes. */
        closes?: string[];
    };
    status: "open" | "review" | "fixed" | "ignored";
    pr?: { number: number; title: string; gate: "running" | "passed"; opened: number; merged?: number; lines?: number };
    ignored?: { reason: string; until: string; at: number };
    /** Checked on this repository for real. */
    real?: boolean;
};

export type WatchedProject = { id: string; name: string; lockFiles: { file: string; packages: number; /** A line that stands for several files. */ files?: number }[]; real?: boolean };

/** The first check ran on Friday 13 November at 9:00; one runs every hour since. */
export const watchStarted = ago(3462);
export const lastCheck = ago(30);
export const nextCheck = ago(-30);

const friday = watchStarted;

export const watched: WatchedProject[] = [
    {
        id: "bastion",
        name: "Bastion",
        real: true,
        lockFiles: [
            { file: "engine/Cargo.lock", packages: 200 },
            { file: "testing-ui/package-lock.json", packages: 159 },
            { file: "design/explorer/package-lock.json", packages: 111 },
            { file: "research/connection-finder/rust-check/Cargo.lock", packages: 5 },
            { file: "apple/*/Package.resolved, tests/chatlist/Package.resolved", packages: 17, files: 5 },
        ],
    },
    { id: "fitfight", name: "FitFight", lockFiles: [{ file: "web/pnpm-lock.yaml", packages: 1214 }] },
    { id: "voice-agent", name: "Voice agent", lockFiles: [{ file: "package-lock.json", packages: 642 }] },
    { id: "blend", name: "Blend", lockFiles: [{ file: "bun.lock", packages: 731 }] },
    { id: "pitlane", name: "Pitlane", lockFiles: [{ file: "package-lock.json", packages: 488 }] },
];

// The advisories, as OSV.dev gives them --------------------------------------------------------------------------------

const react2shell: Advisory = {
    id: "GHSA-9qr9-h5gf-34mp",
    severity: "critical",
    title: "Next.js is vulnerable to RCE in React flight protocol",
    published: "2025-12-03",
    fixed: "15.5.7",
    // OSV gives this advisory no CVE; CISA lists it under React's CVE, and its EPSS is that CVE's.
    epss: { chance: 0.9973, percentile: 0.9995 },
    kev: { cve: "CVE-2025-55182", added: "2025-12-05", ransomware: true, name: "React2Shell" },
};
const imageSvg = (fixed: string): Advisory => ({
    id: "GHSA-2464-fhr4-w9xw",
    severity: "critical",
    title: "Next.js: Unauthenticated Remote Code Execution in Image Optimization API when SVG files are used",
    published: "2026-10-22",
    fixed,
});
const actionsDos = (fixed: string): Advisory => ({
    id: "GHSA-p3m5-59mp-jv5r",
    cve: "CVE-2026-94482",
    severity: "high",
    title: "Next.js: Denial of Service in App Router using Server Actions",
    published: "2026-10-22",
    fixed,
    epss: { chance: 0.0039, percentile: 0.33 },
});
const wsAdvisories: Advisory[] = [
    { id: "GHSA-96hv-2xvq-fx4p", cve: "CVE-2026-48779", severity: "high", title: "ws: Memory exhaustion DoS from tiny fragments and data chunks", published: "2026-06-15", fixed: "8.21.0", epss: { chance: 0.0143, percentile: 0.74 } },
    { id: "GHSA-58qx-3vcg-4xpx", cve: "CVE-2026-45736", severity: "moderate", title: "ws: Uninitialized memory disclosure", published: "2026-05-18", fixed: "8.20.1", epss: { chance: 0.0074, percentile: 0.56 } },
];

// The alerts -------------------------------------------------------------------------------------------------------------

export const startAlerts: Alert[] = [
    {
        id: "pitlane-next",
        project: "pitlane",
        lockFiles: ["package-lock.json"],
        pkg: "next",
        from: "15.5.4",
        to: "15.5.28",
        bump: "patch",
        runs: "server",
        advisories: [
            react2shell,
            imageSvg("15.5.28"),
            { id: "GHSA-2xp9-vwfh-vxw4", severity: "critical", title: "Next.js: Unauthenticated Remote Code Execution in Image Optimization API when AVIF files are used", published: "2026-09-08", fixed: "15.5.24" },
            { id: "GHSA-c4j6-fc7j-m34r", cve: "CVE-2026-44578", severity: "high", title: "Next.js vulnerable to server-side request forgery in applications using WebSocket upgrades", published: "2026-05-11", fixed: "15.5.16", epss: { chance: 0.3554, percentile: 0.985 } },
            { id: "GHSA-267c-6grr-h53f", cve: "CVE-2026-44575", severity: "high", title: "Next.js has a Middleware / Proxy bypass in App Router applications via segment-prefetch routes", published: "2026-05-11", fixed: "15.5.16", epss: { chance: 0.0159, percentile: 0.76 } },
        ],
        more: { critical: 1, high: 12, moderate: 15, low: 2 },
        found: ago(44),
        notified: ago(44),
        raised: { at: ago(44), why: "Pitlane was added to Bastion at 5:55 PM. Its first check found it." },
        reach: {
            state: "reached",
            text: "Pitlane uses the App Router and has server functions: their endpoint decodes the React flight payloads that this hole uses, before any login.",
            places: [
                { file: "app/live/actions.ts", line: 1, code: '"use server";' },
                { file: "app/live/actions.ts", line: 14, code: "export async function savePrediction(form: FormData) {" },
            ],
        },
        gets: "Any code, run on the web server with its environment: the database address and the timing feed key.",
        fix: {
            lines: [0, 0],
            files: 0,
            text: "A patch update in the same 15.5 line. It closes all 35 advisories.",
            touches: "Every page: it is the framework.",
            tests: "9 tests; 4 of them render pages.",
        },
        status: "open",
    },
    {
        id: "fitfight-next",
        project: "fitfight",
        lockFiles: ["web/pnpm-lock.yaml"],
        pkg: "next",
        from: "16.4.0",
        to: "16.4.1",
        bump: "patch",
        runs: "server",
        advisories: [
            {
                id: "GHSA-673q-mjm6-r5xr",
                severity: "critical",
                title: "Next.js: Unauthenticated Remote Code Execution in `use cache` functions returning typed arrays",
                published: "2026-10-22",
                fixed: "16.4.1",
            },
            imageSvg("16.4.1"),
            actionsDos("16.4.1"),
        ],
        found: friday,
        raised: { at: ago(142), why: "Raised at 4:20 PM: the workspace Admin charts added a `use cache` function that returns two typed arrays, the shape this hole needs." },
        notified: ago(142),
        reach: {
            state: "reached",
            text: "Reached in the workspace Admin charts, not yet on main. The image hole is reached on main: next/image resizes group pictures, on Linux with glibc.",
            places: [
                { file: "web/lib/admin/daily-stats.ts", line: 9, code: '"use cache"; return { days: new Int32Array(days), totals: new Float64Array(totals) };', workspace: "admin-charts" },
                { file: "web/app/groups/[id]/page.tsx", line: 41, code: '<Image src={group.imageUrl} width={96} height={96} alt="" />' },
                { file: "web/Dockerfile", line: 1, code: "FROM node:22-bookworm-slim" },
            ],
        },
        gets: "Any code, run on the FitFight server, without a login.",
        fix: {
            lines: [0, 0],
            files: 0,
            text: "A patch update. Next's image hole is in sharp, so the same PR takes sharp to 0.35.5.",
            touches: "Every page, and the admin charts.",
            tests: "41 tests, 6 on the admin stats.",
            closes: ["fitfight-sharp"],
        },
        status: "open",
    },
    {
        id: "fitfight-sharp",
        project: "fitfight",
        lockFiles: ["web/pnpm-lock.yaml"],
        pkg: "sharp",
        from: "0.35.3",
        to: "0.35.5",
        bump: "patch",
        runs: "server",
        advisories: [
            { id: "GHSA-wq5f-xc86-pv6w", cve: "CVE-2026-114111", severity: "high", title: "sharp: Vulnerability in librsvg dependency CVE-2026-96889", published: "2026-10-06", fixed: "0.35.5", epss: { chance: 0.0013, percentile: 0.03 } },
            { id: "GHSA-rgj7-g3m4-5g8c", cve: "CVE-2026-114112", severity: "high", title: "sharp: Vulnerabilities in libheif: GHSA-g89c-p67h-r497 and GHSA-2jg2-4ch7-h545", published: "2026-09-08", fixed: "0.35.4", epss: { chance: 0.0024, percentile: 0.15 } },
        ],
        found: friday,
        reach: {
            state: "reached",
            text: "A member's upload goes straight to sharp. The upload takes HEIC from iPhones and does not refuse SVG.",
            places: [
                { file: "web/lib/groups/resize.ts", line: 14, code: "const out = await sharp(upload).rotate().resize(512, 512).webp().toBuffer();" },
                { file: "web/lib/groups/group-image.ts", line: 8, code: 'const accepted = ["image/jpeg", "image/png", "image/heic", "image/svg+xml"];' },
            ],
        },
        gets: "Possibly any code on the server, from a crafted group picture, on Linux with glibc.",
        fix: {
            lines: [0, 0],
            files: 0,
            text: "A patch update. It also closes Next's image hole above.",
            touches: "Group pictures.",
            tests: "3 tests on group-image and resize.",
            workaround: { text: "Until then, sharp's advisory says to stop decoding SVG:", code: 'sharp.block({ operation: ["VipsForeignLoadSvg"] });' },
        },
        status: "open",
    },
    {
        id: "voice-ws",
        project: "voice-agent",
        lockFiles: ["package-lock.json"],
        pkg: "ws",
        from: "8.18.3",
        to: "8.21.0",
        bump: "minor",
        runs: "server",
        advisories: wsAdvisories,
        found: friday,
        reach: {
            state: "reached",
            text: "The media stream is a WebSocket server open to the internet. Twilio's signature is checked after the socket opens, so anyone can send the frames this hole needs.",
            places: [
                { file: "src/telephony/media-stream.ts", line: 23, code: 'const wss = new WebSocketServer({ server, path: "/media" });' },
                { file: "src/telephony/media-stream.ts", line: 31, code: 'wss.on("connection", (socket, req) => verifyTwilio(req) || socket.close(1008));' },
            ],
        },
        gets: "A crash of the call server, with little traffic: every call in progress drops.",
        fix: {
            lines: [0, 0],
            files: 0,
            text: "A minor update: by semver, no API change.",
            touches: "Calls: the audio stream from Twilio.",
            tests: "12 tests on call-session and media-stream.",
        },
        status: "open",
    },
    {
        id: "blend-hono",
        project: "blend",
        lockFiles: ["bun.lock"],
        pkg: "hono",
        from: "4.13.9",
        to: "4.13.16",
        bump: "patch",
        runs: "server",
        advisories: [
            { id: "GHSA-4m76-xfj5-7975", cve: "CVE-2026-126357", severity: "moderate", title: "Hono: `mount()` and `app.mount()` can forward a path that bypasses middleware scoped inside the mount prefix", published: "2026-11-12", fixed: "4.13.16", epss: { chance: 0.004, percentile: 0.35 } },
            { id: "GHSA-h7mg-cq63-vhpq", cve: "CVE-2026-126358", severity: "moderate", title: "Hono: RegExpRouter skips wildcard middleware for some route sets and for paths with an encoded line terminator", published: "2026-11-12", fixed: "4.13.16", epss: { chance: 0.0037, percentile: 0.31 } },
            { id: "GHSA-4h7h-rv7c-7m2v", cve: "CVE-2026-126356", severity: "moderate", title: "Hono: `validator('form')` skips validation for `multipart/form-data` requests with extra parameters", published: "2026-11-12", fixed: "4.13.16", epss: { chance: 0.0039, percentile: 0.34 } },
            { id: "GHSA-46wx-v44x-9hh2", cve: "CVE-2026-126355", severity: "moderate", title: "Hono: `csrf()` does not check requests sent by hyperlink auditing (`text/ping`)", published: "2026-11-12", fixed: "4.13.16", epss: { chance: 0.0018, percentile: 0.07 } },
            { id: "GHSA-5r4p-p66f-jhc7", cve: "CVE-2026-109955", severity: "moderate", title: "Hono: `serveStatic` decodes the request path a second time, leading to bypass of middleware on static paths", published: "2026-10-20", fixed: "4.13.11", epss: { chance: 0.0032, percentile: 0.25 } },
            { id: "GHSA-3gg2-335m-rxc6", cve: "CVE-2026-126359", severity: "low", title: "Hono: `css` helper does not escape a closing tag split between the template and an interpolated value, allowing HTML injection", published: "2026-11-12", fixed: "4.13.16", epss: { chance: 0.0026, percentile: 0.18 } },
        ],
        found: friday,
        reach: {
            state: "reached",
            text: "The render API is mounted under a prefix with a parameter, the shape the mount() advisory names, and the admin check is scoped to that prefix. A crafted path can skip it.",
            places: [
                { file: "src/api/app.ts", line: 15, code: 'app.use("/t/:team/admin/*", requireAdmin);' },
                { file: "src/api/app.ts", line: 22, code: 'app.mount("/t/:team/*", renderApp.fetch);' },
            ],
        },
        gets: "The admin routes of a team, without being its admin.",
        fix: {
            lines: [1, 3],
            files: 1,
            text: "A patch update, with one change the advisory announces: 4.13.16 throws on a wildcard inside the last segment, and app.ts has one.",
            touches: "The API's routes.",
            tests: "18 tests on the API.",
            change: { file: "src/api/app.ts:30", before: ['app.get("/static*", serveStatic({ root: "./public" }));'], after: ['app.get("/static/*", serveStatic({ root: "./public" }));'] },
        },
        status: "review",
        pr: { number: 87, title: "Update hono to 4.13.16", gate: "passed", opened: ago(3372), lines: 2 },
    },
    {
        id: "pitlane-ws",
        project: "pitlane",
        lockFiles: ["package-lock.json"],
        pkg: "ws",
        from: "8.18.3",
        to: "8.21.0",
        bump: "minor",
        runs: "server",
        advisories: wsAdvisories,
        found: ago(44),
        reach: {
            state: "not-reached",
            text: "Pitlane only opens sockets to the F1 live timing server; it runs no WebSocket server. Only that server could send the frames.",
            places: [{ file: "src/live/timing-client.ts", line: 31, code: "const socket = new WebSocket(TIMING_URL, { headers });" }],
        },
        gets: "Nothing from outside. If the timing server were taken over, it could crash Pitlane's reader.",
        fix: {
            lines: [0, 0],
            files: 0,
            text: "A minor update: by semver, no API change.",
            touches: "The live timing reader.",
            tests: "5 tests on timing-state.",
        },
        status: "open",
    },
    {
        id: "voice-axios",
        project: "voice-agent",
        lockFiles: ["package-lock.json"],
        pkg: "axios",
        from: "1.16.0",
        to: "1.20.0",
        bump: "minor",
        runs: "server",
        advisories: [
            { id: "GHSA-m8m8-qj5v-23w3", cve: "CVE-2026-101905", severity: "high", title: "Axios: Node HTTP adapter prototype-pollution gadget allows request socket hijack via inherited createConnection", published: "2026-09-30", fixed: "1.20.0", epss: { chance: 0.0042, percentile: 0.37 } },
            { id: "GHSA-3pq3-5fj3-cg6v", cve: "CVE-2026-101898", severity: "high", title: "Axios: HTTP/2 adapter bypasses configured DNS lookup and proxy controls", published: "2026-09-30", fixed: "1.20.0", epss: { chance: 0.0055, percentile: 0.47 } },
            { id: "GHSA-mghh-pgcx-3jjj", cve: "CVE-2026-101906", severity: "high", title: "Axios: ReDoS (O(N²)) in shouldBypassProxy host normalization, reachable via untrusted redirect Location", published: "2026-09-30", fixed: "1.20.0", epss: { chance: 0.0046, percentile: 0.4 } },
            { id: "GHSA-gcfj-64vw-6mp9", cve: "CVE-2026-67320", severity: "high", title: "Axios Node HTTP adapter can use an inherited proxy after interceptor config cloning", published: "2026-07-20", fixed: "1.18.0", epss: { chance: 0.0052, percentile: 0.45 } },
        ],
        more: { high: 2, moderate: 14 },
        found: friday,
        reach: {
            state: "not-reached",
            text: "Axios is called once: a POST of the call summary to your own API, over HTTP/1.1, with no proxy and no form. 10 of the 20 need a polluted Object.prototype first, and no code here merges request JSON into an object.",
            places: [{ file: "src/calls/call-session.ts", line: 58, code: "await axios.post(`${API_URL}/calls/${id}/summary`, summary);" }],
        },
        gets: "Nothing found from outside today. A later change that adds a proxy or a form upload would reach some of them.",
        fix: {
            lines: [0, 0],
            files: 0,
            text: "A minor update: by semver, no API change. It also brings form-data 4.0.6.",
            touches: "The call summary.",
            tests: "12 tests on call-session and media-stream.",
            closes: ["voice-form-data"],
        },
        status: "open",
    },
    {
        id: "bastion-postcss",
        project: "bastion",
        lockFiles: ["testing-ui/package-lock.json", "design/explorer/package-lock.json"],
        pkg: "postcss",
        from: "8.4.31",
        to: "8.5.23",
        bump: "minor",
        via: "next",
        runs: "build",
        real: true,
        advisories: [
            { id: "GHSA-6g55-p6wh-862q", cve: "CVE-2026-45623", severity: "high", title: "PostCSS: Arbitrary file read and information disclosure via attacker-controlled sourceMappingURL in CSS comments", published: "2026-07-23", fixed: "8.5.12", epss: { chance: 0.0061, percentile: 0.5 } },
            { id: "GHSA-r28c-9q8g-f849", cve: "CVE-2026-73646", severity: "high", title: "PostCSS: Path Traversal in Previous Source Map Auto-Loading (sourceMappingURL) leads to Arbitrary .map File Disclosure", published: "2026-07-24", fixed: "8.5.18", epss: { chance: 0.0053, percentile: 0.46 } },
            { id: "GHSA-fxqj-rqcc-2cmp", cve: "CVE-2026-69153", severity: "moderate", title: "PostCSS: incomplete fix of GHSA-6g55-p6wh-862q — attacker-controlled sourceMappingURL reads arbitrary .map files when `from` is unset", published: "2026-08-03", fixed: "8.5.23", epss: { chance: 0.0045, percentile: 0.4 } },
            { id: "GHSA-qx2v-qp2m-jg93", cve: "CVE-2026-41305", severity: "moderate", title: "PostCSS has XSS via Unescaped </style> in its CSS Stringify Output", published: "2026-04-24", fixed: "8.5.10", epss: { chance: 0.0021, percentile: 0.12 } },
        ],
        found: friday,
        reach: {
            state: "not-reached",
            text: "Next keeps its own postcss 8.4.31 and uses it only while it builds, on the CSS files of this repository. The holes need a CSS file or a source map written by an attacker. The top-level postcss is 8.5.32, already fixed.",
            places: [
                { file: "testing-ui/package-lock.json", line: 1951, code: '"node_modules/next/node_modules/postcss": { "version": "8.4.31" }' },
                { file: "testing-ui/package-lock.json", line: 2002, code: '"node_modules/postcss": { "version": "8.5.32" }' },
            ],
        },
        gets: "Nothing from outside: it never runs on a server or in the app.",
        fix: {
            lines: [5, 5],
            files: 2,
            text: "Next pins this version, so a plain update does not move it. An override in each package.json does, until Next ships a newer one.",
            touches: "The CSS build of testing-ui and design/explorer.",
            tests: "npm run build of both, and tests/theme.",
            change: { file: "testing-ui/package.json", after: ['"overrides": {', '    "next": {', '        "postcss": "^8.5.23"', "    }", "}"] },
        },
        status: "open",
    },
    {
        id: "blend-multer",
        project: "blend",
        lockFiles: ["bun.lock"],
        pkg: "multer",
        from: "2.2.0",
        to: "2.5.0",
        bump: "minor",
        runs: "server",
        advisories: [
            { id: "GHSA-q7qp-rjg7-q26m", cve: "CVE-2026-113872", severity: "high", title: "multer vulnerable to Denial of Service via a pending asynchronous fileFilter after request teardown", published: "2026-10-23", fixed: "2.5.0", epss: { chance: 0.0044, percentile: 0.39 } },
            { id: "GHSA-wc9g-mqfw-jrwm", cve: "CVE-2026-77078", severity: "high", title: "multer vulnerable to Denial of Service via crafted multipart field names", published: "2026-09-08", fixed: "2.3.0", epss: { chance: 0.0049, percentile: 0.43 } },
        ],
        more: { high: 2, moderate: 1, low: 1 },
        found: friday,
        reach: {
            state: "reached",
            text: "The upload of a source video goes through multer.",
            places: [{ file: "src/api/upload.ts", line: 12, code: 'const upload = multer({ dest: TMP, limits: { fileSize: 2_000_000_000 } }).single("video");' }],
        },
        gets: "A crash of the render API from one crafted upload.",
        fix: { lines: [0, 0], files: 0, text: "A minor update: by semver, no API change.", touches: "Uploads.", tests: "18 tests on the API." },
        status: "fixed",
        pr: { number: 85, title: "Update multer to 2.5.0", gate: "passed", opened: ago(3420), merged: ago(1897), lines: 0 },
    },
    {
        id: "voice-form-data",
        project: "voice-agent",
        lockFiles: ["package-lock.json"],
        pkg: "form-data",
        from: "4.0.4",
        to: "4.0.6",
        bump: "patch",
        via: "axios",
        runs: "server",
        advisories: [{ id: "GHSA-hmw2-7cc7-3qxx", cve: "CVE-2026-12143", severity: "high", title: "form-data: CRLF injection in form-data via unescaped multipart field names and filenames", published: "2026-06-15", fixed: "4.0.6", epss: { chance: 0.0152, percentile: 0.75 } }],
        found: friday,
        reach: { state: "not-reached", text: "Only axios brings it, and the project sends no form.", places: [] },
        gets: "Nothing found from outside today.",
        fix: { lines: [0, 0], files: 0, text: "Comes with the axios update.", touches: "Nothing the app uses.", tests: "None needed." },
        status: "ignored",
        ignored: { reason: "Comes with the axios update", until: "the axios update", at: ago(3400) },
    },
];
