"use client";

// Breadcrumb: the left side reads as one path, from the Mac down to what runs in the workspace: Home Mac › branch › checks › servers.
// The right side is a quiet row of facts. Each step of the path is its own click.

import { ChevronRight } from "lucide-react";
import { Dot, Hit, Spread, Value, toneColor, type BarProps, type StatusItem } from "./items";

function Crumb({ item, open, openId, first }: { item: StatusItem; open: BarProps["open"]; openId: string | null; first: boolean }) {
    const Icon = item.icon;
    return (
        <Hit
            item={item}
            open={open}
            active={openId === item.id}
            className="h-[22px] gap-1.5 rounded-[6px] px-1.5 text-[12px] transition-colors duration-100 hover:bg-[var(--theme-tint)] hover:text-[var(--theme-text)] data-[active]:bg-[var(--theme-press)]"
            style={{ color: first ? "var(--theme-text)" : "var(--theme-soft)", fontWeight: first ? 500 : 400 }}
        >
            {first ? <Icon size={13} strokeWidth={1.7} className="shrink-0" style={{ color: toneColor[item.tone] }} /> : item.tone !== "plain" ? <Dot tone={item.tone} size={5} /> : null}
            <Value item={item} />
            {item.detail && !first ? <span style={{ color: "var(--theme-faint)" }}>{item.detail}</span> : null}
        </Hit>
    );
}

function Fact({ item, open, openId }: { item: StatusItem; open: BarProps["open"]; openId: string | null }) {
    const Icon = item.icon;
    return (
        <Hit
            item={item}
            open={open}
            active={openId === item.id}
            className="h-[22px] gap-1.5 rounded-[6px] px-2 text-[12px] transition-colors duration-100 hover:bg-[var(--theme-tint)] data-[active]:bg-[var(--theme-press)]"
            style={{ color: "var(--theme-soft)" }}
        >
            <Icon size={12.5} strokeWidth={1.7} className="shrink-0" style={{ color: item.tone === "plain" ? "var(--theme-faint)" : toneColor[item.tone] }} />
            <Value item={item} />
        </Hit>
    );
}

export default function Breadcrumb({ left, right, open, openId }: BarProps) {
    return (
        <div className="flex h-[28px] items-center overflow-hidden px-2" style={{ background: "var(--theme-window)", boxShadow: "inset 0 1px 0 var(--theme-line)" }}>
            <Spread
                left={left.map((item, index) => (
                    <span key={item.id} className="flex shrink-0 items-center">
                        {index > 0 ? <ChevronRight size={12} strokeWidth={1.8} className="mx-px shrink-0" style={{ color: "var(--theme-faint)" }} aria-hidden /> : null}
                        <Crumb item={item} open={open} openId={openId} first={index === 0} />
                    </span>
                ))}
                right={right.map((item) => (
                    <Fact key={item.id} item={item} open={open} openId={openId} />
                ))}
            />
        </div>
    );
}
