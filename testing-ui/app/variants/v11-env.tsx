"use client";

import { useEffect, useMemo, useRef, useState } from "react";
import { Check, Copy, Plus, Search, X } from "lucide-react";
import { useIde } from "../shared/ide-state";
import { addVariable, envLine, groupBySection, groupByService, isEnvTemplate, isLiveKey, isPublic, keyFrom, lastLineOf, missingFrom, parseEnv, placeFor, prefixOf, shown, templateOf, type EnvGroup, type EnvRow } from "../shared/env-file";

// An env file in order (to-do 34): every variable with the service it belongs to, secrets hidden until a click,
// what the template has that this file lacks. "Raw" at the top right gives the text back. A "+" adds a key to a group,
// a new variable (its group follows from its name) or a new heading; the line is written into the file. The logic is in shared/env-file.ts.

const p = {
    line: "var(--theme-line, rgba(255,255,255,0.07))",
    tint: "var(--theme-tint, rgba(255,255,255,0.045))",
    press: "var(--theme-press, rgba(255,255,255,0.075))",
    raised: "var(--theme-raised, #272726)",
    text: "var(--theme-text, #EDECEA)",
    soft: "var(--theme-soft, #A9A8A4)",
    mute: "var(--theme-mute, #908F89)",
    faint: "var(--theme-faint, #63625E)",
    apricot: "#F2A65A",
};
const mono = "font-[family-name:var(--code-font)]";
const fadeRight = "linear-gradient(to right, #000 calc(100% - 28px), transparent)";

// The view, or the text --------------------------------------------------------------------------

export type EnvMode = "organized" | "raw";
const MODE_KEY = "testing-ui.env.view";

/** Organized by default. The owner's last pick of the switch is kept for the next env file; a jump to a line is not a pick. */
export function useEnvMode() {
    const [mode, setMode] = useState<EnvMode>(() => (localStorage.getItem(MODE_KEY) === "raw" ? "raw" : "organized"));
    const choose = (next: EnvMode) => {
        localStorage.setItem(MODE_KEY, next);
        setMode(next);
    };
    return { mode, choose, show: setMode };
}

export function EnvModeSwitch({ mode, onChange }: { mode: EnvMode; onChange: (mode: EnvMode) => void }) {
    return <Segmented label="Show the file" value={mode} options={[["organized", "Organized"], ["raw", "Raw"]]} onChange={(value) => onChange(value as EnvMode)} />;
}

function Segmented({ label, value, options, onChange }: { label: string; value: string; options: [string, string][]; onChange: (value: string) => void }) {
    return (
        <span role="radiogroup" aria-label={label} className="flex shrink-0 rounded-[8px] p-[2px]" style={{ background: p.tint, boxShadow: `inset 0 0 0 1px ${p.line}` }}>
            {options.map(([id, name]) => {
                const on = id === value;
                return (
                    <button
                        key={id}
                        type="button"
                        role="radio"
                        aria-checked={on}
                        onClick={() => onChange(id)}
                        className="h-[22px] rounded-[6px] px-2.5 text-[12px] transition-colors duration-150 hover:text-[var(--text)]"
                        style={{ background: on ? p.press : undefined, color: on ? p.text : p.mute, boxShadow: on ? "0 1px 2px rgba(0,0,0,0.22)" : undefined }}
                    >
                        {name}
                    </button>
                );
            })}
        </span>
    );
}

// The organized view -----------------------------------------------------------------------------

const css = `
.env-row { display: grid; grid-template-columns: 44px minmax(0, min(var(--key), 36%)) minmax(0, 1fr) auto 28px; column-gap: 16px; align-items: center; min-height: 32px; padding: 3px 8px 3px 0; border-radius: 8px; }
.env-row:hover, .env-row:focus-within { background: ${p.tint}; }
.env-row .env-copy, .env-group .env-add { opacity: 0; }
.env-row:hover .env-copy, .env-row:focus-within .env-copy, .env-group:hover .env-add, .env-add:focus-visible { opacity: 1; }
.env-draft, .env-draft:hover, .env-draft:focus-within { background: ${p.tint}; box-shadow: inset 0 0 0 1px ${p.line}; }
.env-field { height: 26px; min-width: 0; width: 100%; border-radius: 6px; padding: 0 8px; background: var(--surface); box-shadow: inset 0 0 0 1px ${p.line}; color: ${p.text}; outline: none; }
.env-field:focus { box-shadow: inset 0 0 0 1px var(--focus, rgba(237,236,234,0.6)); }
.env-field::placeholder { color: ${p.faint}; }
@container (max-width: 640px) {
    .env-row { grid-template-columns: 44px minmax(0, 1fr) auto 28px; row-gap: 1px; padding-block: 6px; }
    .env-row .env-value { grid-row: 2; grid-column: 2 / 5; }
}
`;

/** Where the form to add a variable is open: at the top of the list, at the end of a group, or in place of a missing key. */
type Draft = { at: "top" } | { at: "group"; id: string } | { at: "missing"; key: string };
type Entry = { key: string; value: string; heading: string };

export function EnvView({ path, onRaw }: { path: string; onRaw: () => void }) {
    const { files, flash, openFile, writeFile } = useIde();
    const text = files[path] ?? "";
    const template = isEnvTemplate(path);
    const templatePath = templateOf(path, Object.keys(files));
    const templateText = templatePath ? (files[templatePath] ?? "") : "";
    const { vars, sections } = useMemo(() => parseEnv(text), [text]);
    const missing = useMemo(() => (templatePath ? missingFrom(vars, parseEnv(templateText).vars) : []), [vars, templatePath, templateText]);
    // The file already sorts its keys under # headings: a new group gets one too.
    const headed = vars.some((item) => item.section);
    const [by, setBy] = useState<"service" | "heading">("service");
    const [query, setQuery] = useState("");
    const [revealed, setRevealed] = useState<Set<string>>(new Set());
    const [draft, setDraft] = useState<Draft | null>(null);
    const rows = useMemo(() => [...vars, ...missing], [vars, missing]);
    const groups = useMemo(() => (by === "heading" ? groupBySection(rows, sections) : groupByService(rows)), [by, rows, sections]);
    const taken = useMemo(() => new Map(vars.filter((item) => !item.commented).map((item) => [item.key, item.line])), [vars]);
    const scroller = useRef<HTMLDivElement>(null);

    const needle = query.trim().toLowerCase();
    const visible = needle
        ? groups
              .map((group) => ({
                  ...group,
                  rows: group.name.toLowerCase().includes(needle) ? group.rows : group.rows.filter((row) => `${row.key} ${row.note} ${shown(row, template).hidden ? "" : row.value}`.toLowerCase().includes(needle)),
              }))
              .filter((group) => group.rows.length)
        : groups;
    const keyWidth = Math.min(38, Math.max(12, ...rows.map((row) => row.key.length)));

    // A line opened from elsewhere (a search result, a key just added) is shown in place: its row comes into view and lights up.
    useEffect(() => {
        if (!flash || flash.path !== path) return;
        scroller.current?.querySelector(`[data-line="${flash.line}"]`)?.scrollIntoView({ block: "center" });
    }, [flash, path]);

    const showLine = (row: EnvRow) => {
        if (row.missing && templatePath) return openFile(templatePath, row.line);
        onRaw();
        openFile(path, row.line);
    };
    const reveal = (id: string) =>
        setRevealed((set) => {
            const next = new Set(set);
            if (!next.delete(id)) next.add(id);
            return next;
        });
    const open = (next: Draft) => {
        setQuery("");
        setDraft(next);
    };

    /** In the services view a key's name decides its group, wherever its form was opened. In the headings view, the heading does. */
    const add = (entry: Entry) => {
        if (!draft) return;
        let place: { after?: number; heading?: string };
        if (by === "heading" && draft.at === "top") place = { heading: entry.heading };
        else if (by === "heading" && draft.at === "group") place = { after: lastLineOf(groups.find((group) => group.id === draft.id)?.rows ?? []) };
        else {
            const found = placeFor(vars, entry.key, entry.value);
            // A missing key that starts a group goes under the template's heading for it.
            const title = draft.at === "missing" ? missing.find((row) => row.key === entry.key)?.section || found.group.name : found.group.name;
            place = { after: found.after, heading: found.after === undefined && headed && found.group.id !== "other" ? title : undefined };
        }
        const out = addVariable(text, envLine(entry.key, entry.value), place);
        writeFile(path, out.text);
        setDraft(null);
        setRevealed(new Set());
        openFile(path, out.line);
    };
    // Where a key will land, said while it is typed (services view only).
    const preview = by === "service" ? (key: string) => (key ? placeFor(vars, key) : null) : undefined;
    const draftProps = { taken, preview, onAdd: add, onCancel: () => setDraft(null) };

    const services = groups.filter((group) => group.id !== "other").length;
    const count = (n: number, one: string, many = `${one}s`) => `${n} ${n === 1 ? one : many}`;
    return (
        <div ref={scroller} className="min-h-0 flex-1 overflow-auto" data-env-view>
            <style>{css}</style>
            <div className="sticky top-0 z-[2] flex h-10 items-center gap-3 pl-5 pr-2.5 text-[12.5px]" style={{ background: "var(--surface)", boxShadow: `inset 0 -1px ${p.line}` }}>
                <p className="min-w-0 flex-1 truncate" style={{ color: p.mute }} data-env-summary>
                    <span style={{ color: p.text }}>{count(vars.filter((item) => !item.commented).length, "variable")}</span>
                    {by === "service" ? <> in {count(services, "service")}</> : <> under {count(groups.filter((group) => group.id !== "missing" && group.id !== "").length, "heading")}</>}
                    {missing.length ? (
                        <>
                            {" · "}
                            <span style={{ color: p.apricot }}>{count(missing.length, "missing", "missing")}</span> from {templatePath?.split("/").pop()}
                        </>
                    ) : null}
                    {template ? " · a template, values shown" : null}
                </p>
                <label className="flex h-[26px] w-[168px] shrink-0 items-center gap-2 rounded-[8px] px-2.5 focus-within:[outline:1px_solid_var(--focus)]" style={{ background: p.tint, boxShadow: `inset 0 0 0 1px ${p.line}` }}>
                    <Search size={13} strokeWidth={1.6} aria-hidden style={{ color: p.faint }} />
                    <input
                        type="search"
                        value={query}
                        onChange={(event) => setQuery(event.target.value)}
                        onKeyDown={(event) => event.key === "Escape" && setQuery("")}
                        placeholder="Filter"
                        aria-label="Filter the variables"
                        className="min-w-0 flex-1 bg-transparent text-[12.5px] outline-none placeholder:text-[var(--faint)]"
                        style={{ color: p.text }}
                    />
                </label>
                <Segmented label="Group the variables by" value={by} options={[["service", "Services"], ["heading", "Headings"]]} onChange={(value) => setBy(value as "service" | "heading")} />
                <AddButton label={by === "service" ? "Add a variable" : "Add a heading"} onClick={() => open({ at: "top" })} size={26} />
            </div>
            <div className="px-2 pb-28 pt-1" style={{ ["--key" as string]: `${keyWidth + 1}ch` }}>
                {draft?.at === "top" ? (
                    <div className="pt-4">
                        <DraftRow key={by} heading={by === "heading"} {...draftProps} />
                    </div>
                ) : null}
                {visible.map((group) => (
                    <Group
                        key={group.id}
                        group={group}
                        template={template}
                        templateName={templatePath?.split("/").pop() ?? ""}
                        revealed={revealed}
                        onReveal={reveal}
                        onLine={showLine}
                        flash={flash && flash.path === path ? flash : null}
                        // A group of missing keys gets its keys one by one, with "+" on each.
                        onAdd={group.id === "missing" || group.rows.every((row) => row.missing) ? undefined : () => open({ at: "group", id: group.id })}
                        onSet={(key) => open({ at: "missing", key })}
                        draft={draft}
                        draftProps={draftProps}
                    />
                ))}
                {!rows.length && draft?.at !== "top" ? (
                    <p className="px-3 pt-6 text-[12.5px]" style={{ color: p.mute }}>
                        This file sets no variable yet.{" "}
                        <button type="button" onClick={() => open({ at: "top" })} className="underline decoration-[var(--faint)] underline-offset-4 hover:text-[var(--text)]">
                            Add one
                        </button>
                    </p>
                ) : null}
                {needle && !visible.length ? (
                    <p className="px-3 pt-6 text-[12.5px]" style={{ color: p.mute }}>
                        No variable matches “{query.trim()}”.
                    </p>
                ) : null}
            </div>
        </div>
    );
}

type DraftProps = {
    taken: Map<string, number>;
    preview?: (key: string) => { group: EnvGroup; isNew: boolean } | null;
    onAdd: (entry: Entry) => void;
    onCancel: () => void;
};

function AddButton({ label, onClick, size = 22, className = "" }: { label: string; onClick: () => void; size?: number; className?: string }) {
    return (
        <button
            type="button"
            onClick={onClick}
            aria-label={label}
            title={label}
            className={`flex shrink-0 items-center justify-center rounded-md transition-[opacity,background-color,color] duration-150 hover:bg-[var(--press)] hover:text-[var(--text)] ${className}`}
            style={{ width: size, height: size, color: p.mute }}
        >
            <Plus size={14} strokeWidth={1.7} />
        </button>
    );
}

function Group({
    group,
    template,
    templateName,
    revealed,
    onReveal,
    onLine,
    flash,
    onAdd,
    onSet,
    draft,
    draftProps,
}: {
    group: EnvGroup;
    template: boolean;
    templateName: string;
    revealed: Set<string>;
    onReveal: (id: string) => void;
    onLine: (row: EnvRow) => void;
    flash: { line: number; key: number } | null;
    onAdd?: () => void;
    onSet: (key: string) => void;
    draft: Draft | null;
    draftProps: DraftProps;
}) {
    return (
        <section aria-label={group.name} className="env-group pt-4" data-env-group={group.name}>
            <h3 className="flex h-7 items-center gap-2.5 pl-[19px] pr-[10px] text-[13px]">
                <span aria-hidden className="size-[7px] shrink-0 rounded-full" style={{ background: group.family.color }} />
                <span className="font-medium" style={{ color: p.text }}>
                    {group.name}
                </span>
                {group.family.name && group.family.name !== group.name ? (
                    <span className="min-w-0 truncate text-[12px]" style={{ color: p.mute }}>
                        {group.family.name}
                    </span>
                ) : null}
                <span className="ml-auto shrink-0 text-[12px] tabular-nums" style={{ color: p.faint }}>
                    {group.rows.length}
                </span>
                {onAdd ? <AddButton label={`Add a variable to ${group.name}`} onClick={onAdd} className="env-add" /> : <span className="w-[22px]" />}
            </h3>
            <div role="list">
                {group.rows.map((row) =>
                    row.missing && draft?.at === "missing" && draft.key === row.key ? (
                        <DraftRow key={`m${row.line}`} fixedKey={row.key} {...draftProps} />
                    ) : (
                        <Row
                            key={`${row.missing ? "m" : ""}${row.line}`}
                            row={row}
                            template={template}
                            templateName={templateName}
                            open={revealed.has(`${row.missing ? "m" : ""}${row.line}`)}
                            onReveal={() => onReveal(`${row.missing ? "m" : ""}${row.line}`)}
                            onLine={() => onLine(row)}
                            onSet={() => onSet(row.key)}
                            flashKey={flash && !row.missing && flash.line === row.line ? flash.key : undefined}
                        />
                    ),
                )}
                {draft?.at === "group" && draft.id === group.id ? <DraftRow start={prefixOf(group.rows)} home={group.id} {...draftProps} /> : null}
            </div>
        </section>
    );
}

/**
 * The form of a new variable, laid out as a row: its key, its value, then where it will land. Enter adds it, Escape
 * closes it. With `heading`, a heading comes first: the key and the value start a new group under it.
 */
function DraftRow({ start = "", fixedKey, heading = false, home, taken, preview, onAdd, onCancel }: DraftProps & { start?: string; fixedKey?: string; heading?: boolean; home?: string }) {
    const [key, setKey] = useState(fixedKey ?? start);
    const [value, setValue] = useState("");
    const [title, setTitle] = useState("");
    const first = useRef<HTMLInputElement>(null);
    const valueRef = useRef<HTMLInputElement>(null);
    useEffect(() => {
        (fixedKey ? valueRef.current : first.current)?.focus();
    }, [fixedKey]);

    const line = taken.get(key);
    const problem = !key || key.endsWith("_") ? "" : line ? `Already on line ${line}` : heading && !title.trim() ? "" : null;
    const ready = problem === null && Boolean(key) && !key.endsWith("_") && (!heading || Boolean(title.trim()));
    const lands = preview && ready ? preview(key) : null;
    const submit = () => ready && onAdd({ key, value, heading: title.trim() });
    const keys = (event: React.KeyboardEvent) => {
        if (event.key === "Enter") submit();
        if (event.key === "Escape") onCancel();
    };

    return (
        <div className="env-draft rounded-[10px] py-1" data-env-draft>
            {heading ? (
                <div className="env-row">
                    <span className={`${mono} justify-self-end pr-1.5 text-[12.5px]`} style={{ color: p.faint }}>
                        #
                    </span>
                    <input ref={first} value={title} onChange={(event) => setTitle(event.target.value)} onKeyDown={keys} placeholder="New heading, as Email or Feature flags" aria-label="Heading" className="env-field text-[12.5px]" style={{ gridColumn: "2 / 4" }} />
                </div>
            ) : null}
            <div className="env-row">
                <Plus size={13} strokeWidth={1.7} aria-hidden className="justify-self-end mr-1.5" style={{ color: p.faint }} />
                <input
                    ref={heading ? undefined : first}
                    value={key}
                    readOnly={Boolean(fixedKey)}
                    onChange={(event) => setKey(keyFrom(event.target.value))}
                    onKeyDown={keys}
                    placeholder="KEY"
                    aria-label="Key"
                    spellCheck={false}
                    className={`env-field ${mono} text-[12.5px]`}
                    style={fixedKey ? { background: "transparent", boxShadow: "none", paddingLeft: 0 } : undefined}
                />
                <input ref={valueRef} value={value} onChange={(event) => setValue(event.target.value)} onKeyDown={keys} placeholder="value" aria-label="Value" spellCheck={false} className={`env-field ${mono} text-[12.5px]`} />
                <div className="flex min-w-0 items-center justify-end gap-2">
                    {problem ? (
                        <span className="truncate text-[12px]" style={{ color: p.apricot }}>
                            {problem}
                        </span>
                    ) : lands && lands.group.id !== home ? (
                        <span className="flex min-w-0 items-center gap-1.5 truncate text-[12px]" style={{ color: p.mute }} data-env-lands>
                            {lands.isNew ? "New group" : "Goes to"}
                            <span aria-hidden className="size-[6px] shrink-0 rounded-full" style={{ background: lands.group.family.color }} />
                            <span style={{ color: p.soft }}>{lands.group.name}</span>
                        </span>
                    ) : null}
                    <button
                        type="button"
                        onClick={submit}
                        disabled={!ready}
                        className="h-[26px] shrink-0 rounded-[6px] px-2.5 text-[12px] transition-colors duration-150 disabled:opacity-40"
                        style={{ background: p.press, color: p.text }}
                    >
                        Add
                    </button>
                </div>
                <button type="button" onClick={onCancel} aria-label="Cancel" title="Cancel (Esc)" className="flex size-6 items-center justify-center rounded-md hover:bg-[var(--press)] hover:text-[var(--text)]" style={{ color: p.mute }}>
                    <X size={13} strokeWidth={1.7} />
                </button>
            </div>
        </div>
    );
}

function Row({ row, template, templateName, open, onReveal, onLine, onSet, flashKey }: { row: EnvRow; template: boolean; templateName: string; open: boolean; onReveal: () => void; onLine: () => void; onSet: () => void; flashKey?: number }) {
    const [copied, setCopied] = useState(false);
    // A missing row comes from the template, where values are placeholders.
    const view = shown(row, template || Boolean(row.missing));
    const off = row.commented || Boolean(row.replacedAt);
    const firstLine = row.value.split("\n")[0];
    const copy = () => {
        void navigator.clipboard?.writeText(row.value);
        setCopied(true);
        setTimeout(() => setCopied(false), 1200);
    };
    const tags: { text: string; title: string; warm?: boolean }[] = [];
    if (row.missing) tags.push({ text: "Missing", title: `${templateName} has it, this file does not. The app gets nothing for it.`, warm: true });
    if (row.commented) tags.push({ text: "Commented out", title: "The line starts with #: the app does not read it." });
    if (row.replacedAt) tags.push({ text: "Replaced", title: `Line ${row.replacedAt} sets it again, and the last line wins.` });
    if (!template && isLiveKey(row.value)) tags.push({ text: "Live", title: "A live payment key: real money moves with it.", warm: true });
    if (isPublic(row.key)) tags.push({ text: "Public", title: "Built into the browser bundle: anyone who opens the site can read it." });
    if (row.engine) tags.push({ text: row.engine, title: `The address points to ${row.engine}.` });

    return (
        <div role="listitem" data-line={row.missing ? undefined : row.line} data-key={row.key} className={`env-row ${flashKey ? "ide-flash" : ""}`} key={flashKey} style={{ ["--flash-color" as string]: "rgba(237,236,234,0.16)" }}>
            <button
                type="button"
                onClick={onLine}
                title={row.missing ? `Open line ${row.line} of ${templateName}` : `Show line ${row.line} in the file`}
                className={`${mono} h-6 justify-self-end rounded-md px-1.5 text-right text-[11.5px] tabular-nums transition-colors duration-150 hover:bg-[var(--press)] hover:text-[var(--text)]`}
                style={{ color: p.faint }}
            >
                {row.missing ? "–" : row.line}
            </button>
            <div className="min-w-0">
                <div className={`${mono} truncate text-[12.5px] ${row.commented ? "line-through decoration-[var(--faint)]" : ""}`} style={{ color: row.missing || off ? p.mute : p.text }} title={row.key}>
                    {row.key}
                </div>
                {row.note ? (
                    <div className="truncate text-[11.5px] leading-4" style={{ color: p.faint }} title={row.note}>
                        {row.note}
                    </div>
                ) : null}
            </div>
            <div className={`env-value min-w-0 ${mono} text-[12.5px]`} style={{ opacity: off ? 0.55 : 1 }}>
                {row.missing ? (
                    <div className="truncate" style={{ color: p.mute }}>
                        Not set <span className="font-sans text-[11.5px]" style={{ color: p.faint }}>· in {templateName}</span>
                    </div>
                ) : !row.value ? (
                    <span className="italic" style={{ color: p.faint }}>
                        empty
                    </span>
                ) : view.hidden ? (
                    <button
                        type="button"
                        onClick={onReveal}
                        aria-pressed={open}
                        aria-label={open ? `Hide the value of ${row.key}` : `Show the value of ${row.key}`}
                        title={open ? "Hide the value" : "Show the value"}
                        className="block max-w-full truncate rounded-[5px] text-left transition-colors duration-150 hover:text-[var(--text)]"
                        style={{ color: p.soft, maskImage: open ? fadeRight : undefined }}
                    >
                        {open ? (
                            <>
                                {firstLine}
                                {view.lines > 1 ? <span style={{ color: p.faint }}> +{view.lines - 1} lines</span> : null}
                            </>
                        ) : (
                            <>
                                {view.text}
                                <span className="ml-2 font-sans text-[11.5px]" style={{ color: p.faint }}>
                                    {view.lines > 1 ? `${view.lines} lines` : `${row.value.length} chars`}
                                </span>
                            </>
                        )}
                    </button>
                ) : (
                    <div className="truncate" style={{ color: p.soft, maskImage: fadeRight }} title={row.value}>
                        {view.text}
                        {view.lines > 1 ? <span style={{ color: p.faint }}> +{view.lines - 1} lines</span> : null}
                    </div>
                )}
            </div>
            <div className="flex shrink-0 items-center gap-1.5">
                {tags.map((tag) => (
                    <span
                        key={tag.text}
                        title={tag.title}
                        className="whitespace-nowrap rounded-[6px] px-1.5 py-[1px] text-[11.5px]"
                        style={{ color: tag.warm ? p.apricot : p.mute, background: tag.warm ? "rgba(242,166,90,0.12)" : p.tint }}
                    >
                        {tag.text}
                    </span>
                ))}
            </div>
            {row.missing ? (
                <AddButton label={`Set ${row.key}`} onClick={onSet} size={24} />
            ) : !row.value ? (
                <span />
            ) : (
                <button
                    type="button"
                    onClick={copy}
                    aria-label={`Copy the value of ${row.key}`}
                    title={copied ? "Copied" : "Copy the value"}
                    className="env-copy flex size-6 items-center justify-center rounded-md transition-[opacity,background-color,color] duration-150 hover:bg-[var(--press)] hover:text-[var(--text)]"
                    style={{ color: copied ? p.text : p.mute }}
                >
                    {copied ? <Check size={13} strokeWidth={1.8} /> : <Copy size={13} strokeWidth={1.6} />}
                </button>
            )}
        </div>
    );
}
