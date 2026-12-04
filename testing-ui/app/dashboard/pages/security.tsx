"use client";

// Security: the known holes in every project's packages, sorted by what to do first (TODO.md section 54). Act now is a
// hole exploited in the wild, or critical and reached by the code; only those are pushed to the iPhone. Each row opens
// on the hole (the advisories, what an attacker gets) and the fix (where the code reaches it, the update, its size in
// lines). "Fix it" opens a draft PR whose title never names the hole; nothing merges without you.

import { ProjectMark, projectOfRepo, useProjects } from "../../shared/project-tools";
import { and } from "./projects.data";
import { useEffect, useState, useSyncExternalStore } from "react";
import { ArrowUpRight, BellRing, Flame, GitMerge, GitPullRequest, Layers, RefreshCw, ShieldCheck, Wrench } from "lucide-react";
import { say } from "../../data-area/kit";
import { SearchField } from "../../notion-layout/data";
import { Button, Callout, Caret, Facts, Fold, Heading, Page as NotionPage, Segmented, Spinner, Status, Tag, mono, n, stroke, tones, type Tone } from "../../notion-layout/notion";
import { ProjectIcon } from "../../variants/v11-sidebar";
import { NOW, fmt } from "../data";
import { clockNow } from "../state";
import { lastCheck, startAlerts, watched, type Advisory, type Alert, type Reach, type Severity } from "./security.data";

// The state, outside React, so the page list's count follows a fix ----------------------------------------------------

let security = { alerts: startAlerts, checked: lastCheck, checking: false, off: new Set<string>() as ReadonlySet<string> };
const listeners = new Set<() => void>();
const subscribe = (listener: () => void) => {
    listeners.add(listener);
    return () => listeners.delete(listener);
};
const set = (change: Partial<typeof security>) => {
    security = { ...security, ...change };
    listeners.forEach((listener) => listener());
};
const update = (id: string, change: Partial<Alert>) => set({ alerts: security.alerts.map((alert) => (alert.id === id ? { ...alert, ...change } : alert)) });
const useSecurity = () => useSyncExternalStore(subscribe, () => security, () => security);

// The order ----------------------------------------------------------------------------------------------------------

type Urgency = "now" | "week" | "review" | "later" | "done";
const rank: Record<Severity, number> = { critical: 0, high: 1, moderate: 2, low: 3 };
const exploited = (alert: Alert) => alert.advisories.find((advisory) => advisory.kev);
const worst = (alert: Alert): Severity => alert.advisories.reduce<Severity>((most, advisory) => (rank[advisory.severity] < rank[most] ? advisory.severity : most), "low");
const total = (alert: Alert) => alert.advisories.length + Object.values(alert.more ?? {}).reduce((sum, count) => sum + count, 0);
const topChance = (alert: Alert) => Math.max(0, ...alert.advisories.map((advisory) => advisory.epss?.chance ?? 0));

/** Exploited in the wild, or critical and reached: now. Reached or not sure: this week. The rest waits. */
function urgencyOf(alert: Alert): Urgency {
    if (alert.status === "review") return "review";
    if (alert.status === "fixed" || alert.status === "ignored") return "done";
    if (exploited(alert) || (worst(alert) === "critical" && alert.reach.state === "reached")) return "now";
    return alert.reach.state === "not-reached" ? "later" : "week";
}

/** Exploited first, then reached, then the chance of an exploit, then the severity (TODO.md 54, "Sort"). */
const byOrder = (a: Alert, b: Alert) =>
    Number(Boolean(exploited(b))) - Number(Boolean(exploited(a))) || Number(b.reach.state === "reached") - Number(a.reach.state === "reached") || topChance(b) - topChance(a) || rank[worst(a)] - rank[worst(b)];

/** Open holes to fix now, for the count beside "Security" in the page list. */
export const useUrgentCount = () =>
    useSyncExternalStore(
        subscribe,
        () => security.alerts.filter((alert) => !security.off.has(alert.project) && urgencyOf(alert) === "now").length,
        () => 0,
    );

// Actions ------------------------------------------------------------------------------------------------------------

const nextPr: Record<string, number> = { bastion: 92, fitfight: 319, "voice-agent": 65, blend: 88, pitlane: 23 };
const projectName = (id: string) => watched.find((project) => project.id === id)?.name ?? id;

/** A workspace per project with the update, the gate run, and a draft PR. An update that closes other alerts takes them along. */
function fixIt(ids: string[]) {
    const opened = clockNow();
    ids.forEach((id, index) => {
        const alert = security.alerts.find((item) => item.id === id);
        if (!alert) return;
        const pr = { number: nextPr[alert.project]++, title: `Update ${alert.pkg} to ${alert.to}`, gate: "running" as const, opened };
        [id, ...(alert.fix.closes ?? [])].forEach((closed) => update(closed, { status: "review", pr, ignored: undefined }));
        window.setTimeout(
            () => [id, ...(alert.fix.closes ?? [])].forEach((closed) => update(closed, { pr: { ...pr, gate: "passed", lines: alert.fix.lines[0] } })),
            3600 + index * 900,
        );
    });
    const names = ids.map((id) => security.alerts.find((alert) => alert.id === id)).filter((alert): alert is Alert => Boolean(alert));
    say(names.length === 1 ? `${projectName(names[0].project)}: a workspace opens with ${names[0].pkg} ${names[0].to}, and runs the gate.` : `${names.length} workspaces open, one per project, and run the gate.`);
}

function merge(alert: Alert) {
    if (!alert.pr) return;
    const merged = { ...alert.pr, merged: clockNow() };
    security.alerts.filter((item) => item.pr?.number === alert.pr?.number && item.project === alert.project).forEach((item) => update(item.id, { status: "fixed", pr: merged }));
    say(`PR #${alert.pr.number} merged. ${projectName(alert.project)} is checked again in a minute.`);
}

function check() {
    set({ checking: true });
    window.setTimeout(() => {
        set({ checking: false, checked: clockNow() });
        say(`Asked OSV.dev about ${fmt.int(packageCount())} packages: nothing new since the last check.`);
    }, 1800);
}

const packageCount = () => watched.filter((project) => !security.off.has(project.id)).reduce((sum, project) => sum + project.lockFiles.reduce((all, file) => all + file.packages, 0), 0);

// Words --------------------------------------------------------------------------------------------------------------

const severityLook: Record<Severity, { label: string; tone: Tone }> = {
    critical: { label: "Critical", tone: "red" },
    high: { label: "High", tone: "orange" },
    moderate: { label: "Moderate", tone: "yellow" },
    low: { label: "Low", tone: "gray" },
};
const reachLook: Record<Reach, { label: string; tone: Tone }> = {
    reached: { label: "Reached", tone: "orange" },
    "not-reached": { label: "Not reached", tone: "green" },
    unknown: { label: "Not sure", tone: "default" },
};
const groupLook: Record<Urgency, { label: string; tone: Tone; hint: string }> = {
    now: { label: "Act now", tone: "red", hint: "Exploited in the wild, or critical and reached. Pushed to your iPhone." },
    week: { label: "This week", tone: "orange", hint: "Reached by the code, or not sure." },
    review: { label: "In review", tone: "blue", hint: "A draft PR waits for your yes." },
    later: { label: "Not reached", tone: "default", hint: "The code does not reach them. Update when convenient." },
    done: { label: "Done", tone: "green", hint: "Merged, or ignored with a reason." },
};
const order: Urgency[] = ["now", "week", "review", "later", "done"];

const paris = (options: Intl.DateTimeFormatOptions) => new Intl.DateTimeFormat("en-GB", { timeZone: "Europe/Paris", ...options });
const dayOf = (time: number) => paris({ year: "numeric", month: "2-digit", day: "2-digit" }).format(time);
/** 4 min ago, Today 4:20 PM, Yesterday 11:05 AM, Fri 13 Nov. */
function when(time: number, now: number) {
    const minutes = Math.round((now - time) / 60_000);
    if (minutes < 60) return minutes < 1 ? "Just now" : `${minutes} min ago`;
    if (dayOf(time) === dayOf(now)) return `Today ${fmt.clock(time)}`;
    if (dayOf(time) === dayOf(now - 86_400_000)) return `Yesterday ${fmt.clock(time)}`;
    return paris({ weekday: "short", day: "numeric", month: "short" }).format(time);
}
/** 2025-12-03 → 3 Dec 2025 */
const published = (day: string) => new Intl.DateTimeFormat("en-GB", { timeZone: "UTC", day: "numeric", month: "short", year: "numeric" }).format(Date.parse(day));
const percent = (value: number) => `${(value * 100).toFixed(value >= 0.1 ? 1 : value >= 0.01 ? 1 : 2).replace(/\.0+$/, "")}%`;
const linesOf = (alert: Alert) => {
    const [low, high] = alert.fix.lines;
    if (high === 0) return "0 lines";
    return low === high ? `${low} lines` : `${low} to ${high} lines`;
};
const osv = (id: string) => `https://osv.dev/vulnerability/${id}`;

// Small parts --------------------------------------------------------------------------------------------------------

function Dot({ tone }: { tone: Tone }) {
    return <span aria-hidden className="size-[7px] shrink-0 rounded-full" style={{ background: tones[tone].dot }} />;
}

function SeverityTag({ severity, count }: { severity: Severity; count?: number }) {
    return (
        <span className="inline-flex items-center gap-1.5">
            <Tag tone={severityLook[severity].tone}>{severityLook[severity].label}</Tag>
            {count && count > 1 ? (
                <span className="text-[13px] tabular-nums" style={{ color: n.faint }} title={`${count} advisories`}>
                    {count}
                </span>
            ) : null}
        </span>
    );
}

function StatePill({ alert, urgency }: { alert: Alert; urgency: Urgency }) {
    if (alert.status === "review" && alert.pr)
        return alert.pr.gate === "running" ? (
            <Status tone="blue" busy>
                Gate running
            </Status>
        ) : (
            <Status tone="green">PR #{alert.pr.number} ready</Status>
        );
    if (alert.status === "fixed") return <Status tone="green">Merged</Status>;
    if (alert.status === "ignored") return <Status tone="gray">Ignored</Status>;
    return <Status tone={urgency === "now" ? "red" : urgency === "week" ? "orange" : "default"}>Open</Status>;
}

/** A link out, to the advisory or the package's list on OSV.dev. */
function Out({ href, children }: { href: string; children: React.ReactNode }) {
    return (
        <a href={href} target="_blank" rel="noreferrer" className="inline-flex items-center gap-0.5 rounded-[3px] underline decoration-[color-mix(in_srgb,var(--theme-text)_25%,transparent)] underline-offset-[3px] hover:bg-[var(--theme-tint)]" style={{ color: n.soft }}>
            {children}
            <ArrowUpRight size={12} strokeWidth={stroke} aria-hidden />
        </a>
    );
}

function Code({ children }: { children: React.ReactNode }) {
    return (
        <code className={`${mono} rounded-[4px] px-1 py-px text-[12.5px]`} style={{ background: n.tint, color: n.text }}>
            {children}
        </code>
    );
}

// The open row: the hole -------------------------------------------------------------------------------------------

function AdvisoryLine({ advisory }: { advisory: Advisory }) {
    return (
        <li className="py-2" style={{ boxShadow: `inset 0 -1px 0 ${n.line}` }}>
            <p className="flex items-start gap-2 text-[14px] leading-[1.45]" style={{ color: n.text }}>
                <span className="mt-px">
                    <Tag tone={severityLook[advisory.severity].tone}>{severityLook[advisory.severity].label}</Tag>
                </span>
                <span className="min-w-0">{advisory.title}</span>
            </p>
            <p className="mt-1 flex flex-wrap items-center gap-x-2.5 gap-y-1 text-[12.5px]" style={{ color: n.faint }}>
                <Out href={osv(advisory.id)}>
                    <span className={mono}>{advisory.id}</span>
                </Out>
                {advisory.cve ?? advisory.kev?.cve ? <span className={mono}>{advisory.cve ?? advisory.kev?.cve}</span> : null}
                <span>{published(advisory.published)}</span>
                {advisory.epss ? <span title="FIRST EPSS: the chance of an exploit in the next 30 days">EPSS {percent(advisory.epss.chance)}</span> : <span>No CVE yet, so no EPSS</span>}
                <span>Fixed in {advisory.fixed}</span>
            </p>
        </li>
    );
}

function TheHole({ alert, now }: { alert: Alert; now: number }) {
    const kev = exploited(alert);
    const more = Object.entries(alert.more ?? {}) as [Severity, number][];
    const hidden = more.reduce((sum, [, count]) => sum + count, 0);
    return (
        <div className="min-w-0">
            {kev?.kev ? (
                <div className="mb-5">
                    <Callout tone="red" icon={<Flame size={18} strokeWidth={stroke} />}>
                        <p className="font-medium">Exploited in the wild</p>
                        <p className="mt-0.5" style={{ color: n.soft }}>
                            CISA added {kev.kev.cve}
                            {kev.kev.name ? ` (${kev.kev.name})` : ""} to its list of exploited holes on {published(kev.kev.added)}
                            {kev.kev.ransomware ? ", and ransomware uses it" : ""}.{" "}
                            {kev.epss ? `EPSS gives it ${percent(kev.epss.chance)} for the next 30 days, higher than ${Math.floor(kev.epss.percentile * 1000) / 10}% of all CVEs.` : ""}
                        </p>
                    </Callout>
                </div>
            ) : null}
            <p className="text-[15px] font-medium leading-[1.45]" style={{ color: n.text }}>
                {alert.gets}
            </p>
            <div className="mt-4">
                <Facts
                    rows={[
                        [
                            "Package",
                            <span key="pkg">
                                <Code>
                                    {alert.pkg} {alert.from}
                                </Code>
                                {alert.via ? <span style={{ color: n.soft }}> inside {alert.via}</span> : null}
                            </span>,
                        ],
                        ["Lock file", <span key="lock" className={`${mono} text-[12.5px] [overflow-wrap:anywhere]`}>{alert.lockFiles.join(", ")}</span>],
                        ["Runs", alert.runs === "server" ? "On a server that faces the internet" : alert.runs === "build" ? "Only while building" : "In the app, on people's devices"],
                        ["Found", `${when(alert.found, now)}${alert.raised ? "" : ", by the hourly check"}`],
                        ...(alert.raised ? ([["Why now", alert.raised.why]] as [string, string][]) : []),
                        ["Told you", alert.notified ? `On your iPhone and Mac, ${when(alert.notified, now).replace(/^Today/, "today")}` : "On this page only: a push is for exploited, or critical and reached"],
                    ]}
                />
            </div>
            <Heading className="mt-6" count={total(alert)}>
                Advisories
            </Heading>
            <ul className="mt-1.5" style={{ boxShadow: `inset 0 1px 0 ${n.line}` }}>
                {alert.advisories.map((advisory) => (
                    <AdvisoryLine key={advisory.id} advisory={advisory} />
                ))}
            </ul>
            {hidden ? (
                <p className="mt-2.5 text-[13.5px]" style={{ color: n.soft }}>
                    And {hidden} more: {more.map(([severity, count]) => `${count} ${severityLook[severity].label.toLowerCase()}`).join(", ")}.{" "}
                    <Out href={`https://osv.dev/list?ecosystem=npm&q=${encodeURIComponent(alert.pkg)}`}>All on OSV.dev</Out>
                </p>
            ) : null}
        </div>
    );
}

// The open row: the fix --------------------------------------------------------------------------------------------

function Places({ alert }: { alert: Alert }) {
    if (!alert.reach.places.length) return null;
    return (
        <ul className="mt-3 flex flex-col gap-2">
            {alert.reach.places.map((place) => (
                <li key={`${place.file}:${place.line}`} className="overflow-hidden rounded-[6px]" style={{ boxShadow: `inset 0 0 0 1px ${n.line}` }}>
                    <p className="flex items-center gap-2 px-2.5 pt-1.5 text-[12.5px]" style={{ color: n.soft }}>
                        <span className={mono}>
                            {place.file}:{place.line}
                        </span>
                        {place.workspace ? <Tag tone="purple">Workspace Admin charts</Tag> : null}
                    </p>
                    <pre className={`${mono} overflow-x-auto px-2.5 pb-2 pt-1 text-[12.5px] leading-[1.5] [scrollbar-width:thin]`} style={{ color: n.text }}>
                        <span className="mr-3 select-none tabular-nums" style={{ color: n.faint }}>
                            {place.line}
                        </span>
                        {place.code}
                    </pre>
                </li>
            ))}
        </ul>
    );
}

function Change({ alert }: { alert: Alert }) {
    const change = alert.fix.change;
    if (!change) return null;
    return (
        <div className="mt-4 overflow-hidden rounded-[6px]" style={{ boxShadow: `inset 0 0 0 1px ${n.line}` }}>
            <p className={`${mono} px-2.5 pt-1.5 text-[12.5px]`} style={{ color: n.soft }}>
                {change.file}
            </p>
            <pre className={`${mono} overflow-x-auto pb-2 pt-1 text-[12.5px] leading-[1.5] [scrollbar-width:thin]`}>
                {(change.before ?? []).map((line) => (
                    <span key={`-${line}`} className="block px-2.5" style={{ background: tones.red.wash, color: n.text }}>
                        <span className="mr-2 select-none" style={{ color: tones.red.dot }}>
                            −
                        </span>
                        {line}
                    </span>
                ))}
                {change.after.map((line, index) => (
                    <span key={`+${index}`} className="block whitespace-pre px-2.5" style={{ background: tones.green.wash, color: n.text }}>
                        <span className="mr-2 select-none" style={{ color: tones.green.dot }}>
                            +
                        </span>
                        {line}
                    </span>
                ))}
            </pre>
        </div>
    );
}

const reasons = ["Not reached", "Only while building", "Comes with another update", "I accept the risk"] as const;
const untils = [
    { id: "week", label: "1 week", days: 7 },
    { id: "month", label: "1 month", days: 30 },
    { id: "version", label: "A new version", days: 0 },
] as const;

function IgnoreForm({ alert, close }: { alert: Alert; close: () => void }) {
    const [reason, setReason] = useState<(typeof reasons)[number]>(alert.reach.state === "not-reached" ? (alert.runs === "build" ? "Only while building" : "Not reached") : "I accept the risk");
    const [until, setUntil] = useState<(typeof untils)[number]["id"]>("month");
    const pick = untils.find((item) => item.id === until) ?? untils[1];
    const label = pick.days ? paris({ day: "numeric", month: "short" }).format(clockNow() + pick.days * 86_400_000) : `${alert.pkg} ships a version after ${alert.to}`;
    return (
        <div className="mt-4 rounded-[8px] p-3.5" style={{ background: n.tint, boxShadow: `inset 0 0 0 1px ${n.line}` }}>
            <p className="text-[14px] font-medium" style={{ color: n.text }}>
                Ignore {alert.pkg} in {projectName(alert.project)}
            </p>
            <div className="mt-3 flex flex-col gap-2.5 text-[13.5px]" style={{ color: n.soft }}>
                <div className="flex flex-wrap items-center gap-2">
                    <span className="w-[52px]">Why</span>
                    <div className="flex flex-wrap gap-1">
                        {reasons.map((item) => (
                            <button
                                key={item}
                                type="button"
                                aria-pressed={reason === item}
                                onClick={() => setReason(item)}
                                className="h-7 rounded-[6px] px-2.5 transition-colors duration-100 hover:bg-[var(--theme-tint)]"
                                style={reason === item ? { background: n.press, color: n.text } : { color: n.soft, boxShadow: `inset 0 0 0 1px ${n.line}` }}
                            >
                                {item}
                            </button>
                        ))}
                    </div>
                </div>
                <div className="flex flex-wrap items-center gap-2">
                    <span className="w-[52px]">Until</span>
                    <Segmented label="Until" options={untils.map((item) => ({ id: item.id, label: item.label }))} value={until} onChange={setUntil} />
                    <span style={{ color: n.faint }}>{pick.days ? `back on ${label}` : `back when ${label}`}</span>
                </div>
            </div>
            <div className="mt-3.5 flex gap-2">
                <Button
                    tone="primary"
                    small
                    onClick={() => {
                        update(alert.id, { status: "ignored", ignored: { reason, until: label, at: clockNow() } });
                        say(`Ignored until ${label}. It comes back sooner if it is exploited in the wild.`);
                        close();
                    }}
                >
                    Ignore
                </Button>
                <Button tone="ghost" small onClick={close}>
                    Cancel
                </Button>
            </div>
        </div>
    );
}

function TheFix({ alert, urgency, now }: { alert: Alert; urgency: Urgency; now: number }) {
    const [ignoring, setIgnoring] = useState(false);
    const reach = reachLook[alert.reach.state];
    const closes = (alert.fix.closes ?? []).map((id) => security.alerts.find((item) => item.id === id)).filter((item): item is Alert => Boolean(item));
    const lockOnly = alert.fix.lines[1] === 0;
    return (
        <div className="min-w-0">
            <div className="flex items-center gap-2">
                <h3 className="text-[15px] font-semibold" style={{ color: n.text }}>
                    Does the code reach it?
                </h3>
                <Status tone={reach.tone}>{reach.label}</Status>
            </div>
            <p className="mt-1.5 text-[14px] leading-[1.55]" style={{ color: n.soft }}>
                {alert.reach.text}
            </p>
            <Places alert={alert} />

            <h3 className="mt-6 text-[15px] font-semibold" style={{ color: n.text }}>
                The fix
            </h3>
            <p className="mt-1.5 text-[14px] leading-[1.55]" style={{ color: n.soft }}>
                {alert.fix.text}
            </p>
            <div className="mt-3">
                <Facts
                    rows={[
                        [
                            "Update",
                            <span key="up">
                                <Code>
                                    {alert.pkg} {alert.from} → {alert.to}
                                </Code>
                                <span style={{ color: n.soft }}>, {alert.bump}</span>
                            </span>,
                        ],
                        ["Your code", lockOnly ? "0 lines: the lock file only" : `${linesOf(alert)} in ${alert.fix.files} ${alert.fix.files === 1 ? "file" : "files"}, a guess`],
                        ["Touches", alert.fix.touches],
                        ["Tests", alert.fix.tests],
                        ...(closes.length ? ([["Also closes", closes.map((item) => `${item.pkg} ${item.from}`).join(", ")]] as [string, string][]) : []),
                    ]}
                />
            </div>
            <Change alert={alert} />
            {alert.fix.workaround && alert.status === "open" ? (
                <div className="mt-4">
                    <Callout tone="default" icon={<Wrench size={17} strokeWidth={stroke} />}>
                        <p style={{ color: n.soft }}>{alert.fix.workaround.text}</p>
                        <pre className={`${mono} mt-1.5 overflow-x-auto text-[12.5px]`} style={{ color: n.text }}>
                            {alert.fix.workaround.code}
                        </pre>
                    </Callout>
                </div>
            ) : null}

            {alert.pr ? (
                <div className="mt-5 flex items-start gap-2.5 rounded-[8px] px-3.5 py-3" style={{ boxShadow: `inset 0 0 0 1px ${n.line}` }}>
                    <span className="mt-0.5" style={{ color: alert.status === "fixed" ? tones.purple.dot : tones.green.dot }}>
                        {alert.status === "fixed" ? <GitMerge size={16} strokeWidth={stroke} /> : <GitPullRequest size={16} strokeWidth={stroke} />}
                    </span>
                    <div className="min-w-0 flex-1 text-[14px]">
                        <p style={{ color: n.text }}>
                            <span className="font-medium">#{alert.pr.number}</span> {alert.pr.title}
                        </p>
                        <p className="mt-0.5 text-[13px]" style={{ color: n.soft }}>
                            {alert.status === "fixed" && alert.pr.merged
                                ? `Merged ${when(alert.pr.merged, now).replace(/^Today/, "today")}`
                                : alert.pr.gate === "running"
                                  ? "Draft. The gate is running"
                                  : `Draft, opened ${when(alert.pr.opened, now).replace(/^Today/, "today")}. The gate passed`}
                            {alert.pr.lines !== undefined && alert.pr.gate === "passed" ? `. ${alert.pr.lines} ${alert.pr.lines === 1 ? "line" : "lines"} of code, guessed ${linesOf(alert).replace(/ lines$/, "")}` : ""}.
                        </p>
                    </div>
                </div>
            ) : null}
            {alert.status === "ignored" && alert.ignored ? (
                <p className="mt-5 text-[14px]" style={{ color: n.soft }}>
                    Ignored {when(alert.ignored.at, now).replace(/^Today/, "today")}: {alert.ignored.reason.toLowerCase()}. Back {/^\d/.test(alert.ignored.until) ? "on" : "with"} {alert.ignored.until}, or sooner if it is exploited in the wild.
                </p>
            ) : null}

            <div className="mt-5 flex flex-wrap items-center gap-2">
                {alert.status === "open" ? (
                    <>
                        <Button tone={urgency === "later" ? "secondary" : "primary"} icon={Wrench} onClick={() => fixIt([alert.id])}>
                            Fix it
                        </Button>
                        {ignoring ? null : (
                            <Button tone="ghost" onClick={() => setIgnoring(true)} aria-expanded={ignoring}>
                                Ignore until…
                            </Button>
                        )}
                    </>
                ) : null}
                {alert.status === "review" && alert.pr?.gate === "passed" ? (
                    <>
                        <Button tone="primary" icon={GitMerge} onClick={() => merge(alert)}>
                            Merge
                        </Button>
                        <Button tone="ghost" icon={ArrowUpRight} onClick={() => say(`PR #${alert.pr?.number} opens on GitHub.`)}>
                            Open the PR
                        </Button>
                    </>
                ) : null}
                {alert.status === "ignored" ? (
                    <Button
                        tone="ghost"
                        onClick={() => {
                            update(alert.id, { status: "open", ignored: undefined });
                            say(`${alert.pkg} in ${projectName(alert.project)} is watched again.`);
                        }}
                    >
                        Watch it again
                    </Button>
                ) : null}
            </div>
            {ignoring && alert.status === "open" ? <IgnoreForm alert={alert} close={() => setIgnoring(false)} /> : null}
        </div>
    );
}

// The rows -------------------------------------------------------------------------------------------------------------

// One grid, so the columns line up across groups. A narrow tab keeps the package, its severity and its state; the
// project and the reach join at 900 px, the size of the fix at 1,180 px. All of them are in the row once it is open.
const grid =
    "grid grid-cols-[minmax(0,1fr)_112px_128px] @[900px]:grid-cols-[minmax(0,1fr)_120px_112px_116px_128px] @[1180px]:grid-cols-[minmax(0,1fr)_120px_112px_116px_100px_128px] items-center gap-x-3";

function AlertRow({ alert, open, toggle, now }: { alert: Alert; open: boolean; toggle: () => void; now: number }) {
    const urgency = urgencyOf(alert);
    const kev = exploited(alert);
    const reach = reachLook[alert.reach.state];
    return (
        <div data-alert={alert.id} style={{ boxShadow: `inset 0 -1px 0 ${n.line}` }}>
            <button type="button" onClick={toggle} aria-expanded={open} className={`${grid} min-h-[48px] w-full rounded-[6px] px-1.5 text-left text-[14px] transition-colors duration-100 ${open ? "bg-[var(--theme-tint)]" : "hover:bg-[var(--theme-tint)]"}`}>
                <span className="flex min-w-0 items-center gap-2.5">
                    <Caret open={open} size={8} />
                    <ProjectIcon repo={alert.project} state="idle" />
                    <span className="shrink-0 font-medium" style={{ color: n.text }}>
                        {alert.pkg}
                    </span>
                    <span className={`hidden shrink-0 ${mono} text-[12.5px] @[640px]:inline`} style={{ color: n.faint }}>
                        {alert.from} → {alert.to}
                    </span>
                    {kev ? (
                        <span className="inline-flex shrink-0 items-center gap-1 text-[13px] font-medium" style={{ color: tones.red.dot }}>
                            <Flame size={13} strokeWidth={2} aria-hidden />
                            Exploited
                        </span>
                    ) : null}
                    <span className="min-w-0 truncate" style={{ color: n.soft }}>
                        {alert.advisories[0].title.replace(/^[^:]+: /, "")}
                    </span>
                </span>
                <span className="hidden min-w-0 truncate @[900px]:block" style={{ color: n.soft }}>
                    {projectName(alert.project)}
                </span>
                <span>
                    <SeverityTag severity={worst(alert)} count={total(alert)} />
                </span>
                <span className="hidden items-center gap-1.5 @[900px]:flex" style={{ color: n.soft }}>
                    <Dot tone={reach.tone} />
                    {reach.label}
                </span>
                <span className="hidden tabular-nums @[1180px]:block" style={{ color: n.soft }}>
                    {linesOf(alert)}
                </span>
                <span>
                    <StatePill alert={alert} urgency={urgency} />
                </span>
            </button>
            <Fold open={open}>
                {/* In one column the fix comes first: the decision, then the long list of advisories. */}
                <div className="flex flex-col gap-7 pb-7 pl-[38px] pr-4 pt-4 @[900px]:flex-row @[900px]:gap-10 @[900px]:pl-[64px]">
                    <div className="order-2 min-w-0 @[900px]:order-1 @[900px]:w-[min(520px,48%)] @[900px]:shrink-0">
                        <TheHole alert={alert} now={now} />
                    </div>
                    <div className="order-1 min-w-0 flex-1 @[900px]:order-2">
                        <TheFix alert={alert} urgency={urgency} now={now} />
                    </div>
                </div>
            </Fold>
        </div>
    );
}

// What is watched ------------------------------------------------------------------------------------------------------

function Watched({ alerts }: { alerts: Alert[] }) {
    const { off } = useSecurity();
    return (
        <section data-demo="security-watched" className="mt-12" aria-label="Watched projects">
            <Heading className="" count={watched.length}>
                Watched
            </Heading>
            <p className="mt-1 text-[14px]" style={{ color: n.soft }}>
                Every project added to Bastion. Its lock files are read again at once when one changes.
            </p>
            <div className="mt-3" style={{ boxShadow: `inset 0 1px 0 ${n.line}` }}>
                {watched.map((project) => {
                    const on = !off.has(project.id);
                    const open = alerts.filter((alert) => alert.project === project.id && alert.status === "open");
                    const review = alerts.filter((alert) => alert.project === project.id && alert.status === "review").length;
                    const packages = project.lockFiles.reduce((sum, file) => sum + file.packages, 0);
                    return (
                        <div key={project.id} className="grid min-h-[48px] grid-cols-[minmax(0,1fr)_96px_44px] items-center gap-x-3 px-1.5 py-2 text-[14px] @[900px]:grid-cols-[200px_minmax(0,1fr)_110px_150px_44px]" style={{ boxShadow: `inset 0 -1px 0 ${n.line}`, opacity: on ? 1 : 0.55 }}>
                            <span className="flex min-w-0 items-center gap-2.5">
                                <ProjectIcon repo={project.id} state="idle" />
                                <span className="truncate font-medium" style={{ color: n.text }}>
                                    {project.name}
                                </span>
                                {project.real ? <Tag tone="blue">Real</Tag> : null}
                            </span>
                            <span className={`hidden min-w-0 truncate ${mono} text-[12.5px] @[900px]:block`} style={{ color: n.faint }} title={project.lockFiles.map((file) => `${file.file}: ${file.packages}`).join("\n")}>
                                {project.lockFiles.map((file) => file.file).join(", ")}
                            </span>
                            <span className="hidden tabular-nums @[900px]:block" style={{ color: n.soft }}>
                                {fmt.int(packages)} packages
                            </span>
                            <span className="flex items-center gap-1.5" style={{ color: n.soft }}>
                                {!on ? (
                                    "Not watched"
                                ) : open.length ? (
                                    <>
                                        <Dot tone={open.some((alert) => urgencyOf(alert) === "now") ? "red" : "orange"} />
                                        {open.length} open
                                    </>
                                ) : review ? (
                                    <>
                                        <Dot tone="blue" />
                                        {review} in review
                                    </>
                                ) : (
                                    <>
                                        <ShieldCheck size={14} strokeWidth={stroke} style={{ color: tones.green.dot }} aria-hidden />
                                        Clean
                                    </>
                                )}
                            </span>
                            <button
                                type="button"
                                role="switch"
                                aria-checked={on}
                                aria-label={`Watch ${project.name}`}
                                onClick={() => {
                                    const next = new Set(off);
                                    if (on) next.add(project.id);
                                    else next.delete(project.id);
                                    set({ off: next });
                                    say(on ? `${project.name} is not watched any more. Its lock files are not sent.` : `${project.name} is watched again. It is checked in a minute.`);
                                }}
                                className="relative h-[18px] w-[30px] justify-self-end rounded-full transition-colors duration-150"
                                style={{ background: on ? n.accent : n.press }}
                            >
                                <span className="absolute top-[2px] size-[14px] rounded-full bg-white transition-[left] duration-150" style={{ left: on ? 14 : 2 }} />
                            </button>
                        </div>
                    );
                })}
            </div>
        </section>
    );
}

// The page -------------------------------------------------------------------------------------------------------------

type Grouping = "urgency" | "project";
type Group = { id: string; label: React.ReactNode; hint?: string; rows: Alert[] };

export function Page() {
    const { alerts, checked, checking, off } = useSecurity();
    const [now, setNow] = useState(NOW);
    const [grouping, setGrouping] = useState<Grouping>("urgency");
    const projects = useProjects();
    const [query, setQuery] = useState("");
    const [focus, setFocus] = useState<string | null>(() => [...alerts].filter((alert) => urgencyOf(alert) === "now").sort(byOrder)[0]?.id ?? null);
    const [folded, setFolded] = useState<Set<string>>(new Set(["done"]));

    useEffect(() => {
        setNow(clockNow());
        const id = window.setInterval(() => setNow(clockNow()), 30_000);
        return () => window.clearInterval(id);
    }, []);
    // The row opened at the start stays where it is: the page opens at its top. A row opened later is scrolled to.
    const [first] = useState(focus);
    useEffect(() => {
        if (!focus || focus === first) return;
        const frame = requestAnimationFrame(() => document.querySelector(`[data-alert="${focus}"]`)?.scrollIntoView({ block: "nearest", behavior: "smooth" }));
        return () => cancelAnimationFrame(frame);
    }, [focus, first]);

    const watchedAlerts = alerts.filter((alert) => !off.has(alert.project));
    const words = query.trim().toLowerCase();
    const shown = (words ? watchedAlerts.filter((alert) => [alert.pkg, projectName(alert.project), ...alert.advisories.flatMap((advisory) => [advisory.id, advisory.cve ?? "", advisory.kev?.cve ?? "", advisory.title])].some((field) => field.toLowerCase().includes(words))) : watchedAlerts).sort(byOrder);
    const groups: Group[] =
        grouping === "urgency"
            ? order.map((id) => ({ id, label: <Status tone={groupLook[id].tone}>{groupLook[id].label}</Status>, hint: groupLook[id].hint, rows: shown.filter((alert) => urgencyOf(alert) === id) }))
            : // By the owner's projects (Dashboard → Projects): Lexenso, Blend AI, Personal, each with its repositories.
              [...projects.projects.map((project) => ({ id: project.id, name: project.name, mark: <ProjectMark project={project} size={18} /> })), { id: "none", name: "In no project", mark: null }].map((group) => {
                  const repos = watched.filter((repo) => (projectOfRepo(projects, repo.id)?.id ?? "none") === group.id);
                  return {
                      id: group.id,
                      label: (
                          <span className="flex items-center gap-2">
                              {group.mark}
                              {group.name}
                          </span>
                      ),
                      hint: and(repos.map((repo) => repo.name)),
                      rows: shown.filter((alert) => repos.some((repo) => repo.id === alert.project)).sort((a, b) => order.indexOf(urgencyOf(a)) - order.indexOf(urgencyOf(b)) || byOrder(a, b)),
                  };
              });

    const urgent = watchedAlerts.filter((alert) => urgencyOf(alert) === "now").sort(byOrder);
    // The same package at the same version, open in more than one project: one button, one PR per project (TODO.md 19.4).
    const shared = Object.values(
        watchedAlerts
            .filter((alert) => alert.status === "open")
            .reduce<Record<string, Alert[]>>((all, alert) => {
                const key = `${alert.pkg}@${alert.from}`;
                (all[key] ??= []).push(alert);
                return all;
            }, {}),
    ).filter((same) => new Set(same.map((alert) => alert.project)).size > 1);
    const openCount = watchedAlerts.filter((alert) => alert.status === "open" || alert.status === "review").length;
    const lockFiles = watched.filter((project) => !off.has(project.id)).reduce((sum, project) => sum + project.lockFiles.reduce((all, file) => all + (file.files ?? 1), 0), 0);

    const fold = (id: string) =>
        setFolded((before) => {
            const next = new Set(before);
            if (next.has(id)) next.delete(id);
            else next.add(id);
            return next;
        });
    const show = (id: string) => {
        const alert = security.alerts.find((item) => item.id === id);
        const group = alert && (grouping === "urgency" ? urgencyOf(alert) : (projectOfRepo(projects, alert.project)?.id ?? "none"));
        if (group) setFolded((before) => new Set([...before].filter((item) => item !== group)));
        setQuery("");
        setFocus(id);
    };

    return (
        <div className="h-full" data-dashboard-page="security" data-layout="notion">
            <NotionPage top={16}>
                <div data-demo="security-top" className="flex flex-wrap items-center gap-x-4 gap-y-3">
                    <p className="min-w-[280px] flex-1 text-[15px] leading-[1.5]" style={{ color: n.soft }}>
                        <span className="font-semibold" style={{ color: n.text }}>
                            {openCount ? `${openCount} known holes open` : "No known hole open"}
                        </span>{" "}
                        in {watched.length - off.size} projects, {fmt.int(packageCount())} packages from {lockFiles} lock files. Checked {checking ? "now" : when(checked, now).replace(/^Just now$/, "just now").replace(/^Today /, "at ")} against OSV.dev, on Home Mac.
                    </p>
                    <Segmented
                        label="Group by"
                        options={[
                            { id: "urgency", label: "By urgency" },
                            { id: "project", label: "By project" },
                        ]}
                        value={grouping}
                        onChange={setGrouping}
                    />
                    <SearchField query={query} setQuery={setQuery} label="Search packages, projects and CVEs" />
                    <Button tone="ghost" icon={checking ? undefined : RefreshCw} onClick={check} disabled={checking} title="Ask OSV.dev now">
                        {checking ? (
                            <>
                                <Spinner size={12} label="" />
                                Checking…
                            </>
                        ) : (
                            "Check now"
                        )}
                    </Button>
                </div>

                {urgent.length || shared.length ? (
                    <div data-demo="security-callouts" className="mt-5 flex flex-col gap-2.5">
                        {urgent.length ? (
                            <Callout
                                tone="red"
                                icon={<BellRing size={18} strokeWidth={stroke} />}
                                actions={
                                    urgent.length > 1 ? (
                                        <Button tone="primary" icon={Wrench} onClick={() => fixIt(urgent.map((alert) => alert.id))}>
                                            Fix all {urgent.length}
                                        </Button>
                                    ) : (
                                        <Button tone="primary" icon={Wrench} onClick={() => fixIt([urgent[0].id])}>
                                            Fix it
                                        </Button>
                                    )
                                }
                            >
                                <span className="font-medium">{urgent.length === 1 ? "1 hole to fix now" : `${urgent.length} holes to fix now`}:</span>{" "}
                                {urgent.map((alert, index) => (
                                    <span key={alert.id}>
                                        {index ? "; " : ""}
                                        <button type="button" onClick={() => show(alert.id)} className="rounded-[3px] underline decoration-[color-mix(in_srgb,var(--theme-text)_30%,transparent)] underline-offset-[3px] hover:bg-[var(--theme-tint)]" style={{ color: n.text }}>
                                            {alert.pkg} in {projectName(alert.project)}
                                        </button>
                                        <span style={{ color: n.soft }}>{exploited(alert) ? ", exploited in the wild" : ", critical and reached"}</span>
                                    </span>
                                ))}
                                . {urgent.length === 1 ? "It was" : "They were"} pushed to your iPhone. Each fix is a patch update, a draft PR, and your yes before it merges.
                            </Callout>
                        ) : null}
                        {shared.map((same) => (
                            <Callout
                                key={`${same[0].pkg}@${same[0].from}`}
                                tone="blue"
                                icon={<Layers size={18} strokeWidth={stroke} />}
                                actions={
                                    <Button icon={Wrench} onClick={() => fixIt(same.map((alert) => alert.id))}>
                                        Fix in {same.length === 2 ? "both" : `all ${same.length}`}
                                    </Button>
                                }
                            >
                                <span className="font-medium">
                                    {same[0].pkg} {same[0].from} is in {same.length} projects:
                                </span>{" "}
                                {same.map((alert, index) => (
                                    <span key={alert.id}>
                                        {index ? (index === same.length - 1 ? " and " : ", ") : ""}
                                        <button type="button" onClick={() => show(alert.id)} className="rounded-[3px] underline decoration-[color-mix(in_srgb,var(--theme-text)_30%,transparent)] underline-offset-[3px] hover:bg-[var(--theme-tint)]" style={{ color: n.text }}>
                                            {projectName(alert.project)}
                                        </button>
                                        <span style={{ color: n.soft }}> ({reachLook[alert.reach.state].label.toLowerCase()})</span>
                                    </span>
                                ))}
                                . One update to {same[0].to} fixes it everywhere, with one PR in each.
                            </Callout>
                        ))}
                    </div>
                ) : null}

                <div data-demo="security-list" className="mt-6">
                    {groups
                        .filter((group) => group.rows.length)
                        .map((group) => {
                            const open = !folded.has(group.id);
                            return (
                                <section key={group.id} className="mt-5 first:mt-0" aria-label={typeof group.label === "string" ? group.label : group.id}>
                                    <button type="button" onClick={() => fold(group.id)} aria-expanded={open} className="flex h-8 max-w-full items-center gap-2 rounded-[6px] pl-1 pr-2 text-[14px] font-medium transition-colors duration-100 hover:bg-[var(--theme-tint)]" style={{ color: n.text }}>
                                        <Caret open={open} />
                                        {group.label}
                                        <span className="text-[13.5px] font-normal tabular-nums" style={{ color: n.faint }}>
                                            {group.rows.length}
                                        </span>
                                        {group.hint ? (
                                            <span className="hidden truncate text-[13.5px] font-normal @[760px]:inline" style={{ color: n.faint }}>
                                                {group.hint}
                                            </span>
                                        ) : null}
                                    </button>
                                    <Fold open={open}>
                                        <div className="mt-1" style={{ boxShadow: `inset 0 1px 0 ${n.line}` }}>
                                            {group.rows.map((alert) => (
                                                <AlertRow key={alert.id} alert={alert} now={now} open={focus === alert.id} toggle={() => setFocus(focus === alert.id ? null : alert.id)} />
                                            ))}
                                        </div>
                                    </Fold>
                                </section>
                            );
                        })}
                    {shown.length ? null : (
                        <p className="text-[14.5px]" style={{ color: n.soft }}>
                            {words ? `No package, project or CVE matches “${query}”.` : "No project is watched."}
                        </p>
                    )}
                </div>

                <Watched alerts={alerts} />

                <p data-demo="security-footer" className="mt-10 max-w-[820px] text-[13.5px] leading-[1.55]" style={{ color: n.faint }}>
                    Bastion asks OSV.dev every hour and whenever a lock file changes; only package names and versions leave Home Mac. “Exploited” comes from CISA&apos;s KEV list, the chance of an exploit from FIRST&apos;s EPSS. A push goes to your iPhone only for a hole exploited in the wild, or critical and
                    reached. A fix is a draft PR whose title does not name the hole, and no GitHub issue is opened. Bastion&apos;s row is real: this repository&apos;s lock files, checked on 23 Nov. The other projects are made up; every advisory is real.
                </p>
            </NotionPage>
        </div>
    );
}
