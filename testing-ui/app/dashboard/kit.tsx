"use client";

// What every Dashboard page shares: the frame of a page, the mark of an agent, the mark of a tool.
// The Data area's kit (app/data-area/kit.tsx) has the rest: `say` for a toast, menus, sheets, small charts.

import { GithubIcon } from "@hugeicons/core-free-icons";
import { HugeiconsIcon } from "@hugeicons/react";
import { Database, FileText, Globe, PencilLine, Search, SquareTerminal, Workflow, type LucideIcon } from "lucide-react";
import type { ReactNode } from "react";
import { Avatar } from "@/components/ui/avatar";
import type { DashAgent, ToolId } from "./data";
import type { DashboardPageId } from "./index";

/** The column the page list and every page share: centered, 1,180 px at most, so text and blocks keep one left edge. */
export const column = "mx-auto w-full max-w-[1180px] px-5";

/**
 * The frame of a page: it fills the tab, scrolls inside it, and names itself for the landing page's tour.
 * It is a container, so a page lays itself out from the width of its tab: `@[1040px]:grid-cols-2`.
 */
export function PageFrame({ id, children, className = "" }: { id: DashboardPageId; children: ReactNode; className?: string }) {
    return (
        <div data-dashboard-page={id} className="@container h-full overflow-y-auto">
            <div className={`${column} pb-12 pt-2 ${className}`}>{children}</div>
        </div>
    );
}

/** An agent's face: affectUI's pixel mark, made from the agent's id. It twinkles while the agent works. */
export function AgentMark({ agent, size = 20 }: { agent: Pick<DashAgent, "id" | "name" | "status">; size?: 20 | 24 | 32 | 40 }) {
    return <Avatar kind="agent" seed={agent.id} name={agent.name} size={size} working={agent.status === "running"} />;
}

const toolIcons: Record<Exclude<ToolId, "github">, LucideIcon> = { read: FileText, search: Search, edit: PencilLine, bash: SquareTerminal, web: Globe, "sub-agent": Workflow, supabase: Database };

/** A tool's mark, in the color of the text around it. */
export function ToolMark({ tool, size = 14 }: { tool: ToolId; size?: number }) {
    if (tool === "github") return <HugeiconsIcon icon={GithubIcon} size={size} strokeWidth={1.6} aria-hidden />;
    const Icon = toolIcons[tool];
    return <Icon size={size} strokeWidth={1.6} aria-hidden />;
}
