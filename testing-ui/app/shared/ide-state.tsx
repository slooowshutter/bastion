"use client";

import { createContext, useCallback, useContext, useEffect, useMemo, useState } from "react";
import {
    activeWorkspaceId,
    chats as seedChats,
    defaultExpanded,
    models,
    terminals,
    workspaces,
    type Chat,
    type ChatMessage,
    type Effort,
    type Model,
    type Workspace,
} from "./data";
import { searchProject, type SearchFileResult } from "./code";

export type CenterView = "chat" | "code";
export type SideTab = "files" | "changes" | "checks" | "search";
export type ApprovalAnswer = "pending" | "allowed" | "always" | "denied";
export type Flash = { path: string; line: number; key: number };

export type Ide = {
    // Workspaces
    workspace: Workspace;
    selectWorkspace: (id: string) => void;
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

const IdeContext = createContext<Ide | null>(null);

export function useIde(): Ide {
    const ide = useContext(IdeContext);
    if (!ide) throw new Error("useIde must be used inside IdeProvider");
    return ide;
}

export function IdeProvider({ children }: { children: React.ReactNode }) {
    const [workspaceId, setWorkspaceId] = useState(activeWorkspaceId);
    const [chatList, setChatList] = useState<Chat[]>(seedChats);
    const [chatId, setChatId] = useState(seedChats[0].id);
    const [draft, setDraft] = useState("");
    const [approval, setApproval] = useState<ApprovalAnswer>("pending");
    const [openTools, setOpenTools] = useState<Set<string>>(new Set());
    const [modelId, setModelId] = useState(models[0].id);
    const [effort, setEffort] = useState<Effort>("Extra high");
    const [openFiles, setOpenFiles] = useState<string[]>(["web/lib/scoring/score-fight.ts"]);
    const [activeFile, setActiveFile] = useState<string | null>("web/lib/scoring/score-fight.ts");
    const [flash, setFlash] = useState<Flash | null>(null);
    const [history, setHistory] = useState<{ path: string; line: number }[]>([]);
    const [metaDown, setMetaDown] = useState(false);
    const [center, setCenter] = useState<CenterView>("chat");
    const [sideTab, setSideTab] = useState<SideTab>("changes");
    const [expanded, setExpanded] = useState<Set<string>>(new Set(defaultExpanded));
    const [selectedChange, setSelectedChange] = useState("web/lib/scoring/score-fight.ts");
    const [searchOpen, setSearchOpen] = useState(false);
    const [query, setQuery] = useState("competitionRank");
    const [searchFocusKey, setSearchFocusKey] = useState(0);
    const [terminalId, setTerminalId] = useState(terminals[0].id);
    const [openKey, setOpenKey] = useState(0);

    const workspace = workspaces.find((item) => item.id === workspaceId) ?? workspaces[0];
    const chat = chatList.find((item) => item.id === chatId) ?? chatList[0];
    const results = useMemo(() => searchProject(query), [query]);

    const openFile = useCallback(
        (path: string, line?: number) => {
            if (activeFile && activeFile !== path) setHistory((stack) => [...stack, { path: activeFile, line: 1 }]);
            setOpenFiles((files) => (files.includes(path) ? files : [...files, path]));
            setActiveFile(path);
            setCenter("code");
            if (line) setFlash({ path, line, key: Date.now() });
            setOpenKey((key) => key + 1);
        },
        [activeFile],
    );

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
        selectWorkspace: setWorkspaceId,
        chats: chatList,
        chat,
        selectChat: (id) => {
            setChatId(id);
            setCenter("chat");
        },
        newChat: () => {
            const id = `chat-${chatList.length + 1}`;
            setChatList((list) => [...list, { id, title: "New chat", model: models[0].name, state: "idle", messages: [] }]);
            setChatId(id);
            setCenter("chat");
        },
        draft,
        setDraft,
        send: () => {
            const text = draft.trim();
            if (!text) return;
            const message: ChatMessage = { id: `u${Date.now()}`, role: "user", time: "now", blocks: [{ type: "text", text }] };
            setChatList((list) => list.map((item) => (item.id === chat.id ? { ...item, state: "working", messages: [...item.messages, message] } : item)));
            setDraft("");
        },
        sendTo: (chatId, text) => {
            const body = text.trim();
            if (!body) return;
            const message: ChatMessage = { id: `u${Date.now()}`, role: "user", time: "now", blocks: [{ type: "text", text: body }] };
            setChatList((list) => list.map((item) => (item.id === chatId ? { ...item, state: "working", messages: [...item.messages, message] } : item)));
        },
        openKey,
        approval,
        answerApproval: setApproval,
        openTools,
        toggleTools: (key) =>
            setOpenTools((set) => {
                const next = new Set(set);
                if (next.has(key)) next.delete(key);
                else next.add(key);
                return next;
            }),
        model: models.find((item) => item.id === modelId) ?? models[0],
        setModel: setModelId,
        effort,
        setEffort,
        openFiles,
        activeFile,
        openFile,
        closeFile: (path) => {
            const rest = openFiles.filter((item) => item !== path);
            setOpenFiles(rest);
            if (activeFile === path) setActiveFile(rest.at(-1) ?? null);
        },
        flash,
        canGoBack: history.length > 0,
        goBack: () => {
            const last = history.at(-1);
            if (!last) return;
            setHistory((stack) => stack.slice(0, -1));
            setOpenFiles((files) => (files.includes(last.path) ? files : [...files, last.path]));
            setActiveFile(last.path);
            setCenter("code");
            setOpenKey((key) => key + 1);
        },
        metaDown,
        center,
        setCenter,
        sideTab,
        setSideTab,
        expanded,
        toggleFolder: (path) =>
            setExpanded((set) => {
                const next = new Set(set);
                if (next.has(path)) next.delete(path);
                else next.add(path);
                return next;
            }),
        selectedChange,
        setSelectedChange,
        searchOpen,
        openSearch,
        closeSearch: () => setSearchOpen(false),
        query,
        setQuery,
        results,
        resultCount: results.reduce((sum, file) => sum + file.matches.reduce((n, match) => n + match.ranges.length, 0), 0),
        searchFocusKey,
        terminalId,
        setTerminalId,
    };

    return <IdeContext.Provider value={ide}>{children}</IdeContext.Provider>;
}
