"use client";

// E, "Run log": the jobs are home. The page opens on what was run and what it cost, day by day, the way the owner
// checks a warehouse he pays for. A run opens beside the list, with its rows, chart and plan; the list narrows and stays.

import { AnimatePresence } from "framer-motion";
import { ChevronDown, ChevronRight, X } from "lucide-react";
import { useState } from "react";
import { IconButton, SendToAgent, Segmented, fmt, g, mono, stroke } from "../../kit";
import { byLabel, chartOf, clock, jobById, jobs, oneLine, resultById, type Job } from "./logic";
import { chartHeading, usePageState, type PageState, type View } from "./page-state";
import {
    AxisPickers,
    ChartCanvas,
    ChartLegend,
    ChartTypeSwitch,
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
    Reveal,
    RunFacts,
    SqlBlock,
    WhoSwitch,
    chartTag,
    filterJobs,
    useJobFilters,
} from "./parts";

export function VariantE({ state }: { state: string | null }) {
    const page = usePageState(state, { result: "active", view: "jobs" });
    const [openId, setOpenId] = useState<string | null>(page.start.view === "jobs" ? page.start.job : page.result.job.id);
    const [view, setView] = useState<Exclude<View, "jobs">>(page.start.view === "jobs" ? "chart" : page.start.view);
    const filters = useJobFilters();
    const scoped = filterJobs(jobs, filters.who, null);
    const open = openId ? jobById.get(openId) ?? null : null;
    return (
        <div className="flex h-full min-h-0">
            <section aria-label="Jobs" className={`flex min-h-0 flex-col transition-[background-color] duration-150 ${open ? "w-[36%] min-w-[340px] max-w-[500px] shrink-0" : "min-w-0 flex-1"}`} style={{ background: open ? "rgba(255,255,255,0.022)" : undefined }}>
                <header className={`flex shrink-0 items-center gap-3 ${open ? "h-[52px] px-5" : "h-[60px] px-8"}`}>
                    <h1 className={`${open ? "text-[14px]" : "text-[16px]"} font-semibold tracking-[-0.01em]`} style={{ color: g.text }}>
                        Jobs
                    </h1>
                    <span className="flex-1" />
                    <ConnectionLine withSource={!open} />
                </header>
                {open ? (
                    <div className="shrink-0 px-5 pb-3">
                        <CostTotal list={scoped} size="sm" />
                        <div className="mt-3">
                            <CostBars list={scoped} height={44} compact selected={filters.day} onPick={filters.setDay} />
                        </div>
                        <div className="mt-3 flex flex-wrap items-center gap-2">
                            <WhoSwitch value={filters.who} onChange={filters.setWho} size="sm" />
                            {filters.day ? <DayChip day={filters.day} onClear={() => filters.setDay(null)} /> : null}
                        </div>
                    </div>
                ) : (
                    <div className="shrink-0 px-8 pb-4">
                        <div className="flex flex-wrap items-end gap-x-6 gap-y-2">
                            <CostTotal list={scoped} size="lg" />
                            <span className="flex-1" />
                            <CostLegend />
                        </div>
                        <div className="mt-6">
                            <CostBars list={scoped} height={148} selected={filters.day} onPick={filters.setDay} />
                        </div>
                        <div className="mt-6 flex items-center gap-2">
                            <WhoSwitch value={filters.who} onChange={filters.setWho} />
                            {filters.day ? <DayChip day={filters.day} onClear={() => filters.setDay(null)} /> : null}
                            <span className="flex-1" />
                            <span className="text-[12.5px]" style={{ color: g.mute }}>
                                Open a run to see its rows, chart and plan
                            </span>
                        </div>
                    </div>
                )}
                <div className={`min-h-0 flex-1 overflow-y-auto pb-6 [scrollbar-width:thin] ${open ? "px-2.5" : "px-5"}`}>
                    <JobList dense={open !== null} list={filterJobs(jobs, filters.who, filters.day)} selectedId={openId} onSelect={(job) => setOpenId(openId === job.id ? null : job.id)} />
                </div>
            </section>
            <AnimatePresence>
                {open ? (
                    <Reveal key="run" from="right" className="flex min-h-0 min-w-0 flex-1 flex-col" style={{ boxShadow: `inset 1px 0 0 ${g.line}` }}>
                        <RunPanel key={open.id} job={open} page={page} view={view} setView={setView} onClose={() => setOpenId(null)} onOpen={(id) => setOpenId(id)} />
                    </Reveal>
                ) : null}
            </AnimatePresence>
        </div>
    );
}

function RunPanel({ job, page, view, setView, onClose, onOpen }: { job: Job; page: PageState; view: Exclude<View, "jobs">; setView: (view: Exclude<View, "jobs">) => void; onClose: () => void; onOpen: (jobId: string) => void }) {
    const result = job.result ? resultById.get(job.result) : undefined;
    const [showSql, setShowSql] = useState(false);
    const who = byLabel(job.by);
    if (!result)
        return (
            <div className="flex min-h-0 flex-1 flex-col">
                <header className="flex h-[52px] shrink-0 items-center gap-3 pl-6 pr-3">
                    <h2 className="min-w-0 flex-1 truncate text-[15px] font-semibold tracking-[-0.01em]" style={{ color: g.text }} title={fmt.utc(job.at)}>
                        Run of {fmt.local(job.at)}, by {who.name}
                    </h2>
                    <IconButton label="Close the run" icon={X} onClick={onClose} />
                </header>
                <div className="min-h-0 flex-1 overflow-y-auto px-6 pb-8 pt-1">
                    <JobDetail job={job} className="max-w-[760px]" onOpenResult={() => onOpen(job.id)} />
                    <p className="mt-6 max-w-[64ch] text-[12.5px] leading-[19px]" style={{ color: g.mute }}>
                        Only the runs of this session keep their rows here. Open this one in the editor to run it again: the cost line says what it would read first.
                    </p>
                </div>
            </div>
        );
    const spec = page.specs[result.id];
    const setSpec = (next: typeof spec) => page.setSpecFor(result.id, next);
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <header className="flex shrink-0 items-start gap-3 pl-6 pr-3 pt-3.5">
                <div className="min-w-0 flex-1">
                    <h2 className="truncate text-[15px] font-semibold tracking-[-0.01em]" style={{ color: g.text }}>
                        {result.title}
                    </h2>
                    <p className="mt-0.5 text-[12.5px]" style={{ color: g.mute }}>
                        Run by {who.name} at {clock(job.at)}
                    </p>
                </div>
                <IconButton label="Close the run" icon={X} onClick={onClose} />
            </header>
            <div className="flex shrink-0 flex-wrap items-center gap-x-5 gap-y-2 px-6 pb-2.5 pt-3.5">
                <Segmented
                    label="View of the run"
                    value={view}
                    onChange={setView}
                    options={[
                        { id: "rows", label: "Rows" },
                        { id: "chart", label: "Chart" },
                        { id: "plan", label: "Plan" },
                    ]}
                />
                <RunFacts result={result} />
            </div>
            <div className="shrink-0 px-6 pb-3">
                <button type="button" aria-expanded={showSql} onClick={() => setShowSql(!showSql)} className="group flex w-full min-w-0 items-center gap-2 py-1 text-left">
                    {showSql ? <ChevronDown size={14} strokeWidth={stroke} className="shrink-0" style={{ color: g.mute }} aria-hidden /> : <ChevronRight size={14} strokeWidth={stroke} className="shrink-0" style={{ color: g.mute }} aria-hidden />}
                    <span className={`${mono} min-w-0 flex-1 truncate text-[12.5px] group-hover:text-[var(--soft)]`} style={{ color: g.mute, maskImage: "linear-gradient(to right, #000 calc(100% - 48px), transparent)" }}>
                        {showSql ? "Hide the query" : oneLine(result.sql)}
                    </span>
                </button>
                {showSql ? <SqlBlock sql={result.sql} className="mt-2" /> : null}
            </div>
            <div className="min-h-0 flex-1">
                {view === "rows" ? <ResultGrid key={result.id} result={result} profileOpen={page.start.profile} className="h-full px-2" /> : null}
                {view === "chart" ? (
                    <div className="flex h-full min-h-0 flex-col px-6 pb-5">
                        <div className="flex shrink-0 flex-wrap items-center gap-x-3 gap-y-2">
                            <h3 className="text-[14px] font-semibold tracking-[-0.005em]" style={{ color: g.text }}>
                                {chartHeading(result, spec)}
                            </h3>
                            <span className="flex-1" />
                            <SendToAgent tag={chartTag(result, spec)} tone="ghost" />
                        </div>
                        <div className="-ml-2.5 mt-2 flex flex-wrap items-center gap-x-3 gap-y-2">
                            <AxisPickers result={result} spec={spec} onSpec={setSpec} openMenu={page.start.menu} />
                            <ChartTypeSwitch result={result} spec={spec} onSpec={setSpec} />
                        </div>
                        <div className="mt-2 min-h-[20px]">
                            <ChartLegend data={chartOf(result, spec)} type={spec.type} />
                        </div>
                        <ChartCanvas result={result} spec={spec} className="mt-3 min-h-[200px] flex-1" />
                    </div>
                ) : null}
                {view === "plan" ? (
                    <div className="h-full overflow-y-auto px-6 pb-6">
                        <PlanFacts result={result} />
                        <PlanGraph key={result.id} result={result} className="mt-4" />
                        <PlanNote result={result} className="mt-4 max-w-[72ch]" />
                    </div>
                ) : null}
            </div>
        </div>
    );
}
