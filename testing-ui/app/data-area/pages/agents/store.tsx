"use client";

// The state of the page, shared by its five variants: what sits in the composer, what was sent, the answers to the
// agents' queries, the chat in front, the source in view, and where the rows of fight_members come from.

import { createContext, useCallback, useContext, useMemo, useState } from "react";
import { agentTags, type AgentTag } from "../../data";
import { clearAgentTags, removeAgentTag, useAgentTags } from "../../kit";
import { sourceIds, type Answer, type ApprovalId, type ChatId, type Message, type RowsFrom, type SourceId } from "./logic";

export const pageStates = ["production", "warehouse", "production-query", "allowed", "denied", "sent", "all-tags", ...sourceIds];

type Store = {
    composer: AgentTag[];
    removeTag: (label: string) => void;
    sent: Record<ChatId, Message[]>;
    working: Record<ChatId, boolean>;
    send: (chat: ChatId, text: string) => void;
    answers: Record<ApprovalId, Answer>;
    answer: (id: ApprovalId, answer: Exclude<Answer, "pending">) => void;
    chat: ChatId;
    setChat: (chat: ChatId) => void;
    selected: SourceId;
    select: (id: SourceId) => void;
    rowsFrom: RowsFrom;
    setRowsFrom: (from: RowsFrom) => void;
    /** The state asked in the URL, for the variants that open something by themselves (the Production warning). */
    shot: string | null;
};

const Context = createContext<Store | null>(null);
export function useStore(): Store {
    const store = useContext(Context);
    if (!store) throw new Error("useStore outside the agents page");
    return store;
}

const byKind = (kind: AgentTag["kind"]) => agentTags.find((tag) => tag.kind === kind) as AgentTag;
const clock = () => new Date().toLocaleTimeString("en-US", { hour: "numeric", minute: "2-digit" });

export function StoreProvider({ state, children }: { state: string | null; children: React.ReactNode }) {
    // The owner had already put two tags in the composer. They live here, not in the kit, so the page opens without a toast.
    const [seeds, setSeeds] = useState<AgentTag[]>(() => (state === "all-tags" ? agentTags : state === "sent" ? [] : [byKind("structure"), byKind("rows")]));
    const kitTags = useAgentTags();
    // A tag sent again replaces the one of the same name: the Production rows take the place of the Local ones.
    const composer = useMemo(() => [...seeds.filter((seed) => !kitTags.some((tag) => tag.label === seed.label)), ...kitTags], [seeds, kitTags]);
    const [sent, setSent] = useState<Record<ChatId, Message[]>>(() => ({
        strava:
            state === "sent"
                ? [{ id: "sent-shot", role: "user", time: "6:41 PM", tags: [byKind("structure"), byKind("rows")], blocks: [{ type: "text", text: "Same question for fights: a fight with 20 members shows only 12 in the standings. Why?" }] }]
                : [],
        admin: [],
    }));
    const [working, setWorking] = useState<Record<ChatId, boolean>>({ strava: state === "sent", admin: false });
    const [answers, setAnswers] = useState<Record<ApprovalId, Answer>>(() => ({
        local: state === "production-query" || state === "allowed" || state === "sent" ? "allowed" : state === "denied" ? "denied" : "pending",
        production: state === "allowed" ? "allowed" : "pending",
        warehouse: "pending",
    }));
    const [chat, setChat] = useState<ChatId>(state === "warehouse" || state === "chart" ? "admin" : "strava");
    const [selected, select] = useState<SourceId>(sourceIds.includes(state as SourceId) ? (state as SourceId) : state === "production" ? "rows" : "job");
    const [rowsFrom, setRowsFrom] = useState<RowsFrom>(state === "production" ? "production" : "local");

    // The kit's tags are shared with the dock's composer: when this page sends them, they leave it too.
    const removeTag = useCallback((label: string) => {
        setSeeds((list) => list.filter((tag) => tag.label !== label));
        removeAgentTag(label);
    }, []);
    const send = useCallback(
        (target: ChatId, text: string) => {
            const body = text.trim();
            if (!body && composer.length === 0) return;
            const message: Message = { id: `sent-${Date.now()}`, role: "user", time: clock(), tags: composer.length ? composer : undefined, blocks: body ? [{ type: "text", text: body }] : [] };
            setSent((all) => ({ ...all, [target]: [...all[target], message] }));
            setWorking((all) => ({ ...all, [target]: true }));
            setSeeds([]);
            clearAgentTags();
        },
        [composer],
    );
    const answer = useCallback((id: ApprovalId, value: Exclude<Answer, "pending">) => setAnswers((all) => ({ ...all, [id]: value })), []);

    const value = useMemo<Store>(
        () => ({ composer, removeTag, sent, working, send, answers, answer, chat, setChat, selected, select, rowsFrom, setRowsFrom, shot: state }),
        [composer, removeTag, sent, working, send, answers, answer, chat, selected, rowsFrom, state],
    );
    return <Context.Provider value={value}>{children}</Context.Provider>;
}
