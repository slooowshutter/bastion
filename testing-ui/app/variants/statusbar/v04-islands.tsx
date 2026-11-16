"use client";

// Islands: each kind of item in its own raised capsule (this workspace, agents, the file, usage, Pitwall),
// floating on the window with the gap of the panels around them. Inside a capsule, items sit close, apart by space only.

import { groups, type GroupId } from "./catalog";
import { Dot, Hit, Spread, Value, speaks, type BarProps, type StatusItem } from "./items";

function Island({ items, open, openId }: { items: StatusItem[]; open: BarProps["open"]; openId: string | null }) {
    return (
        <div className="flex h-[26px] shrink-0 items-center rounded-full px-1" style={{ background: "var(--theme-raised)", boxShadow: "inset 0 1px 0 rgba(255,255,255,0.05), 0 0 0 1px var(--theme-line), 0 4px 10px -6px rgba(0,0,0,0.6)" }}>
            {items.map((item) => {
                const Icon = item.icon;
                return (
                    <Hit
                        key={item.id}
                        item={item}
                        open={open}
                        active={openId === item.id}
                        className="h-5 gap-1.5 rounded-full px-2 text-[12px] transition-colors duration-100 hover:bg-[var(--theme-press)] data-[active]:bg-[var(--theme-press)]"
                        style={{ color: "var(--theme-text)" }}
                    >
                        {speaks(item) ? <Dot tone={item.tone} size={6} /> : <Icon size={12.5} strokeWidth={1.7} className="shrink-0" style={{ color: "var(--theme-mute)" }} />}
                        <Value item={item} />
                    </Hit>
                );
            })}
        </div>
    );
}

const byGroup = (items: StatusItem[]) => groups.map((group) => ({ id: group.id as GroupId, items: items.filter((item) => item.group === group.id) })).filter((group) => group.items.length);

export default function Islands({ left, right, open, openId }: BarProps) {
    return (
        <div className="flex h-[38px] items-center gap-2 px-[var(--theme-gap,8px)] pb-[7px] pt-[5px]" style={{ background: "var(--theme-window)" }}>
            <Spread
                className="items-center gap-2"
                left={byGroup(left).map((group) => (
                    <Island key={group.id} items={group.items} open={open} openId={openId} />
                ))}
                right={byGroup(right).map((group) => (
                    <Island key={group.id} items={group.items} open={open} openId={openId} />
                ))}
            />
        </div>
    );
}
