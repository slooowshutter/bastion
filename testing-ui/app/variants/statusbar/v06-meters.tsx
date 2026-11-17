"use client";

// Meters: every share is a bar you read from across the room: the checks that passed, the context, the 5-hour window, Fable.
// The rest stays words. A line above the bar, the window's color under it.

import { Hit, MeterBar, Spread, toneColor, Value, type BarProps, type StatusItem } from "./items";

function Item({ item, open, openId }: { item: StatusItem; open: BarProps["open"]; openId: string | null }) {
    const Icon = item.icon;
    const color = item.tone === "plain" ? "var(--theme-soft)" : toneColor[item.tone];
    return (
        <Hit
            item={item}
            open={open}
            active={openId === item.id}
            className="h-[22px] gap-2 rounded-[6px] px-2 text-[12px] transition-colors duration-100 hover:bg-[var(--theme-tint)] data-[active]:bg-[var(--theme-press)]"
            style={{ color: "var(--theme-text)" }}
        >
            {item.meter !== undefined ? (
                <>
                    <span style={{ color: "var(--theme-mute)" }}>{item.short}</span>
                    <MeterBar value={item.meter} color={item.tone === "plain" ? "var(--theme-text)" : color} width={44} height={5} />
                    <span className="w-[30px] tabular-nums">{item.id === "checks" ? item.text : `${item.meter}%`}</span>
                </>
            ) : (
                <>
                    <Icon size={13} strokeWidth={1.7} className="shrink-0" style={{ color }} />
                    <Value item={item} />
                </>
            )}
        </Hit>
    );
}

export default function Meters({ left, right, open, openId }: BarProps) {
    return (
        <div className="flex h-[30px] items-center gap-1 overflow-hidden px-2" style={{ background: "var(--theme-window)", boxShadow: "inset 0 1px 0 var(--theme-line)" }}>
            <Spread
                className="items-center gap-1"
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
