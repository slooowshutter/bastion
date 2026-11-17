"use client";

// Instrument: a cluster of gauges, read in a glance. Two lines: the name small above, the value below.
// A state shows as a short colored bar under the name; shares as a thin bar under the value.

import { Hit, MeterBar, Spread, Value, toneColor, type BarProps, type StatusItem } from "./items";

function Gauge({ item, open, openId }: { item: StatusItem; open: BarProps["open"]; openId: string | null }) {
    const color = item.tone === "plain" ? "var(--theme-text)" : toneColor[item.tone];
    return (
        <Hit item={item} open={open} active={openId === item.id} className="h-full flex-col items-start! justify-center gap-[3px] rounded-[8px] px-3 transition-colors duration-100 hover:bg-[var(--theme-tint)] data-[active]:bg-[var(--theme-press)]">
            <span className="flex items-center gap-1.5 text-[10.5px] leading-none" style={{ color: "var(--theme-mute)" }}>
                {item.tone !== "plain" ? <span className="h-[7px] w-[2px] rounded-full" style={{ background: color }} /> : null}
                {item.short}
            </span>
            <span className="flex items-center gap-2 text-[12.5px] font-medium leading-none" style={{ color: item.tone === "plain" ? "var(--theme-text)" : `color-mix(in srgb, ${color} 70%, var(--theme-text))` }}>
                <Value item={item} />
                {item.meter !== undefined ? <MeterBar value={item.meter} color={color} width={28} height={3} /> : null}
            </span>
        </Hit>
    );
}

export default function Instrument({ left, right, open, openId }: BarProps) {
    return (
        <div className="flex h-[40px] items-stretch overflow-hidden px-1.5 py-[3px]" style={{ background: "var(--theme-window)", boxShadow: "inset 0 1px 0 var(--theme-line)" }}>
            <Spread
                className="items-stretch"
                left={left.map((item) => (
                    <Gauge key={item.id} item={item} open={open} openId={openId} />
                ))}
                right={right.map((item) => (
                    <Gauge key={item.id} item={item} open={open} openId={openId} />
                ))}
            />
        </div>
    );
}
