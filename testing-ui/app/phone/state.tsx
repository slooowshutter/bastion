"use client";

// What the owner does on the phone, shared by every design of /phone so each one acts the same:
// archive (with undo), pin, mark read, approve, send, stop, a new chat, a new workspace, the model and effort.
// It lives in memory: a reload starts over.

import { createContext, useCallback, useContext, useMemo, useRef, useState } from "react";
import { chatBlocks, stateOrder, workspaces as seed, type AgentState, type Block, type Chat, type MachineId, type Workspace } from "./data";

type Phone = {
    workspaces: Workspace[];
    /** Not archived, pinned first, then by urgency, then the newest. */
    active: Workspace[];
    archived: Workspace[];
    needsYou: Workspace[];
    workspace: (id: string) => Workspace | undefined;
    blocks: (chatId: string) => Block[];
    archive: (id: string) => void;
    unarchive: (id: string) => void;
    /** The last archive, for a toast with Undo. Cleared after 4 seconds. */
    lastArchived: Workspace | null;
    undoArchive: () => void;
    togglePin: (id: string) => void;
    markRead: (id: string) => void;
    answer: (chatId: string, approvalId: string, allow: boolean) => void;
    send: (chatId: string, text: string) => void;
    stop: (chatId: string) => void;
    newChat: (workspaceId: string) => Chat;
    newWorkspace: (input: { name: string; project: string; machine: MachineId; prompt: string }) => Workspace;
    setChoice: (chatId: string, choice: { model?: string; effort?: string }) => void;
    chatOf: (chatId: string) => { workspace: Workspace; chat: Chat } | undefined;
};

const Ctx = createContext<Phone | null>(null);

const worst = (chats: Chat[]): AgentState => stateOrder.find((s) => chats.some((c) => c.state === s)) ?? "idle";
const time = () => new Date().toLocaleTimeString("en-US", { hour: "numeric", minute: "2-digit" });

export function PhoneProvider({ children }: { children: React.ReactNode }) {
    const [list, setList] = useState<Workspace[]>(seed);
    const [extra, setExtra] = useState<Record<string, Block[]>>({});
    const [lastArchived, setLastArchived] = useState<Workspace | null>(null);
    const timer = useRef<ReturnType<typeof setTimeout> | null>(null);

    const edit = useCallback((id: string, change: (w: Workspace) => Workspace) => setList((all) => all.map((w) => (w.id === id ? change(w) : w))), []);
    const editChat = useCallback(
        (chatId: string, change: (c: Chat) => Chat) =>
            setList((all) =>
                all.map((w) => {
                    if (!w.chats.some((c) => c.id === chatId)) return w;
                    const chats = w.chats.map((c) => (c.id === chatId ? change(c) : c));
                    const state = worst(chats);
                    const first = chats.find((c) => c.state === state);
                    return { ...w, chats, state, detail: first?.preview ?? w.detail };
                }),
            ),
        [],
    );
    const push = useCallback((chatId: string, block: Block) => setExtra((all) => ({ ...all, [chatId]: [...(all[chatId] ?? chatBlocks(chatId)), block] })), []);
    const blocks = useCallback((chatId: string) => extra[chatId] ?? chatBlocks(chatId), [extra]);

    const value = useMemo<Phone>(() => {
        const live = list.filter((w) => !w.archived);
        const active = [...live].sort(
            (a, b) => Number(!!b.pinned) - Number(!!a.pinned) || stateOrder.indexOf(a.state) - stateOrder.indexOf(b.state) || a.ageMinutes - b.ageMinutes,
        );
        const chatOf = (chatId: string) => {
            for (const w of list) {
                const c = w.chats.find((x) => x.id === chatId);
                if (c) return { workspace: w, chat: c };
            }
        };
        return {
            workspaces: list,
            active,
            archived: list.filter((w) => w.archived),
            needsYou: active.filter((w) => w.state === "needs-you" || w.state === "failed"),
            workspace: (id) => list.find((w) => w.id === id),
            blocks,
            chatOf,
            archive: (id) => {
                const w = list.find((x) => x.id === id);
                edit(id, (x) => ({ ...x, archived: true, pinned: false }));
                setLastArchived(w ?? null);
                if (timer.current) clearTimeout(timer.current);
                timer.current = setTimeout(() => setLastArchived(null), 4000);
            },
            unarchive: (id) => edit(id, (x) => ({ ...x, archived: false })),
            lastArchived,
            undoArchive: () => {
                if (lastArchived) edit(lastArchived.id, () => lastArchived);
                setLastArchived(null);
            },
            togglePin: (id) => edit(id, (x) => ({ ...x, pinned: !x.pinned })),
            markRead: (id) =>
                edit(id, (x) => {
                    const chats = x.chats.map((c) => (c.state === "unread" ? { ...c, state: "idle" as const } : c));
                    return { ...x, chats, state: worst(chats) };
                }),
            answer: (chatId, approvalId, allow) => {
                setExtra((all) => {
                    const current = all[chatId] ?? chatBlocks(chatId);
                    const next = current.map((b) => (b.kind === "approval" && b.approval.id === approvalId ? { ...b, approval: { ...b.approval, status: allow ? ("allowed" as const) : ("denied" as const) } } : b));
                    const reply: Block = allow
                        ? { kind: "tools", id: `run-${Date.now()}`, summary: "Ran npm run dev -- --port 3000", took: "3s", steps: [{ id: "r", kind: "bash", title: "Ran", target: "npm run dev -- --port 3000", output: ["▲ Next.js 15.5", "- Local: http://localhost:3000", "- Network: http://home-mac:3000", "✓ Ready in 1.8s"], status: "done" }] }
                        : { kind: "agent", id: `deny-${Date.now()}`, text: "Okay, I won't start it. Tell me when you want to check the page." };
                    const after: Block[] = allow ? [reply, { kind: "agent", id: `ok-${Date.now()}`, text: "The web app runs. Open `http://home-mac:3000/fight` on your phone." }] : [reply];
                    return { ...all, [chatId]: [...next, ...after] };
                });
                editChat(chatId, (c) => ({ ...c, state: "idle", preview: allow ? "The web app runs on port 3000." : "Did not start the web app." }));
            },
            send: (chatId, text) => {
                push(chatId, { kind: "user", id: `u-${Date.now()}`, text, time: time() });
                editChat(chatId, (c) => ({ ...c, state: "working", preview: "Thinking…", age: "now" }));
                setTimeout(() => push(chatId, { kind: "thinking", id: `w-${Date.now()}`, text: "Reading the code" }), 400);
                setTimeout(() => {
                    setExtra((all) => {
                        const current = (all[chatId] ?? []).filter((b) => b.kind !== "thinking");
                        return {
                            ...all,
                            [chatId]: [
                                ...current,
                                { kind: "tools", id: `t-${Date.now()}`, summary: "Read 2 files", took: "6s", steps: [{ id: "x", kind: "read", title: "Read", target: "score-fight.ts", status: "done" }, { id: "y", kind: "read", title: "Read", target: "route.ts", status: "done" }] },
                                { kind: "agent", id: `a-${Date.now()}`, text: `On it. I'll ${text.toLowerCase().replace(/[.!?]$/, "")} and tell you when it's done.` },
                            ],
                        };
                    });
                    editChat(chatId, (c) => ({ ...c, state: "idle", preview: "On it." }));
                }, 2200);
            },
            stop: (chatId) => {
                setExtra((all) => ({ ...all, [chatId]: [...(all[chatId] ?? chatBlocks(chatId)).filter((b) => b.kind !== "thinking"), { kind: "agent", id: `s-${Date.now()}`, text: "Stopped." }] }));
                editChat(chatId, (c) => ({ ...c, state: "idle", preview: "Stopped." }));
            },
            newChat: (workspaceId) => {
                const made: Chat = { id: `c-new-${Date.now()}`, title: "New chat", state: "idle", model: "Opus 5.5", effort: "High", preview: "", age: "now" };
                edit(workspaceId, (w) => ({ ...w, chats: [made, ...w.chats] }));
                setExtra((all) => ({ ...all, [made.id]: [] }));
                return made;
            },
            newWorkspace: ({ name, project, machine, prompt }) => {
                const slug = name.toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-|-$/g, "") || "new-workspace";
                const first: Chat = { id: `c-ws-${Date.now()}`, title: name, state: prompt ? "working" : "idle", model: "Opus 5.5", effort: "High", preview: prompt ? "Thinking…" : "", age: "now" };
                const made: Workspace = { id: `ws-${Date.now()}`, name, branch: `bern/${slug}`, project, group: "in-progress", state: first.state, detail: prompt || "New workspace", age: "now", ageMinutes: 0, added: 0, removed: 0, machine, chats: [first] };
                setList((all) => [made, ...all]);
                setExtra((all) => ({ ...all, [first.id]: prompt ? [{ kind: "user", id: "u0", text: prompt, time: time() }, { kind: "thinking", id: "w0", text: "Setting up the workspace" }] : [] }));
                if (prompt)
                    setTimeout(() => {
                        setExtra((all) => ({ ...all, [first.id]: [...(all[first.id] ?? []).filter((b) => b.kind !== "thinking"), { kind: "agent", id: `a0-${Date.now()}`, text: `The workspace is ready on \`${made.branch}\`. I'm starting now.` }] }));
                        setList((all) => all.map((w) => (w.id === made.id ? { ...w, state: "unread", detail: "The workspace is ready.", chats: w.chats.map((c) => ({ ...c, state: "unread" as const, preview: "The workspace is ready." })) } : w)));
                    }, 2600);
                return made;
            },
            setChoice: (chatId, choice) => editChat(chatId, (c) => ({ ...c, ...choice })),
        };
    }, [list, blocks, edit, editChat, push, lastArchived]);

    return <Ctx.Provider value={value}>{children}</Ctx.Provider>;
}

export function usePhone(): Phone {
    const value = useContext(Ctx);
    if (!value) throw new Error("usePhone needs a PhoneProvider above it");
    return value;
}
