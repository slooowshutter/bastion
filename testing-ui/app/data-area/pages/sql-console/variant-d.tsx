"use client";

// D, Focus: only the query, on a quiet page, in a column that reads like a document. The answer rises as a sheet
// from the bottom when a statement runs, and folds into one line while you type. "Ask in words" opens like the
// command palette. The controls wait for the keys, named once along the bottom.

import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import { ChevronDown, ChevronUp } from "lucide-react";
import { useEffect, useRef, useState } from "react";
import { ease, floatShadow, g, IconButton, Segmented } from "../../kit";
import { SqlEditor, type ConsoleState } from "./console";
import { AskPanel, ConnectionTitle, CostLine, DialectMenu, Facts, HistoryList, Keys, PlanView, ResultActions, ResultBody, RunningLine } from "./output";
import { paneOptions } from "./panes";

export function VariantD({ c }: { c: ConsoleState }) {
    const reduced = useReducedMotion();
    const [open, setOpen] = useState(!c.menuVisible && !!(c.shown || c.plan || c.pane !== "results" || c.running));
    // The sheet folds when typing starts, and rises when a run starts or ends.
    const typed = useRef(c.text);
    useEffect(() => {
        if (typed.current !== c.text) setOpen(false);
        typed.current = c.text;
    }, [c.text]);
    useEffect(() => {
        if (c.running) setOpen(true);
    }, [c.running]);
    const answer = c.shown?.outcome ?? null;
    const planned = c.plan?.outcome ?? null;
    const seen = useRef({ answer, planned });
    useEffect(() => {
        if (seen.current.answer === answer && seen.current.planned === planned) return;
        seen.current = { answer, planned };
        setOpen(true);
    }, [answer, planned]);
    const hasAnswer = !!(c.shown || c.plan || c.running);
    return (
        <div className="relative flex h-full flex-col overflow-hidden">
            <header className="flex h-12 shrink-0 items-center gap-3 px-6">
                <ConnectionTitle c={c} source={false} size="sm" />
                <span className="flex-1" />
                <DialectMenu c={c} />
            </header>
            <div className="mx-auto flex min-h-0 w-full max-w-[880px] flex-1 flex-col px-4">
                <SqlEditor c={c} numbers={false} size={14} leading={25} padX={28} padY={18} className="flex-1" />
                <CostLine c={c} className="px-7 pb-3" />
            </div>
            <div className="flex h-14 shrink-0 items-center justify-center px-6 pb-1">
                {c.runsHere ? (
                    <Keys
                        items={[
                            ["⌘↩", "Run"],
                            ["⌘E", "Explain"],
                            ["⌘K", "Ask in words"],
                            ["⌃Space", "Suggestions"],
                            ["⇧⌥F", "Format"],
                        ]}
                    />
                ) : (
                    <span className="text-[12.5px]" style={{ color: g.mute }}>
                        A preview of the menu: nothing runs here
                    </span>
                )}
            </div>
            {/* Ask in words, like the command palette. */}
            <AnimatePresence>
                {c.ask.open ? (
                    <motion.div key="veil" initial={reduced ? false : { opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }} transition={{ duration: 0.14, ease }} className="absolute inset-0 z-[40] bg-[rgba(10,10,9,0.45)]" onMouseDown={c.closeAsk} />
                ) : null}
            </AnimatePresence>
            <div className="pointer-events-none absolute inset-x-0 top-[12%] z-[41] flex justify-center px-6">
                <div className="pointer-events-auto w-full max-w-[640px]">
                    <AskPanel c={c} form="palette" />
                </div>
            </div>
            {/* The answer, as a sheet. */}
            <AnimatePresence initial={false}>
                {open && hasAnswer && c.runsHere ? (
                    <motion.section
                        key="sheet"
                        initial={reduced ? false : { y: 40, opacity: 0 }}
                        animate={{ y: 0, opacity: 1 }}
                        exit={reduced ? { opacity: 0 } : { y: 40, opacity: 0 }}
                        transition={{ duration: 0.18, ease }}
                        className="absolute inset-x-3 bottom-3 z-[20] flex h-[54%] flex-col overflow-hidden rounded-[14px]"
                        style={{ background: g.raised, boxShadow: floatShadow }}
                        aria-label="The answer"
                    >
                        <div className="flex h-12 shrink-0 items-center gap-3 pl-4 pr-2">
                            <Segmented options={paneOptions} value={c.pane} onChange={c.setPane} label="What the sheet shows" size="sm" />
                            <span className="text-[12.5px]" style={{ color: g.mute }}>
                                {c.running ? <RunningLine c={c} /> : c.pane === "results" ? <Facts shown={c.shown} /> : null}
                            </span>
                            <span className="flex-1" />
                            {c.pane === "results" ? <ResultActions c={c} /> : null}
                            <IconButton label="Fold the answer" icon={ChevronDown} onClick={() => setOpen(false)} />
                        </div>
                        <div className="min-h-0 flex-1" style={{ background: g.sheet, boxShadow: `inset 0 1px 0 ${g.line}` }}>
                            {c.pane === "results" ? <ResultBody c={c} /> : c.pane === "plan" ? <PlanView c={c} /> : (
                                <div className="h-full overflow-auto px-2 py-2">
                                    <HistoryList c={c} />
                                </div>
                            )}
                        </div>
                    </motion.section>
                ) : null}
            </AnimatePresence>
            {!open && hasAnswer && c.runsHere ? (
                <button
                    type="button"
                    onClick={() => setOpen(true)}
                    className="absolute bottom-16 left-1/2 z-[20] flex h-9 -translate-x-1/2 items-center gap-2.5 rounded-full pl-4 pr-3 text-[12.5px] transition-colors duration-150 hover:bg-[#30302f]"
                    style={{ background: g.raised, boxShadow: floatShadow, color: g.soft }}
                >
                    {c.running ? <RunningLine c={c} /> : c.pane === "plan" && c.plan ? "The plan" : <Facts shown={c.shown} />}
                    <ChevronUp size={14} strokeWidth={1.8} style={{ color: g.mute }} aria-hidden />
                </button>
            ) : null}
        </div>
    );
}
