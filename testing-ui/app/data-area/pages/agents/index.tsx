"use client";

// With the agents (12.4): "Send to agent" from each kind of store, the tags it puts in the composer and in a sent
// message, the warning before Production rows go to the model vendor, and the card in the chat when an agent asks to
// run a read-only query (question 4 of 12.11). Five variants of the same eight things and the same chat.

import { g } from "../../kit";
import type { PageMeta, PageProps } from "../../shell";
import { StoreProvider, pageStates } from "./store";
import { VariantA, VariantB, VariantC, VariantD, VariantE } from "./variants";

export const meta: PageMeta = {
    id: "agents",
    title: "With the agents",
    connection: "pg-local",
    variants: [
        { id: "a", name: "Beside the chat", note: "The Data tab and the chat side by side, as in the dock: each thing a calm card with its preview, Send to agent always in view." },
        { id: "b", name: "What the agent gets", note: "A dense list of the eight, and the exact text the agent will receive for the one chosen, read before it goes." },
        { id: "c", name: "Tray over the composer", note: "The chat fills the page; the eight wait in a tray above the message box, and Send to agent shows on hover." },
        { id: "d", name: "Store tree", note: "A tree of stores on the left, each thing in its own full view where its button really lives, the chat docked on the right." },
        { id: "e", name: "Breadcrumb, chat below", note: "One thing at a time behind a breadcrumb, the chat under it, and a floating bar that shows the tag before it goes." },
    ],
    states: pageStates,
};

const variants = { a: VariantA, b: VariantB, c: VariantC, d: VariantD, e: VariantE } as const;

export function Page({ variant, state }: PageProps) {
    const View = variants[variant as keyof typeof variants] ?? VariantA;
    return (
        <StoreProvider key={state ?? "default"} state={state}>
            <div className="@container h-full min-h-0" style={{ background: g.sheet }}>
                <View />
            </div>
        </StoreProvider>
    );
}
