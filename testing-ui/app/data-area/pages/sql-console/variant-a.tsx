"use client";

// A, Stacked: the query on top and its answer below, with Results, Plan and History as tabs of one pane.
// The console most people expect, made calm: one row of words at the top, the editor, a quiet handle, the answer.

import { g, Segmented } from "../../kit";
import { SqlEditor, type ConsoleState } from "./console";
import { Handle, paneOptions, useSplit } from "./panes";
import { AskButton, AskPanel, ConnectionTitle, CostLine, DialectMenu, ExplainButton, Facts, HistoryList, PlanView, ResultActions, ResultBody, RunButton, RunningLine } from "./output";

export function VariantA({ c }: { c: ConsoleState }) {
    const split = useSplit("a.split", 0.5, 0.24, 0.78);
    return (
        <div className="flex h-full flex-col">
            <header className="flex h-[52px] shrink-0 items-center gap-2 pl-5 pr-3">
                <ConnectionTitle c={c} />
                <span className="flex-1" />
                <DialectMenu c={c} />
                <span className="mx-1 h-4 w-px" style={{ background: g.line }} />
                <AskButton c={c} />
                <ExplainButton c={c} />
                <RunButton c={c} />
            </header>
            <AskPanel c={c} className="mx-4 mb-2" />
            <div ref={split.box} className="flex min-h-0 flex-1 flex-col">
                <div className="flex min-h-0 flex-col" style={{ height: `${split.share * 100}%` }}>
                    <SqlEditor c={c} size={13} leading={22} padX={18} padY={10} className="flex-1" />
                    <CostLine c={c} className="px-5 pb-2.5" />
                </div>
                <Handle axis="y" label="Resize the editor and the results" onPointerDown={split.start("y")} />
                <section className="flex min-h-0 flex-1 flex-col">
                    <div className="flex h-11 shrink-0 items-center gap-3 px-4">
                        <Segmented options={paneOptions} value={c.pane} onChange={c.setPane} label="What shows below the editor" size="sm" />
                        <span className="ml-1 text-[12.5px]" style={{ color: g.mute }}>
                            {c.running ? <RunningLine c={c} /> : c.pane === "results" ? <Facts shown={c.shown} /> : c.pane === "history" ? `${c.history.length} queries on fitfight, Local` : null}
                        </span>
                        <span className="flex-1" />
                        {c.pane === "results" ? <ResultActions c={c} /> : null}
                    </div>
                    <div className="min-h-0 flex-1">
                        {c.pane === "results" ? <ResultBody c={c} /> : c.pane === "plan" ? <PlanView c={c} /> : (
                            <div className="h-full overflow-auto px-2 pb-3">
                                <HistoryList c={c} />
                            </div>
                        )}
                    </div>
                </section>
            </div>
        </div>
    );
}
