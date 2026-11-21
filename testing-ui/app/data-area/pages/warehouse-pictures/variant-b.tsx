"use client";

// B, "Report": the run reads top to bottom like a page, with nothing behind a tab: the query, the chart, the rows
// with a profile above each column, then the plan. The jobs live in the margin, always in sight, with the cost per day.

import { useEffect, useRef } from "react";
import { SendToAgent, g } from "../../kit";
import { chartOf, jobs, results } from "./logic";
import { chartHeading, usePageState } from "./page-state";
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
    ResultMenu,
    RunFacts,
    SqlBlock,
    WhoSwitch,
    chartTag,
    filterJobs,
    useJobFilters,
} from "./parts";

export function VariantB({ state }: { state: string | null }) {
    const page = usePageState(state, { result: "active", view: "chart" });
    const filters = useJobFilters();
    const { result, spec } = page;
    const scroller = useRef<HTMLElement>(null);
    const sections = { rows: useRef<HTMLElement>(null), plan: useRef<HTMLElement>(null) };
    const jobsPane = useRef<HTMLElement>(null);
    // A state asked in the URL scrolls the page to its part, as the reader would.
    useEffect(() => {
        const target = page.start.view === "rows" ? sections.rows.current : page.start.view === "plan" ? sections.plan.current : null;
        if (target && scroller.current) scroller.current.scrollTop = target.offsetTop - 24;
        if (page.start.job) jobsPane.current?.querySelector('[aria-pressed="true"]')?.scrollIntoView({ block: "center" });
        // eslint-disable-next-line react-hooks/exhaustive-deps
    }, []);
    const gridHeight = Math.min(480, 134 + result.rows.length * 34 + 2);
    const scoped = filterJobs(jobs, filters.who, null);
    return (
        <div className="flex h-full min-h-0">
            <main ref={scroller} className="min-h-0 min-w-0 flex-1 overflow-y-auto [scrollbar-width:thin]">
                <article className="mx-auto max-w-[1040px] px-10 pb-20 pt-7">
                    <div className="flex items-start gap-4">
                        <div className="min-w-0 flex-1">
                            <ResultMenu results={results} value={page.resultId} onChange={page.setResultId} size="lg" />
                            <RunFacts result={result} className="mt-1.5" />
                        </div>
                        <SendToAgent tag={chartTag(result, spec)} />
                    </div>
                    <SqlBlock sql={result.sql} className="mt-5" />

                    <section aria-label="Chart" className="mt-10">
                        <div className="flex flex-wrap items-center gap-x-3 gap-y-2">
                            <h3 className="text-[14px] font-semibold tracking-[-0.005em]" style={{ color: g.text }}>
                                {chartHeading(result, spec)}
                            </h3>
                            <span className="flex-1" />
                            <AxisPickers result={result} spec={spec} onSpec={page.setSpec} openMenu={page.start.menu} size="sm" />
                            <ChartTypeSwitch result={result} spec={spec} onSpec={page.setSpec} size="sm" />
                        </div>
                        <div className="mt-2 min-h-[20px]">
                            <ChartLegend data={chartOf(result, spec)} type={spec.type} />
                        </div>
                        <ChartCanvas result={result} spec={spec} className="mt-3 h-[300px]" />
                    </section>

                    <section ref={sections.rows} aria-label="Rows" className="mt-12">
                        <div className="flex items-baseline gap-3">
                            <h3 className="text-[14px] font-semibold tracking-[-0.005em]" style={{ color: g.text }}>
                                Rows
                            </h3>
                            <span className="text-[12.5px]" style={{ color: g.mute }}>
                                Hover a profile for its exact numbers
                            </span>
                        </div>
                        <div className="mt-3 overflow-hidden rounded-[12px]" style={{ boxShadow: `inset 0 0 0 1px ${g.line}` }}>
                            <ResultGrid key={result.id} result={result} profileOpen={page.start.profile} style={{ height: gridHeight }} />
                        </div>
                    </section>

                    <section ref={sections.plan} aria-label="Plan" className="mt-12">
                        <div className="flex flex-wrap items-baseline gap-x-5 gap-y-1">
                            <h3 className="text-[14px] font-semibold tracking-[-0.005em]" style={{ color: g.text }}>
                                Plan
                            </h3>
                            <PlanFacts result={result} />
                        </div>
                        <PlanGraph key={result.id} result={result} className="mt-4" />
                        <PlanNote result={result} className="mt-4 max-w-[72ch]" />
                    </section>
                </article>
            </main>

            <aside ref={jobsPane} aria-label="Jobs" className="flex w-[336px] shrink-0 flex-col" style={{ background: "rgba(255,255,255,0.022)" }}>
                <div className="shrink-0 px-5 pb-3 pt-6">
                    <div className="flex items-baseline justify-between gap-3">
                        <h2 className="text-[14px] font-semibold tracking-[-0.005em]" style={{ color: g.text }}>
                            Jobs
                        </h2>
                        <ConnectionLine withSource={false} className="justify-end" />
                    </div>
                    <div className="mt-3">
                        <CostTotal list={scoped} size="sm" />
                    </div>
                    <div className="mt-4">
                        <CostBars list={scoped} height={56} compact selected={filters.day} onPick={filters.setDay} />
                    </div>
                    <CostLegend className="mt-3" />
                    <div className="mt-4 flex flex-wrap items-center gap-2">
                        <WhoSwitch value={filters.who} onChange={filters.setWho} size="sm" />
                        {filters.day ? <DayChip day={filters.day} onClear={() => filters.setDay(null)} /> : null}
                    </div>
                </div>
                <div className="min-h-0 flex-1 overflow-y-auto px-2.5 pb-6 [scrollbar-width:thin]">
                    <JobList
                        dense
                        list={filterJobs(jobs, filters.who, filters.day)}
                        selectedId={page.jobId}
                        onSelect={(job) => page.setJobId(page.jobId === job.id ? null : job.id)}
                        detail={(job) => (
                            <JobDetail
                                job={job}
                                className="px-2.5 pb-4 pt-2"
                                onOpenResult={(id) => {
                                    page.setResultId(id);
                                    if (scroller.current) scroller.current.scrollTop = 0;
                                }}
                            />
                        )}
                    />
                </div>
            </aside>
        </div>
    );
}
