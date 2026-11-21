"use client";

// Mood: the bar takes the color of what matters most right now, as VS Code turns orange while it debugs.
// Something failed: a red wash. An agent waits: apricot. Agents work: blue. Nothing to say: the window's own grey.
// The loudest item leads at the left edge, in a solid block of that color.

import { Hit, Spread, Value, toneColor, type BarProps, type StatusItem, type Tone } from "./items";

const order: Tone[] = ["error", "warn", "busy"];

function Item({ item, open, openId }: { item: StatusItem; open: BarProps["open"]; openId: string | null }) {
    const Icon = item.icon;
    return (
        <Hit item={item} open={open} active={openId === item.id} className="h-full gap-1.5 px-2 text-[12px] transition-colors duration-100 hover:bg-black/[0.14] data-[active]:bg-black/[0.18]" style={{ color: "var(--theme-text)" }}>
            <Icon size={13} strokeWidth={1.7} className="shrink-0 opacity-70" />
            <Value item={item} />
        </Hit>
    );
}

export default function Mood({ left, right, open, openId }: BarProps) {
    const items = [...left, ...right];
    const lead = order.map((tone) => items.find((item) => item.tone === tone)).find(Boolean);
    const color = lead ? toneColor[lead.tone] : "var(--theme-raised)";
    const LeadIcon = lead?.icon;
    return (
        <div
            className="flex h-[26px] items-stretch overflow-hidden transition-[background-color] duration-300"
            style={{ background: lead ? `color-mix(in srgb, ${color} 20%, var(--theme-window))` : "var(--theme-window)", boxShadow: `inset 0 1px 0 ${lead ? `color-mix(in srgb, ${color} 45%, transparent)` : "var(--theme-line)"}` }}
        >
            {lead && LeadIcon ? (
                <Hit item={lead} open={open} active={openId === lead.id} className="h-full shrink-0 gap-1.5 px-3 text-[12px] font-semibold transition-[filter] duration-100 hover:brightness-110 data-[active]:brightness-110" style={{ background: color, color: "#141413" }}>
                    <LeadIcon size={13} strokeWidth={2} className="shrink-0" />
                    {lead.text}
                </Hit>
            ) : null}
            <Spread
                className="items-stretch"
                left={left
                    .filter((item) => item !== lead)
                    .map((item) => (
                        <Item key={item.id} item={item} open={open} openId={openId} />
                    ))}
                right={right
                    .filter((item) => item !== lead)
                    .map((item) => (
                        <Item key={item.id} item={item} open={open} openId={openId} />
                    ))}
            />
        </div>
    );
}
