// What runs on the owner's Macs, by workspace: every dev server, browser and container, whoever started it (TODO.md,
// section 41). Fake, in the shape of the scan of 15 Nov (41.1): servers an agent started from its own shell, a second
// copy of the same server, headless browsers, and what stayed behind after its workspace was archived.

import type { HostId } from "../shared/data";

export type RunningKind = "server" | "browser" | "container";
export type Running = {
    id: string;
    /** The workspace it belongs to, or null when its workspace is archived and its folder gone. */
    workspace: string | null;
    /** For what is left behind: the folder it ran from. */
    from?: string;
    kind: RunningKind;
    /** The run command's name, else the program. */
    name: string;
    command: string;
    port?: number;
    /** The port is outside the block of the workspace, so another workspace can take it. */
    outside?: boolean;
    /** "You", or the agent with the title of its chat. Empty when it is left behind. */
    who: string;
    age: string;
    /** Memory with its children, in MB. */
    memory: number;
    host: HostId;
    pages?: number;
};

export const running: Running[] = [
    { id: "tie-web", workspace: "tie-break", kind: "server", name: "web", command: "pnpm dev", port: 41020, who: "You", age: "12 min", memory: 380, host: "home" },
    { id: "ide-next", workspace: "ide-rebuild", kind: "server", name: "testing-ui", command: "next dev", port: 4318, outside: true, who: "You", age: "3 h", memory: 4500, host: "home" },
    { id: "ide-chrome", workspace: "ide-rebuild", kind: "browser", name: "Chrome", command: "agent-browser", who: "Claude, Writing the 20 design variants", age: "40 min", memory: 410, host: "home", pages: 2 },
    { id: "strava-db", workspace: "strava", kind: "container", name: "supabase", command: "supabase start", port: 54322, outside: true, who: "You", age: "2 days", memory: 620, host: "home" },
    { id: "strava-replay", workspace: "strava", kind: "server", name: "replay", command: "node replay.mjs", port: 41094, who: "Claude, Running the webhook replay tests", age: "6 min", memory: 90, host: "home" },
    { id: "f1-web-a", workspace: "f1", kind: "server", name: "web", command: "pnpm start", port: 3311, outside: true, who: "You", age: "13 days", memory: 510, host: "home" },
    { id: "f1-web-b", workspace: "f1", kind: "server", name: "web", command: "pnpm start", port: 3312, outside: true, who: "Claude, Live timing feed", age: "13 days", memory: 505, host: "home" },
    { id: "voice-api", workspace: "voice-agent", kind: "server", name: "api", command: "uvicorn app:main", port: 8000, outside: true, who: "You", age: "1 h", memory: 140, host: "work" },
    { id: "part5-chrome", workspace: "part-5-cards", kind: "browser", name: "Chrome", command: "agent-browser", who: "Claude, Writing the checker", age: "2 h", memory: 380, host: "home", pages: 1 },
    { id: "left-vite-a", workspace: null, from: "affect-ui/krakow-v1", kind: "server", name: "vite", command: "vite", port: 5179, outside: true, who: "", age: "3 days", memory: 210, host: "home" },
    { id: "left-vite-b", workspace: null, from: "affect-ui/krakow-v1", kind: "server", name: "vite", command: "vite", port: 5193, outside: true, who: "", age: "3 days", memory: 190, host: "home" },
    { id: "left-chrome", workspace: null, from: "simoria/jerusalem", kind: "browser", name: "Chrome", command: "agent-browser", who: "", age: "10 days", memory: 640, host: "home", pages: 0 },
];

/** The server an agent starts once the owner allows `npm run dev` in Standings tie-break: a second copy of web. */
export const claudesWeb: Running = { id: "tie-web-claude", workspace: "tie-break", kind: "server", name: "web", command: "npm run dev -- --port 3000", port: 3000, outside: true, who: "Claude, Tie-break rule", age: "just now", memory: 360, host: "home" };
