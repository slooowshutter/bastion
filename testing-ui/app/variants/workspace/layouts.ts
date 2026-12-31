import type { ReactNode } from "react";
import { Studio } from "./studio";
import { Focus } from "./focus";
import { Ink } from "./ink";
import { Split } from "./split";
import { Paper } from "./paper";

export type Slots = Record<"machine" | "nav" | "projects" | "profile" | "header" | "thread" | "composer" | "review", ReactNode>;

export const designs = [
    { id: "studio", name: "Studio", note: "Warm, three panes", layout: Studio, review: true },
    { id: "focus", name: "Focus", note: "Wide reading room", layout: Focus, review: false },
    { id: "ink", name: "Ink", note: "Quiet, text first", layout: Ink, review: false },
    { id: "split", name: "Split", note: "Code and conversation", layout: Split, review: true },
    { id: "paper", name: "Paper", note: "Light, inset panes", layout: Paper, review: true },
] as const;
