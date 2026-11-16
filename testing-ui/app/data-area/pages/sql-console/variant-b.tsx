"use client";

// B, Notebook: every run stays on the page with its answer, newest at the bottom, like the messages of a chat. The
// editor waits at the bottom in a box shaped like the chat's composer, its menu opening upward. History is the scroll.

import { ArrowUp, Square } from "lucide-react";
import { useEffect, useRef } from "react";
import { standings } from "./presets";
import { fmt, g, hues, mono } from "../../kit";
import { SqlEditor, SqlText, type ConsoleState, type HistoryItem } from "./console";
import { AskPanel, ConnectionTitle, CostLine, DialectMenu, Facts, PlanView, ResultActions, ResultBody, RunningLine } from "./output";

const column = "mx-auto w-full max-w-[940px] px-6";

function Cell({ item, c, expanded }: { item: HistoryItem; c: ConsoleState; expanded: boolean }) {
    const showsPlan = expanded && c.pane === "plan" && c.plan;
    return (
        <article className={expanded ? "py-3" : "py-2"}>
            <div className="mb-1.5 flex items-baseline gap-3 text-[12.5px] tabular-nums" style={{ color: g.mute }}>
                <span style={{ color: expanded ? g.soft : g.mute }}>{item.ranAt}</span>
                {item.by === "agent" ? (
                    <span className="rounded-[5px] px-1.5 py-[1px] text-[11.5px]" style={{ background: "rgba(201,166,232,0.12)", color: hues[3] }}>
                        Agent
                    </span>
                ) : null}
                <span className="flex-1" />
                {item.error ? <span style={{ color: g.red }}>{item.error}</span> : expanded && c.shown && !showsPlan ? <Facts shown={c.shown} /> : <span>{item.rows === null ? "" : `${fmt.int(item.rows)} ${item.rows === 1 ? "row" : "rows"}, `}{fmt.ms(item.ms)}</span>}
            </div>
            <button
                type="button"
                onClick={() => c.place(item.sql)}
                title="Put it in the editor"
                className="block w-full rounded-[10px] px-3.5 py-2.5 text-left transition-colors duration-150 hover:bg-white/[0.05]"
                style={{ background: "rgba(255,255,255,0.03)" }}
            >
                <code className={`${mono} block overflow-hidden whitespace-pre-wrap break-words text-[12.5px] leading-[20px]`}>
                    <SqlText text={expanded ? item.sql : item.sql.split("\n").slice(0, 3).join("\n")} dialect="postgres" />
                </code>
            </button>
            {expanded ? (
                <div className="mt-2.5 overflow-hidden rounded-[12px]" style={{ boxShadow: `inset 0 0 0 1px ${g.line}` }}>
                    {showsPlan ? (
                        <div className="max-h-[420px] overflow-auto">
                            <PlanView c={c} />
                        </div>
                    ) : (
                        <>
                            <div className="flex h-10 items-center gap-2 px-3">
                                <span className="text-[12.5px]" style={{ color: g.mute }}>
                                    {c.shown?.outcome.kind === "rows" ? "Rows" : c.shown?.outcome.kind === "error" ? "Postgres said" : "Result"}
                                </span>
                                <span className="flex-1" />
                                <ResultActions c={c} />
                            </div>
                            <div className="h-[min(340px,40vh)]">
                                <ResultBody c={c} />
                            </div>
                        </>
                    )}
                </div>
            ) : null}
        </article>
    );
}

export function VariantB({ c }: { c: ConsoleState }) {
    const scroller = useRef<HTMLDivElement>(null);
    // The query that ran last is already a cell: the composer keeps only the draft.
    const { trimRan, history } = c;
    useEffect(() => {
        if (history[0]?.sql === standings) trimRan(standings);
    }, [history, trimRan]);
    const ordered = [...c.history].reverse();
    const latest = c.history[0]?.id;
    // The newest cell in view after each run; the oldest when the history is asked for.
    useEffect(() => {
        const element = scroller.current;
        if (!element) return;
        element.scrollTop = c.pane === "history" ? 0 : element.scrollHeight;
    }, [latest, c.pane, c.running]);
    return (
        <div className="flex h-full flex-col">
            <header className="flex h-12 shrink-0 items-center gap-3 px-5">
                <ConnectionTitle c={c} />
                <span className="flex-1" />
                <span className="text-[12.5px]" style={{ color: g.mute }}>
                    {c.runsHere ? `${c.history.length} runs` : null}
                </span>
            </header>
            <div ref={scroller} className="min-h-0 flex-1 overflow-y-auto [scrollbar-width:thin]" style={{ maskImage: "linear-gradient(to bottom, transparent, #000 18px)" }}>
                {c.runsHere ? (
                    <div className={`${column} pb-4 pt-2`}>
                        {ordered.map((item) => (
                            <Cell key={item.id} item={item} c={c} expanded={item.id === latest && !c.running} />
                        ))}
                        {c.running ? (
                            <article className="py-3">
                                <div className="mb-1.5 text-[12.5px]">
                                    <RunningLine c={c} />
                                </div>
                                <div className="rounded-[10px] px-3.5 py-2.5" style={{ background: "rgba(242,166,90,0.06)", boxShadow: "inset 0 0 0 1px rgba(242,166,90,0.18)" }}>
                                    <code className={`${mono} block whitespace-pre-wrap text-[12.5px] leading-[20px]`}>
                                        <SqlText text={c.running.sql} dialect="postgres" />
                                    </code>
                                </div>
                            </article>
                        ) : null}
                    </div>
                ) : (
                    <div className={`${column} h-full pt-2`}>
                        <ResultBody c={c} />
                    </div>
                )}
            </div>
            <div className={`${column} shrink-0 pb-4`}>
                <AskPanel c={c} className="mb-2" />
                <div className="rounded-[14px] shadow-[0_0_0_1px_rgba(255,255,255,0.05),0_20px_40px_-28px_rgba(8,8,6,0.9)] transition-shadow duration-150 focus-within:shadow-[0_0_0_1px_rgba(255,255,255,0.16),0_20px_40px_-28px_rgba(8,8,6,0.9)]" style={{ background: g.raised }}>
                    <SqlEditor c={c} composer grow numbers={false} size={13} leading={21} padX={16} padY={12} minLines={3} maxLines={12} placeholder="SELECT, or ask in words with ⌘K" />
                    <CostLine c={c} className="px-4 pb-1" />
                    <div className="flex items-center gap-0.5 px-1.5 pb-1.5 pt-0.5">
                        <DialectMenu c={c} />
                        <button type="button" disabled={!c.runsHere} onClick={c.openAsk} className="flex h-7 items-center rounded-lg px-2 text-[12.5px] transition-colors duration-150 hover:bg-white/[0.06] hover:text-[var(--text)] disabled:opacity-40" style={{ color: g.soft }}>
                            Ask in words
                        </button>
                        <button type="button" disabled={!c.runsHere || !c.statement || !!c.running} onClick={() => c.runNow(true, undefined, true)} className="flex h-7 items-center rounded-lg px-2 text-[12.5px] transition-colors duration-150 hover:bg-white/[0.06] hover:text-[var(--text)] disabled:opacity-40" style={{ color: g.soft }}>
                            Explain
                        </button>
                        <span className="ml-auto mr-2 truncate text-[12px]" style={{ color: g.mute }}>
                            {c.runsHere ? (c.running ? "Esc or ⌘. stops it" : "⌘↩ runs the statement under the caret") : "Nothing runs in a preview"}
                        </span>
                        <button
                            type="button"
                            onClick={() => (c.running ? c.stop() : c.runNow(false, undefined, true))}
                            disabled={!c.runsHere || (!c.statement && !c.running)}
                            aria-label={c.running ? "Stop" : "Run"}
                            title={c.running ? "Stop (⌘.)" : "Run (⌘↩)"}
                            className="flex size-7 shrink-0 items-center justify-center rounded-full transition-colors duration-150 disabled:opacity-40"
                            style={{ background: c.running ? "rgba(229,133,123,0.2)" : c.runsHere && c.statement ? g.text : "rgba(255,255,255,0.07)", color: c.running ? "#F1A79F" : c.runsHere && c.statement ? g.ink : g.mute }}
                        >
                            {c.running ? <Square size={11} strokeWidth={2.2} fill="currentColor" /> : <ArrowUp size={15} strokeWidth={2} />}
                        </button>
                    </div>
                </div>
            </div>
        </div>
    );
}

