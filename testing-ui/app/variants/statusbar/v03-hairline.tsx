"use client";

// Hairline: as in Zed. The color of the window, one line above, and a thin line between items.
// Icons in the quiet color, values in the text color, the detail after them in the faint one.

import { Hit, Spread, Value, toneColor, type BarProps, type StatusItem } from "./items";

function Item({ item, open, openId, detail }: { item: StatusItem; open: BarProps["open"]; openId: string | null; detail: boolean }) {
    const Icon = item.icon;
    return (
        <Hit
            item={item}
            open={open}
            active={openId === item.id}
            className="h-full gap-2 px-3 text-[12px] transition-colors duration-100 hover:bg-[var(--theme-tint)] data-[active]:bg-[var(--theme-press)]"
            style={{ color: "var(--theme-text)" }}
        >
            <Icon size={13} strokeWidth={1.7} className="shrink-0" style={{ color: item.tone === "plain" ? "var(--theme-mute)" : toneColor[item.tone] }} />
            <Value item={item} />
            {detail && item.detail ? <span style={{ color: "var(--theme-faint)" }}>{item.detail}</span> : null}
        </Hit>
    );
}

/** The items of one side, with a thin line between two of them. */
function Side({ items, open, openId, left = false }: { items: StatusItem[]; open: BarProps["open"]; openId: string | null; left?: boolean }) {
    return items.map((item, index) => (
        <div key={item.id} className="flex shrink-0 items-stretch">
            {index > 0 ? <span className="my-[7px] w-px" style={{ background: "var(--theme-line)" }} /> : null}
            <Item item={item} open={open} openId={openId} detail={left} />
        </div>
    ));
}

export default function Hairline({ left, right, open, openId }: BarProps) {
    return (
        <div className="flex h-[28px] items-stretch overflow-hidden" style={{ background: "var(--theme-window)", boxShadow: "inset 0 1px 0 var(--theme-line)" }}>
            <Spread className="items-stretch" left={<Side items={left} open={open} openId={openId} left />} right={<Side items={right} open={open} openId={openId} />} />
        </div>
    );
}
