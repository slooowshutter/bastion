import { changes, chats, checks, fileContents, fitfightFolders, terminalCwd, terminals, workspaces, type Change, type DiffLine, type GitMark, type Project, type TreeNode } from "./data";
import { fitfightProjects } from "./projects-fitfight";
import { historyProjects } from "./projects-history";
import { otherProjects } from "./projects-other";

// Whole diffs ----------------------------------------------------------------------------------------
// The hand-written workspaces list only the lines they change. A reader expects what git shows: a new file whole,
// and three lines around each change. The file before is rebuilt from the changed lines, then diffed again.

/** The file before the branch: the lines it has now, less the added ones, with the removed ones back at their old numbers. */
function fileBefore(change: Change, after: string[]): string[] {
    const added = new Set(change.diff.flatMap((line) => (line.kind === "add" && line.newLine ? [line.newLine] : [])));
    // A hunk with no old lines ("@@ -0,0 +5,18 @@") adds its whole range, even where the hand-written lines stop short.
    for (const line of change.diff) {
        const [, olds, start, news] = line.kind === "hunk" ? (line.text.match(/^@@ -\d+(?:,(\d+))? \+(\d+)(?:,(\d+))? @@/) ?? []) : [];
        if (olds === "0") for (let at = Number(start); at < Number(start) + Number(news ?? 1); at++) added.add(at);
    }
    const removed = new Map(change.diff.flatMap((line) => (line.kind === "del" && line.oldLine ? [[line.oldLine, line.text] as const] : [])));
    const kept = after.filter((_, index) => !added.has(index + 1));
    let next = 0;
    return Array.from({ length: kept.length + removed.size }, (_, index) => removed.get(index + 1) ?? kept[next++] ?? "");
}

/** A unified diff of two short files (longest common subsequence), three lines of context, hunks named as git names them. */
export function unifiedDiff(before: string[], after: string[]): DiffLine[] {
    const common = Array.from({ length: before.length + 1 }, () => new Uint32Array(after.length + 1));
    for (let i = before.length - 1; i >= 0; i--) {
        for (let j = after.length - 1; j >= 0; j--) common[i][j] = before[i] === after[j] ? common[i + 1][j + 1] + 1 : Math.max(common[i + 1][j], common[i][j + 1]);
    }
    const ops: DiffLine[] = [];
    for (let i = 0, j = 0; i < before.length || j < after.length; ) {
        if (i < before.length && j < after.length && before[i] === after[j]) ops.push({ kind: "context", text: after[j], oldLine: ++i, newLine: ++j });
        else if (i < before.length && (j >= after.length || common[i + 1][j] >= common[i][j + 1])) ops.push({ kind: "del", text: before[i], oldLine: ++i });
        else ops.push({ kind: "add", text: after[j], newLine: ++j });
    }
    const near = ops.map((_, index) => ops.slice(Math.max(0, index - 3), index + 4).some((op) => op.kind !== "context"));
    const lines: DiffLine[] = [];
    ops.forEach((op, index) => {
        if (!near[index]) return;
        if (!near[index - 1]) {
            const end = near.indexOf(false, index);
            const body = ops.slice(index, end < 0 ? undefined : end);
            const olds = body.filter((line) => line.kind !== "add").length;
            const news = body.filter((line) => line.kind !== "del").length;
            const oldStart = body.find((line) => line.oldLine)?.oldLine ?? 0;
            const newStart = body.find((line) => line.newLine)?.newLine ?? 0;
            // git's default: the last line above the hunk that starts at the margin with a name.
            const place = before.slice(0, Math.max(0, oldStart - 1)).findLast((line) => /^[A-Za-z_$]/.test(line)) ?? "";
            lines.push({ kind: "hunk", text: `@@ -${oldStart},${olds} +${newStart},${news} @@ ${place}`.trimEnd() });
        }
        lines.push(op);
    });
    return lines;
}

function whole(change: Change, text: string | undefined): Change {
    if (text === undefined || change.bytes !== undefined) return change;
    const after = text.replace(/\n$/, "").split("\n");
    const diff = change.isNew
        ? [{ kind: "hunk" as const, text: `@@ -0,0 +1,${after.length} @@` }, ...after.map((line, index): DiffLine => ({ kind: "add", text: line, newLine: index + 1 }))]
        : unifiedDiff(fileBefore(change, after), after);
    return { ...change, diff, added: diff.filter((line) => line.kind === "add").length, removed: diff.filter((line) => line.kind === "del").length };
}

/** Whole diffs, and the agent's "Edited" lines in the chats say what the diff of that file says. */
function handWritten(project: Project): Project {
    const changes = project.changes.map((change) => whole(change, project.files[change.path]));
    const counted = new Map(changes.map((change) => [change.path, change]));
    const chats = project.chats.map((chat) => ({
        ...chat,
        messages: chat.messages.map((message) => ({
            ...message,
            blocks: message.blocks.map((block) =>
                block.type !== "tools"
                    ? block
                    : {
                          ...block,
                          calls: block.calls.map((call) => {
                              const change = call.kind === "edit" ? counted.get(call.path) : undefined;
                              return change ? { ...call, added: change.added, removed: change.removed } : call;
                          }),
                      },
            ),
        })),
    }));
    return { ...project, changes, chats };
}

/** What each workspace holds, by workspace id. A click on a workspace shows its project everywhere. */
export const projects: Record<string, Project> = {
    ...Object.fromEntries(
        Object.entries({
            "tie-break": { chats, changes, checks, terminals, cwd: terminalCwd, files: fileContents, folders: fitfightFolders },
            ...fitfightProjects,
            ...otherProjects,
        }).map(([id, project]) => [id, handWritten(project)]),
    ),
    ...historyProjects,
};

// The check of the diffs: each workspace in the list adds up to its diff. For the branches from git history, the list holds
// what `git diff --shortstat` printed, so this also checks the diff parser.
for (const { id, added, removed } of workspaces) {
    const sum = (key: "added" | "removed") => projects[id].changes.reduce((total, change) => total + change[key], 0);
    if (sum("added") !== added || sum("removed") !== removed) throw new Error(`${id}: the diff reads +${sum("added")} -${sum("removed")}, the list says +${added} -${removed}`);
}

const parentOf = (path: string) => path.split("/").slice(0, -1).join("/");
const nameOf = (path: string) => path.split("/").pop() ?? path;

/** The file tree of a project, from its file paths: folders first, then files, by name, as in VS Code. */
export function treeOf(project: Project): TreeNode[] {
    const marks = new Map<string, GitMark>(project.changes.map((change) => [change.path, change.isNew ? "A" : "M"]));
    const root: TreeNode[] = [];
    const folders = new Map<string, TreeNode[]>([["", root]]);
    const folder = (path: string): TreeNode[] => {
        const known = folders.get(path);
        if (known) return known;
        const children: TreeNode[] = [];
        folders.set(path, children);
        folder(parentOf(path)).push({ name: nameOf(path), path, kind: "dir", children });
        return children;
    };
    for (const path of project.folders ?? []) folder(path);
    for (const path of Object.keys(project.files)) folder(parentOf(path)).push({ name: nameOf(path), path, kind: "file", mark: marks.get(path) });
    const sort = (nodes: TreeNode[]) => {
        nodes.sort((a, b) => (a.kind === b.kind ? a.name.localeCompare(b.name, "en", { sensitivity: "base" }) : a.kind === "dir" ? -1 : 1));
        for (const node of nodes) if (node.children) sort(node.children);
    };
    sort(root);
    return root;
}

/** The folders open at first: every folder that holds a changed file. */
export function changedFolders(project: Project): string[] {
    const open = new Set<string>();
    for (const change of project.changes) {
        for (let path = parentOf(change.path); path; path = parentOf(path)) open.add(path);
    }
    return [...open];
}
