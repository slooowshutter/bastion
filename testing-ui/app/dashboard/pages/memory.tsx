"use client";

// Memory: one memory of the owner's rules, facts, decisions, briefs and ideas, that Chief and every agent can search
// (TODO.md, section 32). The page is affectUI's screen "Agent / Memory", in the Dashboard's tab instead of its own app:
// the memories by kind, a search that filters them, the memory in front with where it came from and which agents used
// it, its words edited in place, Forget with an undo, and what an agent guessed waiting for a yes.
// While the page is open the agents at work recall memories: the row lights up and its count goes up.

import { useEffect, useRef, useState } from "react";
import { AgentMemoryScreen, type AgentMemory, type MemoryLabels } from "@/components/ui/agent-memory";
import { say } from "../../data-area/kit";
import { setDashboardPage } from "../index";
import { column } from "../kit";
import { toReal, useDashboard } from "../state";
import { kinds, recalls, startMemories, type Memory } from "./memory.data";
import "./memory.css";
import "./flat-shell.css";

/** The screen's words, in the app's: rules come first and apply everywhere, a memory that waits was guessed by an agent. */
const labels: MemoryLabels = {
    saved: "Saved",
    review: "Guessed",
    reviewShort: "Guessed",
    aboutYou: "Rules",
    everywhere: "Rules",
    appliesTo: "Kind",
    moved: "Moved to {where}",
    rememberPlaceholder: "Tell Chief something to remember…",
    search: "Search the memory",
    reviewNote: "An agent guessed this. No agent uses it until you keep it.",
    kept: "Kept. Every agent uses it from now on",
    emptyText: "What you tell an agent, decide in Needs you or say in a chat shows up here.",
    reviewEmptyTitle: "No guess waits",
    reviewEmptyText: "What an agent guesses about you waits here until you keep it.",
    noMatchText: "Try other words, or show everything.",
    fromThread: "From a chat",
    fromTold: "You said it",
    colThread: "Chat",
    byThread: "You, in a chat",
    byDecision: "You, in Needs you",
    byTold: "You, to Chief",
};

/** The screen sits in affectUI's app shell, whose own search opens on Cmd-K. The Dashboard has no such search: the key stays quiet. */
function useQuietShellSearch() {
    useEffect(() => {
        const quiet = (event: KeyboardEvent) => {
            if ((event.metaKey || event.ctrlKey) && event.key.toLowerCase() === "k") event.stopImmediatePropagation();
        };
        document.addEventListener("keydown", quiet, true);
        return () => document.removeEventListener("keydown", quiet, true);
    }, []);
}

export function Page() {
    const dash = useDashboard();
    const [list, setList] = useState<Memory[]>(() => startMemories(toReal));
    useQuietShellSearch();

    // Who works right now, for the timer below.
    const agents = useRef(dash.byId);
    agents.current = dash.byId;
    useEffect(() => {
        if (window.matchMedia("(prefers-reduced-motion: reduce)").matches) return;
        let next = 0;
        const id = setInterval(() => {
            // The next memory an agent at work recalls. An agent that was stopped recalls nothing.
            for (let tries = 0; tries < recalls.length; tries++) {
                const recall = recalls[next++ % recalls.length];
                if (agents.current.get(recall.agent)?.status !== "running") continue;
                const at = Date.now();
                setList((all) => all.map((item) => (item.id === recall.memory && !item.review ? { ...item, uses: (item.uses ?? 0) + 1, usedAt: at, usedIn: [{ task: recall.who, how: recall.how, at }, ...(item.usedIn ?? [])].slice(0, 6) } : item)));
                return;
            }
        }, 7000);
        return () => clearInterval(id);
    }, []);

    const openSource = (memory: AgentMemory) => {
        if (memory.source.kind === "decision") return setDashboardPage("needs-you");
        if (memory.source.kind === "file") return say(`Opened ${memory.source.file}`);
        const workspace = list.find((item) => item.id === memory.id)?.workspace;
        if (workspace) dash.open(workspace);
        else say("Opened your chat with Chief");
    };

    return (
        <div data-dashboard-page="memory" className="@container h-full overflow-hidden">
            <div className={`${column} h-full pb-1`}>
                <div data-demo="memory-list" className="h-full">
                    <AgentMemoryScreen
                        memories={list}
                        projects={[...kinds]}
                        defaultSelected="quality"
                        labels={labels}
                        onChange={(memory) => setList((all) => all.map((item) => (item.id === memory.id ? { ...item, ...memory } : item)))}
                        onCreate={(memory) => setList((all) => [memory, ...all])}
                        onKeep={(id) => setList((all) => all.map((item) => (item.id === id ? { ...item, review: false } : item)))}
                        onForget={(id) => setList((all) => all.filter((item) => item.id !== id))}
                        onRestore={(memory, at) => setList((all) => (all.some((item) => item.id === memory.id) ? all : [...all.slice(0, Math.max(0, at)), memory, ...all.slice(Math.max(0, at))]))}
                        onOpenSource={openSource}
                    />
                </div>
            </div>
        </div>
    );
}
