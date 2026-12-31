import { workspaces, type Workspace } from "../../shared/data";

export type Project = Pick<Workspace, "id" | "title" | "repo" | "branch" | "preview" | "agent" | "updated" | "status">;

const active: Project = {
    id: "import", title: "Import active workspaces", repo: "bastion", branch: "yokohama",
    updated: "now", status: "in-progress", agent: "idle", preview: "Import the selected workspaces from Conductor.",
};

export const groups: { title: string; items: Project[] }[] = [
    { title: "Pinned", items: [workspaces[0], workspaces[4]] },
    { title: "In progress", items: [active, workspaces[2], workspaces[1], workspaces[3], workspaces[5]] },
    { title: "In review", items: [workspaces[6], workspaces[7], workspaces[11]] },
    { title: "Done", items: [workspaces[8], workspaces[9], workspaces[10]] },
];

export const files = [
    { name: "ImportView.swift", folder: "Settings", plus: 46, minus: 8, line: 42, diff: [
        " struct ImportView: View {", "-    @State var showAll = true", "+    @State var showAll = false", "+    var visible: [Workspace] {",
        "+        if showAll { return rows }", "+        return rows.filter(\\.active)", "+    }", " }",
    ] },
    { name: "WorkspaceSource.swift", folder: "Work", plus: 24, minus: 4, line: 18, diff: [
        " struct Workspace: Identifiable {", "     let id: String", "     let title: String", "+    let active: Bool", " }",
    ] },
    { name: "ImportTests.swift", folder: "Tests", plus: 18, minus: 0, line: 63, diff: [
        " struct ImportTests {", "+    @Test func activeByDefault() {", "+        let shown = model.visible", "+        #expect(shown.count == 14)", "+    }", " }",
    ] },
];
export const changes = files.reduce((total, item) => ({ plus: total.plus + item.plus, minus: total.minus + item.minus }), {plus: 0, minus: 0});
export const checks = ["Active workspaces by default", "Include archived workspaces", "Preserve the current selection", "Ignore existing workspaces"];

export const tools = [
    { kind: "Search", title: "workspace import", output: "3 matches in Settings and Work" },
    { kind: "Read", title: "WorkspaceSource.swift", output: "Work/WorkspaceSource.swift · lines 1–86", file: 1 },
    { kind: "Read image", title: "sidebar.png", output: "Reference · 1,728 × 1,117 px" },
    { kind: "Agent", title: "Review import flow", output: "Existing workspaces are matched by repository and path." },
    { kind: "Edit", title: "WorkspaceSource.swift", output: "Added the active flag to the workspace list.", file: 1 },
    { kind: "Bash", title: "swift build", output: "Build complete in 2.8s" },
    { kind: "Edit", title: "ImportView.swift", output: "Changed the initial filter and added a toggle for archived workspaces.", file: 0 },
    { kind: "Edit", title: "ImportTests.swift", output: "Added coverage for selection and duplicate imports.", file: 2 },
    { kind: "Bash", title: "swift test --filter ImportTests", output: "4 tests passed in 0.38s" },
] as const;
export type Step = (typeof tools)[number];
export const reply = "The importer now shows active workspaces by default. You’ll see 14 of 26 workspaces when you open Settings → Import. Turn on Show archived to see the other 12. Your selection stays intact when you switch filters.";
