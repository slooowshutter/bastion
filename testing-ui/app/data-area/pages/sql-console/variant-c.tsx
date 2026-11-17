"use client";

// C, Workbench: a dense working view. The schema and the history on the left, the editor and a dense grid in the
// middle, and an inspector on the right that always explains something: the selected suggestion of the menu, the name
// under the caret, or the underline's fix. The menu itself stays narrow, since its side panel is docked.

import { ChevronRight, PanelLeft, Wand2 } from "lucide-react";
import { useMemo, useState } from "react";
import { connectionSettings } from "../../data";
import { Button, Field, g, IconButton, mono, Segmented, stroke } from "../../kit";
import { SqlEditor, type ConsoleState } from "./console";
import { Detail } from "./detail";
import { infoAt, schemaOf, type STable } from "./logic";
import { AskButton, AskPanel, ConnectionTitle, CostLine, DialectMenu, ExplainButton, Facts, HistoryList, PlanView, ResultActions, ResultBody, RunButton, RunningLine } from "./output";
import { Handle, paneOptions, useSplit, useWidth } from "./panes";

function TableRow({ table, c, open, onToggle }: { table: STable; c: ConsoleState; open: boolean; onToggle: () => void }) {
    return (
        <li>
            <div className="group flex h-7 items-center rounded-[7px] pr-1.5 transition-colors duration-150 hover:bg-[var(--tint)]">
                <button type="button" aria-label={open ? `Fold ${table.name}` : `Show the columns of ${table.name}`} aria-expanded={open} onClick={onToggle} className="flex size-6 shrink-0 items-center justify-center" style={{ color: g.faint }}>
                    <ChevronRight size={12} strokeWidth={stroke} className="transition-transform duration-150" style={{ transform: open ? "rotate(90deg)" : undefined }} aria-hidden />
                </button>
                <button type="button" onClick={() => c.insert(table.written)} title={`Write ${table.written} at the caret`} className={`${mono} min-w-0 flex-1 truncate text-left text-[12px]`} style={{ color: table.kind === "view" || table.kind === "materialized view" ? g.soft : g.text }}>
                    {table.name}
                </button>
                <span className="shrink-0 pl-2 text-[11.5px] tabular-nums" style={{ color: g.mute }}>
                    {table.kind === "view" ? "view" : table.kind === "file" ? "file" : table.estimate >= 10_000 ? `${Math.round(table.estimate / 1000)}k` : table.estimate}
                </span>
            </div>
            {open ? (
                <ul className="mb-1 ml-6 border-l pl-2" style={{ borderColor: g.line }}>
                    {table.columns.map((column) => (
                        <li key={column.name}>
                            <button type="button" onClick={() => c.insert(column.name)} className="flex h-6 w-full items-center gap-2 rounded-[6px] px-1.5 text-left transition-colors duration-150 hover:bg-[var(--tint)]">
                                <span className={`${mono} min-w-0 flex-1 truncate text-[11.5px]`} style={{ color: g.soft }}>
                                    {column.name}
                                </span>
                                {column.index || column.pk ? <span title="Indexed" className="size-[5px] shrink-0 rounded-full" style={{ background: g.green }} /> : null}
                                <span className={`${mono} max-w-[46%] shrink-0 truncate text-[10.5px]`} style={{ color: g.mute }}>
                                    {column.type}
                                </span>
                            </button>
                        </li>
                    ))}
                </ul>
            ) : null}
        </li>
    );
}

function SchemaRail({ c }: { c: ConsoleState }) {
    const [filter, setFilter] = useState("");
    const [open, setOpen] = useState<string | null>("fights");
    const tables = useMemo(() => schemaOf(c.dialect).tables.filter((table) => !table.hidden && table.name.toLowerCase().includes(filter.toLowerCase())), [c.dialect, filter]);
    return (
        <aside className="flex h-full min-h-0 flex-col" style={{ background: "rgba(0,0,0,0.12)" }}>
            <div className="px-3 pb-2 pt-3">
                <ConnectionTitle c={c} source={false} size="sm" />
            </div>
            <div className="px-2.5 pb-2">
                <Field value={filter} onChange={(event) => setFilter(event.target.value)} placeholder="Filter tables" aria-label="Filter tables" className="h-7" />
            </div>
            <ul className="min-h-0 flex-1 overflow-y-auto px-1.5 pb-2 [scrollbar-width:thin]">
                {tables.map((table) => (
                    <TableRow key={table.key} table={table} c={c} open={open === table.key} onToggle={() => setOpen(open === table.key ? null : table.key)} />
                ))}
            </ul>
            {c.runsHere ? (
                <div className="flex max-h-[42%] min-h-0 flex-col" style={{ boxShadow: `inset 0 1px 0 ${g.line}` }}>
                    <div className="flex h-9 shrink-0 items-center px-3">
                        <span className="text-[12.5px] font-medium" style={{ color: g.text }}>
                            History
                        </span>
                        <button type="button" onClick={() => c.setPane("history")} className="ml-auto rounded-[6px] px-1.5 py-0.5 text-[12px] transition-colors duration-150 hover:bg-[var(--tint)]" style={{ color: g.mute }}>
                            All {c.history.length}
                        </button>
                    </div>
                    <div className="min-h-0 overflow-y-auto px-1 pb-2 [scrollbar-width:thin]">
                        <HistoryList c={c} density="dense" limit={6} />
                    </div>
                </div>
            ) : null}
        </aside>
    );
}

/** What the inspector explains, in order: the menu's selected row, the underline under the caret, the name under the caret. */
function Inspector({ c }: { c: ConsoleState }) {
    const underCaret = useMemo(() => infoAt(c.text, c.caret, c.dialect), [c.text, c.caret, c.dialect]);
    const selected = c.selected;
    const problem = c.activeProblem;
    let title = "Under the caret";
    let body: React.ReactNode = null;
    if (selected) {
        title = c.analysis.slot.title;
        body = (
            <>
                {selected.info ? <Detail info={selected.info} dialect={c.dialect} /> : <p className="text-[12.5px]" style={{ color: g.soft }}>{selected.label}</p>}
                {selected.why ? (
                    <p className="mt-3 rounded-[8px] px-2.5 py-2 text-[12px] leading-[1.5]" style={{ background: "rgba(255,255,255,0.04)", color: g.soft }}>
                        First because: {selected.why.charAt(0).toLowerCase()}
                        {selected.why.slice(1)}.
                    </p>
                ) : null}
            </>
        );
    } else if (problem) {
        title = "Did you mean";
        body = (
            <div className="space-y-3 text-[12.5px] leading-[1.5]">
                <p style={{ color: g.soft }}>
                    <span className={mono} style={{ color: g.red }}>
                        {problem.word}
                    </span>{" "}
                    {problem.message.slice(problem.word.length + 1)}.
                </p>
                {problem.suggestion ? (
                    <Button tone="quiet" size="sm" onClick={() => c.fix(problem)}>
                        Use {problem.suggestion}
                    </Button>
                ) : null}
            </div>
        );
    } else if (underCaret) body = <Detail info={underCaret} dialect={c.dialect} />;
    else
        body = (
            <p className="text-[12.5px] leading-[1.55]" style={{ color: g.mute }}>
                Put the caret on a table, a column or a function to read what the schema knows about it. ctrl-Space opens the menu anywhere.
            </p>
        );
    const learned = connectionSettings["pg-local"]?.learned;
    return (
        <aside className="flex h-full min-h-0 flex-col" style={{ boxShadow: `inset 1px 0 0 ${g.line}` }}>
            <div className="flex h-10 shrink-0 items-center px-4">
                <span className="truncate text-[12.5px] font-medium" style={{ color: g.text }}>
                    {title}
                </span>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto px-4 pb-4 [scrollbar-width:thin]">{body}</div>
            {learned && c.dialect === "postgres" ? (
                <p className="shrink-0 px-4 pb-3 text-[12px] leading-[1.5]" style={{ color: g.mute }}>
                    Ranked by what you use: learned since {learned.since} from {learned.tables} tables, {learned.columns} columns and {learned.values} values.
                </p>
            ) : null}
        </aside>
    );
}

export function VariantC({ c }: { c: ConsoleState }) {
    const [root, width] = useWidth<HTMLDivElement>();
    const split = useSplit("c.split", 0.46, 0.22, 0.8);
    const [railShown, setRailShown] = useState(false);
    const inspector = width >= 1160;
    const rail = width >= 880;
    return (
        <div ref={root} className="relative flex h-full min-w-0">
            {rail ? (
                <div className="w-[236px] shrink-0">
                    <SchemaRail c={c} />
                </div>
            ) : railShown ? (
                <div className="absolute inset-y-0 left-0 z-[30] w-[236px]" style={{ background: g.sheet, boxShadow: "12px 0 32px -12px rgba(8,8,6,0.8)" }}>
                    <SchemaRail c={c} />
                </div>
            ) : null}
            <main className="flex min-w-0 flex-1 flex-col">
                <div className="flex h-10 shrink-0 items-center gap-1 px-2">
                    {rail ? null : <IconButton label={railShown ? "Hide the schema" : "Show the schema"} icon={PanelLeft} active={railShown} onClick={() => setRailShown(!railShown)} />}
                    <RunButton c={c} />
                    <ExplainButton c={c} />
                    <AskButton c={c} label="Ask" />
                    <Button tone="ghost" size="sm" icon={Wand2} onClick={c.format} disabled={!c.statement} title="Format the statement (⇧⌥F)">
                        Format
                    </Button>
                    <span className="flex-1" />
                    <DialectMenu c={c} />
                </div>
                <AskPanel c={c} className="mx-2 mb-2" />
                <div ref={split.box} className="flex min-h-0 flex-1 flex-col">
                    <div className="flex min-h-0 flex-col" style={{ height: `${split.share * 100}%`, boxShadow: `inset 0 1px 0 ${g.line}` }}>
                        <SqlEditor c={c} size={12.5} leading={20} padX={12} padY={8} detail={inspector ? "docked" : "beside"} className="flex-1" />
                        <CostLine c={c} className="px-3 pb-2" />
                    </div>
                    <Handle axis="y" label="Resize the editor and the results" onPointerDown={split.start("y")} />
                    <section className="flex min-h-0 flex-1 flex-col">
                        <div className="flex h-9 shrink-0 items-center gap-3 px-2">
                            <Segmented options={paneOptions} value={c.pane} onChange={c.setPane} label="What shows below the editor" size="sm" />
                            <span className="flex-1" />
                            {c.pane === "results" ? <ResultActions c={c} /> : null}
                        </div>
                        <div className="min-h-0 flex-1">
                            {c.pane === "results" ? <ResultBody c={c} density="dense" /> : c.pane === "plan" ? <PlanView c={c} density="dense" form="tree" /> : (
                                <div className="h-full overflow-auto px-1 pb-2">
                                    <HistoryList c={c} density="dense" />
                                </div>
                            )}
                        </div>
                        <footer className="flex h-7 shrink-0 items-center gap-4 px-3 text-[12px] tabular-nums" style={{ color: g.mute, boxShadow: `inset 0 1px 0 ${g.line}` }}>
                            {c.running ? <RunningLine c={c} /> : <Facts shown={c.shown} />}
                            <span className="flex-1" />
                            {c.runsHere ? (
                                <>
                                    <span>Read and write</span>
                                    <span>Stops a statement at 30 s</span>
                                </>
                            ) : (
                                <span>Preview: nothing runs</span>
                            )}
                        </footer>
                    </section>
                </div>
            </main>
            {inspector ? (
                <div className="w-[272px] shrink-0">
                    <Inspector c={c} />
                </div>
            ) : null}
        </div>
    );
}
