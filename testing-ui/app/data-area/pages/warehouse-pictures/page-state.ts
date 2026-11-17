"use client";

// The state every variant shares: which result is open, which view, the chart of each result, the selected job.
// `?state=` opens the page in any of its states, so a screenshot can show it.

import { useMemo, useState } from "react";
import { chartOf, failedJob, resultById, results, type ChartSpec, type Result, type ResultId } from "./logic";
import type { AxisMenu } from "./parts";

export type View = "rows" | "chart" | "plan" | "jobs";

/** Every state a screenshot can ask for. */
export const pageStates = ["rows", "profile", "chart", "bars", "grouped", "axes", "scatter", "plan", "jobs", "failed"] as const;

type Start = { result: ResultId; view: View; profile?: string; menu: AxisMenu; job: string | null; specs: Record<ResultId, ChartSpec> };

function startOf(state: string | null, fallback: { result: ResultId; view: View }): Start {
    const specs = Object.fromEntries(results.map((result) => [result.id, result.chart])) as Record<ResultId, ChartSpec>;
    const base: Start = { ...fallback, menu: null, job: null, specs };
    switch (state) {
        case "rows":
            return { ...base, result: "events", view: "rows" };
        case "profile":
            return { ...base, result: "events", view: "rows", profile: "engagement_ms" };
        case "chart":
            return { ...base, result: "active", view: "chart" };
        case "bars":
            return { ...base, result: "sports", view: "chart" };
        case "grouped":
            return { ...base, result: "events", view: "chart", specs: { ...specs, events: { ...specs.events, group: "os" } } };
        case "axes":
            return { ...base, result: "events", view: "chart", menu: "x" };
        case "scatter":
            return { ...base, result: "active", view: "chart", specs: { ...specs, active: { ...specs.active, type: "scatter" } } };
        case "plan":
            return { ...base, result: "active", view: "plan" };
        case "jobs":
            return { ...base, view: "jobs" };
        case "failed":
            return { ...base, view: "jobs", job: failedJob.id };
        default:
            return base;
    }
}

export function usePageState(state: string | null, fallback: { result: ResultId; view: View }) {
    // The state of the URL is read once, when the page opens; after that the page is the owner's.
    // eslint-disable-next-line react-hooks/exhaustive-deps
    const start = useMemo(() => startOf(state, fallback), []);
    const [resultId, setResultId] = useState<ResultId>(start.result);
    const [view, setView] = useState<View>(start.view);
    const [specs, setSpecs] = useState(start.specs);
    const [jobId, setJobId] = useState<string | null>(start.job);
    const result = resultById.get(resultId) ?? results[0];
    const spec = specs[resultId];
    return {
        state,
        start,
        result,
        resultId,
        setResultId,
        view,
        setView,
        spec,
        setSpec: (next: ChartSpec) => setSpecs((current) => ({ ...current, [resultId]: next })),
        specs,
        setSpecFor: (id: ResultId, next: ChartSpec) => setSpecs((current) => ({ ...current, [id]: next })),
        jobId,
        setJobId,
    };
}

export type PageState = ReturnType<typeof usePageState>;

/** The heading of a chart: the result's own title when the chart is the one it got in one click. */
export function chartHeading(result: Result, spec: ChartSpec): string {
    const standard = spec.x === result.chart.x && spec.y === result.chart.y && spec.group === result.chart.group && spec.agg === result.chart.agg;
    if (standard) return result.chartTitle;
    const data = chartOf(result, spec);
    return `${data.yName} by ${spec.x}${spec.group ? `, for each ${spec.group}` : ""}${data.step === "hour" ? ", per hour" : ""}`;
}
