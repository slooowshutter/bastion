// Every word of the setup screens, and the sample things they show. The three variants say exactly this:
// a variant only changes how it looks. The voice is the landing page's (app/landing/content.ts), and the
// texts of the pairing follow CONTRACTS-7.md 4.5 and 5.2, so the Swift card can take them as they are.
// Sample names only: no real address, account or code.

export type StepId = "welcome" | "where" | "tools" | "project";
export type ToolId = "claude" | "codex" | "gh";
/** What the app found of a tool on the Mac that runs the agents. `working` is an install or a login that runs now. */
export type ToolState = "ready" | "signed-out" | "missing" | "working";

export const steps: { id: StepId; label: string; short: string }[] = [
    { id: "welcome", label: "Welcome", short: "Welcome" },
    { id: "where", label: "Where agents run", short: "Where" },
    { id: "tools", label: "Agent tools", short: "Tools" },
    { id: "project", label: "First project", short: "Project" },
];

/** This Mac, the laptop in front of the owner. */
export const thisMac = { name: "This Mac", model: "MacBook Air", device: "macbook-air" };

/** The Mac that stays awake. Its tailnet name and address are the examples of the card, not a real machine. */
export const homeMac = { name: "Home Mac", model: "Mac Studio", system: "macOS 26.1", tailnet: "home-mac", address: "100.64.0.1", latency: "18 ms" };

/** Other Macs of the same tailnet and user, as the local Tailscale lists them. */
export const tailnetMacs = [
    { id: "home-mac", name: "home-mac", detail: `macOS, ${homeMac.address}` },
    { id: "work-mac", name: "work-mac", detail: "macOS, 100.64.0.2" },
];

/** The sample one-time code of CONTRACTS-7.md 1. It is typed without dashes; the field shows three groups. */
export const sampleCode = "K7QDM2XR9FTP";
export const codeLength = 12;
/** The reading rule of the code: Crockford base 32, upper case. */
export const codeAlphabet = /[^0-9A-HJKMNP-TV-Z]/g;

export const copy = {
    welcome: {
        title: "Welcome to Bastion",
        display: "Every agent.\nOne window.",
        body: "Bastion runs many AI coding agents in parallel, on your own Macs, with a real editor, real terminals and your data one tab away.",
        points: ["Claude Code, Codex and OpenCode, on your own subscriptions", "One git worktree for each workspace", "It runs on a Mac you own and follows you to any screen"],
        start: "Set up Bastion",
        length: "Four short steps, then a one-minute tour.",
    },
    where: {
        title: "Where should your agents run?",
        display: "Your Macs\nare the cloud.",
        body: "Agents, builds and tests run on a Mac you own. Pick the one that stays awake: close this laptop and nothing stops.",
        options: {
            this: { title: "This Mac", detail: `Agents run on this ${thisMac.model}. They pause when it sleeps.` },
            home: { title: "My home Mac", detail: "Or any Mac of yours that stays awake, over Tailscale. Agents keep working when this laptop is closed.", tag: "Recommended" },
        },
        later: "You can add more Macs later, in Settings.",
    },
    code: {
        title: `Connect to ${homeMac.name}`,
        display: `Connect to\n${homeMac.name}.`,
        body: `On ${homeMac.name}, open Bastion and choose Add a device. Type the code it shows here.`,
        found: "On your tailnet",
        field: "Code",
        placeholder: "XXXX-XXXX-XXXX",
        works: "A code works once, and only for a few minutes.",
        connect: "Connect",
    },
    waiting: {
        title: `Click Allow on ${homeMac.name}`,
        display: `Now click Allow\non ${homeMac.name}.`,
        body: `${homeMac.name} shows ${thisMac.model} in the window where you chose Add a device.`,
        left: "9 minutes left.",
        replicaCaption: `What ${homeMac.name} shows now`,
        asks: `${thisMac.model} (Mac) asks to connect to ${homeMac.name}, from the Tailscale device ${thisMac.device}.`,
        only: "Allow only if this is your Mac and you just typed the code.",
        cancel: "Cancel",
    },
    paired: {
        title: `Connected to ${homeMac.name}`,
        display: `${homeMac.name}\nis connected.`,
        body: `${thisMac.model} can now use ${homeMac.name}. The agents you start from here run there.`,
        status: `Connected over Tailscale, ${homeMac.latency}`,
    },
    tools: {
        title: (mac: string) => `Agent tools on ${mac}`,
        display: "Bring the agents\nyou pay for.",
        readyTitle: "Every tool is ready",
        readyDisplay: "Every agent\nis ready.",
        body: "Bastion drives the command-line agents you already use, on your own subscriptions. GitHub and one agent are enough to start.",
        never: (mac: string) => `A login is never copied between Macs. Each one opens in a terminal on ${mac}.`,
        check: "Check again",
        enough: "GitHub and one agent logged in",
    },
    project: {
        title: "Your first project",
        display: "Pick your\nfirst project.",
        body: "Open a git repository, or clone one. Each workspace gets its own worktree and branch, so the folder you pick stays as it is.",
        found: (mac: string) => `On ${mac}`,
        other: "Choose another folder…",
        clone: "Clone from GitHub",
        clonePlaceholder: "github.com/owner/repository",
        cloneButton: "Clone",
        chosenTitle: "Ready for your first agent",
        chosenDisplay: "Ready when\nyou are.",
        chosenBody: (repo: string, mac: string) => `${repo} is ready on ${mac}. Your first agent starts in a workspace of its own, on a new branch.`,
        change: "Change",
    },
    tour: {
        next: "Next: a one-minute tour",
        detail: "The window starts with one tab, the chat, and adds a panel at each step.",
        start: "Start the tour",
        skip: "Skip the tour",
    },
    nav: { back: "Back", next: "Continue", skip: "Skip for now" },
};

export type Tool = {
    id: ToolId;
    name: string;
    command: string;
    /** What it is for, in a few words. */
    does: string;
    version: string;
    install: string;
    login: string;
    /** Who it is logged in as, in the words the tool itself prints. */
    account: string;
    /** An agent has a face; GitHub is a tool, so it gets an icon. */
    agent: boolean;
};

// Versions and installs as the Dashboard's Tools page has them (app/dashboard/pages/tools.data.ts).
export const tools: Tool[] = [
    { id: "claude", name: "Claude Code", command: "claude", does: "The agent behind most chats", version: "2.1.322", install: "brew install claude-code", login: "claude", account: "Max 20x plan", agent: true },
    { id: "codex", name: "Codex", command: "codex", does: "OpenAI's agent", version: "0.58.0", install: "brew install codex", login: "codex login", account: "ChatGPT Pro", agent: true },
    { id: "gh", name: "GitHub", command: "gh", does: "Branches, pull requests and checks", version: "2.83.0", install: "brew install gh", login: "gh auth login", account: "github.com", agent: false },
];

/** What a row says for each state of a tool, on the Mac that runs the agents. */
export function toolLine(tool: Tool, state: ToolState, mac: string): { status: string; detail: string; action?: string } {
    if (state === "ready") return { status: `Logged in, ${tool.account}`, detail: "" };
    if (state === "signed-out") return { status: "Found, not logged in", detail: `Log in opens a terminal on ${mac} with ${tool.login}.`, action: "Log in" };
    if (state === "missing") return { status: `Not on ${mac}`, detail: tool.agent ? `Install it to use ${tool.name} in chats.` : `Needed for ${tool.does.toLowerCase()}.`, action: "Install" };
    return { status: "In the terminal", detail: `Finish there, on ${mac}. This updates by itself.` };
}

export type Repo = { id: string; name: string; path: string; branch: string; changed: string; last: string };

/** Git repositories found in the usual folders of the Mac that runs the agents. Names from the sample workspaces. */
export const repos: Repo[] = [
    { id: "fitfight", name: "fitfight", path: "~/Code/fitfight", branch: "main", changed: "None", last: "2 hours ago" },
    { id: "voice-agent", name: "voice-agent", path: "~/Code/voice-agent", branch: "main", changed: "3 files", last: "Yesterday" },
    { id: "pitlane", name: "pitlane", path: "~/Code/pitlane", branch: "develop", changed: "None", last: "4 days ago" },
];
