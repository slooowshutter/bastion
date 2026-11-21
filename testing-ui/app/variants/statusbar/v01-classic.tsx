"use client";

// Classic: the bar of VS Code. The accent color end to end, dark text on it, the Mac in a darker block at the left edge.
// Items are plain words with an icon; a warning gets its own darker plate, as VS Code's warning items do.

import { Hit, Spread, Value, type BarProps, type StatusItem } from "./items";

const ink = "var(--theme-ink, #161615)";
const plate = "rgba(0,0,0,0.16)";

function Item({ item, open, openId, edge = false }: { item: StatusItem; open: BarProps["open"]; openId: string | null; edge?: boolean }) {
    const Icon = item.icon;
    const loud = item.tone === "warn" || item.tone === "error";
    const iconOnly = item.id === "notifications";
    return (
        <Hit
            item={item}
            open={open}
            active={openId === item.id}
            className={`h-full gap-1.5 px-2 text-[12px] transition-colors duration-100 hover:bg-black/[0.12] data-[active]:bg-black/[0.16] ${edge ? "px-3" : ""}`}
            style={{ background: edge ? "rgba(0,0,0,0.2)" : loud ? plate : undefined, color: ink, fontWeight: loud ? 600 : 500 }}
        >
            <Icon size={13} strokeWidth={1.9} className="shrink-0" />
            {iconOnly ? <span className="tabular-nums">{item.text}</span> : <Value item={item} quiet />}
        </Hit>
    );
}

export default function Classic({ left, right, open, openId }: BarProps) {
    const edge = left[0]?.id === "host" ? left[0] : undefined;
    const rest = edge ? left.slice(1) : left;
    return (
        <div className="flex h-[24px] items-stretch" style={{ background: "var(--theme-accent, #3ba3f5)" }}>
            {edge ? <Item item={edge} open={open} openId={openId} edge /> : null}
            <Spread
                className="items-stretch"
                left={rest.map((item) => (
                    <Item key={item.id} item={item} open={open} openId={openId} />
                ))}
                right={right.map((item) => (
                    <Item key={item.id} item={item} open={open} openId={openId} />
                ))}
            />
        </div>
    );
}
