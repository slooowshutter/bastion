"use client";

// C. In sentences: one connection at a time, chosen from the path at the top, its settings written as plain sentences
// that read like a note about the connection. Each choice sits inside its sentence; nothing else is on the page.

import { ChevronDown, ChevronRight } from "lucide-react";
import { useCallback, useState } from "react";
import { Menu, MenuItem, ProductionFrame, fmt, g, mono, stroke, tagColor, tagName } from "../../kit";
import { modelVendor, type Connection } from "../../data";
import * as L from "./logic";
import {
    Address,
    AskedRun,
    CapChart,
    Code,
    ConnectionMenu,
    ConnectionNotice,
    GroupChips,
    KeyTreePreview,
    LearnedChips,
    PasteReadOnly,
    ReadOnlyWarning,
    ReadOnlyWho,
    SplitterField,
    learnedWords,
    lowerFirst,
    useWidth,
    type Store,
} from "./parts";

export function VariantC({ store }: { store: Store; state: string | null }) {
    const [measure, width] = useWidth();
    const connection = store.selected;
    const prefs = store.prefs(connection.id);
    const readOnly = L.readOnlyOf(connection);
    const learned = L.learnedOf(connection);
    const id = connection.id;
    const changed = prefs.tag !== connection.tag;
    return (
        <ProductionFrame on={prefs.tag === "production"} className="rounded-[inherit]">
            <div ref={measure} className="flex h-full min-h-0 flex-col" data-production={prefs.tag === "production" || undefined}>
                <nav aria-label="Path" className="flex h-12 shrink-0 items-center gap-1.5 px-5 text-[13px]">
                    <span style={{ color: g.mute }}>{L.project}</span>
                    <ChevronRight size={13} strokeWidth={stroke} style={{ color: g.faint }} aria-hidden />
                    <span style={{ color: g.mute }}>{L.groupOf(connection.kind)}</span>
                    <ChevronRight size={13} strokeWidth={stroke} style={{ color: g.faint }} aria-hidden />
                    <ConnectionMenu store={store} className="h-7 px-2">
                        <span className="font-medium" style={{ color: g.text }}>
                            {connection.name}
                        </span>
                        <ChevronDown size={13} strokeWidth={stroke} style={{ color: g.mute }} aria-hidden />
                    </ConnectionMenu>
                </nav>
                <div className="min-h-0 flex-1 overflow-y-auto [scrollbar-width:thin]">
                    <article className={`mx-auto max-w-[640px] pb-20 ${width < 900 ? "px-7 pt-6" : "px-8 pt-12"}`}>
                        <h2 className="text-[19px] font-semibold tracking-[-0.015em]">{connection.name}</h2>
                        <p className="mt-1 text-[13px]" style={{ color: g.mute }}>
                            {connection.product}
                            {connection.server ? `, ${connection.server}` : ""}, found in <span className={`${mono} text-[12.5px]`}>{connection.source.file}</span>
                        </p>
                        <ConnectionNotice connection={connection} store={store} className="mt-6" />
                        <div className="mt-7 space-y-5 text-[15px] leading-[1.75]" style={{ color: g.soft }}>
                            <p>
                                It is a <TagWord connection={connection} store={store} /> connection.{" "}
                                {changed ? `You changed it; the engine found it as ${tagName[connection.tag]}, because ${lowerFirst(L.foundReason(connection))}` : `The engine found it so: ${lowerFirst(L.foundReason(connection))}`} The tag is kept for {L.project} on {L.hostName}.
                            </p>
                            {readOnly.always ? (
                                <p>
                                    It stays read only, always. {readOnly.how}
                                </p>
                            ) : (
                                <p>
                                    Edits are <Toggle on={prefs.edits} words={["on", "off"]} label={`Edits on ${connection.name}`} onChange={(on) => store.setEdits(id, on)} />.{" "}
                                    {prefs.tag === "production" ? (prefs.edits ? "They stay on until this screen closes." : "Turning them on asks again each time this screen opens.") : prefs.tag === "remote" && !prefs.edits ? "They stay off until you turn them on." : ""}{" "}
                                    {L.editsAllow[connection.kind]}
                                </p>
                            )}
                            {readOnly.always ? null : (
                                <div>
                                    <p>
                                        Its {lowerFirst(readOnly.noun)}: <ReadOnlyWho connection={connection} store={store} /> {readOnly.how}{" "}
                                        {readOnly.paste && store.adding !== id ? (
                                            <TextButton onClick={() => (prefs.added ? store.set(id, { added: null }) : store.setAdding(id))}>{prefs.added ? "Remove it" : readOnly.found ? "Use another" : `Add a ${lowerFirst(readOnly.noun)}`}</TextButton>
                                        ) : null}
                                    </p>
                                    <ReadOnlyWarning connection={connection} store={store} />
                                    <div className="text-[13px] leading-normal">
                                        <PasteReadOnly connection={connection} store={store} />
                                    </div>
                                </div>
                            )}
                            <p>
                                Agents <Toggle on={prefs.agents} words={["can", "cannot"]} label={`Agents can read ${connection.name}`} onChange={(on) => store.set(id, { agents: on })} /> read it.{" "}
                                {prefs.agents ? "Each of their queries asks you in the chat first." : prefs.tag === "production" ? `On Production, what an agent reads would go to ${modelVendor.vendor}.` : ""}
                            </p>

                            {connection.kind === "postgres" ? (
                                <p>
                                    A statement stops after <Choice label="Statement timeout" options={L.timeouts} value={String(prefs.timeout)} onChange={(value) => store.set(id, { timeout: Number(value) })} />. Stop cancels one sooner.
                                </p>
                            ) : null}

                            {connection.kind === "bigquery" ? (
                                <div>
                                    <p>
                                        A query that would read more than <Choice label="Cost cap per query" options={L.caps} value={String(prefs.cap)} onChange={(value) => store.set(id, { cap: Number(value) })} /> asks first. That much costs {fmt.cost(L.costOf(prefs.cap))}, and BigQuery itself refuses past it, because the cap goes with each query.
                                    </p>
                                    <Aside>
                                        <CapChart cap={prefs.cap} height={56} />
                                        <p className="mt-2.5 text-[13px] leading-[1.55]" style={{ color: g.soft }}>
                                            {L.runsAbove(prefs.cap) === 0 ? `None of your last ${L.recentRuns.length} runs passed it.` : `${L.runsAbove(prefs.cap)} of your last ${L.recentRuns.length} runs would have asked first.`}
                                        </p>
                                        <div className="mt-1">
                                            <AskedRun cap={prefs.cap} />
                                        </div>
                                    </Aside>
                                </div>
                            ) : null}

                            {connection.kind === "postgres" || connection.kind === "bigquery" ? (
                                <div>
                                    <p>
                                        {!learned
                                            ? "Completion has learned nothing here yet. It learns from your first queries, once connected."
                                            : !prefs.learned
                                              ? "Completion forgot what it learned here. It learns again from your next query."
                                              : `Completion learned ${learnedWords(learned, prefs.tag)} since ${learned.since}${prefs.tag === "production" ? ", names only, never values" : ""}. `}{" "}
                                        {learned && prefs.learned ? (
                                            <>
                                                Type <Code>{learned.example.typed}</Code> after <Code>{learned.example.slot}</Code> and <Code>{learned.example.pick}</Code> comes first: {lowerFirst(learned.example.why)}.{" "}
                                            </>
                                        ) : null}
                                        {learned && prefs.learned ? <TextButton onClick={() => store.askForget(id)}>Forget what was learned</TextButton> : null}
                                    </p>
                                    <LearnedChips connection={connection} prefs={prefs} className="mt-3" />
                                </div>
                            ) : null}

                            {connection.kind === "redis" ? (
                                <div>
                                    <p>
                                        Its keys open as folders, split on <SplitterField label="Split keys on" value={prefs.splitter} onChange={(value) => store.set(id, { splitter: value })} />. The engine guessed <Code>:</Code> from the first 1,000 keys.
                                    </p>
                                    {connection.state.kind === "connected" ? (
                                        <Aside>
                                            <KeyTreePreview splitter={prefs.splitter} className="!bg-transparent !p-0" />
                                        </Aside>
                                    ) : null}
                                </div>
                            ) : null}

                            {connection.kind === "s3" ? (
                                <p>
                                    A copied link to a private file stays valid for <Choice label="Signed links last" options={L.linkLives} value={String(prefs.linkLife)} onChange={(value) => store.set(id, { linkLife: Number(value) })} />. S3 allows 7 days at most.
                                    {prefs.tag === "production" ? " On Production, deleting a file or a folder asks you to type its name first." : ""}
                                </p>
                            ) : null}

                            {connection.kind === "qdrant" ? (
                                <>
                                    <div>
                                        <p>
                                            The agent <Toggle on={prefs.nameGroups} words={["names", "does not name"]} label="Name the groups of the map" onChange={(on) => store.set(id, { nameGroups: on })} /> the groups of the map.{" "}
                                            {prefs.nameGroups ? `It reads ten notes of each group, so ${L.namingSample} notes go to ${modelVendor.vendor}.` : "They stay numbered, and no note leaves the collection."}
                                        </p>
                                        <GroupChips named={prefs.nameGroups} className="mt-3" />
                                    </div>
                                    <p>
                                        Find similar turns a sentence into a vector with <Code>{L.embedding.model}</Code>, found in <span className={`${mono} text-[13px]`}>{L.embedding.foundIn}</span>, with the key of <span className={`${mono} text-[13px]`}>{L.embedding.key}</span>. Its {fmt.int(L.embedding.size)} numbers match the collection.
                                    </p>
                                </>
                            ) : null}

                            {connection.kind === "dynamodb" ? <p>A scan reads every item and costs read units, so it always says how many before it runs.</p> : null}

                            <p className="pt-3 text-[13px] leading-[1.6]" style={{ color: g.mute }}>
                                It connects to <Address text={connection.address} />, found as <span className={`${mono} text-[12px]`}>{connection.source.key}</span> in {connection.source.file}.
                            </p>
                        </div>
                    </article>
                </div>
            </div>
        </ProductionFrame>
    );
}

const chip = "inline-flex h-[26px] items-center gap-1.5 rounded-[7px] px-2 align-[1px] text-[14px] leading-none transition-colors duration-150";

/** The tag, inside its sentence: its dot and its word, a menu of the three. */
function TagWord({ connection, store }: { connection: Connection; store: Store }) {
    const tag = store.prefs(connection.id).tag;
    return (
        <Choice
            label={`Tag of ${connection.name}`}
            value={tag}
            options={L.tags.map((item) => ({ id: item, label: tagName[item], hint: L.tagRule[item], dot: tagColor[item] }))}
            onChange={(value) => store.setTag(connection.id, value as typeof tag)}
            tone={tag === "production" ? "red" : undefined}
            dot={tagColor[tag]}
        />
    );
}

/** A choice inside a sentence: the chosen word on a soft chip, the others in a menu. */
function Choice({ label, value, options, onChange, tone, dot }: { label: string; value: string; options: { id: string; label: string; hint?: string; dot?: string }[]; onChange: (value: string) => void; tone?: "red"; dot?: string }) {
    const [anchor, setAnchor] = useState<DOMRect | null>(null);
    const close = useCallback(() => setAnchor(null), []);
    const chosen = options.find((option) => option.id === value);
    return (
        <>
            <button
                type="button"
                aria-label={`${label}: ${chosen?.label ?? value}`}
                aria-haspopup="menu"
                aria-expanded={anchor !== null}
                onClick={(event) => setAnchor(anchor ? null : event.currentTarget.getBoundingClientRect())}
                className={`${chip} hover:bg-white/[0.1]`}
                style={{ background: tone === "red" ? "rgba(229,133,123,0.16)" : "rgba(255,255,255,0.065)", color: tone === "red" ? "#F1A79F" : g.text }}
            >
                {dot ? <span aria-hidden className="size-[7px] rounded-full" style={{ background: dot }} /> : null}
                {chosen?.label ?? value}
                <ChevronDown size={12} strokeWidth={stroke} style={{ color: g.mute }} aria-hidden />
            </button>
            {anchor ? (
                <Menu anchor={anchor} onClose={close} width={options.some((option) => option.hint) ? 300 : 180}>
                    {options.map((option) => (
                        <MenuItem
                            key={option.id}
                            selected={option.id === value}
                            onClick={() => {
                                close();
                                onChange(option.id);
                            }}
                        >
                            <span className="flex items-center gap-2.5">
                                {option.dot ? <span aria-hidden className="size-[7px] shrink-0 rounded-full" style={{ background: option.dot }} /> : null}
                                <span className="min-w-0">
                                    <span className="block">{option.label}</span>
                                    {option.hint ? (
                                        <span className="block truncate text-[12px]" style={{ color: g.mute }}>
                                            {option.hint}
                                        </span>
                                    ) : null}
                                </span>
                            </span>
                        </MenuItem>
                    ))}
                </Menu>
            ) : null}
        </>
    );
}

/** A switch inside a sentence: its word says the state, a click turns it. */
function Toggle({ on, words, label, onChange }: { on: boolean; words: [string, string]; label: string; onChange: (on: boolean) => void }) {
    return (
        <button type="button" role="switch" aria-checked={on} aria-label={label} onClick={() => onChange(!on)} className={`${chip} hover:bg-white/[0.1]`} style={{ background: on ? "rgba(123,197,143,0.14)" : "rgba(255,255,255,0.065)", color: on ? g.green : g.text }}>
            <span aria-hidden className="relative h-[10px] w-[16px] rounded-full" style={{ background: on ? g.green : "rgba(255,255,255,0.22)" }}>
                <span className="absolute left-[2px] top-[2px] size-[6px] rounded-full bg-white transition-transform duration-150 motion-reduce:transition-none" style={{ transform: on ? "translateX(6px)" : "none" }} />
            </span>
            {on ? words[0] : words[1]}
        </button>
    );
}

function TextButton({ children, onClick }: { children: React.ReactNode; onClick: () => void }) {
    return (
        <button type="button" onClick={onClick} className="rounded-[4px] text-[15px] underline decoration-[rgba(237,236,234,0.3)] underline-offset-[3px] transition-colors duration-150 hover:decoration-[rgba(237,236,234,0.7)]" style={{ color: g.text }}>
            {children}
        </button>
    );
}

function Aside({ children }: { children: React.ReactNode }) {
    return (
        <div className="mt-4 rounded-[12px] px-4 pb-3.5 pt-5 text-[13px] leading-normal" style={{ background: "rgba(255,255,255,0.03)" }}>
            {children}
        </div>
    );
}
