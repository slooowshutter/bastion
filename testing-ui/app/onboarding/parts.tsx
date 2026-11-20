"use client";

// What the three variants share: the window, the buttons, and the live things of each step (the choice of a Mac,
// the code, the Allow on the other Mac, the tools, the project). Every color is a variable of the theme in front
// (theme-explorer.tsx), so the same parts wear Graphite, Cursor or Clay. A variant only places them.

import { useEffect, useRef, useState, type CSSProperties, type ReactNode } from "react";
import { Check, Copy, FolderGit2, FolderOpen, GitBranch, GitPullRequest, Laptop, Lock } from "lucide-react";
import { AgentMark } from "../landing/parts";
import { copy, homeMac, repos, tailnetMacs, toolLine, tools, type Tool } from "./content";
import { macName, type Actions, type Flow } from "./flow";

export const o = {
    window: "var(--theme-window, #161615)",
    sheet: "var(--theme-sheet, #1E1E1D)",
    frame: "var(--theme-frame, #1A1A19)",
    work: "var(--theme-work, #1E1E1D)",
    raised: "var(--theme-raised, #30302E)",
    line: "var(--theme-line, rgba(237,236,234,0.09))",
    tint: "var(--theme-tint, rgba(237,236,234,0.05))",
    press: "var(--theme-press, rgba(237,236,234,0.09))",
    text: "var(--theme-text, #EDECEA)",
    soft: "var(--theme-soft, #A9A8A4)",
    mute: "var(--theme-mute, #A9A8A4)",
    faint: "var(--theme-faint, #7A7975)",
    ink: "var(--theme-ink, #161615)",
    accent: "var(--theme-accent, #D9C7A5)",
    card: "var(--theme-depth-card, none)",
    panel: "var(--theme-depth-panel, none)",
    /** A group of rows: a step lighter than what it sits on, as the Settings window's cards. */
    group: "color-mix(in srgb, var(--theme-raised, #30302E) 38%, var(--theme-work, #1E1E1D))",
    field: "color-mix(in srgb, var(--theme-window, #161615) 55%, var(--theme-work, #1E1E1D))",
    display: "var(--theme-font-display, -apple-system, BlinkMacSystemFont, system-ui, sans-serif)",
    button: "var(--theme-button-radius, 8px)",
    /** The corner of a group: the theme's panel corner, never square, so a flush theme still has soft cards. */
    radius: "max(6px, var(--theme-panel-radius, 14px))",
    green: "#7BC58F",
    apricot: "#F2A65A",
};

export const stroke = 1.6;
export const mono = "font-[family-name:var(--code-font)]";
export const ease: [number, number, number, number] = [0.2, 0, 0, 1];

/** The few rules that Tailwind cannot say: lines between rows, the caret, and the pulse of the Allow on the other Mac. */
export const onboardingCss = `
.ob-root { --ob-radius: max(6px, var(--theme-panel-radius, 14px)); }
.ob-group > * + * { box-shadow: inset 0 1px 0 var(--theme-line, rgba(237,236,234,0.09)); }
.ob-root button:focus-visible, .ob-root input:focus-visible { outline: 2px solid color-mix(in srgb, var(--theme-text) 60%, transparent); outline-offset: 1px; }
.ob-group button:focus-visible { outline-offset: -2px; border-radius: inherit; }
@keyframes ob-caret { 0%, 45% { opacity: 1; } 50%, 95% { opacity: 0; } }
.ob-caret { animation: ob-caret 1.1s steps(1) infinite; }
@keyframes ob-ring { 0% { box-shadow: 0 0 0 0 color-mix(in srgb, var(--theme-accent) 55%, transparent); } 70%, 100% { box-shadow: 0 0 0 9px color-mix(in srgb, var(--theme-accent) 0%, transparent); } }
.ob-ring { animation: ob-ring 1.8s cubic-bezier(.2,0,0,1) infinite; }
@keyframes ob-spin { to { transform: rotate(360deg); } }
.ob-spin { animation: ob-spin 1.4s linear infinite; }
@media (prefers-reduced-motion: reduce) { .ob-caret, .ob-ring, .ob-spin { animation: none; } }
`;

// The window ---------------------------------------------------------------------------------------------

export function Lights({ size = 12 }: { size?: number }) {
    return (
        <span className="flex shrink-0 items-center" style={{ gap: size * 0.67 }} aria-hidden>
            {["#ff5f57", "#febc2e", "#28c840"].map((color) => (
                <span key={color} className="rounded-full" style={{ width: size, height: size, background: color }} />
            ))}
        </span>
    );
}

// Buttons ------------------------------------------------------------------------------------------------

type ButtonProps = { kind?: "primary" | "secondary" | "quiet"; size?: "sm" | "md" | "lg"; onClick?: () => void; disabled?: boolean; className?: string; style?: CSSProperties; label?: string; children: ReactNode };

export function Button({ kind = "secondary", size = "md", onClick, disabled, className = "", style, label, children }: ButtonProps) {
    const height = size === "lg" ? "h-10 px-5 text-[14px]" : size === "sm" ? "h-[30px] px-3 text-[13px]" : "h-9 px-4 text-[13.5px]";
    const look =
        kind === "primary"
            ? "font-medium hover:brightness-[1.08] disabled:opacity-40"
            : kind === "secondary"
              ? "hover:bg-[color-mix(in_srgb,var(--theme-text)_14%,transparent)] disabled:opacity-40"
              : "hover:bg-[var(--theme-tint)] hover:text-[var(--theme-text)] disabled:opacity-40";
    const colors: CSSProperties =
        kind === "primary" ? { background: o.text, color: o.ink } : kind === "secondary" ? { background: "color-mix(in srgb, var(--theme-text) 9%, transparent)", color: o.text } : { color: o.soft };
    return (
        <button type="button" aria-label={label} onClick={onClick} disabled={disabled} className={`inline-flex shrink-0 items-center justify-center gap-2 whitespace-nowrap transition-[background-color,color,filter] duration-150 disabled:cursor-default ${height} ${look} ${className}`} style={{ borderRadius: o.button, ...colors, ...style }}>
            {children}
        </button>
    );
}

// Small marks ---------------------------------------------------------------------------------------------

/** A Mac Studio, drawn at the stroke of the icons: lucide has no desktop Mac that is not a monitor. */
export function StudioGlyph({ size = 18, className, style }: { size?: number; className?: string; style?: CSSProperties }) {
    return (
        <svg width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={stroke} strokeLinecap="round" strokeLinejoin="round" className={className} style={style} aria-hidden>
            <rect x="3" y="7.5" width="18" height="9.5" rx="2.6" />
            <path d="M6.5 19.5h11" />
            <path d="M6.6 13.6h.01M8.6 13.6h.01" />
            <path d="M15.5 13.6h2.4" />
        </svg>
    );
}

export function Tile({ size = 36, children, tone = "plain" }: { size?: number; children: ReactNode; tone?: "plain" | "accent" }) {
    return (
        <span
            className="flex shrink-0 items-center justify-center"
            style={{
                width: size,
                height: size,
                borderRadius: Math.round(size * 0.28),
                background: tone === "accent" ? "color-mix(in srgb, var(--theme-accent) 14%, transparent)" : o.press,
                color: tone === "accent" ? o.accent : o.soft,
            }}
        >
            {children}
        </span>
    );
}

export function Radio({ on }: { on: boolean }) {
    return (
        <span className="relative flex size-[18px] shrink-0 items-center justify-center rounded-full transition-colors duration-150" style={{ background: on ? o.accent : "transparent", boxShadow: on ? "none" : `inset 0 0 0 1.5px ${o.faint}` }} aria-hidden>
            {on ? <span className="size-[7px] rounded-full" style={{ background: o.ink }} /> : null}
        </span>
    );
}

export function Spinner({ size = 14 }: { size?: number }) {
    return <span className="ob-spin inline-block shrink-0 rounded-full" style={{ width: size, height: size, border: `1.5px solid color-mix(in srgb, var(--theme-soft) 28%, transparent)`, borderTopColor: o.soft }} aria-hidden />;
}

/** A green check in a soft disc: the one sign of a thing that is done. */
export function Done({ size = 20 }: { size?: number }) {
    return (
        <span className="flex shrink-0 items-center justify-center rounded-full" style={{ width: size, height: size, background: "rgba(123,197,143,0.16)", color: o.green }} aria-hidden>
            <Check size={size * 0.62} strokeWidth={2.2} />
        </span>
    );
}

/** A list of rows on one lifted surface, with a line between rows. */
export function Group({ children, className = "", style, ...rest }: { children: ReactNode; className?: string; style?: CSSProperties } & React.AriaAttributes & { role?: string }) {
    return (
        <div {...rest} className={`ob-group overflow-hidden rounded-[var(--ob-radius)] ${className}`} style={{ background: o.group, boxShadow: o.card, ...style }}>
            {children}
        </div>
    );
}

/** A heading over a group, in sentence case and quiet, so it names the list without shouting over it. */
export function GroupLabel({ children, aside }: { children: ReactNode; aside?: ReactNode }) {
    return (
        <div className="mb-2 flex items-baseline justify-between px-1 text-[12.5px]">
            <span style={{ color: o.soft }}>{children}</span>
            {aside ? <span style={{ color: o.mute }}>{aside}</span> : null}
        </div>
    );
}

// Step 1: what Pitwall is -----------------------------------------------------------------------------------

const pointIcons = [AgentFaceIcon, GitBranchIcon, StudioIcon];
function AgentFaceIcon() {
    return <AgentMark seed="claude-code" size={20} tile={false} />;
}
function GitBranchIcon() {
    return <GitBranch size={17} strokeWidth={stroke} />;
}
function StudioIcon() {
    return <StudioGlyph size={19} />;
}

export function Points() {
    return (
        <Group>
            {copy.welcome.points.map((point, index) => {
                const Icon = pointIcons[index];
                return (
                    <div key={point} className="flex items-center gap-3.5 px-4 py-3.5">
                        <Tile size={34}>
                            <Icon />
                        </Tile>
                        <span className="text-[14px] leading-5" style={{ color: o.text }}>
                            {point}
                        </span>
                    </div>
                );
            })}
        </Group>
    );
}

// Step 2: where agents run ----------------------------------------------------------------------------------

export function MacChoice({ flow, act }: { flow: Flow; act: Actions }) {
    const options = [
        { id: "this" as const, title: copy.where.options.this.title, detail: copy.where.options.this.detail, icon: <Laptop size={19} strokeWidth={stroke} />, tag: undefined },
        { id: "home" as const, title: copy.where.options.home.title, detail: copy.where.options.home.detail, icon: <StudioGlyph size={20} />, tag: copy.where.options.home.tag },
    ];
    return (
        <div role="radiogroup" aria-label="Where agents run" className="flex flex-col gap-2.5">
            {options.map((option) => {
                const on = flow.runOn === option.id;
                return (
                    <button
                        key={option.id}
                        type="button"
                        role="radio"
                        aria-checked={on}
                        onClick={() => act.pick(option.id)}
                        className="flex w-full items-start gap-3.5 rounded-[var(--ob-radius)] px-4 py-4 text-left transition-[background-color,box-shadow] duration-150"
                        style={{
                            background: on ? `color-mix(in srgb, var(--theme-accent) 6%, ${o.group})` : o.group,
                            boxShadow: on ? `inset 0 0 0 1.5px color-mix(in srgb, var(--theme-accent) 70%, transparent), ${o.card}` : o.card,
                        }}
                    >
                        <Tile size={38} tone={on ? "accent" : "plain"}>
                            {option.icon}
                        </Tile>
                        <span className="min-w-0 flex-1 pt-px">
                            <span className="flex items-center gap-2 text-[14.5px] font-medium leading-5" style={{ color: o.text }}>
                                {option.title}
                                {option.tag ? (
                                    <span className="rounded-full px-2 py-px text-[11.5px] font-normal" style={{ background: "color-mix(in srgb, var(--theme-accent) 14%, transparent)", color: o.accent }}>
                                        {option.tag}
                                    </span>
                                ) : null}
                            </span>
                            <span className="mt-1 block text-[13px] leading-[1.5]" style={{ color: o.soft }}>
                                {option.detail}
                            </span>
                        </span>
                        <span className="pt-2.5">
                            <Radio on={on} />
                        </span>
                    </button>
                );
            })}
        </div>
    );
}

/** The Macs of the tailnet, then the code that the other Mac shows. */
export function CodeEntry({ flow, act, autoFocus = false }: { flow: Flow; act: Actions; autoFocus?: boolean }) {
    return (
        <div className="flex flex-col gap-5">
            <div>
                <GroupLabel aside="Found by Tailscale">{copy.code.found}</GroupLabel>
                <Group role="radiogroup" aria-label="Macs on your tailnet">
                    {tailnetMacs.map((mac) => {
                        const on = flow.peer === mac.id;
                        return (
                            <button key={mac.id} type="button" role="radio" aria-checked={on} onClick={() => act.peer(mac.id)} className="flex w-full items-center gap-3.5 px-4 py-3 text-left transition-colors duration-150 hover:bg-[var(--theme-tint)]">
                                <Tile size={32} tone={on ? "accent" : "plain"}>
                                    <StudioGlyph size={18} />
                                </Tile>
                                <span className="min-w-0 flex-1">
                                    <span className="block text-[14px] leading-5" style={{ color: o.text }}>
                                        {mac.name}
                                    </span>
                                    <span className="block text-[12.5px] leading-[18px] tabular-nums" style={{ color: o.mute }}>
                                        {mac.detail}
                                    </span>
                                </span>
                                <Radio on={on} />
                            </button>
                        );
                    })}
                </Group>
            </div>
            <div>
                <GroupLabel aside={copy.code.works}>{`The code on ${flow.peer}`}</GroupLabel>
                <CodeField value={flow.code} onChange={act.type} autoFocus={autoFocus} />
            </div>
        </div>
    );
}

/** Twelve characters in three groups, as the other Mac writes them. One real input lies over the boxes. */
export function CodeField({ value, onChange, autoFocus }: { value: string; onChange: (text: string) => void; autoFocus?: boolean }) {
    const [focused, setFocused] = useState(false);
    const ref = useRef<HTMLInputElement>(null);
    useEffect(() => {
        if (autoFocus) ref.current?.focus({ preventScroll: true });
    }, [autoFocus]);
    const chars = Array.from({ length: 12 }, (_, index) => value[index] ?? "");
    return (
        <div className="relative flex items-center justify-between gap-3 rounded-[var(--ob-radius)] px-4 py-3.5" style={{ background: o.group, boxShadow: focused ? `inset 0 0 0 1.5px color-mix(in srgb, var(--theme-accent) 60%, transparent), ${o.card}` : o.card }}>
            {[0, 1, 2].map((group) => (
                <div key={group} className="flex flex-1 items-center gap-3">
                    {group > 0 ? <span className="h-px w-2.5 shrink-0" style={{ background: o.faint }} aria-hidden /> : null}
                    <div className="flex flex-1 gap-1.5">
                        {chars.slice(group * 4, group * 4 + 4).map((char, index) => {
                            const at = group * 4 + index;
                            const next = focused && at === Math.min(value.length, 11) && value.length < 12;
                            return (
                                <span
                                    key={at}
                                    className={`relative flex h-[46px] flex-1 items-center justify-center rounded-[9px] text-[20px] ${mono}`}
                                    style={{ background: o.field, color: o.text, boxShadow: next ? `inset 0 0 0 1.5px ${o.accent}` : `inset 0 0 0 1px ${o.line}` }}
                                    aria-hidden
                                >
                                    {char}
                                    {next ? <span className="ob-caret absolute h-[22px] w-[1.5px]" style={{ background: o.text }} /> : null}
                                </span>
                            );
                        })}
                    </div>
                </div>
            ))}
            <input
                ref={ref}
                value={value}
                onChange={(event) => onChange(event.target.value)}
                onFocus={() => setFocused(true)}
                onBlur={() => setFocused(false)}
                aria-label="Code from the other Mac"
                autoComplete="off"
                autoCapitalize="characters"
                spellCheck={false}
                maxLength={16}
                className="absolute inset-0 cursor-text rounded-[var(--ob-radius)] opacity-0"
            />
        </div>
    );
}

/** The sheet that the other Mac shows now, drawn small, so the owner knows what to look for there. */
export function AllowReplica({ compact = false }: { compact?: boolean }) {
    return (
        <figure className="flex flex-col gap-2.5">
            <figcaption className="flex items-center gap-2 px-1 text-[12.5px]" style={{ color: o.soft }}>
                <StudioGlyph size={15} />
                {copy.waiting.replicaCaption}
            </figcaption>
            <div className="overflow-hidden rounded-[12px]" style={{ background: o.sheet, boxShadow: `0 0 0 1px ${o.line}, 0 24px 48px -24px rgba(0,0,0,0.7), 0 2px 6px -2px rgba(0,0,0,0.4)` }}>
                <div className="relative flex h-[30px] items-center px-3" style={{ boxShadow: `inset 0 -1px 0 ${o.line}` }}>
                    <Lights size={9} />
                    <span className="absolute inset-x-0 text-center text-[12px]" style={{ color: o.mute }}>
                        Add a device
                    </span>
                </div>
                <div className={compact ? "p-4" : "p-5"}>
                    <div className="flex gap-3.5">
                        <Tile size={36}>
                            <Laptop size={19} strokeWidth={stroke} />
                        </Tile>
                        <div className="min-w-0 flex-1">
                            <p className="text-[14px] font-medium leading-[1.45]" style={{ color: o.text }}>
                                {copy.waiting.asks}
                            </p>
                            <p className="mt-1.5 text-[12.5px] leading-[1.5]" style={{ color: o.mute }}>
                                {copy.waiting.only}
                            </p>
                        </div>
                    </div>
                    <div className="mt-4 flex justify-end gap-2">
                        <span className="flex h-[28px] items-center rounded-[7px] px-3 text-[12.5px]" style={{ background: "color-mix(in srgb, var(--theme-text) 9%, transparent)", color: o.text }}>
                            Deny
                        </span>
                        <span className="ob-ring flex h-[28px] items-center rounded-[7px] px-3.5 text-[12.5px] font-medium" style={{ background: o.text, color: o.ink }}>
                            Allow
                        </span>
                    </div>
                </div>
            </div>
        </figure>
    );
}

/** This Mac's side of the wait: what to do, and how long the code still works. */
export function WaitingNote() {
    return (
        <div className="flex items-center gap-3 rounded-[12px] px-4 py-3" style={{ background: o.tint }}>
            <Spinner size={15} />
            <span className="min-w-0 flex-1 text-[13px]" style={{ color: o.soft }}>
                Waiting for {homeMac.name}
            </span>
            <span className="text-[12.5px] tabular-nums" style={{ color: o.mute }}>
                {copy.waiting.left}
            </span>
        </div>
    );
}

export function Switch({ on, label, onChange }: { on: boolean; label: string; onChange: (on: boolean) => void }) {
    return (
        <button type="button" role="switch" aria-checked={on} aria-label={label} onClick={() => onChange(!on)} className="relative h-[20px] w-[34px] shrink-0 rounded-full transition-colors duration-150" style={{ background: on ? o.accent : "color-mix(in srgb, var(--theme-text) 16%, transparent)" }}>
            <span className="absolute left-[2px] top-[2px] size-4 rounded-full shadow-[0_1px_2px_rgba(0,0,0,0.35)] transition-transform duration-150 motion-reduce:transition-none" style={{ background: on ? o.ink : "#fff", transform: on ? "translateX(14px)" : "none" }} />
        </button>
    );
}

export function PairedCard() {
    const [awake, setAwake] = useState(true);
    return (
        <Group>
            <div className="flex items-center gap-4 px-4 py-4">
                <span className="relative">
                    <Tile size={46} tone="accent">
                        <StudioGlyph size={25} />
                    </Tile>
                    <span className="absolute -bottom-0.5 -right-0.5 flex size-[17px] items-center justify-center rounded-full" style={{ background: o.green, boxShadow: `0 0 0 2.5px ${o.group}`, color: "#0f1a12" }}>
                        <Check size={11} strokeWidth={2.8} />
                    </span>
                </span>
                <span className="min-w-0 flex-1">
                    <span className="block text-[15px] font-medium leading-5" style={{ color: o.text }}>
                        {homeMac.name}
                    </span>
                    <span className="mt-0.5 block text-[12.5px] leading-[18px]" style={{ color: o.mute }}>
                        {homeMac.model}, {homeMac.system}
                    </span>
                </span>
                <span className="flex items-center gap-2 text-[12.5px] tabular-nums" style={{ color: o.soft }}>
                    <span className="size-[7px] rounded-full" style={{ background: o.green }} />
                    {copy.paired.status}
                </span>
            </div>
            <div className="flex items-center gap-4 px-4 py-3.5">
                <span className="min-w-0 flex-1">
                    <span className="block text-[13.5px] leading-5" style={{ color: o.text }}>
                        Keep {homeMac.name} awake while agents work
                    </span>
                    <span className="block text-[12.5px] leading-[18px]" style={{ color: o.mute }}>
                        It may still sleep when nothing runs.
                    </span>
                </span>
                <Switch on={awake} label={`Keep ${homeMac.name} awake while agents work`} onChange={setAwake} />
            </div>
        </Group>
    );
}

// Step 3: the tools --------------------------------------------------------------------------------------

function ToolFace({ tool }: { tool: Tool }) {
    if (tool.agent) return <AgentMark seed={tool.id === "claude" ? "claude-code" : "codex"} size={34} />;
    return (
        <Tile size={34}>
            <GitPullRequest size={17} strokeWidth={stroke} />
        </Tile>
    );
}

export function CopyCommand({ command }: { command: string }) {
    const [copied, setCopied] = useState(false);
    useEffect(() => {
        if (!copied) return;
        const timer = window.setTimeout(() => setCopied(false), 1400);
        return () => window.clearTimeout(timer);
    }, [copied]);
    return (
        <div className="flex h-[34px] items-center gap-2 rounded-[9px] pl-3 pr-1" style={{ background: o.field, boxShadow: `inset 0 0 0 1px ${o.line}` }}>
            <span className={`select-none text-[12.5px] ${mono}`} style={{ color: o.faint }} aria-hidden>
                $
            </span>
            <code className={`min-w-0 flex-1 truncate text-[12.5px] ${mono}`} style={{ color: o.text }}>
                {command}
            </code>
            <button
                type="button"
                aria-label={copied ? "Copied" : `Copy ${command}`}
                title={copied ? "Copied" : "Copy"}
                onClick={() => {
                    navigator.clipboard.writeText(command).then(
                        () => setCopied(true),
                        (error: unknown) => console.warn("The command could not be copied.", error),
                    );
                }}
                className="flex size-[26px] items-center justify-center rounded-[7px] transition-colors duration-150 hover:bg-[var(--theme-tint)] hover:text-[var(--theme-text)]"
                style={{ color: copied ? o.green : o.mute }}
            >
                {copied ? <Check size={14} strokeWidth={2} /> : <Copy size={14} strokeWidth={stroke} />}
            </button>
        </div>
    );
}

export function ToolList({ flow, act }: { flow: Flow; act: Actions }) {
    const mac = macName(flow);
    return (
        <Group>
            {tools.map((tool) => {
                const state = flow.tools[tool.id];
                const line = toolLine(tool, state, mac);
                const found = state !== "missing";
                return (
                    <div key={tool.id} className="flex gap-3.5 px-4 py-3.5" data-tool={tool.id} data-state={state}>
                        <ToolFace tool={tool} />
                        <div className="min-w-0 flex-1">
                            <div className="flex min-h-[34px] items-center gap-4">
                                <div className="min-w-0 flex-1">
                                    <p className="flex items-baseline gap-2 text-[14px] leading-5" style={{ color: o.text }}>
                                        {tool.name}
                                        <span className={`text-[12px] ${mono}`} style={{ color: o.mute }}>
                                            {found ? `${tool.command} ${tool.version}` : tool.command}
                                        </span>
                                    </p>
                                    <p className="mt-0.5 truncate text-[12.5px] leading-[18px]" style={{ color: state === "signed-out" ? "#E9C29C" : state === "missing" ? o.mute : o.soft }}>
                                        {line.status}
                                    </p>
                                </div>
                                {state === "ready" ? (
                                    <Done />
                                ) : state === "working" ? (
                                    <span className="flex items-center gap-2 text-[12.5px]" style={{ color: o.mute }}>
                                        <Spinner size={12} />
                                        Waiting
                                    </span>
                                ) : (
                                    <Button size="sm" onClick={() => act.tool(tool.id)}>
                                        {line.action}
                                    </Button>
                                )}
                            </div>
                            {line.detail && state !== "ready" ? (
                                <p className="mt-2 text-[12.5px] leading-[1.5]" style={{ color: o.mute }}>
                                    {line.detail}
                                </p>
                            ) : null}
                            {state === "missing" ? (
                                <div className="mt-2.5">
                                    <CopyCommand command={tool.install} />
                                </div>
                            ) : null}
                        </div>
                    </div>
                );
            })}
        </Group>
    );
}

export function NeverCopied({ flow }: { flow: Flow }) {
    return (
        <p className="flex items-start gap-2 px-1 text-[12.5px] leading-[1.5]" style={{ color: o.mute }}>
            <Lock size={13} strokeWidth={stroke} className="mt-[3px] shrink-0" />
            {copy.tools.never(macName(flow))}
        </p>
    );
}

// Step 4: the first project ------------------------------------------------------------------------------

export function ProjectPicker({ flow, act }: { flow: Flow; act: Actions }) {
    const mac = macName(flow);
    return (
        <div className="flex flex-col gap-5">
            <div>
                <GroupLabel aside="Git repositories in ~/Code">{copy.project.found(mac)}</GroupLabel>
                <Group>
                    {repos.map((repo) => (
                        <button key={repo.id} type="button" onClick={() => act.repo(repo.id)} className="group flex w-full items-center gap-3.5 px-4 py-3 text-left transition-colors duration-150 hover:bg-[var(--theme-tint)]">
                            <Tile size={32}>
                                <FolderGit2 size={17} strokeWidth={stroke} />
                            </Tile>
                            <span className="min-w-0 flex-1">
                                <span className="block text-[14px] leading-5" style={{ color: o.text }}>
                                    {repo.name}
                                </span>
                                <span className="block truncate text-[12.5px] leading-[18px]" style={{ color: o.mute }}>
                                    {repo.path}, on {repo.branch}
                                </span>
                            </span>
                            <span className="text-[12.5px] opacity-0 transition-opacity duration-150 group-hover:opacity-100" style={{ color: o.soft }}>
                                Open
                            </span>
                        </button>
                    ))}
                    <button type="button" onClick={() => act.repo(repos[0].id)} className="flex w-full items-center gap-3.5 px-4 py-3 text-left transition-colors duration-150 hover:bg-[var(--theme-tint)]">
                        <span className="flex size-8 shrink-0 items-center justify-center" style={{ color: o.soft }}>
                            <FolderOpen size={17} strokeWidth={stroke} />
                        </span>
                        <span className="text-[14px]" style={{ color: o.soft }}>
                            {copy.project.other}
                        </span>
                    </button>
                </Group>
            </div>
            <div>
                <GroupLabel>{copy.project.clone}</GroupLabel>
                <div className="flex items-center gap-2 rounded-[var(--ob-radius)] p-1.5 pl-4" style={{ background: o.group, boxShadow: o.card }}>
                    <GitBranch size={16} strokeWidth={stroke} className="shrink-0" style={{ color: o.mute }} />
                    <input
                        value={flow.clone}
                        onChange={(event) => act.typeClone(event.target.value)}
                        onKeyDown={(event) => {
                            if (event.key === "Enter" && flow.clone.trim()) act.cloneRepo();
                        }}
                        placeholder={copy.project.clonePlaceholder}
                        aria-label={copy.project.clone}
                        spellCheck={false}
                        className={`h-9 min-w-0 flex-1 bg-transparent text-[13.5px] outline-none placeholder:text-[var(--theme-faint)] ${mono}`}
                        style={{ color: o.text }}
                    />
                    <Button size="sm" onClick={act.cloneRepo} disabled={!flow.clone.trim()}>
                        {copy.project.cloneButton}
                    </Button>
                </div>
            </div>
        </div>
    );
}

export function ChosenProject({ flow, act }: { flow: Flow; act: Actions }) {
    const repo = repos.find((item) => item.id === flow.repo) ?? repos[0];
    const mac = macName(flow);
    return (
        <Group>
            <div className="flex items-center gap-4 px-4 py-4">
                <Tile size={46} tone="accent">
                    <FolderGit2 size={23} strokeWidth={stroke} />
                </Tile>
                <span className="min-w-0 flex-1">
                    <span className="block text-[16px] font-medium leading-6" style={{ color: o.text }}>
                        {repo.name}
                    </span>
                    <span className="block text-[12.5px] leading-[18px]" style={{ color: o.mute }}>
                        {repo.path} on {mac}
                    </span>
                </span>
                <Button kind="quiet" size="sm" onClick={() => act.repo(null)}>
                    {copy.project.change}
                </Button>
            </div>
            <dl className="grid grid-cols-3 px-4 py-3.5">
                {[
                    ["Branch", repo.branch],
                    ["Changes", repo.changed],
                    ["Last commit", repo.last],
                ].map(([term, value]) => (
                    <div key={term}>
                        <dt className="text-[12px] leading-[18px]" style={{ color: o.mute }}>
                            {term}
                        </dt>
                        <dd className="text-[13.5px] leading-5" style={{ color: o.text }}>
                            {value}
                        </dd>
                    </div>
                ))}
            </dl>
        </Group>
    );
}

/** The one line that hands over to the tour (part 2 of the onboarding, not drawn here). */
export function TourLine({ framed = true }: { framed?: boolean }) {
    return (
        <div className={`flex items-center gap-3.5 ${framed ? "rounded-[var(--ob-radius)] px-4 py-3.5" : ""}`} style={framed ? { background: o.tint } : undefined}>
            <span className="flex size-[34px] shrink-0 items-center justify-center rounded-full" style={{ background: "color-mix(in srgb, var(--theme-accent) 16%, transparent)", color: o.accent }}>
                <svg width="13" height="13" viewBox="0 0 12 12" aria-hidden>
                    <path d="M3 1.8v8.4c0 .5.5.8.9.5l6.4-4.2c.4-.2.4-.8 0-1L3.9 1.3c-.4-.3-.9 0-.9.5Z" fill="currentColor" />
                </svg>
            </span>
            <span className="min-w-0 flex-1">
                <span className="block text-[14px] font-medium leading-5" style={{ color: o.text }}>
                    {copy.tour.next}
                </span>
                <span className="block text-[12.5px] leading-[18px]" style={{ color: o.mute }}>
                    {copy.tour.detail}
                </span>
            </span>
        </div>
    );
}

// The window to come, drawn small, with no words: what the tour builds. -----------------------------------

function Bar({ w, tone = "soft", h = 4 }: { w: string; tone?: "soft" | "text" | "faint"; h?: number }) {
    const color = tone === "text" ? "color-mix(in srgb, var(--theme-text) 55%, transparent)" : tone === "soft" ? "color-mix(in srgb, var(--theme-text) 22%, transparent)" : "color-mix(in srgb, var(--theme-text) 11%, transparent)";
    return <span className="block rounded-full" style={{ width: w, height: h, background: color }} />;
}

function MiniPanel({ children, tabs, work = false, className = "" }: { children: ReactNode; tabs: number; work?: boolean; className?: string }) {
    return (
        <div className={`flex min-h-0 flex-col overflow-hidden rounded-[7px] ${className}`} style={{ background: work ? o.work : o.frame, boxShadow: `inset 0 0 0 1px ${o.line}` }}>
            <div className="flex h-[17px] shrink-0 items-center gap-1 px-1.5" style={{ boxShadow: `inset 0 -1px 0 ${o.line}` }}>
                {Array.from({ length: tabs }, (_, index) => (
                    <span key={index} className="h-[9px] rounded-[3px]" style={{ width: index === 0 ? 26 : 20, background: index === 0 ? "color-mix(in srgb, var(--theme-text) 13%, transparent)" : "transparent", boxShadow: index === 0 ? "none" : `inset 0 0 0 1px color-mix(in srgb, var(--theme-text) 8%, transparent)` }} />
                ))}
            </div>
            <div className="flex min-h-0 flex-1 flex-col gap-[5px] p-2">{children}</div>
        </div>
    );
}

export function MiniWindow() {
    return (
        <div className="flex aspect-[16/10] w-full flex-col overflow-hidden rounded-[12px]" style={{ background: o.window, boxShadow: `0 0 0 1px ${o.line}, 0 30px 60px -30px rgba(0,0,0,0.8)` }} aria-hidden>
            <div className="flex h-[22px] shrink-0 items-center gap-2 px-2.5">
                <Lights size={6} />
                <span className="ml-2">
                    <Bar w="54px" tone="text" h={4} />
                </span>
                <span className="mx-auto h-[10px] w-[120px] rounded-[4px]" style={{ background: o.tint }} />
            </div>
            <div className="grid min-h-0 flex-1 grid-cols-[26%_1fr_30%] gap-[5px] px-[5px] pb-[5px]">
                <MiniPanel tabs={1}>
                    {[70, 55, 80, 48, 66, 58, 72].map((width, index) => (
                        <span key={index} className="flex items-center gap-1.5 py-[2px]">
                            <span className="size-[4px] shrink-0 rounded-full" style={{ background: index === 0 ? o.apricot : "color-mix(in srgb, var(--theme-text) 18%, transparent)" }} />
                            <Bar w={`${width}%`} tone={index === 0 ? "text" : "soft"} />
                        </span>
                    ))}
                </MiniPanel>
                <MiniPanel tabs={3} work>
                    <span className="ml-auto flex w-[58%] flex-col gap-[4px] rounded-[5px] p-1.5" style={{ background: "color-mix(in srgb, var(--theme-raised) 70%, transparent)" }}>
                        <Bar w="100%" tone="text" />
                        <Bar w="60%" tone="text" />
                    </span>
                    <span className="mt-1 flex flex-col gap-[4px]">
                        <Bar w="92%" />
                        <Bar w="86%" />
                        <Bar w="64%" />
                    </span>
                    <span className="mt-1 flex flex-col gap-[4px] rounded-[5px] p-1.5" style={{ background: "rgba(242,166,90,0.09)", boxShadow: "inset 0 0 0 1px rgba(242,166,90,0.22)" }}>
                        <Bar w="40%" tone="text" />
                        <span className="h-[9px] rounded-[3px]" style={{ background: "rgba(0,0,0,0.25)" }} />
                        <span className="flex gap-1">
                            <span className="h-[7px] w-[18px] rounded-[2px]" style={{ background: o.text }} />
                            <span className="h-[7px] w-[24px] rounded-[2px]" style={{ background: "color-mix(in srgb, var(--theme-text) 14%, transparent)" }} />
                        </span>
                    </span>
                    <span className="mt-auto h-[18px] rounded-[5px]" style={{ background: "color-mix(in srgb, var(--theme-raised) 55%, transparent)", boxShadow: `inset 0 0 0 1px ${o.line}` }} />
                </MiniPanel>
                <div className="grid min-h-0 grid-rows-[1.35fr_1fr] gap-[5px]">
                    <MiniPanel tabs={3}>
                        {[0, 1, 2, 3, 4, 5].map((index) => (
                            <span key={index} className="flex items-center gap-1.5 rounded-[2px] px-1 py-[2px]" style={{ background: index === 2 || index === 3 ? "rgba(123,197,143,0.12)" : index === 4 ? "rgba(229,133,123,0.12)" : undefined }}>
                                <Bar w={`${[60, 74, 82, 56, 70, 40][index]}%`} tone="faint" />
                            </span>
                        ))}
                    </MiniPanel>
                    <MiniPanel tabs={2}>
                        {[52, 68, 44, 60].map((width, index) => (
                            <Bar key={index} w={`${width}%`} tone="faint" />
                        ))}
                    </MiniPanel>
                </div>
            </div>
        </div>
    );
}

