"use client";

// Queues and streams (12.6 job queues, 12.8.5): the BullMQ queue found by itself in Upstash Redis, the SQS dead-letter
// queue of the Strava webhooks, and the Kafka topics of the local Redpanda with the lag of each consumer.
// Five variants of one page: the same queues, jobs and messages, laid out five ways.

import type { PageMeta, PageProps } from "../../shell";
import { pageStates } from "./parts";
import { VariantA } from "./variant-a";
import { VariantB } from "./variant-b";
import { VariantC } from "./variant-c";
import { VariantD } from "./variant-d";
import { VariantE } from "./variant-e";

export const meta: PageMeta = {
    id: "queues",
    title: "Queues",
    connection: "redis-upstash",
    variants: [
        { id: "a", name: "Three panes", note: "Every queue on the left by its connection, the jobs of one state in the middle, the open job docked on the right." },
        { id: "b", name: "Reading", note: "One calm column under a breadcrumb: the queue drawn as the flow of its states, and a job that reads like a page." },
        { id: "c", name: "Working grid", note: "A dense grid of jobs with the states as chips and a filter, and the open job split below in three columns." },
        { id: "d", name: "Board", note: "One column per state, so where a job stands is where it sits; a sheet slides over the board to open it." },
        { id: "e", name: "Triage", note: "What is wrong comes first: failures grouped by cause across every queue and the lag that grows, the rest below." },
    ],
    states: pageStates,
};

export function Page({ variant, state }: PageProps) {
    const View = { a: VariantA, b: VariantB, c: VariantC, d: VariantD, e: VariantE }[variant] ?? VariantA;
    return <View key={variant} state={state} />;
}
