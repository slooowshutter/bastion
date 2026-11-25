"use client";

// The Settings tab of the dock, beside Changes, Files, Checks and Search: the settings of the workspace's project, in
// tabs and one per line, since the panel is small (TODO 50.2). The rows are the ones of Settings → Projects, with the
// same values: a change here is a change there, and in every workspace of the project. The environment variables and
// the icon live only here.

import { Fragment, useState, useSyncExternalStore } from "react";
import { Plus, Trash2 } from "lucide-react";
import { workspaces } from "../shared/data";
import { useIde } from "../shared/ide-state";
import { keyFrom } from "../shared/env-file";
import { Select, Switch, TextField, openSettings, useSettings } from "./v11-palette";
import { settings, type Setting, type Value } from "./v11-settings";
import { iconColors, iconGlyphs, setProjectIcon, useProjectIcon } from "./v11-sidebar";

const t = {
    frame: "var(--theme-frame, #1A1A19)",
    field: "var(--theme-tint, rgba(255,255,255,0.05))",
    line: "var(--theme-line, rgba(255,255,255,0.07))",
    press: "var(--theme-press, rgba(255,255,255,0.08))",
    text: "var(--theme-text, #EDECEA)",
    soft: "var(--theme-soft, #A9A8A4)",
    mute: "var(--theme-mute, #908F89)",
    faint: "var(--theme-faint, #63625E)",
};
const mono = "font-[family-name:var(--code-font)]";
const ghost = "h-6 shrink-0 rounded-[6px] px-2 text-[12px] transition-colors duration-150 hover:bg-[var(--tint)] hover:text-[var(--text)]";

/** The tabs inside the Settings tab, each with the groups of Settings → Projects it shows. */
const projectTabs = [
    { id: "general", label: "General", groups: ["Branches", "Files"] },
    { id: "scripts", label: "Scripts", groups: ["Setup", "Run"] },
    { id: "agent", label: "Agent", groups: ["New chats", "Limits"] },
    { id: "environment", label: "Environment", groups: [] },
    { id: "icon", label: "Icon", groups: [] },
] as const;
export type ProjectTab = (typeof projectTabs)[number]["id"];

export const isProjectTab = (id: string): id is ProjectTab => projectTabs.some((tab) => tab.id === id);
/** The tab that shows a setting, for a show link. */
export const projectTabOf = (setting: Setting): ProjectTab | undefined => projectTabs.find((tab) => (tab.groups as readonly string[]).includes(setting.group ?? ""))?.id;

// ponytail: one module-level tab in front, so it survives a switch of workspace and a show link can set it. Per project if ever asked.
let tabNow: ProjectTab = "general";
const tabListeners = new Set<() => void>();
export function setProjectTab(id: ProjectTab) {
    tabNow = id;
    tabListeners.forEach((listener) => listener());
}
const subscribeTab = (listener: () => void) => {
    tabListeners.add(listener);
    return () => tabListeners.delete(listener);
};

/** One setting on one line: the label, then the field, the menu or the switch. The description is its tooltip. */
function CompactRow({ setting, repo }: { setting: Setting; repo: string }) {
    const { get, set } = useSettings();
    const value = get(setting.id, repo);
    const change = (next: Value) => set(setting.id, next, repo);
    return (
        <div id={`v11-tab-setting-${setting.id}`} className="flex h-[34px] items-center gap-3" title={setting.description}>
            <span className="w-[128px] shrink-0 truncate text-[13px]" style={{ color: t.soft }}>
                {setting.label}
            </span>
            {setting.kind === "toggle" ? (
                <span className="flex flex-1 justify-end">
                    <Switch on={value === true} label={setting.label} onChange={change} small />
                </span>
            ) : setting.kind === "text" ? (
                <TextField value={String(value)} label={setting.label} mono={setting.mono} placeholder={setting.placeholder} onChange={change} compact />
            ) : setting.kind === "choice" ? (
                <Select options={setting.options} value={String(value)} label={setting.label} onChange={change} compact />
            ) : null}
        </div>
    );
}

// Environment variables -------------------------------------------------------------------------------------------------

type Variable = { name: string; value: string };
// ponytail: fake values, kept in localStorage. The engine's own store (and a scope, every Mac or only this one) when it is built.
const sampleVariables: Record<string, Variable[]> = {
    fitfight: [
        { name: "NODE_OPTIONS", value: "--max-old-space-size=4096" },
        { name: "SUPABASE_ACCESS_TOKEN", value: "sbp_demo_fitfight_0001" },
        { name: "NEXT_TELEMETRY_DISABLED", value: "1" },
    ],
    pitwall: [
        { name: "RUST_LOG", value: "pitwall=debug,tower=warn" },
        { name: "RUST_BACKTRACE", value: "1" },
    ],
    "voice-agent": [
        { name: "ELEVENLABS_API_KEY", value: "demo_voice_agent_0001" },
        { name: "LOG_LEVEL", value: "info" },
    ],
    blend: [{ name: "REPLICATE_API_TOKEN", value: "demo_blend_0001" }],
};
/** A value worth hiding until the field is clicked. */
const SECRET = /KEY|TOKEN|SECRET|PASSWORD/;

const ENV_KEY = "testing-ui.project-env";
const envListeners = new Set<() => void>();
const noVariables: Record<string, Variable[]> = {};
let variables: Record<string, Variable[]> | null = null;
function readVariables() {
    if (variables) return variables;
    try {
        variables = JSON.parse(localStorage.getItem(ENV_KEY) ?? "{}") as Record<string, Variable[]>;
    } catch (error) {
        console.warn("The environment variables could not be read, so the samples are used.", error);
        variables = {};
    }
    return variables;
}
function saveVariables(repo: string, list: Variable[]) {
    variables = { ...readVariables(), [repo]: list };
    localStorage.setItem(ENV_KEY, JSON.stringify(variables));
    envListeners.forEach((listener) => listener());
}
const subscribeEnv = (listener: () => void) => {
    envListeners.add(listener);
    return () => envListeners.delete(listener);
};
function useVariables(repo: string): Variable[] {
    const all = useSyncExternalStore(subscribeEnv, readVariables, () => noVariables);
    return all[repo] ?? sampleVariables[repo] ?? [];
}

/** One variable: its name, then its value, hidden while it is a secret and the field is not in use. Saved once the row loses focus. */
/** `nameWidth`: the names' column, as wide as the longest name, so every "=" lines up. */
function VariableRow({ item, onSave, onRemove, focus, nameWidth }: { item: Variable; onSave: (next: Variable) => void; onRemove: () => void; focus: boolean; nameWidth: string }) {
    const [name, setName] = useState(item.name);
    const [value, setValue] = useState(item.value);
    const [editing, setEditing] = useState(false);
    const field = `h-[26px] rounded-[6px] px-2 ${mono} text-[12px] outline-none transition-shadow duration-150 placeholder:text-[var(--faint)] focus:shadow-[inset_0_0_0_1px_rgba(255,255,255,0.22)]`;
    const commit = () => {
        const key = keyFrom(name);
        if (!key && !value) return onRemove();
        setName(key);
        if (key !== item.name || value !== item.value) onSave({ name: key, value });
    };
    const enter = (event: React.KeyboardEvent<HTMLInputElement>) => {
        if (event.key === "Enter") event.currentTarget.blur();
    };
    return (
        <div
            className="group flex h-[34px] items-center gap-1.5"
            onBlur={(event) => {
                if (!event.currentTarget.contains(event.relatedTarget as Node | null)) commit();
            }}
        >
            <input value={name} aria-label="Name" placeholder="NAME" spellCheck={false} autoFocus={focus} onChange={(event) => setName(event.target.value)} onKeyDown={enter} className={`${field} max-w-[55%] shrink-0`} style={{ background: t.field, color: t.text, width: nameWidth }} />
            <span className={`${mono} text-[12px]`} style={{ color: t.faint }} aria-hidden>
                =
            </span>
            <input
                value={value}
                type={SECRET.test(name) && !editing ? "password" : "text"}
                aria-label={`Value of ${name || "the new variable"}`}
                placeholder="value"
                spellCheck={false}
                onFocus={() => setEditing(true)}
                onBlur={() => setEditing(false)}
                onChange={(event) => setValue(event.target.value)}
                onKeyDown={enter}
                className={`${field} min-w-0 flex-1`}
                style={{ background: t.field, color: t.text }}
            />
            <button type="button" aria-label={`Remove ${name || "this variable"}`} title="Remove" onClick={onRemove} className="flex size-[26px] shrink-0 items-center justify-center rounded-[6px] opacity-0 transition-[opacity,background-color] duration-150 hover:bg-[var(--tint)] hover:text-[var(--text)] focus-visible:opacity-100 group-hover:opacity-100 group-focus-within:opacity-100" style={{ color: t.mute }}>
                <Trash2 size={13} strokeWidth={1.6} />
            </button>
        </div>
    );
}

function Environment({ repo }: { repo: string }) {
    const list = useVariables(repo);
    const [added, setAdded] = useState(-1);
    // The code font is monospaced: a name of n letters is n "ch" wide, plus the field's padding.
    const nameWidth = `calc(${Math.max(12, ...list.map((item) => item.name.length))}ch + 18px)`;
    const add = () => {
        setAdded(list.length);
        saveVariables(repo, [...list, { name: "", value: "" }]);
    };
    return (
        <div className="pt-1.5">
            {list.length === 0 ? (
                <p className="py-2 text-[13px]" style={{ color: t.mute }}>
                    No variables yet.
                </p>
            ) : null}
            {list.map((item, index) => (
                <VariableRow
                    // A row is drawn again when another one goes, so its fields never keep a neighbor's text.
                    key={`${index}:${item.name}`}
                    item={item}
                    focus={index === added}
                    nameWidth={nameWidth}
                    onSave={(next) => {
                        setAdded(-1);
                        saveVariables(repo, list.map((old, at) => (at === index ? next : old)));
                    }}
                    onRemove={() => {
                        setAdded(-1);
                        saveVariables(repo, list.filter((_, at) => at !== index));
                    }}
                />
            ))}
            <div className="flex h-[34px] items-center">
                <button type="button" onClick={add} className={`-ml-2 flex items-center gap-1.5 ${ghost}`} style={{ color: t.mute }}>
                    <Plus size={13} strokeWidth={1.6} />
                    Add variable
                </button>
            </div>
            <p className="pt-1 text-[11.5px] leading-[1.5]" style={{ color: t.faint }}>
                Every agent and terminal of {repo} gets these, on every Mac. The <code className={`${mono} text-[11px]`}>.env</code> files are copied apart (General, Files to copy).
            </p>
        </div>
    );
}

// The icon --------------------------------------------------------------------------------------------------------------

/** The project's icon: a color, then a glyph. One click makes it the icon everywhere, with no Save (TODO 50.1). */
function IconPicker({ repo }: { repo: string }) {
    const icon = useProjectIcon(repo);
    return (
        <div className="pt-2">
            <div className="flex h-[34px] items-center gap-3">
                <span className="w-[128px] shrink-0 text-[13px]" style={{ color: t.soft }}>
                    Color
                </span>
                <div role="radiogroup" aria-label="Icon color" className="flex flex-1 items-center gap-1.5">
                    {iconColors.map((color) => (
                        <button
                            key={color}
                            type="button"
                            role="radio"
                            aria-checked={icon.color === color}
                            aria-label={color}
                            onClick={() => setProjectIcon(repo, { color })}
                            className="size-[18px] shrink-0 rounded-full transition-transform duration-100 hover:scale-110"
                            style={{ background: color, boxShadow: icon.color === color ? `0 0 0 2px ${t.frame}, 0 0 0 3.5px ${color}` : undefined }}
                        />
                    ))}
                </div>
                {icon.picked ? (
                    <button type="button" onClick={() => setProjectIcon(repo, null)} className={ghost} style={{ color: t.mute }}>
                        Reset
                    </button>
                ) : null}
            </div>
            <div role="radiogroup" aria-label="Icon" className="mt-2 grid grid-cols-[repeat(auto-fill,minmax(34px,1fr))] gap-1">
                {Object.entries(iconGlyphs).map(([name, Glyph]) => {
                    const on = icon.glyph === name;
                    return (
                        <button
                            key={name}
                            type="button"
                            role="radio"
                            aria-checked={on}
                            aria-label={name}
                            title={name}
                            onClick={() => setProjectIcon(repo, { glyph: name })}
                            className={`flex h-[34px] items-center justify-center rounded-[7px] transition-colors duration-100 ${on ? "" : "hover:bg-[var(--tint)]"}`}
                            style={{ background: on ? t.press : undefined, boxShadow: on ? `inset 0 0 0 1px ${t.line}` : undefined }}
                        >
                            <Glyph size={17} strokeWidth={1.75} style={{ color: on ? icon.color : t.soft }} aria-hidden />
                        </button>
                    );
                })}
            </div>
        </div>
    );
}

// The panel -------------------------------------------------------------------------------------------------------------

export function ProjectSettingsPanel() {
    const { workspace } = useIde();
    const { get } = useSettings();
    const tab = useSyncExternalStore(subscribeTab, () => tabNow, () => "general" as ProjectTab);
    const repo = workspace.repo;
    const icon = useProjectIcon(repo);
    const count = workspaces.filter((item) => item.repo === repo).length;
    const groups: readonly string[] = projectTabs.find((item) => item.id === tab)?.groups ?? [];
    const rows = settings.filter((setting) => setting.project && setting.group && groups.includes(setting.group));
    return (
        <div className="flex h-full flex-col" data-demo="project-settings">
            <div className="flex h-11 shrink-0 items-center gap-2.5 px-4">
                <icon.Icon size={16} strokeWidth={1.75} className="shrink-0" style={{ color: icon.color }} aria-hidden />
                <span className="shrink-0 text-[13px] font-medium" style={{ color: t.text }}>
                    {repo}
                </span>
                <span className={`min-w-0 truncate ${mono} text-[11.5px]`} style={{ color: t.mute }} title={`Saved in pitwall.json, for its ${count} workspaces`}>
                    {get("projects.folder", repo)}/{repo}
                </span>
                <span className="shrink-0 text-[12px] tabular-nums" style={{ color: t.faint }}>
                    {count} {count === 1 ? "workspace" : "workspaces"}
                </span>
                <button type="button" onClick={() => openSettings("projects")} className={`ml-auto ${ghost}`} style={{ color: t.mute }}>
                    All settings
                </button>
            </div>
            <div role="tablist" aria-label="Project settings" className="flex h-8 shrink-0 items-end gap-4 px-4" style={{ boxShadow: `inset 0 -1px ${t.line}` }}>
                {projectTabs.map((item) => {
                    const on = item.id === tab;
                    return (
                        <button
                            key={item.id}
                            type="button"
                            role="tab"
                            aria-selected={on}
                            onClick={() => setProjectTab(item.id)}
                            className="h-8 text-[12.5px] transition-colors duration-150 hover:text-[var(--text)]"
                            style={{ color: on ? t.text : t.mute, boxShadow: on ? `inset 0 -1.5px ${t.text}` : undefined }}
                        >
                            {item.label}
                        </button>
                    );
                })}
            </div>
            <div role="tabpanel" data-demo={`project-${tab}`} className="min-h-0 flex-1 overflow-y-auto px-4 pb-6 pt-1.5 [scrollbar-width:thin]">
                {tab === "icon" ? <IconPicker repo={repo} /> : null}
                {tab === "environment" ? <Environment key={repo} repo={repo} /> : null}
                {rows.map((setting, index) => (
                    <Fragment key={setting.id}>
                        {/* Each tab holds two groups: a small name where each starts. */}
                        {setting.group !== rows[index - 1]?.group ? (
                            <p className={`pb-0.5 text-[11.5px] font-medium ${index ? "pt-3" : "pt-1"}`} style={{ color: t.faint }}>
                                {setting.group}
                            </p>
                        ) : null}
                        <CompactRow setting={setting} repo={repo} />
                    </Fragment>
                ))}
            </div>
        </div>
    );
}
