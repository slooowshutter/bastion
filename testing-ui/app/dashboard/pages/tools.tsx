"use client";

// Tools: what the agents can call on each Mac. Two parts, as the owner drew them.
// "Command-line tools" (TODO.md section 21): one row for each tool, one column for each Mac, the tools his projects use
// first. A tool that is the same on every Mac shows one block, so the gaps stand out. A gap can be filled from its cell,
// and "Make this Mac match" fills them all: the plan of what it would install (affectUI's Agent Plan), a step to remove
// for each tool to skip, then the run, each cell filling as its tool lands. No login is ever copied.
// "MCP servers" (TODO.md section 1): one row for each server, one column for each agent and editor on the Mac. A server
// that is on everywhere shows one block, "On everywhere". A mark turns it on or off for one agent.

import "./tools.css";
import { Ban, Check, ChevronRight, UserRound } from "lucide-react";
import { Fragment, useEffect, useRef, useState } from "react";
import { AgentPlan, type AgentPlanStatus, type PlanStep } from "@/components/ui/agent-plan-clean";
import { Badge } from "@/components/ui/badge-clean";
import { Button } from "@/components/ui/button-clean";
import { Card } from "@/components/ui/card-clean";
import { EmptyState } from "@/components/ui/empty-state-clean";
import { SegmentedControl } from "@/components/ui/segmented-control-clean";
import { Select } from "@/components/ui/select-clean";
import { Spinner } from "@/components/ui/spinner-clean";
import { Switch } from "@/components/ui/switch-clean";
import { Tooltip } from "@/components/ui/tooltip-clean";
import { say } from "../../data-area/kit";
import { organizations } from "../../shared/data";
import { hosts, type HostId } from "../data";
import { PageFrame } from "../kit";
import { macById } from "./machines.data";
import { accountsOf, changeServer, cliTools, createStore, gapsBetween, installTool, installedAnywhere, logInTool, loginsMissing, macs, makeDefault, orgsUsing, mcpClients, onEverywhere, sameEverywhere, toolGroups, toolboxNow, useMcp, useToolbox, usedBy, warningFor, type CliTool, type Gap, type McpClient, type McpServer } from "./tools.data";

const code = "font-[family-name:var(--code-font)]";
const count = (n: number, one: string, many = `${one}s`) => `${n} ${n === 1 ? one : many}`;
const listed = (words: string[]) => (words.length < 2 ? words.join("") : `${words.slice(0, -1).join(", ")} and ${words.at(-1)}`);
const sleep = (ms: number) => new Promise<void>((resolve) => setTimeout(resolve, ms));
const macName = (host: HostId) => hosts[host].name;

/** The account a plain command uses on a Mac, and how many more it is logged in to there. */
function Who({ accounts, className = "" }: { accounts: string[]; className?: string }) {
    const more = accounts.length - 1;
    return (
        <span className={`tools-cell__who ${className}`} title={more ? `Logged in as ${listed(accounts)}. ${accounts[0]} is the default` : `Logged in as ${accounts[0]}`}>
            <UserRound size={12} strokeWidth={2} aria-hidden />
            <span className="sr-only">Logged in as </span>
            <span className="tools-cell__name">{accounts[0]}</span>
            {more ? (
                <span className="tools-cell__more">
                    +{more}
                    <span className="sr-only"> more</span>
                </span>
            ) : null}
        </span>
    );
}

type Part = "tools" | "mcp";
/** What the owner chose on this page. It lives through a change of page. */
const view = createStore<{ part: Part; onlyGaps: boolean; from: HostId; to: HostId; matched: boolean; mcpHost: HostId }>({ part: "tools", onlyGaps: false, from: "home", to: "this", matched: false, mcpHost: "home" });

/** The step of the plan that fills a gap. */
const stepOf = (gap: Gap): PlanStep => ({
    id: gap.tool.id,
    title: gap.kind === "install" ? `Install ${gap.tool.name}` : `Update ${gap.tool.name}`,
    detail: gap.kind === "update" ? `From ${gap.to} to ${gap.tool.latest}` : gap.tool.usedBy.length ? `Used by ${listed(gap.tool.usedBy)}` : gap.tool.does,
    tool: gap.kind === "install" ? gap.tool.install : gap.tool.install.replace("brew install", "brew upgrade"),
});

export function Page() {
    const state = view.use();
    const box = useToolbox();
    const servers = useMcp();
    /** Cells at work: "<tool>@<host>" while an install or a login runs. */
    const [busy, setBusy] = useState<Record<string, "install" | "login">>({});
    /** The plan of "Make this Mac match": its steps, and the tools the owner removed from it. */
    const [plan, setPlan] = useState<{ status: AgentPlanStatus; steps: PlanStep[]; skipped: string[]; pair: string }>({ status: "draft", steps: [], skipped: [], pair: "" });
    const [connecting, setConnecting] = useState<Record<string, boolean>>({});
    const turn = useRef(0);
    useEffect(() => () => void turn.current++, []);
    useEffect(() => {
        if (new URLSearchParams(window.location.search).get("part") === "mcp") view.set(() => ({ part: "mcp" }));
    }, []);

    // Command-line tools ----------------------------------------------------------------------------------------------------
    const mark = (key: string, what: "install" | "login" | null) =>
        setBusy((all) => {
            const next = { ...all };
            if (what) next[key] = what;
            else delete next[key];
            return next;
        });
    const install = async (tool: CliTool, host: HostId) => {
        const key = `${tool.id}@${host}`;
        const update = Boolean(toolboxNow()[tool.id]?.[host]);
        mark(key, "install");
        await sleep(1500);
        installTool(tool.id, host);
        mark(key, null);
        say(`${update ? "Updated" : "Installed"} ${tool.command} ${tool.latest} on ${macName(host)}${tool.login && !update ? ". It is not logged in yet" : ""}`);
    };
    const installEverywhere = async (tool: CliTool) => {
        mark(`${tool.id}@all`, "install");
        await sleep(1900);
        macs.forEach((host) => installTool(tool.id, host));
        mark(`${tool.id}@all`, null);
        say(`Installed ${tool.command} ${tool.latest} on every Mac${tool.login ? ". It is not logged in yet" : ""}`);
    };
    /** `account`: from its row under the tool, a login to that account. */
    const logIn = async (tool: CliTool, host: HostId, account?: string) => {
        const key = account ? `${tool.id}@${host}#${account}` : `${tool.id}@${host}`;
        const before = toolboxNow()[tool.id]?.[host]?.accounts ?? [];
        mark(key, "login");
        say(`Opened the login of ${tool.command} in a terminal on ${macName(host)}`);
        await sleep(1700);
        const who = logInTool(tool.id, host, account);
        mark(key, null);
        // A tool with one login replaces it: say so, it is the one thing that changes for the other account.
        const replaced = !tool.login?.many && before.length && before[0] !== who ? `, in place of ${before[0]}` : "";
        say(`${tool.command} is logged in as ${who} on ${macName(host)}${replaced}`);
    };
    const setDefault = (tool: CliTool, host: HostId, account: string) => {
        makeDefault(tool.id, host, account);
        say(`${tool.command} uses ${account} by default on ${macName(host)}${tool.login?.orgs ? ". Each organization's agents keep their own" : ""}`);
    };
    /** The tools whose accounts are unfolded under their row. */
    const [unfolded, setUnfolded] = useState<string[]>([]);
    const fold = (id: string) => setUnfolded((now) => (now.includes(id) ? now.filter((item) => item !== id) : [...now, id]));

    // "Make this Mac match": the plan follows the two Macs and what is installed, until it runs.
    const pair = `${state.from}>${state.to}`;
    const gaps = gapsBetween(state.from, state.to, box);
    const gapKey = gaps.map((gap) => `${gap.tool.id}:${gap.kind}`).join(" ");
    if (plan.pair !== pair) setPlan({ status: "draft", steps: gaps.map(stepOf), skipped: [], pair });
    useEffect(() => {
        // A gap filled from its cell leaves the plan, and a new one joins it. A custom step the owner typed stays.
        setPlan((now) => {
            if (now.status !== "draft") return now;
            const wanted = gaps.filter((gap) => !now.skipped.includes(gap.tool.id));
            const kept = now.steps.filter((step) => wanted.some((gap) => gap.tool.id === step.id) || !cliTools.some((tool) => tool.id === step.id));
            const added = wanted.filter((gap) => !kept.some((step) => step.id === gap.tool.id)).map(stepOf);
            return added.length || kept.length !== now.steps.length ? { ...now, steps: [...kept, ...added] } : now;
        });
        // eslint-disable-next-line react-hooks/exhaustive-deps
    }, [gapKey, pair]);
    const runPlan = async (steps: PlanStep[]) => {
        const id = ++turn.current;
        const [from, to] = [state.from, state.to];
        let current = steps.map((step) => ({ ...step, status: "pending" as PlanStep["status"], duration: undefined, error: undefined }));
        const put = (index: number, status: PlanStep["status"]) => {
            current = current.map((step, at) => (at === index ? { ...step, status } : step));
            setPlan((now) => ({ ...now, status: "running", steps: current }));
        };
        for (let index = 0; index < current.length; index++) {
            put(index, "active");
            const tool = cliTools.find((item) => item.id === current[index].id);
            if (tool) mark(`${tool.id}@${to}`, "install");
            await sleep(1300 + ((index * 53) % 7) * 140);
            if (tool) mark(`${tool.id}@${to}`, null);
            if (turn.current !== id) return;
            if (tool) installTool(tool.id, to);
            put(index, "done");
        }
        setPlan((now) => ({ ...now, status: "done" }));
        const logins = loginsMissing(to, toolboxNow(), true);
        say(`${macName(to)} has what ${macName(from)} has${logins.length ? `. ${count(logins.length, "login")} ${logins.length === 1 ? "is" : "are"} left: a login is never copied` : ""}`);
    };
    const loginsLeft = loginsMissing(state.to, box, true);
    // A popular tool joins "Installed" once a Mac has it. "Only the differences" keeps the rows where the Macs disagree.
    const groupOf = (tool: CliTool) => (tool.group === "popular" && installedAnywhere(tool.id, box) ? "installed" : tool.group);
    const shownGroups = toolGroups
        .map((group) => ({ ...group, tools: cliTools.filter((tool) => groupOf(tool) === group.id && (!state.onlyGaps || (installedAnywhere(tool.id, box) && !sameEverywhere(tool.id, box)))) }))
        .filter((group) => group.tools.length);
    const differ = cliTools.filter((tool) => installedAnywhere(tool.id, box) && !sameEverywhere(tool.id, box)).length;

    // MCP servers -----------------------------------------------------------------------------------------------------------
    const host = state.mcpHost;
    const list = servers[host];
    const toggle = (server: McpServer, client: McpClient) => {
        const on = server.cells[client] !== "on";
        changeServer(host, server.id, (now) => ({ cells: { ...now.cells, [client]: on ? "on" : "off" } }));
        say(`${server.name} is ${on ? "on" : "off"} for ${mcpClients.find((item) => item.id === client)?.name} on ${macName(host)}`);
    };
    const moveToHub = (server: McpServer) => {
        changeServer(host, server.id, (now) => ({ hub: true, cells: Object.fromEntries(mcpClients.map((client) => [client.id, now.cells[client.id] === "never" ? "never" : "on"])) as McpServer["cells"] }));
        say(`${server.name} is in the hub: on for every agent on ${macName(host)}, with one login`);
    };
    const connect = async (server: McpServer) => {
        const key = `${host}:${server.id}`;
        const login = server.state === "login";
        setConnecting((all) => ({ ...all, [key]: true }));
        say(login ? `Opened the login of ${server.name} in your browser` : `Connecting to ${server.name} again`);
        await sleep(1600);
        changeServer(host, server.id, (now) => ({ state: "connected", error: undefined, tools: now.toolsOnceConnected }));
        setConnecting((all) => ({ ...all, [key]: false }));
        say(`${server.name} is connected on ${macName(host)}: ${count(server.toolsOnceConnected, "tool")}`);
    };

    return (
        <PageFrame id="tools">
            <div className="flex min-h-9 flex-wrap items-center justify-between gap-x-4 gap-y-2">
                <div data-demo="tools-parts">
                    <SegmentedControl<Part>
                        kind="tabs"
                        size="sm"
                        aria-label="Part of the Tools page"
                        value={state.part}
                        onChange={(part) => view.set(() => ({ part }))}
                        options={[
                            { value: "tools", label: "Command-line tools", count: cliTools.filter((tool) => installedAnywhere(tool.id, box)).length, controls: "tools-part-tools" },
                            { value: "mcp", label: "MCP servers", count: list.length, controls: "tools-part-mcp" },
                        ]}
                    />
                </div>
                {state.part === "tools" ? (
                    <Switch size="sm" placement="end" label={
                            <>
                                Only the differences
                                <span className="ml-1.5 tabular-nums" style={{ color: "var(--at-soft)" }}>
                                    {differ}
                                </span>
                            </>
                        } checked={state.onlyGaps} onChange={(event) => view.set(() => ({ onlyGaps: event.target.checked }))} data-demo="tools-only-gaps" />
                ) : (
                    <Select size="sm" aria-label="The Mac whose servers show" className="!w-[168px]" value={host} onChange={(value) => view.set(() => ({ mcpHost: value as HostId }))} options={macs.map((id) => ({ value: id, label: macName(id), description: macById.get(id)?.model }))} />
                )}
            </div>

            {state.part === "tools" ? (
                <div id="tools-part-tools" role="tabpanel" className="mt-3 grid items-start gap-4 @[1040px]:grid-cols-[minmax(0,1fr)_420px]">
                    <Card as="section" data-demo="tools-table" aria-label="Command-line tools on each Mac" className="tools-card">
                        <div className="overflow-x-auto">
                            <table className="tools-table">
                                <thead>
                                    <tr>
                                        <th scope="col">Tool</th>
                                        {macs.map((id) => (
                                            <th key={id} scope="col" data-mac={id}>
                                                {macName(id)}
                                                <span>{macById.get(id)?.model}</span>
                                            </th>
                                        ))}
                                    </tr>
                                </thead>
                                {shownGroups.map((group) => (
                                    <tbody key={group.id}>
                                        <tr className="tools-table__group">
                                            <th scope="colgroup" colSpan={macs.length + 1}>
                                                {group.title}
                                            </th>
                                        </tr>
                                        {group.tools.map((tool) => {
                                            const same = sameEverywhere(tool.id, box);
                                            const accounts = tool.login ? accountsOf(tool.id, box) : [];
                                            const open = accounts.length > 1 && unfolded.includes(tool.id);
                                            const warnings = macs.flatMap((id) => {
                                                const needs = warningFor(tool, id, box);
                                                return needs ? [`${needs} needs it on ${macName(id)}`] : [];
                                            });
                                            return (
                                                <Fragment key={tool.id}>
                                                    <tr data-tool={tool.id}>
                                                        <th scope="row">
                                                            <span className="tools-table__name">
                                                                {tool.name}
                                                                <code className={code}>{tool.command}</code>
                                                            </span>
                                                            <span className="tools-table__does">{tool.does}</span>
                                                            {warnings.map((warning) => (
                                                                <span key={warning} className="tools-table__warning">
                                                                    {warning}
                                                                </span>
                                                            ))}
                                                            {accounts.length > 1 ? (
                                                                <button type="button" className="tools-table__fold" aria-expanded={open} onClick={() => fold(tool.id)} data-demo={tool.id === "gh" ? "tools-accounts" : undefined}>
                                                                    <ChevronRight size={13} strokeWidth={2} aria-hidden />
                                                                    {accounts.length} accounts
                                                                </button>
                                                            ) : null}
                                                        </th>
                                                        {same ? (
                                                            <td colSpan={macs.length}>
                                                                <span className="tools-same">
                                                                    <span>Same on every Mac</span>
                                                                    <span className="tabular-nums">
                                                                        {same.version}
                                                                        {same.accounts?.length ? <Who accounts={same.accounts} className="ml-3" /> : null}
                                                                    </span>
                                                                </span>
                                                            </td>
                                                        ) : !installedAnywhere(tool.id, box) ? (
                                                            <td colSpan={macs.length} data-state={busy[`${tool.id}@all`] ? "busy" : "missing"}>
                                                                {busy[`${tool.id}@all`] ? (
                                                                    <span className="tools-same" data-quiet>
                                                                        <span className="flex items-center gap-2">
                                                                            <Spinner size={13} />
                                                                            Installing on every Mac
                                                                        </span>
                                                                    </span>
                                                                ) : (
                                                                    <button type="button" className="tools-same" data-quiet aria-label={`Install ${tool.command} on every Mac`} onClick={() => void installEverywhere(tool)}>
                                                                        <span className="tools-cell__rest">Not installed on any Mac</span>
                                                                        <span className="tools-cell__act">Install on every Mac</span>
                                                                    </button>
                                                                )}
                                                            </td>
                                                        ) : (
                                                            macs.map((id) => {
                                                                const have = box[tool.id]?.[id];
                                                                const doing = busy[`${tool.id}@${id}`];
                                                                const old = have && have.version !== tool.latest;
                                                                if (doing) {
                                                                    return (
                                                                        <td key={id} data-mac={id} data-state="busy">
                                                                            <span className="tools-cell" data-busy>
                                                                                <Spinner size={13} />
                                                                                {doing === "install" ? (have ? "Updating" : "Installing") : "Logging in"}
                                                                            </span>
                                                                        </td>
                                                                    );
                                                                }
                                                                if (!have) {
                                                                    return (
                                                                        <td key={id} data-mac={id} data-state="missing">
                                                                            <button type="button" className="tools-cell" data-quiet aria-label={`Install ${tool.command} on ${macName(id)}`} onClick={() => void install(tool, id)}>
                                                                                <span className="tools-cell__rest">Not installed</span>
                                                                                <span className="tools-cell__act">Install</span>
                                                                            </button>
                                                                        </td>
                                                                    );
                                                                }
                                                                // Every cell says both things at once: the version, and for a tool with a login the account it uses there.
                                                                const facts = (
                                                                    <span className="tools-cell__rest tabular-nums">
                                                                        <span>
                                                                            {have.version}
                                                                            {old ? <small data-tone="amber"> Older</small> : null}
                                                                        </span>
                                                                        {!tool.login ? null : have.accounts?.length ? (
                                                                            <small>
                                                                                <Who accounts={have.accounts} />
                                                                            </small>
                                                                        ) : (
                                                                            <small data-tone="amber">Not logged in</small>
                                                                        )}
                                                                    </span>
                                                                );
                                                                return (
                                                                    <td key={id} data-mac={id} data-state={old ? "old" : have.accounts?.length === 0 ? "logged-out" : "ok"}>
                                                                        {old ? (
                                                                            <button type="button" className="tools-cell" aria-label={`Update ${tool.command} on ${macName(id)} to ${tool.latest}`} onClick={() => void install(tool, id)}>
                                                                                {facts}
                                                                                <span className="tools-cell__act">Update to {tool.latest}</span>
                                                                            </button>
                                                                        ) : have.accounts?.length === 0 ? (
                                                                            <button type="button" className="tools-cell" aria-label={`Log in to ${tool.command} on ${macName(id)}`} onClick={() => void logIn(tool, id)}>
                                                                                {facts}
                                                                                <span className="tools-cell__act">Log in</span>
                                                                            </button>
                                                                        ) : (
                                                                            <span className="tools-cell">{facts}</span>
                                                                        )}
                                                                    </td>
                                                                );
                                                            })
                                                        )}
                                                    </tr>
                                                    {/* One row for each account, the same columns: where it is logged in, and which one a plain command uses. */}
                                                    {open
                                                        ? accounts.map((account) => {
                                                              const orgs = orgsUsing(tool, account).map((org) => organizations.find((item) => item.id === org)?.name ?? org);
                                                              return (
                                                                  <tr key={account} className="tools-account" data-tool={tool.id} data-account={account}>
                                                                      <th scope="row">
                                                                          <span className="tools-account__name">
                                                                              <UserRound size={13} strokeWidth={2} aria-hidden />
                                                                              {account}
                                                                          </span>
                                                                          {orgs.length ? <span className="tools-table__does">The agents of {listed(orgs)} use it</span> : null}
                                                                      </th>
                                                                      {macs.map((id) => {
                                                                          const have = box[tool.id]?.[id];
                                                                          const at = have?.accounts?.indexOf(account) ?? -1;
                                                                          if (busy[`${tool.id}@${id}#${account}`]) {
                                                                              return (
                                                                                  <td key={id} data-mac={id} data-state="busy">
                                                                                      <span className="tools-cell" data-busy>
                                                                                          <Spinner size={13} />
                                                                                          Logging in
                                                                                      </span>
                                                                                  </td>
                                                                              );
                                                                          }
                                                                          if (!have) {
                                                                              return (
                                                                                  <td key={id} data-mac={id} data-state="missing">
                                                                                      <span className="tools-cell" data-quiet>
                                                                                          <span className="tools-cell__rest">Not installed</span>
                                                                                      </span>
                                                                                  </td>
                                                                              );
                                                                          }
                                                                          if (at === 0) {
                                                                              return (
                                                                                  <td key={id} data-mac={id} data-state="default">
                                                                                      <span className="tools-cell" title={`What a plain ${tool.command} uses on ${macName(id)}`}>
                                                                                          <span className="tools-cell__rest tools-account__default">
                                                                                              <span>
                                                                                                  <Check size={13} strokeWidth={2.25} aria-hidden />
                                                                                                  Default
                                                                                              </span>
                                                                                          </span>
                                                                                      </span>
                                                                                  </td>
                                                                              );
                                                                          }
                                                                          return (
                                                                              <td key={id} data-mac={id} data-state={at > 0 ? "logged-in" : "logged-out"}>
                                                                                  {at > 0 ? (
                                                                                      <button type="button" className="tools-cell" aria-label={`Make ${account} the default of ${tool.command} on ${macName(id)}`} onClick={() => setDefault(tool, id, account)}>
                                                                                          <span className="tools-cell__rest">Logged in</span>
                                                                                          <span className="tools-cell__act">Make default</span>
                                                                                      </button>
                                                                                  ) : (
                                                                                      <button type="button" className="tools-cell" data-quiet aria-label={`Log in to ${tool.command} as ${account} on ${macName(id)}`} onClick={() => void logIn(tool, id, account)}>
                                                                                          <span className="tools-cell__rest">Not logged in</span>
                                                                                          <span className="tools-cell__act">Log in</span>
                                                                                      </button>
                                                                                  )}
                                                                              </td>
                                                                          );
                                                                      })}
                                                                  </tr>
                                                              );
                                                          })
                                                        : null}
                                                </Fragment>
                                            );
                                        })}
                                    </tbody>
                                ))}
                            </table>
                        </div>
                        {shownGroups.length ? null : <EmptyState bare icon={null} title="No difference" text="Every tool is the same on your three Macs." />}
                    </Card>

                    <section data-demo="tools-match" aria-label="Make this Mac match" className="tools-plan grid gap-3 @[1040px]:sticky @[1040px]:top-2" style={{ ["--plan-note" as string]: `"Remove a step to skip its tool"` }}>
                        <div className="flex flex-wrap items-center gap-2 text-[13px]">
                            <span>Make</span>
                            <Select size="sm" aria-label="The Mac to fill" className="!w-[128px]" disabled={plan.status === "running"} value={state.to} onChange={(value) => view.set((now) => ({ to: value as HostId, from: value === now.from ? now.to : now.from }))} options={macs.map((id) => ({ value: id, label: macName(id) }))} />
                            <span>match</span>
                            <Select size="sm" aria-label="The Mac to copy from" className="!w-[128px]" disabled={plan.status === "running"} value={state.from} onChange={(value) => view.set((now) => ({ from: value as HostId, to: value === now.to ? now.from : now.to }))} options={macs.map((id) => ({ value: id, label: macName(id) }))} />
                        </div>
                        {plan.steps.length ? (
                            <AgentPlan
                                key={pair}
                                className="!max-w-none"
                                title={plan.status !== "done" ? `Make ${macName(state.to)} match ${macName(state.from)}` : plan.skipped.length ? `${macName(state.to)} has the ${count(plan.steps.length, "tool")} you kept` : `${macName(state.to)} matches ${macName(state.from)}`}
                                estimate={`About ${Math.max(1, Math.round(plan.steps.length * 0.4))} min`}
                                steps={plan.steps}
                                status={plan.status}
                                onChange={(steps) => setPlan((now) => ({ ...now, steps, skipped: gaps.map((gap) => gap.tool.id).filter((id) => !steps.some((step) => step.id === id)) }))}
                                onRun={plan.status === "done" ? undefined : (steps) => void runPlan(steps)}
                            />
                        ) : (
                            <EmptyState
                                icon={<Check size={18} strokeWidth={1.6} aria-hidden />}
                                title={`${macName(state.to)} matches ${macName(state.from)}`}
                                text={plan.skipped.length ? `You skipped ${count(plan.skipped.length, "tool")}.` : `Every tool ${macName(state.from)} has is on ${macName(state.to)}, in the same version.`}
                                action={
                                    plan.skipped.length ? (
                                        <Button variant="secondary" size="sm" onClick={() => setPlan((now) => ({ ...now, skipped: [], steps: gaps.map(stepOf) }))}>
                                            Bring them back
                                        </Button>
                                    ) : undefined
                                }
                            />
                        )}
                        {loginsLeft.length && plan.status !== "running" ? (
                            <p className="px-1 text-[12.5px] leading-[18px]" style={{ color: "var(--at-soft)" }}>
                                {listed(loginsLeft.map((tool) => tool.command))} {loginsLeft.length === 1 ? "is" : "are"} not logged in on {macName(state.to)}. A login is never copied: point at its cell and choose Log in.
                            </p>
                        ) : null}
                        <Card>
                            <Switch
                                placement="end"
                                label="Keep them matched"
                                description="A tool installed on one Mac is proposed on the others. Nothing installs by itself."
                                checked={state.matched}
                                onChange={(event) => {
                                    view.set(() => ({ matched: event.target.checked }));
                                    say(event.target.checked ? "A new tool on one Mac is now proposed on the others" : "Your Macs no longer propose each other's new tools");
                                }}
                            />
                        </Card>
                    </section>
                </div>
            ) : (
                <Card as="section" id="tools-part-mcp" role="tabpanel" data-demo="mcp-table" aria-label={`MCP servers on ${macName(host)}`} className="tools-card mt-3">
                    <div className="overflow-x-auto">
                        <table className="tools-table mcp-table">
                            <thead>
                                <tr>
                                    <th scope="col">Server</th>
                                    <th scope="col" data-wide>
                                        State
                                    </th>
                                    <th scope="col" data-wide data-number>
                                        Tools
                                    </th>
                                    {mcpClients.map((client) => (
                                        <th key={client.id} scope="col" data-client>
                                            {client.name}
                                        </th>
                                    ))}
                                    <th scope="col">
                                        <span className="sr-only">Action</span>
                                    </th>
                                </tr>
                            </thead>
                            <tbody>
                                {list.map((server) => {
                                    const everywhere = onEverywhere(server);
                                    const working = connecting[`${host}:${server.id}`];
                                    const users = usedBy(server);
                                    return (
                                        <tr key={server.id} data-server={server.id}>
                                            <th scope="row">
                                                <span className="tools-table__name">
                                                    {server.name}
                                                    {server.hub ? <Badge tone="neutral">Hub</Badge> : null}
                                                </span>
                                                <span className="tools-table__does">
                                                    {server.kind}, <code className={code}>{server.where}</code>
                                                </span>
                                                {/* A narrow tab has no room for the two columns: the state and the tools come under the name. */}
                                                <span className="mcp-state mcp-state--inline" data-state={working ? undefined : server.state}>
                                                    {working ? <Spinner size={12} /> : <i aria-hidden />}
                                                    {working ? (server.state === "login" ? "Logging in" : "Connecting") : server.state === "connected" ? `Connected, ${count(server.tools ?? 0, "tool")}` : server.state === "login" ? "Needs a login" : (server.error ?? "Failed")}
                                                </span>
                                            </th>
                                            <td data-wide data-state={working ? "busy" : server.state}>
                                                {working ? (
                                                    <span className="mcp-state">
                                                        <Spinner size={13} />
                                                        {server.state === "login" ? "Logging in" : "Connecting"}
                                                    </span>
                                                ) : (
                                                    <>
                                                        <span className="mcp-state" data-state={server.state}>
                                                            <i aria-hidden />
                                                            {server.state === "connected" ? "Connected" : server.state === "login" ? "Needs a login" : "Failed"}
                                                        </span>
                                                        {server.error ? <span className="tools-table__does">{server.error}</span> : null}
                                                    </>
                                                )}
                                            </td>
                                            <td data-wide data-number className="tabular-nums">
                                                {server.tools ?? <span className="sr-only">Not known yet</span>}
                                            </td>
                                            <td colSpan={mcpClients.length} className="mcp-cells" data-everywhere={everywhere || undefined}>
                                                <div>
                                                    {everywhere ? <span className="tools-same mcp-cells__block">On everywhere</span> : null}
                                                    <span className="mcp-cells__marks">
                                                        {mcpClients.map((client) => {
                                                            const cell = server.cells[client.id];
                                                            if (cell === "never") {
                                                                return (
                                                                    <Tooltip key={client.id} content={server.never ?? `${client.name} cannot use this kind of server`}>
                                                                        <span className="mcp-mark" data-cell="never" tabIndex={0} role="img" aria-label={`Not possible for ${client.name}`}>
                                                                            <Ban size={13} strokeWidth={1.6} aria-hidden />
                                                                        </span>
                                                                    </Tooltip>
                                                                );
                                                            }
                                                            return (
                                                                <Tooltip key={client.id} content={cell === "on" ? `Turn off for ${client.name}` : `Turn on for ${client.name}`}>
                                                                    <button type="button" className="mcp-mark" data-cell={cell} aria-pressed={cell === "on"} aria-label={`${server.name} for ${client.name}`} onClick={() => toggle(server, client.id)}>
                                                                        {cell === "on" ? <Check size={13} strokeWidth={2} aria-hidden /> : <i aria-hidden />}
                                                                    </button>
                                                                </Tooltip>
                                                            );
                                                        })}
                                                    </span>
                                                </div>
                                            </td>
                                            <td className="mcp-action">
                                                {working ? null : server.state === "login" ? (
                                                    <Button variant="secondary" size="sm" onClick={() => void connect(server)}>
                                                        Log in
                                                    </Button>
                                                ) : server.state === "failed" ? (
                                                    <Button variant="secondary" size="sm" onClick={() => void connect(server)}>
                                                        Try again
                                                    </Button>
                                                ) : !server.hub ? (
                                                    <Tooltip content={users.length === 1 ? `Only ${users[0].name} has it. In the hub it is on everywhere, with one login` : "In the hub it is on everywhere, with one login"}>
                                                        <Button variant="ghost" size="sm" onClick={() => moveToHub(server)}>
                                                            Move to the hub
                                                        </Button>
                                                    </Tooltip>
                                                ) : null}
                                            </td>
                                        </tr>
                                    );
                                })}
                            </tbody>
                        </table>
                    </div>
                    <div className="tools-card__note flex flex-wrap items-center gap-x-5 gap-y-1.5">
                        <span className="flex items-center gap-1.5">
                            <span className="mcp-mark mcp-mark--small" data-cell="on" aria-hidden>
                                <Check size={11} strokeWidth={2} />
                            </span>
                            On
                        </span>
                        <span className="flex items-center gap-1.5">
                            <span className="mcp-mark mcp-mark--small" data-cell="off" aria-hidden>
                                <i />
                            </span>
                            Off
                        </span>
                        <span className="flex items-center gap-1.5">
                            <span className="mcp-mark mcp-mark--small" data-cell="never" aria-hidden>
                                <Ban size={12} strokeWidth={1.6} />
                            </span>
                            Not possible for that agent
                        </span>
                        <span className="@[900px]:ml-auto">Names and addresses only. Never a token, a header or the value of a variable.</span>
                    </div>
                </Card>
            )}
        </PageFrame>
    );
}
