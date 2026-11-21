"use client";

// C, Ledger: a dense working grid. Each ranking rule is a column of small heat cells that can be scanned down the
// list, the facets are filter menus in the toolbar, and the selected row and the one compared with it explain each
// other in a drawer at the bottom. Shift-click (or cmd-click) a row to compare with it.

import { ChevronDown, ChevronUp, SlidersHorizontal } from "lucide-react";
import { useRef, useState } from "react";
import { Button, Grid, IconButton, MenuButton, SendToAgent, fmt, g, mono, stroke, type GridColumn } from "../../kit";
import { AgainstMenu, CompareBoard, ConnectionMenu, Facet, FilterChips, IndexesView, LoadMore, Marked, NoHits, Reading, ResultCount, ScoreBar, SearchBox, SettingsView, SortMenu, ViewSwitch, Sentence, WholeExplanation, WhyLine, fieldColor, healthColor, ruleColor, scoreText, useDecided, whyText } from "./parts";
import { facetTitle, marksIn, ruleFact, ruleIds, ruleName, textOf, titleOf, type Hit, type RuleId } from "./logic";
import { meiliSettings } from "../../data";
import type { SearchPage } from "./use-search";

const heat = (color: string, share: number) => `color-mix(in srgb, ${color} ${Math.round(8 + share * 30)}%, transparent)`;

/** A rule's value in a few characters, for a cell. */
function shortFact(rule: RuleId, hit: Hit): string {
    const detail = hit.meili;
    if (!detail) return "";
    if (rule === "words") return `${detail.matched} of ${detail.total}`;
    if (rule === "typo") return detail.typos.length ? `${detail.typos.length} typo${detail.typos.length > 1 ? "s" : ""}` : "none";
    if (rule === "proximity") return detail.matched < 2 ? "1 word" : detail.proximity === detail.matched - 1 ? "adjacent" : detail.proximity >= 8 * (detail.matched - 1) ? "apart" : `${detail.proximity} words`;
    if (rule === "attribute") return detail.bestField;
    return detail.matchType === "exactMatch" ? "exact" : detail.matchType === "matchesStart" ? "start" : `${detail.exactWords} of ${detail.matched}`;
}

function columnsFor(page: SearchPage): GridColumn<Hit>[] {
    const terms = page.result.terms;
    const typos = (field: string) => page.engine === "elastic" || !meiliSettings.typoTolerance.disableOnAttributes.includes(field);
    const searchable = new Set(page.index.searchable.map((item) => item.field));
    const text = (field: string, width: number, type = "string"): GridColumn<Hit> => ({
        key: field,
        label: field,
        type,
        width,
        render: (hit) => {
            const value = textOf(hit.doc.values[field]);
            if (!value) return <span style={{ color: g.faint }}>none</span>;
            if (field.endsWith("_at") || field === "date")
                return (
                    <span className="tabular-nums" title={fmt.utc(value)} style={{ color: g.soft }}>
                        {fmt.date(value)}
                    </span>
                );
            return <Marked text={value} marks={searchable.has(field) ? marksIn(value, terms, typos(field)) : []} className={field === "name" || field === "athlete" ? "" : "text-[var(--soft)]"} />;
        },
    });
    const rank: GridColumn<Hit> = {
        key: "rank",
        label: "#",
        width: 52,
        align: "right",
        render: (hit) => (
            <span className="flex items-center gap-1.5 tabular-nums" style={{ color: g.mute }}>
                {hit === page.against ? (
                    <span className="rounded-[4px] px-1 text-[10.5px] font-medium" style={{ background: "rgba(255,255,255,0.1)", color: g.text }}>
                        vs
                    </span>
                ) : null}
                {page.rankOf(hit)}
            </span>
        ),
    };
    const kind = page.index.kind;
    const fields: GridColumn<Hit>[] =
        kind === "fighter"
            ? [text("name", 168), text("username", 128), text("club", 206), text("city", 104), text("sports", 132, "string[]")]
            : kind === "fight"
              ? [text("name", 230), text("created_by", 150), text("status", 92), text("metric", 112), text("sport", 82), text("starts_at", 116, "date")]
              : [text("athlete", 150), text("text", 380), text("sport_type", 104), text("date", 116, "date")];
    const score: GridColumn<Hit> = {
        key: "score",
        label: "Score",
        type: page.engine === "meili" ? "_rankingScore" : "_score",
        width: 148,
        render: (hit) => (
            <span className="flex w-full items-center gap-2.5">
                <ScoreBar page={page} hit={hit} width={72} height={5} />
                <span className="tabular-nums" style={{ color: g.text }}>
                    {scoreText(hit)}
                </span>
            </span>
        ),
    };
    const rules: GridColumn<Hit>[] =
        page.engine === "meili"
            ? ruleIds.map((rule) => ({
                  key: rule,
                  label: ruleName[rule],
                  type: rule,
                  width: rule === "attribute" ? 96 : 84,
                  render: (hit) => {
                      const value = hit.meili?.rules.find((item) => item.id === rule);
                      return (
                          <span data-heat={rule} title={hit.meili ? ruleFact(rule, hit.meili) : ""} className="flex h-[21px] w-full items-center rounded-[5px] px-1.5 text-[12px]" style={{ background: heat(ruleColor[rule], value?.score ?? 0), color: g.text }}>
                              <span className="truncate">{shortFact(rule, hit)}</span>
                          </span>
                      );
                  },
              }))
            : page.index.searchable.map((item) => ({
                  key: `w-${item.field}`,
                  label: item.field,
                  type: `boost ${item.boost}`,
                  width: 82,
                  align: "right" as const,
                  render: (hit) => {
                      const weight = (hit.es ?? []).filter((part) => part.field === item.field).reduce((sum, part) => sum + part.weight, 0);
                      return weight ? (
                          <span data-heat={item.field} className="flex h-[21px] w-full items-center justify-end rounded-[5px] px-1.5 text-[12px] tabular-nums" style={{ background: heat(fieldColor(page.index, item.field), weight / Math.max(page.topScore, 0.0001)), color: g.text }}>
                              {weight.toFixed(2)}
                          </span>
                      ) : (
                          <span className="w-full text-right" style={{ color: g.faint }}>
                              0
                          </span>
                      );
                  },
              }));
    return [rank, ...fields, score, ...rules];
}

/** The two hits side by side, rule by rule: the one that decides is lit. */
function RulePair({ page, hit, other }: { page: SearchPage; hit: Hit; other: Hit }) {
    const decided = useDecided(page, hit);
    const pair = [hit, other].sort((a, b) => page.rankOf(a) - page.rankOf(b));
    const head = (
        <div className="grid items-baseline gap-x-4 pb-1.5 text-[12px]" style={{ gridTemplateColumns: "92px minmax(0,1fr) minmax(0,1fr)", color: g.mute }}>
            <span />
            {pair.map((item) => (
                <span key={item.doc.id} className="truncate">
                    <span className="tabular-nums">#{page.rankOf(item)}</span> <span style={{ color: g.soft }}>{titleOf(item.doc)}</span>
                </span>
            ))}
        </div>
    );
    if (page.engine === "meili")
        return (
            <div>
                {head}
                {ruleIds.map((rule) => {
                    const on = decided === rule;
                    return (
                        <div key={rule} className="grid h-[26px] items-center gap-x-4 rounded-[6px] px-1 text-[12.5px]" style={{ gridTemplateColumns: "88px minmax(0,1fr) minmax(0,1fr)", background: on ? "rgba(255,255,255,0.05)" : undefined }}>
                            <span style={{ color: on ? g.text : g.soft, fontWeight: on ? 600 : 400 }}>{ruleName[rule]}</span>
                            {pair.map((item) => {
                                const value = item.meili?.rules.find((score) => score.id === rule);
                                return (
                                    <span key={item.doc.id} className="flex min-w-0 items-center gap-2">
                                        <span className="h-[5px] w-[56px] shrink-0 overflow-hidden rounded-full" style={{ background: "rgba(255,255,255,0.07)" }}>
                                            <span className="block h-full rounded-full" style={{ width: `${(value?.score ?? 0) * 100}%`, background: ruleColor[rule] }} />
                                        </span>
                                        <span className="truncate" style={{ color: on ? g.text : g.mute }} title={item.meili ? ruleFact(rule, item.meili) : ""}>
                                            {item.meili ? ruleFact(rule, item.meili) : ""}
                                        </span>
                                    </span>
                                );
                            })}
                        </div>
                    );
                })}
            </div>
        );
    const keys = [...new Set(pair.flatMap((item) => (item.es ?? []).map((part) => `${part.field}|${part.term.toLowerCase()}`)))];
    const weight = (item: Hit, key: string) => (item.es ?? []).filter((part) => `${part.field}|${part.term.toLowerCase()}` === key).reduce((sum, part) => sum + part.weight, 0);
    return (
        <div>
            {head}
            {keys.map((key) => {
                const [field, term] = key.split("|");
                const on = decided === key;
                return (
                    <div key={key} className="grid h-[26px] items-center gap-x-4 rounded-[6px] px-1 text-[12.5px]" style={{ gridTemplateColumns: "88px minmax(0,1fr) minmax(0,1fr)", background: on ? "rgba(255,255,255,0.05)" : undefined }}>
                        <span className={`${mono} truncate text-[12px]`} style={{ color: on ? g.text : g.soft }}>
                            {field}: {term}
                        </span>
                        {pair.map((item) => {
                            const value = weight(item, key);
                            return (
                                <span key={item.doc.id} className="flex items-center gap-2">
                                    <span className="h-[5px] w-[56px] shrink-0 overflow-hidden rounded-full" style={{ background: "rgba(255,255,255,0.07)" }}>
                                        <span className="block h-full rounded-full" style={{ width: `${(value / Math.max(page.topScore, 0.0001)) * 100}%`, background: fieldColor(page.index, field) }} />
                                    </span>
                                    <span className="tabular-nums" style={{ color: value ? (on ? g.text : g.mute) : g.faint }}>
                                        {value ? value.toFixed(2) : "0"}
                                    </span>
                                </span>
                            );
                        })}
                    </div>
                );
            })}
        </div>
    );
}

export function VariantC({ page }: { page: SearchPage }) {
    const [drawer, setDrawer] = useState(true);
    const modifier = useRef(false);
    const hit = page.selected;
    const other = page.against;
    const tabs = page.indexes.filter((index) => index.kind && !index.hidden);
    return (
        <div className="flex h-full min-h-0 flex-col">
            <header className="flex h-11 shrink-0 items-center gap-1 pl-2 pr-3">
                <ConnectionMenu page={page} compact />
                <div role="tablist" aria-label="Indexes" className="ml-2 flex min-w-0 items-center gap-0.5 overflow-x-auto">
                    {tabs.map((index) => {
                        const on = index.uid === page.index.uid && page.view !== "indexes";
                        return (
                            <button key={index.uid} type="button" role="tab" aria-selected={on} onClick={() => page.openIndex(index.uid)} className={`flex h-7 shrink-0 items-center gap-1.5 rounded-[7px] px-2 text-[12.5px] transition-colors duration-100 ${on ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`}>
                                {index.health ? <span aria-hidden className="size-[6px] rounded-full" style={{ background: healthColor[index.health] }} /> : null}
                                <span className={mono} style={{ color: on ? g.text : g.soft }}>
                                    {index.uid}
                                </span>
                                <span className="tabular-nums text-[12px]" style={{ color: g.mute }}>
                                    {fmt.compact(index.documents)}
                                </span>
                            </button>
                        );
                    })}
                    <button type="button" role="tab" aria-selected={page.view === "indexes"} onClick={() => page.setView("indexes")} className={`h-7 shrink-0 rounded-[7px] px-2 text-[12.5px] transition-colors duration-100 ${page.view === "indexes" ? "bg-[var(--press)] text-[var(--text)]" : "text-[var(--mute)] hover:bg-[var(--tint)] hover:text-[var(--text)]"}`}>
                        All indexes
                    </button>
                </div>
                <span className="flex-1" />
                <ViewSwitch page={page} size="sm" />
            </header>
            {page.view === "search" ? (
                <>
                    <div className="flex shrink-0 flex-wrap items-center gap-1.5 px-3 pb-2">
                        <SearchBox page={page} size="sm" className="w-[280px]" />
                        {page.index.facets.map((field) => {
                            const chosen = page.filters[field]?.length ?? 0;
                            return (
                                <MenuButton key={field} label={`Filter on ${facetTitle[field] ?? field}`} width={300} className="h-7 px-2 text-[12.5px]" menu={() => <div className="p-1"><Facet page={page} field={field} dense limit={12} title={false} /></div>}>
                                    <span style={{ color: chosen ? g.text : g.soft }}>{facetTitle[field] ?? field}</span>
                                    {chosen ? (
                                        <span className="tabular-nums text-[12px]" style={{ color: g.text }}>
                                            {chosen}
                                        </span>
                                    ) : null}
                                    <ChevronDown size={13} strokeWidth={stroke} style={{ color: g.mute }} aria-hidden />
                                </MenuButton>
                            );
                        })}
                        <SortMenu page={page} compact />
                        <span className="flex-1" />
                        <span className="text-[12.5px]" style={{ color: g.mute }}>
                            <ResultCount page={page} />
                        </span>
                    </div>
                    {page.filterCount ? <FilterChips page={page} className="shrink-0 px-3 pb-2" /> : null}
                    <div
                        className="min-h-0 flex-1"
                        style={{ boxShadow: `inset 0 1px 0 ${g.line}` }}
                        onPointerDownCapture={(event) => {
                            modifier.current = event.shiftKey || event.metaKey || event.ctrlKey;
                        }}
                    >
                        {!page.ready ? (
                            <Reading page={page} />
                        ) : page.result.total ? (
                            <Grid<Hit>
                                columns={columnsFor(page)}
                                rows={page.shown}
                                rowKey={(row) => row.doc.id}
                                density="dense"
                                selected={hit?.doc.id ?? null}
                                onSelect={(_, row) => (modifier.current && row !== hit ? page.setAgainst(row) : page.select(row))}
                                className="h-full"
                                footer={<LoadMore page={page} className="px-4 py-3" />}
                            />
                        ) : (
                            <NoHits page={page} />
                        )}
                    </div>
                    {hit && other && page.ready ? (
                        <section aria-label="Why this hit" data-why-panel className="shrink-0" style={{ boxShadow: `inset 0 1px 0 ${g.line}`, background: "rgba(255,255,255,0.02)" }}>
                            <div className="flex h-10 items-center gap-3 pl-4 pr-2">
                                <h3 className="shrink-0 text-[13px] font-semibold" style={{ color: g.text }}>
                                    Why #{page.rankOf(hit)} is {page.rankOf(hit) > page.rankOf(other) ? "below" : "above"} #{page.rankOf(other)}
                                </h3>
                                <span className="min-w-0 truncate text-[12.5px]" style={{ color: g.mute }}>
                                    {drawer ? "Shift-click a row to compare with it" : <Sentence text={whyText(page, hit) ?? ""} />}
                                </span>
                                <span className="flex-1" />
                                <AgainstMenu page={page} hit={hit} />
                                <IconButton label={drawer ? "Fold the drawer" : "Open the drawer"} icon={drawer ? ChevronDown : ChevronUp} onClick={() => setDrawer(!drawer)} />
                            </div>
                            {drawer ? (
                                <div className="grid h-[212px] gap-6 px-4 pb-3" style={{ gridTemplateColumns: "minmax(0,0.9fr) minmax(0,1.3fr)" }}>
                                    <div className="flex min-h-0 flex-col">
                                        <div className="min-h-0 overflow-y-auto rounded-[10px] px-3.5 py-3" style={{ background: "rgba(255,255,255,0.04)" }}>
                                            <WhyLine page={page} hit={hit} />
                                        </div>
                                        <div className="mt-auto flex items-center gap-2 pt-2.5">
                                            <Button size="sm" tone="ghost" icon={SlidersHorizontal} aria-pressed={page.explain} onClick={() => page.setExplain(!page.explain)} className="-ml-1">
                                                {page.explain ? "The rules side by side" : page.engine === "meili" ? "Whole explanation" : "The _explain tree"}
                                            </Button>
                                            <span className="flex-1" />
                                            <SendToAgent tag={page.whyTag(hit, other)} production={page.production} />
                                        </div>
                                    </div>
                                    <div className="min-h-0 overflow-y-auto [scrollbar-width:thin]">{page.explain ? <WholeExplanation page={page} hit={hit} /> : <RulePair page={page} hit={hit} other={other} />}</div>
                                </div>
                            ) : null}
                        </section>
                    ) : null}
                </>
            ) : (
                <div className="min-h-0 flex-1 overflow-y-auto px-4 pb-6 pt-2 [scrollbar-width:thin]">
                    {page.view === "compare" ? (
                        <div className="flex h-full flex-col">
                            <SearchBox page={page} size="sm" className="mb-3 w-[320px] shrink-0" />
                            <CompareBoard page={page} dense />
                        </div>
                    ) : page.view === "settings" ? (
                        <SettingsView page={page} dense />
                    ) : (
                        <IndexesView page={page} dense />
                    )}
                </div>
            )}
        </div>
    );
}
