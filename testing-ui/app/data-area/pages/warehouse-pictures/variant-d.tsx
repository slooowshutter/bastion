"use client";

// D, "Chart first": the picture is the page. The columns of the result sit on a shelf at the left, each with its
// profile, and a column goes across, up or into the groups with one click. The rows wait in a drawer that slides up;
// the plan and the jobs open as sheets. What is visible is the picture; everything else is one click away.

import { AnimatePresence } from "framer-motion";
import { ChevronDown, ChevronUp } from "lucide-react";
import { useState } from "react";
import { Button, Sheet, SendToAgent, fmt, g, mono } from "../../kit";
import { autoType, chartOf, groupColumns, jobs, results, type ChartSpec, type Result, type ResultColumn } from "./logic";
import { chartHeading, usePageState, type PageState } from "./page-state";
import {
    ChartCanvas,
    ChartLegend,
    ChartTypeSwitch,
    ColumnProfile,
    ConnectionLine,
    CostBars,
    CostLegend,
    CostTotal,
    DayChip,
    JobDetail,
    JobList,
    PlanFacts,
    PlanGraph,
    PlanNote,
    ResultGrid,
    ResultMenu,
    Reveal,
    RunFacts,
    SqlBlock,
    WhoSwitch,
    chartTag,
    filterJobs,
    useJobFilters,
} from "./parts";

type SheetName = "plan" | "jobs" | null;

export function VariantD({ state }: { state: string | null }) {
    const page = usePageState(state, { result: "active", view: "chart" });
    const [drawer, setDrawer] = useState(page.start.view === "rows");
    const [sheet, setSheet] = useState<SheetName>(page.start.view === "plan" ? "plan" : page.start.view === "jobs" ? "jobs" : null);
    const { result, spec } = page;
    return (
        <div className="flex h-full min-h-0">
            <Shelf page={page} revealRoles={page.start.menu !== null} />
            <section aria-label="Chart" className="flex min-h-0 min-w-0 flex-1 flex-col">
                <header className="flex shrink-0 items-start gap-3 px-6 pt-5">
                    <div className="min-w-0 flex-1">
                        <h2 className="truncate text-[16px] font-semibold tracking-[-0.012em]" style={{ color: g.text }}>
                            {chartHeading(result, spec)}
                        </h2>
                        <RunFacts result={result} className="mt-1" />
                    </div>
                    <ChartTypeSwitch result={result} spec={spec} onSpec={page.setSpec} />
                    <span aria-hidden className="mx-0.5 mt-2 h-4 w-px shrink-0" style={{ background: g.line }} />
                    <Button tone="ghost" onClick={() => setSheet("plan")}>
                        Plan
                    </Button>
                    <Button tone="ghost" onClick={() => setSheet("jobs")}>
                        Jobs
                    </Button>
                    <SendToAgent tag={chartTag(result, spec)} size="md" />
                </header>
                <div className="mt-3 min-h-[20px] shrink-0 px-6">
                    <ChartLegend data={chartOf(result, spec)} type={spec.type} />
                </div>
                <ChartCanvas result={result} spec={spec} className="mx-6 mb-4 mt-3 min-h-[160px] flex-1" />
                <Drawer result={result} open={drawer} onToggle={() => setDrawer(!drawer)} profileOpen={page.start.profile} />
            </section>
            {sheet === "plan" ? (
                <Sheet title={`Plan of ${result.title.toLowerCase()}`} detail={<PlanFacts result={result} />} width={Math.min(1080, 1000)} onClose={() => setSheet(null)} actions={<Button onClick={() => setSheet(null)}>Close</Button>}>
                    <PlanGraph key={result.id} result={result} className="pb-2 pt-1" />
                    <PlanNote result={result} className="mt-3 pb-2" />
                </Sheet>
            ) : null}
            {sheet === "jobs" ? <JobsSheet page={page} onClose={() => setSheet(null)} /> : null}
        </div>
    );
}

function Shelf({ page, revealRoles }: { page: PageState; revealRoles: boolean }) {
    const { result, spec } = page;
    return (
        <aside aria-label="Columns" className="flex w-[284px] shrink-0 flex-col" style={{ background: "rgba(255,255,255,0.022)" }}>
            <div className="shrink-0 px-4 pb-2 pt-4">
                <ConnectionLine withSource={false} />
                <div className="mt-3">
                    <ResultMenu results={results} value={page.resultId} onChange={page.setResultId} />
                </div>
                <p className="mt-0.5 text-[12.5px]" style={{ color: g.mute }}>
                    {fmt.int(result.rows.length)} rows, {result.columns.length} columns
                </p>
            </div>
            <ul className="min-h-0 flex-1 space-y-0.5 overflow-y-auto px-2 pb-4 pt-1 [scrollbar-width:thin]" aria-label="Columns of the result">
                <ShelfCount spec={spec} onSpec={page.setSpec} result={result} />
                {result.columns.map((column) => (
                    <ShelfColumn key={`${result.id}.${column.key}`} result={result} column={column} spec={spec} onSpec={page.setSpec} revealRoles={revealRoles} />
                ))}
            </ul>
        </aside>
    );
}

/** A role a column can take. The ones it does not have wait for a hover, so the shelf stays quiet. */
function RolePill({ on, onClick, children, label, hidden = false }: { on: boolean; onClick: () => void; children: React.ReactNode; label: string; hidden?: boolean }) {
    return (
        <button
            type="button"
            aria-pressed={on}
            aria-label={label}
            onClick={onClick}
            className={`h-[22px] shrink-0 rounded-[6px] px-2 text-[11.5px] font-medium transition-[background-color,color,opacity] duration-150 ${on ? "" : "hover:bg-white/[0.1] hover:text-[var(--text)]"} ${hidden ? "opacity-0 focus-visible:opacity-100 group-focus-within:opacity-100 group-hover:opacity-100" : ""}`}
            style={{ background: on ? "rgba(143,184,232,0.18)" : "rgba(255,255,255,0.06)", color: on ? "#B9D3F2" : g.soft }}
        >
            {children}
        </button>
    );
}

/** "Count of rows" is not a column, but it can go up like one. */
function ShelfCount({ result, spec, onSpec }: { result: Result; spec: ChartSpec; onSpec: (spec: ChartSpec) => void }) {
    const on = spec.y === "count";
    return (
        <li className="group flex items-center gap-2 rounded-[10px] px-2.5 py-2 transition-colors duration-150 focus-within:bg-[var(--tint)] hover:bg-[var(--tint)]" style={{ background: on ? "rgba(255,255,255,0.05)" : undefined }}>
            <span className="min-w-0 flex-1 truncate text-[12.5px]" style={{ color: g.text }}>
                Count of rows
            </span>
            <span className="flex gap-1">
                <RolePill on={on} hidden={!on} label="Count of rows up" onClick={() => onSpec({ ...spec, y: "count", type: spec.type === "scatter" ? autoType(result, spec.x, "count") : spec.type })}>
                    Up
                </RolePill>
            </span>
        </li>
    );
}

function ShelfColumn({ result, column, spec, onSpec, revealRoles }: { result: Result; column: ResultColumn; spec: ChartSpec; onSpec: (spec: ChartSpec) => void; revealRoles: boolean }) {
    const isX = spec.x === column.key;
    const isY = spec.y === column.key;
    const isGroup = spec.group === column.key;
    const canY = column.type === "INTEGER" && !isX;
    const canGroup = groupColumns(result, spec.x).some((item) => item.key === column.key);
    const assigned = isX || isY || isGroup;
    const across = () => {
        const y = spec.y === column.key ? "count" : spec.y;
        onSpec({ ...spec, x: column.key, y, group: spec.group === column.key ? null : spec.group, type: autoType(result, column.key, y) });
    };
    return (
        <li className="group rounded-[10px] px-2.5 pb-2.5 pt-2 transition-colors duration-150 focus-within:bg-[var(--tint)] hover:bg-[var(--tint)]" style={{ background: assigned ? "rgba(255,255,255,0.05)" : undefined }}>
            <div className="flex min-h-[22px] items-center gap-2">
                <span className={`${mono} min-w-0 flex-1 truncate text-[12.5px]`} style={{ color: g.text }} title={`${column.key}, ${column.type}`}>
                    {column.key}
                </span>
                <span className="flex gap-1">
                    <RolePill on={isX} hidden={!isX && !revealRoles} label={`${column.key} across`} onClick={across}>
                        Across
                    </RolePill>
                    {canY ? (
                        <RolePill on={isY} hidden={!isY && !revealRoles} label={`${column.key} up`} onClick={() => onSpec({ ...spec, y: column.key })}>
                            Up
                        </RolePill>
                    ) : null}
                    {canGroup ? (
                        <RolePill on={isGroup} hidden={!isGroup && !revealRoles} label={`Group by ${column.key}`} onClick={() => onSpec({ ...spec, group: isGroup ? null : column.key })}>
                            Group
                        </RolePill>
                    ) : null}
                </span>
            </div>
            <span className={`${mono} block text-[10.5px]`} style={{ color: g.faint }}>
                {column.type}
            </span>
            <div className="mt-2">
                <ColumnProfile result={result} column={column} dense />
            </div>
        </li>
    );
}

function Drawer({ result, open, onToggle, profileOpen }: { result: Result; open: boolean; onToggle: () => void; profileOpen?: string }) {
    const [showSql, setShowSql] = useState(false);
    return (
        <div className="flex shrink-0 flex-col" style={{ height: open ? "48%" : undefined, boxShadow: `inset 0 1px 0 ${g.line}`, background: open ? g.sheet : undefined }}>
            <div className="flex h-11 shrink-0 items-center gap-3 px-4">
                <button type="button" aria-expanded={open} onClick={onToggle} className="flex h-8 items-center gap-2 rounded-[8px] px-2 text-[13px] font-medium transition-colors duration-150 hover:bg-[var(--tint)]" style={{ color: g.text }}>
                    {open ? <ChevronDown size={15} strokeWidth={1.6} style={{ color: g.mute }} aria-hidden /> : <ChevronUp size={15} strokeWidth={1.6} style={{ color: g.mute }} aria-hidden />}
                    Rows
                    <span className="font-normal tabular-nums" style={{ color: g.mute }}>
                        {fmt.int(result.rows.length)}
                    </span>
                </button>
                {open ? (
                    <Button tone="ghost" size="sm" onClick={() => setShowSql(!showSql)} aria-expanded={showSql}>
                        {showSql ? "Hide the query" : "Show the query"}
                    </Button>
                ) : (
                    <span className="text-[12.5px]" style={{ color: g.mute }}>
                        With a profile above each column
                    </span>
                )}
            </div>
            <AnimatePresence initial={false}>
                {open ? (
                    <Reveal from="bottom" className="flex min-h-0 flex-1 flex-col">
                        {showSql ? <SqlBlock sql={result.sql} className="mx-4 mb-2 shrink-0" /> : null}
                        <ResultGrid key={result.id} result={result} profileOpen={profileOpen} className="min-h-0 flex-1 px-1" />
                    </Reveal>
                ) : null}
            </AnimatePresence>
        </div>
    );
}

function JobsSheet({ page, onClose }: { page: PageState; onClose: () => void }) {
    const filters = useJobFilters();
    const scoped = filterJobs(jobs, filters.who, null);
    return (
        <Sheet title="Jobs" detail={<CostTotal list={scoped} size="sm" />} width={980} onClose={onClose} actions={<Button onClick={onClose}>Close</Button>}>
            <div className="flex items-center gap-2 pb-4">
                <WhoSwitch value={filters.who} onChange={filters.setWho} size="sm" />
                {filters.day ? <DayChip day={filters.day} onClear={() => filters.setDay(null)} /> : null}
                <span className="flex-1" />
                <CostLegend />
            </div>
            <CostBars list={scoped} height={84} selected={filters.day} onPick={filters.setDay} />
            <JobList
                className="-mx-2.5 mt-5"
                list={filterJobs(jobs, filters.who, filters.day)}
                selectedId={page.jobId}
                onSelect={(job) => page.setJobId(page.jobId === job.id ? null : job.id)}
                detail={(job) => (
                    <JobDetail
                        job={job}
                        className="pb-4 pl-[40px] pr-3 pt-2"
                        onOpenResult={(id) => {
                            page.setResultId(id);
                            onClose();
                        }}
                    />
                )}
            />
        </Sheet>
    );
}
