"use client";

// What a page shows until it is built: one calm line on what it will hold, and the way back.

import { Analytics01Icon, Brain02Icon, ComputerIcon, InboxIcon, RepeatIcon, Wrench01Icon } from "@hugeicons/core-free-icons";
import { Button } from "@/components/ui/button-clean";
import { EmptyState, type HugeIcon } from "@/components/ui/empty-state-clean";
import { dashboardPages, setDashboardPage, type DashboardPageId } from "../index";
import { PageFrame } from "../kit";

const coming: Partial<Record<DashboardPageId, { icon: HugeIcon; text: string }>> = {
    "needs-you": { icon: InboxIcon, text: "Every question, approval and failure that waits for you, in one list you can answer from." },
    machines: { icon: ComputerIcon, text: "Your Macs: what runs on each one, how fast it answers and how much room it has left." },
    tools: { icon: Wrench01Icon, text: "The tools your agents may use, the commands you always allow, and what each tool was used for." },
    habits: { icon: RepeatIcon, text: "What your agents learned about the way you work, and the rules you gave them." },
    usage: { icon: Analytics01Icon, text: "What each Claude account has left in its windows, and where the tokens of the day went." },
    memory: { icon: Brain02Icon, text: "What your agents remember about you and your projects, and where each memory came from." },
};

export function Building({ id }: { id: DashboardPageId }) {
    const title = dashboardPages.find((item) => item.id === id)?.title ?? "This page";
    const note = coming[id];
    return (
        <PageFrame id={id} className="flex min-h-full items-center justify-center">
            <EmptyState
                bare
                data-demo="page-building"
                icon={note?.icon}
                title="This page is being built"
                text={note ? `${title}. ${note.text}` : undefined}
                action={
                    <Button variant="secondary" size="sm" onClick={() => setDashboardPage("overview")}>
                        Back to Overview
                    </Button>
                }
            />
        </PageFrame>
    );
}
