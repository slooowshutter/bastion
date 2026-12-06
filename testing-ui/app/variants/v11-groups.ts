"use client";

// docs/TODO.md 116: the owner's own groups of workspaces, by theme ("UI", "Voice", "Engine"), across every project.
// A workspace is in one group or in none. In the app the host keeps them, so every Mac and the iPhone show the same
// groups; here they stay in this browser (localStorage), read by every part of the window at once.

import { useSyncExternalStore } from "react";

export type WorkspaceGroup = { id: string; name: string; glyph: string; color: string };
/** How the Sidebar lists the workspaces: by the owner's groups, or by status as before. */
export type GroupBy = "groups" | "status";
type State = { groups: WorkspaceGroup[]; of: Record<string, string>; by: GroupBy };

// Made-up groups over the made-up workspaces, so the first look shows themes that cross projects.
const seed: State = {
    by: "groups",
    groups: [
        { id: "ui", name: "UI", glyph: "Palette", color: "#5E9BDD" },
        { id: "voice", name: "Voice", glyph: "AudioLines", color: "#A57BD9" },
        { id: "engine", name: "Engine", glyph: "Cpu", color: "#64B886" },
        { id: "infra", name: "Infra", glyph: "Cloud", color: "#E99A5C" },
    ],
    of: {
        "admin-charts": "ui",
        "group-image": "ui",
        f1: "ui",
        "voice-agent": "voice",
        police: "voice",
        "ide-rebuild": "engine",
        "part-4-build": "engine",
        "part-5-cards": "engine",
        "proto-compat": "engine",
        scaleway: "infra",
    },
};

const KEY = "testing-ui.workspace-groups";
const listeners = new Set<() => void>();
let state: State | null = null;

function read(): State {
    if (state) return state;
    try {
        const saved = localStorage.getItem(KEY);
        state = saved ? (JSON.parse(saved) as State) : seed;
    } catch (error) {
        console.warn("The workspace groups could not be read, so the made-up ones are used.", error);
        state = seed;
    }
    return state;
}

function write(next: State) {
    state = next;
    try {
        localStorage.setItem(KEY, JSON.stringify(next));
    } catch (error) {
        console.warn("The workspace groups could not be saved; they last until the page reloads.", error);
    }
    listeners.forEach((listener) => listener());
}

const subscribe = (listener: () => void) => {
    listeners.add(listener);
    return () => listeners.delete(listener);
};

export function useGroups(): State {
    return useSyncExternalStore(subscribe, read, () => seed);
}

export function groupOf(workspaceID: string): WorkspaceGroup | undefined {
    const { groups, of } = read();
    return groups.find((group) => group.id === of[workspaceID]);
}

export function setGroupBy(by: GroupBy) {
    write({ ...read(), by });
}

/** A new group at the end of the list, with `workspaceID` in it when given. Its ID, to rename it at once. */
export function createGroup(workspaceID?: string): string {
    const now = read();
    const id = `g-${Date.now().toString(36)}`;
    const color = ["#5E9BDD", "#64B886", "#E99A5C", "#A57BD9", "#D46A9F", "#CA9849", "#E0675F"][now.groups.length % 7];
    const of = workspaceID ? { ...now.of, [workspaceID]: id } : now.of;
    write({ ...now, by: "groups", groups: [...now.groups, { id, name: "", glyph: "Layers", color }], of });
    return id;
}

export function editGroup(id: string, change: Partial<Omit<WorkspaceGroup, "id">>) {
    const now = read();
    write({ ...now, groups: now.groups.map((group) => (group.id === id ? { ...group, ...change } : group)) });
}

/** `null`: out of every group. */
export function moveToGroup(workspaceID: string, groupID: string | null) {
    const now = read();
    const of = { ...now.of };
    if (groupID) of[workspaceID] = groupID;
    else delete of[workspaceID];
    write({ ...now, of });
}

/** Puts the group before `beforeID`, or last for `null`. */
export function reorderGroup(id: string, beforeID: string | null) {
    const now = read();
    const moved = now.groups.find((group) => group.id === id);
    if (!moved || id === beforeID) return;
    const rest = now.groups.filter((group) => group.id !== id);
    const at = beforeID ? rest.findIndex((group) => group.id === beforeID) : -1;
    rest.splice(at < 0 ? rest.length : at, 0, moved);
    write({ ...now, groups: rest });
}

/** Removes the group; its workspaces go to no group. Gives back what `restore` needs to undo it. */
export function deleteGroup(id: string): State {
    const before = read();
    const of = Object.fromEntries(Object.entries(before.of).filter(([, group]) => group !== id));
    write({ ...before, groups: before.groups.filter((group) => group.id !== id), of });
    return before;
}

export function restore(before: State) {
    write({ ...before, by: read().by });
}
