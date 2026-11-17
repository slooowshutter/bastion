"use client";

// A, "Tabs": one result at a time, its views on a quiet switch. The jobs are the connection's, so they sit apart,
// as a pinned tab at the right of the results. Calm: 34 px rows, roomy profiles, the chart across the whole width.

import { ChevronDown, ChevronRight } from "lucide-react";
import { useState } from "react";
import { SendToAgent, Segmented, g, mono, stroke } from "../../kit";
import { chartOf, jobs, oneLine, results } from "./logic";
import { chartHeading, usePageState, type PageState } from "./page-state";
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
    ResultTabs,
    RunFacts,
    SqlBlock,
    WhoSwitch,
    chartTag,
    filterJobs,
    useJobFilters,
} from "./parts";

export function VariantA({ state }: { state: string | null }) {
    const page = usePageState(state, { result: "active", view: "chart" });
    const onJobs = page.view === "jobs";
    return (
        <div className="flex h-full min-h-0 flex-col">
            <header className="flex h-[52px] shrink-0 items-center gap-2 pl-3 pr-4">
                <ResultTabs
                    results={results}
                    value={onJobs ? "" : page.resultId}
                    onChange={(id) => {
                        page.setResultId(id);
                        if (onJobs) page.setView("rows");
                    }}
                    className="min-w-0 overflow-hidden"
                />
                <span aria-hidden className="mx-1 h-4 w-px shrink-0" style={{ background: g.line }} />
                <button
                    type="button"
                    role="tab"
                    aria-selected={onJobs}
                    onClick={() => page.setView(onJobs ? "chart" : "jobs")}
                    className={`h-8 shrink-0 rounded-[8px] px-3 text-[13px] transition-colors duration-150 ${onJobs ? "" : "hover:bg-[var(--tint)] hover:text-[var(--text)]"}`}
                    style={{ background: onJobs ? g.raised : undefined, color: onJobs ? g.text : g.soft }}
                >
                    Jobs
                </button>
                <span className="flex-1" />
                <ConnectionLine />
            </header>
            {onJobs ? <JobsView page={page} /> : <ResultView page={page} />}
        </div>
    );
}

function ResultView({ page }: { page: PageState }) {
    const [showSql, setShowSql] = useState(false);
    const { result, spec } = page;
    return (
        <>
            <div className="flex shrink-0 flex-wrap items-center gap-x-5 gap-y-2 px-5 pb-3 pt-1">
                <Segmented
                    label="View of the result"
                    value={page.view}
                    onChange={page.setView}
                    options={[
                        { id: "rows", label: "Rows" },
                        { id: "chart", label: "Chart" },
                        { id: "plan", label: "Plan" },
                    ]}
                />
                <RunFacts result={result} />
            </div>
            <div className="shrink-0 px-5 pb-3">
                <button type="button" aria-expanded={showSql} onClick={() => setShowSql(!showSql)} className="group flex w-full min-w-0 items-center gap-2 rounded-[8px] py-1 text-left">
                    {showSql ? <ChevronDown size={14} strokeWidth={stroke} className="shrink-0" style={{ color: g.mute }} aria-hidden /> : <ChevronRight size={14} strokeWidth={stroke} className="shrink-0" style={{ color: g.mute }} aria-hidden />}
                    {showSql ? (
                        <span className="text-[12.5px]" style={{ color: g.mute }}>
                            Hide the query
                        </span>
                    ) : (
                        <span className={`${mono} min-w-0 flex-1 truncate text-[12.5px] transition-colors duration-150 group-hover:text-[var(--soft)]`} style={{ color: g.mute, maskImage: "linear-gradient(to right, #000 calc(100% - 48px), transparent)" }}>
                            {oneLine(result.sql)}
                        </span>
                    )}
                </button>
                {showSql ? <SqlBlock sql={result.sql} className="mt-2" /> : null}
            </div>
            <div className="min-h-0 flex-1">
                {page.view === "rows" ? <ResultGrid key={result.id} result={result} profileOpen={page.start.profile} className="h-full px-2" /> : null}
                {page.view === "chart" ? (
                    <div className="flex h-full min-h-0 flex-col px-6 pb-6 pt-2">
                        <div className="flex shrink-0 flex-wrap items-center gap-x-4 gap-y-2">
                            <h2 className="text-[15px] font-semibold tracking-[-0.01em]" style={{ color: g.text }}>
                                {chartHeading(result, spec)}
                            </h2>
                            <ChartLegend data={chartOf(result, spec)} type={spec.type} />
                            <span className="flex-1" />
                            <AxisPickers result={result} spec={spec} onSpec={page.setSpec} openMenu={page.start.menu} />
                            <ChartTypeSwitch result={result} spec={spec} onSpec={page.setSpec} />
                            <SendToAgent tag={chartTag(result, spec)} />
                        </div>
                        <ChartCanvas result={result} spec={spec} className="mt-5 min-h-[220px] flex-1" />
                    </div>
                ) : null}
                {page.view === "plan" ? (
                    <div className="h-full overflow-y-auto px-6 pb-6 pt-2">
                        <PlanFacts result={result} />
                        <PlanGraph key={result.id} result={result} className="mt-5" />
                        <PlanNote result={result} className="mt-5 max-w-[72ch]" />
                    </div>
                ) : null}
            </div>
        </>
    );
}

function JobsView({ page }: { page: PageState }) {
    const filters = useJobFilters();
    const scoped = filterJobs(jobs, filters.who, null);
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <div className="shrink-0 px-6 pb-2 pt-1">
                <div className="flex flex-wrap items-end gap-x-6 gap-y-2">
                    <div>
                        <h2 className="text-[15px] font-semibold tracking-[-0.01em]" style={{ color: g.text }}>
                            Cost per day
                        </h2>
                        <div className="mt-1">
                            <CostTotal list={scoped} size="sm" />
                        </div>
                    </div>
                    <span className="flex-1" />
                    <CostLegend />
                </div>
                <div className="mt-5">
                    <CostBars list={scoped} height={112} selected={filters.day} onPick={filters.setDay} />
                </div>
                <div className="mt-5 flex items-center gap-2">
                    <WhoSwitch value={filters.who} onChange={filters.setWho} />
                    {filters.day ? <DayChip day={filters.day} onClear={() => filters.setDay(null)} /> : null}
                </div>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto px-3.5 pb-6 pt-2 [scrollbar-width:thin]">
                <JobList
                    list={filterJobs(jobs, filters.who, filters.day)}
                    selectedId={page.jobId}
                    onSelect={(job) => page.setJobId(page.jobId === job.id ? null : job.id)}
                    detail={(job) => (
                        <JobDetail
                            job={job}
                            className="pb-4 pl-[40px] pr-3 pt-2"
                            onOpenResult={(id) => {
                                page.setResultId(id);
                                page.setView("rows");
                            }}
                        />
                    )}
                />
            </div>
        </div>
    );
}
