"use client";

// Rings: shares as small rings, as on a watch face. Everything else keeps a monochrome icon, and only states take color.
// The bar sits on the frame tone of the theme, a step back from the panels.

import { Hit, Ring, Spread, toneColor, Value, type BarProps, type StatusItem } from "./items";

function Item({ item, open, openId }: { item: StatusItem; open: BarProps["open"]; openId: string | null }) {
    const Icon = item.icon;
    const color = item.tone === "plain" ? "var(--theme-text)" : toneColor[item.tone];
    return (
        <Hit
            item={item}
            open={open}
            active={openId === item.id}
            className="h-[22px] gap-[7px] rounded-full px-2.5 text-[12px] transition-colors duration-100 hover:bg-[var(--theme-tint)] data-[active]:bg-[var(--theme-press)]"
            style={{ color: "var(--theme-soft)" }}
        >
            {item.meter !== undefined ? <Ring value={item.meter} color={color} size={14} width={2.2} /> : <Icon size={13.5} strokeWidth={1.6} className="shrink-0" style={{ color: item.tone === "plain" ? "var(--theme-mute)" : toneColor[item.tone] }} />}
            <span style={{ color: "var(--theme-text)" }}>
                <Value item={item} />
            </span>
            {item.meter !== undefined && item.detail ? <span style={{ color: "var(--theme-faint)" }}>{item.detail}</span> : null}
        </Hit>
    );
}

export default function Rings({ left, right, open, openId }: BarProps) {
    return (
        <div className="flex h-[30px] items-center gap-0.5 overflow-hidden px-2" style={{ background: "var(--theme-frame, var(--theme-window))", boxShadow: "inset 0 1px 0 var(--theme-line)" }}>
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
