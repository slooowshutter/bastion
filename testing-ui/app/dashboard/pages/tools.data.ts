"use client";

// The Tools page's own world: the command-line tools of the owner's three Macs (TODO.md section 21) and his MCP
// servers (TODO.md section 1). The tools follow the repositories of app/shared/data.ts: fitfight has a supabase/ folder
// and a vercel.json, voice-agent deploys on Scaleway, pitwall is Rust. What is installed where is kept outside React,
// so "Set up this Mac" on the Machines page and "Make this Mac match" here fill the same gaps. A reload starts again.

import { useSyncExternalStore } from "react";
import { workspaces, type HostId } from "../data";

/** A small store outside React: every page that reads it agrees, and it lives through a change of page. */
export function createStore<T extends object>(initial: T) {
    let state = initial;
    const listeners = new Set<() => void>();
    const subscribe = (listener: () => void) => {
        listeners.add(listener);
        return () => listeners.delete(listener);
    };
    const get = () => state;
    return {
        get,
        set: (change: (now: T) => Partial<T>) => {
            state = { ...state, ...change(state) };
            listeners.forEach((listener) => listener());
        },
        use: () => useSyncExternalStore(subscribe, get, get),
    };
}

/** The Macs, the server first: one column each. */
export const macs: HostId[] = ["home", "work", "this"];

// Command-line tools --------------------------------------------------------------------------------------------------

export type ToolGroup = "projects" | "installed" | "popular";
export const toolGroups: { id: ToolGroup; title: string }[] = [
    { id: "projects", title: "Used by your projects" },
    { id: "installed", title: "Installed" },
    { id: "popular", title: "Popular, not installed" },
];

export type CliTool = {
    id: string;
    name: string;
    /** What the owner types, and what an agent calls. */
    command: string;
    does: string;
    group: ToolGroup;
    /** The repositories whose files name it: a supabase/ folder, a vercel.json, a Cargo.toml. */
    usedBy: string[];
    /** The newest version, the one an install gives. */
    latest: string;
    /** How Homebrew installs it. */
    install: string;
    /**
     * It has a login of its own. `who`: the account a first login gives in this sample. `many`: it keeps several
     * accounts on one Mac, one of them the default (`gh auth switch`, AWS and Scaleway profiles, Stripe projects); any
     * other tool keeps one, and a new login replaces it. `orgs`: the account the agents of each organization use, when
     * Bastion gives each organization its own login (GitHub, CONTRACTS-2.md section 7), whatever the default.
     */
    login?: { who: string; many?: boolean; orgs?: Record<string, string> };
};

export const cliTools: CliTool[] = [
    { id: "gh", name: "GitHub", command: "gh", does: "Pull requests, checks and reviews", group: "projects", usedBy: ["fitfight", "pitwall", "voice-agent", "pitlane"], latest: "2.83.0", install: "brew install gh", login: { who: "slooowshutter", many: true, orgs: { personal: "slooowshutter", work: "marc-blend" } } },
    { id: "supabase", name: "Supabase", command: "supabase", does: "The local database and its migrations", group: "projects", usedBy: ["fitfight"], latest: "2.58.5", install: "brew install supabase/tap/supabase", login: { who: "marc" } },
    { id: "vercel", name: "Vercel", command: "vercel", does: "Deploys of the web app", group: "projects", usedBy: ["fitfight"], latest: "48.2.0", install: "brew install vercel-cli", login: { who: "marc" } },
    { id: "scw", name: "Scaleway", command: "scw", does: "Servers and managed databases", group: "projects", usedBy: ["voice-agent"], latest: "2.41.0", install: "brew install scw", login: { who: "voice-agent-prod", many: true } },
    { id: "cargo", name: "Rust", command: "cargo", does: "Builds and tests the engine", group: "projects", usedBy: ["pitwall"], latest: "1.91.0", install: "brew install rustup" },
    { id: "uv", name: "uv", command: "uv", does: "Python and its packages", group: "projects", usedBy: ["voice-agent"], latest: "0.9.7", install: "brew install uv" },
    { id: "pnpm", name: "pnpm", command: "pnpm", does: "The packages of the web apps", group: "projects", usedBy: ["fitfight", "pitlane"], latest: "10.4.1", install: "brew install pnpm" },
    { id: "claude", name: "Claude Code", command: "claude", does: "The agent behind most chats", group: "installed", usedBy: [], latest: "2.1.322", install: "brew install claude-code" },
    { id: "opencode", name: "OpenCode", command: "opencode", does: "The agent for DeepSeek and Grok", group: "installed", usedBy: [], latest: "1.4.2", install: "brew install opencode" },
    { id: "codex", name: "Codex", command: "codex", does: "OpenAI's agent, not used yet", group: "installed", usedBy: [], latest: "0.58.0", install: "brew install codex" },
    { id: "git", name: "Git", command: "git", does: "Branches, commits and worktrees", group: "installed", usedBy: [], latest: "2.51.2", install: "brew install git" },
    { id: "node", name: "Node", command: "node", does: "Runs the web apps and their scripts", group: "installed", usedBy: [], latest: "24.11.0", install: "brew install node" },
    { id: "aws", name: "AWS", command: "aws", does: "Amazon Web Services", group: "popular", usedBy: [], latest: "2.31.8", install: "brew install awscli", login: { who: "marc", many: true } },
    { id: "flyctl", name: "Fly.io", command: "flyctl", does: "Apps that run close to their users", group: "popular", usedBy: [], latest: "0.3.209", install: "brew install flyctl", login: { who: "marc" } },
    { id: "wrangler", name: "Cloudflare", command: "wrangler", does: "Workers and Pages", group: "popular", usedBy: [], latest: "4.45.0", install: "brew install cloudflare-wrangler", login: { who: "marc" } },
    { id: "stripe", name: "Stripe", command: "stripe", does: "Payments, with test events", group: "popular", usedBy: [], latest: "1.31.0", install: "brew install stripe/stripe-cli/stripe", login: { who: "marc", many: true } },
];
export const toolById = new Map(cliTools.map((tool) => [tool.id, tool]));

/** A tool on one Mac. `accounts`, only for a tool with a login: the accounts it is logged in to there, the default first. Empty: logged out. */
export type Have = { version: string; accounts?: string[] };
export type Toolbox = Record<string, Partial<Record<HostId, Have>>>;

const everywhere = (version: string): Partial<Record<HostId, Have>> => ({ home: { version }, work: { version }, this: { version } });

/** What each Mac has at "now". Home Mac, the server, has everything the projects use. */
const startBox: Toolbox = {
    gh: { home: { version: "2.83.0", accounts: ["slooowshutter", "marc-blend"] }, work: { version: "2.83.0", accounts: ["marc-blend", "slooowshutter"] }, this: { version: "2.79.0", accounts: ["slooowshutter"] } },
    supabase: { home: { version: "2.58.5", accounts: ["marc"] } },
    vercel: { home: { version: "48.2.0", accounts: ["marc"] }, this: { version: "48.2.0", accounts: [] } },
    scw: { home: { version: "2.41.0", accounts: ["voice-agent-prod", "voice-agent-staging"] }, work: { version: "2.41.0", accounts: [] } },
    cargo: { home: { version: "1.91.0" }, this: { version: "1.91.0" } },
    uv: { home: { version: "0.9.7" }, work: { version: "0.9.7" } },
    pnpm: everywhere("10.4.1"),
    claude: everywhere("2.1.322"),
    opencode: { home: { version: "1.4.2" }, this: { version: "1.4.2" } },
    codex: { home: { version: "0.58.0" } },
    git: everywhere("2.51.2"),
    node: everywhere("24.11.0"),
};

const boxStore = createStore<{ box: Toolbox }>({ box: startBox });
/** What each Mac has, live. */
export const useToolbox = () => boxStore.use().box;
export const toolboxNow = () => boxStore.get().box;

export const loggedIn = (have: Have | undefined) => Boolean(have?.accounts?.length);
/** Every account of a tool on any Mac, by name: a change of default moves no row. */
export const accountsOf = (id: string, box: Toolbox) => [...new Set(macs.flatMap((host) => box[id]?.[host]?.accounts ?? []))].sort();
/** The organizations whose agents use an account (a GitHub login of an organization). */
export const orgsUsing = (tool: CliTool, account: string) => Object.keys(tool.login?.orgs ?? {}).filter((org) => tool.login?.orgs?.[org] === account);

const setHave = (id: string, host: HostId, change: (have: Have) => Partial<Have>) =>
    boxStore.set(({ box }) => {
        const have = box[id]?.[host];
        return have ? { box: { ...box, [id]: { ...box[id], [host]: { ...have, ...change(have) } } } } : {};
    });

/** Installs the newest version on a Mac (also an update). A new install is not logged in: logins are never copied. */
export function installTool(id: string, host: HostId) {
    const tool = toolById.get(id);
    if (!tool) return;
    boxStore.set(({ box }) => ({ box: { ...box, [id]: { ...box[id], [host]: { version: tool.latest, accounts: tool.login ? (box[id]?.[host]?.accounts ?? []) : undefined } } } }));
}
/**
 * Logs a Mac in to `account`, else to the account the other Macs use first. A tool with several accounts adds it, the
 * default unless the Mac had one; any other tool replaces its one login. Returns the account.
 */
export function logInTool(id: string, host: HostId, account?: string) {
    const tool = toolById.get(id);
    const who = account ?? accountsOf(id, boxStore.get().box)[0] ?? tool?.login?.who ?? "";
    setHave(id, host, (have) => ({ accounts: tool?.login?.many ? [...new Set([...(have.accounts ?? []), who])] : [who] }));
    return who;
}
/** The account a plain command uses on that Mac: `gh auth switch`, `AWS_PROFILE`. */
export const makeDefault = (id: string, host: HostId, account: string) => setHave(id, host, (have) => ({ accounts: [account, ...(have.accounts ?? []).filter((item) => item !== account)] }));

/** The same version on every Mac, and the same accounts on each where it has a login: the row shows one block. */
export function sameEverywhere(id: string, box: Toolbox): Have | null {
    const [first, ...rest] = macs.map((host) => box[id]?.[host]);
    const accounts = (have: Have) => (have.accounts ?? []).join(" ");
    if (!first || first.accounts?.length === 0 || rest.some((have) => !have || have.version !== first.version || accounts(have) !== accounts(first))) return null;
    return first;
}
export const installedAnywhere = (id: string, box: Toolbox) => macs.some((host) => box[id]?.[host]);

/** What "Make this Mac match" would do on `to`: install what `from` has and it lacks, update what is older. Nothing is removed. */
export type Gap = { tool: CliTool; kind: "install" | "update"; from: string; to?: string };
export function gapsBetween(from: HostId, to: HostId, box: Toolbox): Gap[] {
    return cliTools.flatMap((tool): Gap[] => {
        const [source, target] = [box[tool.id]?.[from], box[tool.id]?.[to]];
        if (!source) return [];
        if (!target) return [{ tool, kind: "install", from: source.version }];
        return target.version !== source.version && target.version !== tool.latest ? [{ tool, kind: "update", from: source.version, to: target.version }] : [];
    });
}

/** The repositories that have a workspace on a Mac. */
export const reposOn = (host: HostId) => [...new Set(workspaces.filter((workspace) => workspace.host === host).map((workspace) => workspace.repo))];

/**
 * The logins a Mac lacks. `all`: every tool it has that Home Mac is logged in to (a Mac that will stand in for the
 * server). Otherwise only the tools its own projects use.
 */
export function loginsMissing(host: HostId, box: Toolbox, all = false): CliTool[] {
    const repos = reposOn(host);
    return cliTools.filter((tool) => {
        const have = box[tool.id]?.[host];
        if (!tool.login || !have || loggedIn(have)) return false;
        return all ? loggedIn(box[tool.id]?.home) : tool.usedBy.some((repo) => repos.includes(repo));
    });
}

/** The workspace that needs a tool on a Mac where it is missing or logged out: the warning before an agent fails on it. */
export function warningFor(tool: CliTool, host: HostId, box: Toolbox): string | null {
    const have = box[tool.id]?.[host];
    if (have && (!tool.login || loggedIn(have))) return null;
    // The workspace that already failed comes first: it is the one the owner looks for.
    const open = workspaces.filter((item) => item.host === host && item.status !== "done" && tool.usedBy.includes(item.repo));
    return (open.find((item) => item.agent === "error") ?? open[0])?.title ?? null;
}

// MCP servers ---------------------------------------------------------------------------------------------------------

export type McpClient = "claude" | "codex" | "opencode" | "cursor";
/** One column for each agent and editor the engine finds on the Mac. */
export const mcpClients: { id: McpClient; name: string }[] = [
    { id: "claude", name: "Claude Code" },
    { id: "codex", name: "Codex" },
    { id: "opencode", name: "OpenCode" },
    { id: "cursor", name: "Cursor" },
];
/** on, off, or never: the agent cannot use that kind of server. */
export type McpCell = "on" | "off" | "never";
export type McpState = "connected" | "login" | "failed";
export type McpServer = {
    id: string;
    name: string;
    kind: "Local command" | "Local address" | "Remote address";
    /** The command or the address. Never a token, a header or the value of a variable. */
    where: string;
    state: McpState;
    /** The last error of a failed server. */
    error?: string;
    /** How many tools it gives, once connected. */
    tools: number | null;
    /** What a first connection finds. */
    toolsOnceConnected: number;
    /** In the tool hub: on for every agent, and the owner logs in one time. */
    hub: boolean;
    cells: Record<McpClient, McpCell>;
    /** Why an agent cannot use it. */
    never?: string;
};

const all = (cell: McpCell): Record<McpClient, McpCell> => ({ claude: cell, codex: cell, opencode: cell, cursor: cell });

const github: McpServer = { id: "github", name: "GitHub", kind: "Remote address", where: "api.githubcopilot.com/mcp", state: "connected", tools: 41, toolsOnceConnected: 41, hub: true, cells: all("on") };
const supabase: McpServer = { id: "supabase", name: "Supabase", kind: "Local command", where: "npx @supabase/mcp-server-supabase", state: "connected", tools: 29, toolsOnceConnected: 29, hub: true, cells: { ...all("on"), codex: "off" } };
const playwright: McpServer = { id: "playwright", name: "Playwright", kind: "Local command", where: "npx @playwright/mcp", state: "connected", tools: 21, toolsOnceConnected: 21, hub: true, cells: all("on") };
const linear: McpServer = { id: "linear", name: "Linear", kind: "Remote address", where: "mcp.linear.app/mcp", state: "login", tools: null, toolsOnceConnected: 23, hub: false, cells: { claude: "on", codex: "off", opencode: "off", cursor: "on" } };
const sentry: McpServer = { id: "sentry", name: "Sentry", kind: "Remote address", where: "mcp.sentry.dev/mcp", state: "connected", tools: 16, toolsOnceConnected: 16, hub: false, cells: { ...all("off"), cursor: "on" } };
const figma: McpServer = { id: "figma", name: "Figma", kind: "Local address", where: "127.0.0.1:3845/sse", state: "failed", error: "Connection refused. The Figma app was closed", tools: null, toolsOnceConnected: 6, hub: false, cells: { claude: "on", codex: "never", opencode: "off", cursor: "on" }, never: "Codex cannot use a server that streams over SSE" };
const context7: McpServer = { id: "context7", name: "Context7", kind: "Remote address", where: "mcp.context7.com/mcp", state: "connected", tools: 2, toolsOnceConnected: 2, hub: false, cells: { ...all("off"), claude: "on" } };

/** MCP servers belong to a Mac, because the agents run there. */
const startServers: Record<HostId, McpServer[]> = {
    home: [github, supabase, playwright, linear, sentry, figma, context7],
    work: [github, playwright, { ...linear, cells: { ...all("off"), claude: "on" } }, { ...context7, hub: true, cells: all("on") }],
    this: [github, supabase, playwright, { ...linear, state: "connected", tools: 23 }, { ...figma, state: "connected", error: undefined, tools: 6 }, context7],
};

const mcpStore = createStore<{ servers: Record<HostId, McpServer[]> }>({ servers: startServers });
export const useMcp = () => mcpStore.use().servers;

export function changeServer(host: HostId, id: string, change: (server: McpServer) => Partial<McpServer>) {
    mcpStore.set(({ servers }) => ({ servers: { ...servers, [host]: servers[host].map((server) => (server.id === id ? { ...server, ...change(server) } : server)) } }));
}
/** On for every agent that can use it: the row shows one block in place of a mark for each column. */
export const onEverywhere = (server: McpServer) => mcpClients.every((client) => server.cells[client.id] === "on");
/** The agents that have it on. */
export const usedBy = (server: McpServer) => mcpClients.filter((client) => server.cells[client.id] === "on");
