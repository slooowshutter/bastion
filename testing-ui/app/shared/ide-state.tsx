"use client";

import { createContext, useCallback, useContext, useDeferredValue, useEffect, useMemo, useRef, useState } from "react";
import {
    activeWorkspaceId,
    hosts,
    models,
    workspaces,
    type AgentState,
    type Change,
    type Chat,
    type ChatBlock,
    type ChatMessage,
    type Check,
    type Effort,
    type Model,
    type Project,
    type Terminal,
    type TreeNode,
    type Workspace,
} from "./data";
import { searchProject, type Files, type SearchFileResult } from "./code";
import { changedFolders, projects, treeOf } from "./projects";

export type CenterView = "chat" | "code";
export type SideTab = "files" | "changes" | "checks" | "search";
export type ApprovalAnswer = "pending" | "allowed" | "always" | "denied";
export type Flash = { path: string; line: number; key: number };

export type Ide = {
    // Workspaces
    workspace: Workspace;
    selectWorkspace: (id: string) => void;
    /** A new workspace of a project, as the host makes one: a city name, a branch from the base branch, its Setup terminal, an empty chat. It opens. Its ID. */
    createWorkspace: (repo: string) => string;
    /** Puts a workspace back as it was on load: its chats, its approval, its open files. For the landing page's tour, which replays. */
    resetWorkspace: (id: string) => void;
    /** The state of a workspace's agents, from its chats: it changes as the owner answers and agents reply. */
    agentOf: (workspaceId: string) => AgentState;
    // What the current workspace holds: its branch's files, diff, checks and terminals
    project: Project;
    files: Files;
    fileTree: TreeNode[];
    changes: Change[];
    checks: Check[];
    terminals: Terminal[];
    terminalCwd: string;
    // Chats in the current workspace
    chats: Chat[];
    chat: Chat;
    selectChat: (id: string) => void;
    newChat: () => void;
    draft: string;
    setDraft: (text: string) => void;
    send: () => void;
    /** Sends a message to one chat, for designs that show several chats at once. */
    sendTo: (chatId: string, text: string) => void;
    approval: ApprovalAnswer;
    answerApproval: (answer: Exclude<ApprovalAnswer, "pending">) => void;
    openTools: Set<string>;
    toggleTools: (key: string) => void;
    // Model picker under the composer
    model: Model;
    setModel: (id: string) => void;
    effort: Effort;
    setEffort: (effort: Effort) => void;
    // Editor
    openFiles: string[];
    activeFile: string | null;
    openFile: (path: string, line?: number) => void;
    /** Replaces the text of a file in this workspace, as an edit would. Kept until the page reloads. */
    writeFile: (path: string, text: string) => void;
    closeFile: (path: string) => void;
    flash: Flash | null;
    canGoBack: boolean;
    goBack: () => void;
    /** Goes up each time a file is asked for, even one that is open already. A design with file tabs brings that tab forward. */
    openKey: number;
    metaDown: boolean;
    // Center area: chat or code, for designs that share one area
    center: CenterView;
    setCenter: (view: CenterView) => void;
    // Side panel tab (files, changes, checks, search)
    sideTab: SideTab;
    setSideTab: (tab: SideTab) => void;
    expanded: Set<string>;
    toggleFolder: (path: string) => void;
    selectedChange: string;
    setSelectedChange: (path: string) => void;
    // Project search, cmd-shift-F
    searchOpen: boolean;
    openSearch: () => void;
    closeSearch: () => void;
    query: string;
    setQuery: (text: string) => void;
    results: SearchFileResult[];
    resultCount: number;
    searchFocusKey: number;
    // Terminal
    terminalId: string;
    setTerminalId: (id: string) => void;
};

/** What one workspace remembers while another is shown: its chats, its open files, its place in the tree. */
type Space = {
    chats: Chat[];
    chatId: string;
    approval: ApprovalAnswer;
    openFiles: string[];
    activeFile: string | null;
    history: { path: string; line: number }[];
    selectedChange: string;
    expanded: Set<string>;
    terminalId: string;
    /** Files written in this session (the env view's new variables), over the branch's own. */
    edits: Record<string, string>;
};

// The city names a new workspace takes, as the host gives them (PLAN.md section 3).
const cities = ["lisbon", "oslo", "quito", "hanoi", "dakar", "perth", "kyoto", "tunis", "lima", "riga", "sofia", "accra"];
const baseBranches: Record<string, string> = { fitfight: "develop" };

function projectOf(workspaceId: string): Project {
    const project = projects[workspaceId];
    if (!project) throw new Error(`No project for the workspace "${workspaceId}"`);
    return project;
}

function freshSpace(project: Project): Space {
    // The first change that has a file to open: not one the branch deletes, not a binary.
    const first = project.changes.find((change) => !change.isDeleted && change.bytes === undefined)?.path ?? null;
    return {
        chats: project.chats,
        chatId: project.chats[0]?.id ?? "",
        approval: "pending",
        openFiles: first ? [first] : [],
        activeFile: first,
        history: [],
        selectedChange: first ?? "",
        expanded: new Set(changedFolders(project)),
        terminalId: project.terminals[0]?.id ?? "",
        edits: {},
    };
}

const toggled = (set: Set<string>, key: string) => {
    const next = new Set(set);
    if (next.has(key)) next.delete(key);
    else next.add(key);
    return next;
};

/** The order a workspace shows its agents in: what needs the owner first. */
const loudest: AgentState[] = ["needs-you", "error", "working", "unread"];

// Fake agents --------------------------------------------------------------------------------
// No backend: an agent "answers" a moment later with a reply made from the workspace's own files.

const REPLY_MS = 2600;

function fakeReply(project: Project, turn: number): ChatMessage {
    const paths = [...project.changes.map((change) => change.path), ...Object.keys(project.files)].filter((path, index, all) => all.indexOf(path) === index);
    const [first, second = first] = paths;
    const time = new Date().toLocaleTimeString("en-US", { hour: "numeric", minute: "2-digit" });
    const replies: ChatBlock[][] = [
        [
            { type: "thinking", text: "Reading the request and the files it touches.", seconds: 3 },
            { type: "tools", summary: "Read 2 files", calls: [{ kind: "read", path: first, lines: "1-40" }, { kind: "read", path: second, lines: "1-32" }] },
            { type: "text", text: `I looked at [[${first}:1]] and [[${second}:1]], where this would go. Before I edit them: should it stay in this branch, or go in a new one?` },
        ],
        [
            { type: "tools", summary: "Searched the branch", calls: [{ kind: "search", query: first.split("/").pop()?.replace(/\..*$/, "") ?? first, hits: 4 }] },
            { type: "text", text: `It touches 4 places, all in [[${first}:1]]. It is a small change. Say go and I will make it and run the tests.` },
        ],
    ];
    return { id: `a${Date.now()}`, role: "agent", time, seconds: 9 + (turn % 3) * 7, blocks: replies[turn % replies.length] };
}

// The provider -------------------------------------------------------------------------------

const IdeContext = createContext<Ide | null>(null);

export function useIde(): Ide {
    const ide = useContext(IdeContext);
    if (!ide) throw new Error("useIde must be used inside IdeProvider");
    return ide;
}

export function IdeProvider({ children }: { children: React.ReactNode }) {
    const [workspaceId, setWorkspaceId] = useState(activeWorkspaceId);
    const [spaces, setSpaces] = useState<Record<string, Space>>(() => Object.fromEntries(workspaces.map((item) => [item.id, freshSpace(projectOf(item.id))])));
    const [draft, setDraft] = useState("");
    const [openTools, setOpenTools] = useState<Set<string>>(new Set());
    const [modelId, setModelId] = useState(models[0].id);
    const [effort, setEffort] = useState<Effort>("Extra high");
    const [flash, setFlash] = useState<Flash | null>(null);
    const [metaDown, setMetaDown] = useState(false);
    const [center, setCenter] = useState<CenterView>("chat");
    const [sideTab, setSideTab] = useState<SideTab>("changes");
    const [searchOpen, setSearchOpen] = useState(false);
    const [query, setQuery] = useState("competitionRank");
    const [searchFocusKey, setSearchFocusKey] = useState(0);
    const [openKey, setOpenKey] = useState(0);

    const workspace = workspaces.find((item) => item.id === workspaceId) ?? workspaces[0];
    const project = projectOf(workspace.id);
    const space = spaces[workspace.id];
    const chat = space.chats.find((item) => item.id === space.chatId) ?? space.chats[0];
    const files = useMemo(() => ({ ...project.files, ...space.edits }), [project.files, space.edits]);
    const fileTree = useMemo(() => treeOf(project), [project]);
    // Typing stays quick in a branch of 3 MB: the search runs on the query React has time for.
    const searching = useDeferredValue(query);
    const results = useMemo(() => searchProject(files, searching), [files, searching]);
    const model = models.find((item) => item.id === modelId) ?? models[0];

    // Where the owner is looking, for replies that land later: a reply in the chat on screen is read, any other is unread.
    const seen = useRef({ workspaceId, chatId: chat.id });
    seen.current = { workspaceId, chatId: chat.id };
    const timers = useRef<ReturnType<typeof setTimeout>[]>([]);
    useEffect(() => () => timers.current.forEach(clearTimeout), []);

    const patch = useCallback((id: string, change: (space: Space) => Partial<Space>) => setSpaces((all) => ({ ...all, [id]: { ...all[id], ...change(all[id]) } })), []);
    const here = (change: (space: Space) => Partial<Space>) => patch(workspace.id, change);
    const setChat = (id: string, chatId: string, change: (chat: Chat) => Partial<Chat>) =>
        patch(id, (space) => ({ chats: space.chats.map((item) => (item.id === chatId ? { ...item, ...change(item) } : item)) }));
    /** Opening a chat reads it. */
    const read = (id: string, chatId: string) => setChat(id, chatId, (item) => ({ state: item.state === "unread" ? "idle" : item.state }));

    /** An agent message lands in a chat a moment later, and the chat goes quiet, or unread if the owner looks elsewhere. */
    const later = (id: string, chatId: string, ms: number, message: () => ChatMessage) => {
        timers.current.push(
            setTimeout(() => {
                const onScreen = seen.current.workspaceId === id && seen.current.chatId === chatId;
                setChat(id, chatId, (item) => ({ state: onScreen ? "idle" : "unread", messages: [...item.messages, message()] }));
            }, ms),
        );
    };

    const sendTo = (chatId: string, text: string) => {
        const body = text.trim();
        if (!body) return;
        const id = workspace.id;
        const target = space.chats.find((item) => item.id === chatId);
        if (!target) return;
        const turn = target.messages.filter((message) => message.role === "user").length;
        const message: ChatMessage = { id: `u${Date.now()}`, role: "user", time: new Date().toLocaleTimeString("en-US", { hour: "numeric", minute: "2-digit" }), blocks: [{ type: "text", text: body }] };
        setChat(id, chatId, (item) => ({ state: "working", messages: [...item.messages, message] }));
        later(id, chatId, REPLY_MS, () => fakeReply(project, turn));
    };

    const openFile = (path: string, line?: number) => {
        here((s) => ({
            history: s.activeFile && s.activeFile !== path ? [...s.history, { path: s.activeFile, line: 1 }] : s.history,
            openFiles: s.openFiles.includes(path) ? s.openFiles : [...s.openFiles, path],
            activeFile: path,
        }));
        setCenter("code");
        if (line) setFlash({ path, line, key: Date.now() });
        setOpenKey((key) => key + 1);
    };

    const openSearch = useCallback(() => {
        setSearchOpen(true);
        setSideTab("search");
        setSearchFocusKey((key) => key + 1);
    }, []);

    useEffect(() => {
        const down = (event: KeyboardEvent) => {
            if (event.key === "Meta" || event.key === "Control") setMetaDown(true);
            const mod = event.metaKey || event.ctrlKey;
            if (mod && event.shiftKey && event.key.toLowerCase() === "f") {
                event.preventDefault();
                openSearch();
            }
            if (event.key === "Escape") setSearchOpen(false);
        };
        const up = (event: KeyboardEvent) => {
            if (event.key === "Meta" || event.key === "Control") setMetaDown(false);
        };
        const blur = () => setMetaDown(false);
        window.addEventListener("keydown", down);
        window.addEventListener("keyup", up);
        window.addEventListener("blur", blur);
        return () => {
            window.removeEventListener("keydown", down);
            window.removeEventListener("keyup", up);
            window.removeEventListener("blur", blur);
        };
    }, [openSearch]);

    const ide: Ide = {
        workspace,
        selectWorkspace: (id) => {
            if (!spaces[id]) return;
            setWorkspaceId(id);
            read(id, spaces[id].chatId);
        },
        createWorkspace: (repo) => {
            const from = workspaces.find((item) => item.repo === repo);
            if (!from) throw new Error(`No project is called "${repo}"`);
            const taken = new Set(workspaces.map((item) => item.id));
            const city = cities.find((name) => !taken.has(name)) ?? `${cities[0]}-${workspaces.length}`;
            const base = projectOf(from.id);
            const branch = `bern/${city}`;
            // ponytail: the made-up lists of data.ts take the new workspace in place, so every part of the window sees it until a reload.
            projects[city] = {
                chats: [{ id: `${city}-chat`, title: "New chat", model: model.name, state: "idle", messages: [] }],
                changes: [],
                checks: [],
                terminals: [
                    {
                        id: `${city}-setup`,
                        title: "Setup",
                        host: "home",
                        lines: [
                            { kind: "head", text: "Setup" },
                            { kind: "ok", text: `${branch} from origin/${baseBranches[repo] ?? "main"}` },
                            { kind: "ok", text: "Copied .env, .env.local" },
                            { kind: "ok", text: "Ports 4380 to 4389" },
                        ],
                    },
                ],
                cwd: city,
                files: base.files,
                folders: base.folders,
            };
            workspaces.push({ id: city, title: city[0].toUpperCase() + city.slice(1), repo, branch, status: "in-progress", agent: "idle", added: 0, removed: 0, host: "home", org: workspace.org, updated: "now", preview: "" });
            setSpaces((all) => ({ ...all, [city]: freshSpace(projects[city]) }));
            setWorkspaceId(city);
            setCenter("chat");
            return city;
        },
        resetWorkspace: (id) => {
            if (spaces[id]) patch(id, () => freshSpace(projectOf(id)));
        },
        agentOf: (id) => {
            const states = spaces[id]?.chats.map((item) => item.state) ?? [];
            return loudest.find((state) => states.includes(state)) ?? "idle";
        },
        project,
        files,
        fileTree,
        changes: project.changes,
        checks: project.checks,
        terminals: project.terminals,
        terminalCwd: project.cwd,
        chats: space.chats,
        chat,
        selectChat: (id) => {
            if (!space.chats.some((item) => item.id === id)) return;
            here(() => ({ chatId: id }));
            read(workspace.id, id);
            setCenter("chat");
        },
        newChat: () => {
            const id = `${workspace.id}-chat-${Date.now()}`;
            here((s) => ({ chats: [...s.chats, { id, title: "New chat", model: model.name, state: "idle", messages: [] }], chatId: id }));
            setCenter("chat");
        },
        draft,
        setDraft,
        send: () => {
            sendTo(chat.id, draft);
            if (draft.trim()) setDraft("");
        },
        sendTo,
        openKey,
        approval: space.approval,
        answerApproval: (answer) => {
            const id = workspace.id;
            const asking = space.chats.find((item) => item.state === "needs-you" && item.messages.some((message) => message.blocks.some((block) => block.type === "approval")));
            here(() => ({ approval: answer }));
            if (!asking) return;
            const block = asking.messages.flatMap((message) => message.blocks).find((item): item is Extract<ChatBlock, { type: "approval" }> => item.type === "approval");
            const host = block ? hosts[block.host].name : "this Mac";
            const time = () => new Date().toLocaleTimeString("en-US", { hour: "numeric", minute: "2-digit" });
            if (answer === "denied") {
                setChat(id, asking.id, () => ({ state: "working" }));
                later(id, asking.id, 900, () => ({ id: `a${Date.now()}`, role: "agent", time: time(), blocks: [{ type: "text", text: "Okay, I did not run it. Tell me when you want me to." }] }));
                return;
            }
            setChat(id, asking.id, () => ({ state: "working" }));
            later(id, asking.id, 1800, () => ({
                id: `a${Date.now()}`,
                role: "agent",
                time: time(),
                seconds: 4,
                blocks: [
                    { type: "tools", summary: "Ran the command", calls: [{ kind: "bash", command: block?.command ?? "", result: "Ready in 1.8s", ok: true, seconds: 1.8 }] },
                    { type: "text", text: `It runs on ${host} now.${answer === "always" ? ` I will not ask again for this command on ${host}.` : ""}` },
                ],
            }));
        },
        openTools,
        toggleTools: (key) => setOpenTools((set) => toggled(set, key)),
        model,
        setModel: setModelId,
        effort,
        setEffort,
        openFiles: space.openFiles,
        activeFile: space.activeFile,
        openFile,
        writeFile: (path, text) => here((s) => ({ edits: { ...s.edits, [path]: text } })),
        closeFile: (path) =>
            here((s) => {
                const rest = s.openFiles.filter((item) => item !== path);
                return { openFiles: rest, activeFile: s.activeFile === path ? (rest.at(-1) ?? null) : s.activeFile };
            }),
        flash,
        canGoBack: space.history.length > 0,
        goBack: () => {
            const last = space.history.at(-1);
            if (!last) return;
            here((s) => ({ history: s.history.slice(0, -1), openFiles: s.openFiles.includes(last.path) ? s.openFiles : [...s.openFiles, last.path], activeFile: last.path }));
            setCenter("code");
            setOpenKey((key) => key + 1);
        },
        metaDown,
        center,
        setCenter,
        sideTab,
        setSideTab,
        expanded: space.expanded,
        toggleFolder: (path) => here((s) => ({ expanded: toggled(s.expanded, path) })),
        selectedChange: project.changes.some((item) => item.path === space.selectedChange) ? space.selectedChange : (project.changes[0]?.path ?? ""),
        setSelectedChange: (path) => here(() => ({ selectedChange: path })),
        searchOpen,
        openSearch,
        closeSearch: () => setSearchOpen(false),
        query,
        setQuery,
        results,
        resultCount: results.reduce((sum, file) => sum + file.matches.reduce((n, match) => n + match.ranges.length, 0), 0),
        searchFocusKey,
        terminalId: space.terminalId,
        setTerminalId: (id) => here(() => ({ terminalId: id })),
    };

    return <IdeContext.Provider value={ide}>{children}</IdeContext.Provider>;
}
