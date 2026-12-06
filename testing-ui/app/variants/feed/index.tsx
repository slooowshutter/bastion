"use client";

// The Feed tab of a workspace: what happened in it, in order (notes/2026-12-05-owner-notes-workspace-feed.md).
// Six designs of the same feed, picked with the Designs tray as "Feed". Each design gets the same feed, the same
// words and the same filter; only how it is drawn differs.

import { useMemo, useState } from "react";
import { useIde } from "../../shared/ide-state";
import { VariantSwitcher } from "../../shared/variant-switcher";
import { buildFeed, type FilterId } from "./data";
import type { FeedProps, OpenTarget } from "./parts";
import Timeline from "./v1-timeline";
import Log from "./v2-log";
import Cards from "./v3-cards";
import ByChat from "./v4-by-chat";
import Report from "./v5-report";
import Lanes from "./v6-lanes";

const VARIANTS = [
    { id: "timeline", name: "Timeline", note: "One line down the side, a mark for each event, as a GitHub pull request reads", View: Timeline },
    { id: "log", name: "Log", note: "One dense row for each event, time first, like a CI log. A turn opens in place", View: Log },
    { id: "cards", name: "Cards", note: "Each turn of an agent is a card with its prompt, its result and its cost; the rest sits between them", View: Cards },
    { id: "by-chat", name: "By chat", note: "The workspace's own events on top, then each chat with its turns, commits and cost under it", View: ByChat },
    { id: "report", name: "Report", note: "Each day as a short report: what happened in a few sentences, the figures, then the list", View: Report },
    { id: "lanes", name: "Lanes", note: "A strip of time with a lane for each chat, then the list. Shows when each agent worked and waited", View: Lanes },
] as const;
type VariantId = (typeof VARIANTS)[number]["id"];
const VARIANT_KEY = "workspace-feed.variant";

const repoNames: Record<string, string> = { fitfight: "FitFight", bastion: "Bastion", "voice-agent": "Voice agent", pitlane: "Pitlane", blend: "Blend" };

/** The feed of the workspace in front, in the design picked in the Designs tray. */
export function WorkspaceFeed({ open }: { open: (target: OpenTarget) => void }) {
    const { workspace, chats, checks } = useIde();
    const feed = useMemo(() => buildFeed(workspace, chats, checks, repoNames[workspace.repo] ?? workspace.repo), [workspace, chats, checks]);
    const [filter, setFilter] = useState<FilterId>("all");
    const [variant, setVariant] = useState<VariantId>(() => {
        const saved = typeof window === "undefined" ? null : localStorage.getItem(VARIANT_KEY);
        return VARIANTS.find((item) => item.id === saved)?.id ?? "timeline";
    });
    const pick = (id: string) => {
        const next = VARIANTS.find((item) => item.id === id)?.id ?? "timeline";
        setVariant(next);
        try {
            localStorage.setItem(VARIANT_KEY, next);
        } catch (error) {
            console.warn("The feed design could not be saved:", error);
        }
    };
    const { View } = VARIANTS.find((item) => item.id === variant) ?? VARIANTS[0];
    const props: FeedProps = { feed, title: workspace.title, open, filter, setFilter };
    return (
        <>
            <div className="h-full" data-demo="feed" data-feed-variant={variant}>
                <View {...props} />
            </div>
            <VariantSwitcher feature="workspace-feed" label="Feed" items={VARIANTS.map(({ id, name, note }) => ({ id, name, note }))} activeId={variant} onSelect={pick} />
        </>
    );
}
