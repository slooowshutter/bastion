"use client";

// C, "Workbench": a dense working grid with everything at once. The jobs run down the left and open their result,
// the rows and their profiles fill the middle, the chart and the plan stand on the right. 27 px rows, compact profiles.
// In a narrow dock tab the jobs fold behind a button and the chart and plan move under the rows.

import { AnimatePresence } from "framer-motion";
import { ChevronDown, ChevronRight, History } from "lucide-react";
import { useState } from "react";
import { IconButton, SendToAgent, floatShadow, g, mono, stroke, useDismiss } from "../../kit";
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
    useBox,
    useJobFilters,
} from "./parts";
import { fmt } from "../../kit";

export function VariantC({ state }: { state: string | null }) {
    const page = usePageState(state, { result: "events", view: "rows" });
    const [root, box] = useBox<HTMLDivElement>();
    const [railOpen, setRailOpen] = useState(false);
    const wide = box.width === 0 || box.width >= 1240;
    const narrow = box.width > 0 && box.width < 960;
    return (
        <div ref={root} className="relative flex h-full min-h-0">
            {wide ? (
                <aside aria-label="Jobs" className="flex w-[284px] shrink-0 flex-col" style={{ background: "rgba(0,0,0,0.13)" }}>
                    <Rail page={page} />
                </aside>
            ) : null}
            <div className={`flex min-w-0 flex-1 ${narrow ? "flex-col" : ""}`}>
                <Center page={page} showRailButton={!wide} onRail={() => setRailOpen(true)} />
                <aside aria-label="Chart and plan" className={narrow ? "grid h-[46%] shrink-0 grid-cols-2" : "flex w-[400px] shrink-0 flex-col"} style={{ boxShadow: narrow ? `inset 0 1px 0 ${g.line}` : `inset 1px 0 0 ${g.line}` }}>
                    <ChartBlock page={page} />
                    <PlanBlock page={page} narrow={narrow} />
                </aside>
            </div>
            <AnimatePresence>{!wide && railOpen ? <RailOverlay page={page} onClose={() => setRailOpen(false)} /> : null}</AnimatePresence>
        </div>
    );
}

function RailOverlay({ page, onClose }: { page: PageState; onClose: () => void }) {
    const ref = useDismiss<HTMLDivElement>(true, onClose);
    return (
        <Reveal from="right" className="absolute inset-y-2 left-2 z-30 flex w-[300px] flex-col overflow-hidden rounded-[12px]" style={{ background: g.menu, boxShadow: floatShadow }}>
            <div ref={ref} className="flex min-h-0 flex-1 flex-col">
                <Rail page={page} onPicked={onClose} />
            </div>
        </Reveal>
    );
}

function Rail({ page, onPicked }: { page: PageState; onPicked?: () => void }) {
    const filters = useJobFilters();
    const scoped = filterJobs(jobs, filters.who, null);
    return (
        <>
            <div className="shrink-0 px-3.5 pb-2.5 pt-3.5">
                <ConnectionLine withSource={false} />
                <div className="mt-4 flex items-baseline justify-between gap-2">
                    <h2 className="text-[13px] font-semibold" style={{ color: g.text }}>
                        Jobs
                    </h2>
                    <CostLegend />
                </div>
                <div className="mt-1">
                    <CostTotal list={scoped} size="sm" />
                </div>
                <div className="mt-3">
                    <CostBars list={scoped} height={40} compact selected={filters.day} onPick={filters.setDay} />
                </div>
                <div className="mt-3 flex flex-wrap items-center gap-1.5">
                    <WhoSwitch value={filters.who} onChange={filters.setWho} size="sm" />
                    {filters.day ? <DayChip day={filters.day} onClear={() => filters.setDay(null)} /> : null}
                </div>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto px-1.5 pb-4 [scrollbar-width:thin]">
                <JobList
                    dense
                    list={filterJobs(jobs, filters.who, filters.day)}
                    selectedId={page.jobId ?? page.result.job.id}
                    onSelect={(job) => {
                        page.setJobId(job.id);
                        if (job.result) {
                            page.setResultId(job.result);
                            onPicked?.();
                        }
                    }}
                    detail={(job) => (job.result ? null : <JobDetail job={job} className="px-2.5 pb-3 pt-2" />)}
                />
            </div>
        </>
    );
}

function Center({ page, showRailButton, onRail }: { page: PageState; showRailButton: boolean; onRail: () => void }) {
    const [showSql, setShowSql] = useState(false);
    const { result } = page;
    return (
        <section aria-label="Result" className="flex min-h-0 min-w-0 flex-1 flex-col">
            <div className="flex h-11 shrink-0 items-center gap-3 px-3">
                {showRailButton ? <IconButton label="Jobs" icon={History} onClick={onRail} /> : null}
                <ResultMenu results={results} value={page.resultId} onChange={page.setResultId} />
                <RunFacts result={result} className="min-w-0 flex-nowrap overflow-hidden text-[12px]" />
            </div>
            <div className="shrink-0 px-3 pb-2">
                <button type="button" aria-expanded={showSql} onClick={() => setShowSql(!showSql)} className="group flex w-full min-w-0 items-center gap-1.5 text-left">
                    {showSql ? <ChevronDown size={13} strokeWidth={stroke} className="shrink-0" style={{ color: g.mute }} aria-hidden /> : <ChevronRight size={13} strokeWidth={stroke} className="shrink-0" style={{ color: g.mute }} aria-hidden />}
                    <span className={`${mono} min-w-0 flex-1 truncate text-[12px] group-hover:text-[var(--soft)]`} style={{ color: g.mute }}>
                        {showSql ? "The query" : oneLine(result.sql)}
                    </span>
                </button>
                {showSql ? <SqlBlock sql={result.sql} className="mt-1.5" /> : null}
            </div>
            <ResultGrid key={result.id} result={result} dense profileOpen={page.start.profile} className="min-h-0 flex-1" />
            <p className="shrink-0 px-3 py-1.5 text-[12px] tabular-nums" style={{ color: g.mute, boxShadow: `inset 0 1px 0 ${g.line}` }}>
                {fmt.int(result.rows.length)} rows, {result.columns.length} columns. Hover a profile for its exact numbers.
            </p>
        </section>
    );
}

function ChartBlock({ page }: { page: PageState }) {
    const { result, spec } = page;
    return (
        <section aria-label="Chart" className="flex min-h-0 min-w-0 flex-1 flex-col px-3.5 pb-3 pt-3">
            <div className="flex items-center gap-2">
                <h2 className="min-w-0 flex-1 truncate text-[13px] font-semibold" style={{ color: g.text }}>
                    {chartHeading(result, spec)}
                </h2>
                <ChartTypeSwitch result={result} spec={spec} onSpec={page.setSpec} size="sm" />
            </div>
            <div className="-ml-2 mt-1.5">
                <AxisPickers result={result} spec={spec} onSpec={page.setSpec} openMenu={page.start.menu} size="sm" />
            </div>
            <div className="mt-1 min-h-[18px]">
                <ChartLegend data={chartOf(result, spec)} type={spec.type} />
            </div>
            <ChartCanvas result={result} spec={spec} dense className="mt-2 min-h-[140px] flex-1" />
            <div className="mt-2 flex justify-end">
                <SendToAgent tag={chartTag(result, spec)} tone="ghost" />
            </div>
        </section>
    );
}

function PlanBlock({ page, narrow }: { page: PageState; narrow: boolean }) {
    const { result } = page;
    return (
        <section aria-label="Plan" className="shrink-0 overflow-y-auto px-3.5 pb-3.5 pt-3" style={{ boxShadow: narrow ? `inset 1px 0 0 ${g.line}` : `inset 0 1px 0 ${g.line}` }}>
            <div className="flex items-baseline gap-2">
                <h2 className="text-[13px] font-semibold" style={{ color: g.text }}>
                    Plan
                </h2>
                <span className="text-[12px] tabular-nums" style={{ color: g.mute }}>
                    {fmt.ms(result.elapsedMs)} elapsed, {fmt.ms(result.slotMs)} of slot time
                </span>
            </div>
            <PlanGraph key={result.id} result={result} compact className="mt-2.5" />
            <PlanNote result={result} className="mt-2.5 text-[12px] leading-[17px]" />
        </section>
    );
}
