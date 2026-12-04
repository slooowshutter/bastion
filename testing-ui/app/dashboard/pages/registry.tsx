"use client";

// The page behind each entry of the page list: one file per page in this folder, each with `export function Page()`.

import type { ReactNode } from "react";
import type { DashboardPageId } from "../index";
import { Page as Agents } from "./agents";
import { Page as Artifacts } from "./artifacts";
import { Page as Habits } from "./habits";
import { Page as Bookmarks } from "./bookmarks";
import { Page as Machines } from "./machines";
import { Page as Memory } from "./memory";
import { Page as NeedsYou } from "./needs-you";
import { Page as Overview } from "./overview";
import { Page as Projects } from "./projects";
import { Page as Security } from "./security";
import { Page as Tools } from "./tools";
import { Page as Usage } from "./usage";

export const pages: Record<DashboardPageId, () => ReactNode> = {
    overview: Overview,
    "needs-you": NeedsYou,
    agents: Agents,
    projects: Projects,
    machines: Machines,
    security: Security,
    tools: Tools,
    habits: Habits,
    usage: Usage,
    memory: Memory,
    bookmarks: Bookmarks,
    artifacts: Artifacts,
};
