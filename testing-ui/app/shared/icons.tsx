// Icons as in Cursor here: Codicons for the interface (VS Code's product icons), and
// vscode-icons for files and folders (workbench.iconTheme), copied into public/vsicons.
// ponytail: only the file icons the fake data needs. More are in
// ~/.cursor/extensions/vscode-icons-team.vscode-icons-*/icons, and which name gets which icon is in
// its dist/src/vsicons-icon-theme.json.

const fileNames: Record<string, string> = {
    "package.json": "file_type_npm",
    "agents.md": "file_type_agents",
    "tsconfig.json": "file_type_tsconfig",
};

const extensions: [string, string][] = [
    [".test.ts", "file_type_testts"],
    [".ts", "file_type_typescript"],
    [".json", "file_type_json"],
    [".md", "file_type_markdown"],
];

const folderNames: Record<string, string> = {
    ".github": "folder_type_github",
    docs: "folder_type_docs",
    supabase: "folder_type_supabase",
    web: "folder_type_www",
    app: "folder_type_app",
    api: "folder_type_api",
    lib: "folder_type_library",
    types: "folder_type_typings",
};

function nameOf(path: string): string {
    return (path.split("/").pop() ?? path).toLowerCase();
}

// With `calm`, a file icon keeps its shape and loses its color, so a list stays quiet.
const calmStyle: React.CSSProperties = { filter: "grayscale(1) brightness(1.25)", opacity: 0.75 };

export function FileIcon({ path, size = 16, calm = false }: { path: string; size?: number; calm?: boolean }) {
    const name = nameOf(path);
    const icon = fileNames[name] ?? extensions.find(([extension]) => name.endsWith(extension))?.[1] ?? "default_file";
    // eslint-disable-next-line @next/next/no-img-element
    return <img src={`/vsicons/${icon}.svg`} width={size} height={size} alt="" className="inline-block shrink-0" style={calm ? calmStyle : undefined} draggable={false} />;
}

export function FolderIcon({ path, open, size = 16, calm = false }: { path: string; open: boolean; size?: number; calm?: boolean }) {
    const icon = folderNames[nameOf(path)] ?? "default_folder";
    const file = icon === "default_folder" ? (open ? "default_folder_opened" : icon) : open ? `${icon}_opened` : icon;
    // eslint-disable-next-line @next/next/no-img-element
    return <img src={`/vsicons/${file}.svg`} width={size} height={size} alt="" className="inline-block shrink-0" style={calm ? calmStyle : undefined} draggable={false} />;
}

/** One Codicon, by its VS Code name (https://microsoft.github.io/vscode-codicons/dist/codicon.html). */
export function Codicon({ name, size = 16, className = "", style }: { name: string; size?: number; className?: string; style?: React.CSSProperties }) {
    return <i aria-hidden className={`codicon codicon-${name} shrink-0 ${className}`} style={{ fontSize: size, ...style }} />;
}
