"use client";

// Pulse: a calm bar with one live thing, a line along its top that runs in the accent color while any agent works,
// and rests as a hairline when all are quiet. Reduced motion keeps it lit and still.

import { Hit, Spread, toneColor, Value, type BarProps, type StatusItem } from "./items";

const css = `
@keyframes sb-pulse-run { from { transform: translateX(-100%); } to { transform: translateX(250%); } }
.sb-pulse-run { animation: sb-pulse-run 2.4s cubic-bezier(0.45, 0, 0.25, 1) infinite; }
@media (prefers-reduced-motion: reduce) { .sb-pulse-run { animation: none; transform: none; width: 100% !important; opacity: 0.5; } }
`;

function Item({ item, open, openId }: { item: StatusItem; open: BarProps["open"]; openId: string | null }) {
    const Icon = item.icon;
    return (
        <Hit
            item={item}
            open={open}
            active={openId === item.id}
            className="h-[22px] gap-1.5 rounded-[6px] px-2 text-[12px] transition-colors duration-100 hover:bg-[var(--theme-tint)] data-[active]:bg-[var(--theme-press)]"
            style={{ color: "var(--theme-soft)" }}
        >
            <Icon size={13} strokeWidth={1.7} className="shrink-0" style={{ color: item.tone === "plain" ? "var(--theme-faint)" : toneColor[item.tone] }} />
            <span style={{ color: item.tone === "plain" ? undefined : "var(--theme-text)" }}>
                <Value item={item} />
            </span>
        </Hit>
    );
}

export default function Pulse({ left, right, open, openId, busy }: BarProps) {
    return (
        <div className="relative flex h-[28px] items-center gap-0.5 overflow-hidden px-2" style={{ background: "var(--theme-window)" }}>
            <style>{css}</style>
            <span className="absolute inset-x-0 top-0 h-px" style={{ background: "var(--theme-line)" }} />
            {busy ? (
                <span className="sb-pulse-run absolute left-0 top-0 h-[2px] w-[40%]" style={{ background: "linear-gradient(to right, transparent, var(--theme-accent) 45%, color-mix(in srgb, var(--theme-accent) 60%, white) 55%, transparent)" }} />
            ) : null}
            <Spread
                className="items-center gap-0.5"
                left={left.map((item) => (
                    <Item key={item.id} item={item} open={open} openId={openId} />
                ))}
                right={right.map((item) => (
                    <Item key={item.id} item={item} open={open} openId={openId} />
                ))}
            />
        </div>
    );
}
