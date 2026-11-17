"use client";

// E, Side by side: the query on the left and its answer on the right, so a long result never pushes the query away.
// The controls sit under the editor where the hand already is; the history waits in a menu; an unknown name shows a
// small bulb in the gutter, and the menu's details open under its rows, so the narrow column keeps its width.

import { g } from "../../kit";
import { SqlEditor, type ConsoleState } from "./console";
import { AskButton, AskPanel, ConnectionTitle, CostLine, DialectMenu, ExplainButton, Facts, HistoryButton, HistoryList, PlanView, ResultActions, ResultBody, RunButton, RunningLine } from "./output";
import { Handle, paneOptions, useSplit, useWidth, WordTabs } from "./panes";

export function VariantE({ c }: { c: ConsoleState }) {
    const [root, width] = useWidth<HTMLDivElement>();
    const wide = width >= 1000;
    const split = useSplit(wide ? "e.split" : "e.stack", wide ? 0.46 : 0.5, 0.3, 0.7);
    return (
        <div ref={root} className="h-full">
            <div ref={split.box} className={`flex h-full min-h-0 ${wide ? "flex-row" : "flex-col"}`}>
                <section className="flex min-h-0 min-w-0 flex-col" style={wide ? { width: `${split.share * 100}%` } : { height: `${split.share * 100}%` }}>
                    <header className="flex h-12 shrink-0 items-center gap-2 pl-5 pr-3">
                        <ConnectionTitle c={c} source={false} />
                        <span className="flex-1" />
                        <DialectMenu c={c} />
                    </header>
                    <AskPanel c={c} className="mx-4 mb-2" />
                    <SqlEditor c={c} bulbs detail="below" size={13} leading={22} padX={14} padY={6} className="flex-1" />
                    <CostLine c={c} className="px-5 pb-1" />
                    <div className="flex h-12 shrink-0 items-center gap-1.5 px-4">
                        <RunButton c={c} />
                        <ExplainButton c={c} />
                        <AskButton c={c} />
                    </div>
                </section>
                <Handle axis={wide ? "x" : "y"} label="Resize the query and its answer" onPointerDown={split.start(wide ? "x" : "y")} />
                <section className="flex min-h-0 min-w-0 flex-1 flex-col" style={{ background: "rgba(0,0,0,0.1)" }}>
                    <div className="flex h-12 shrink-0 items-center gap-3 px-5">
                        <WordTabs value={c.pane === "history" ? "history" : c.pane} onChange={c.setPane} options={paneOptions.filter((option) => option.id !== "history" || c.pane === "history")} label="What the right side shows" />
                        <span className="ml-1 text-[12.5px]" style={{ color: g.mute }}>
                            {c.running ? <RunningLine c={c} /> : c.pane === "results" ? <Facts shown={c.shown} /> : null}
                        </span>
                        <span className="flex-1" />
                        {c.pane === "results" ? <ResultActions c={c} /> : null}
                        {c.runsHere ? <HistoryButton c={c} /> : null}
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
