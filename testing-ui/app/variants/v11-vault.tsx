"use client";

// Settings → Vault: the API keys Bastion needs, in one list (docs/TODO.md 21.6, option B). A key is pasted once and
// never shows again: the row keeps its start and its last four characters. Fake values: nothing reaches an engine.
// Circular on purpose: v11-palette draws this page and lends it its parts. Nothing here touches them at load.

import { useState, type ReactNode } from "react";
import { HugeiconsIcon } from "@hugeicons/react";
import { ChatGptIcon, Github01Icon } from "@hugeicons/core-free-icons";
import { KeyRound, Plus, Route } from "lucide-react";
import { Button, c, say, stroke } from "./v11-palette";

const svg = (path: ReactNode, size = 15) => (
    <svg viewBox="0 0 24 24" width={size} height={size} aria-hidden fill="currentColor">
        {path}
    </svg>
);
const marks: Record<string, ReactNode> = {
    elevenlabs: svg(
        <>
            <rect x="7" y="4" width="3.2" height="16" rx="0.6" />
            <rect x="13.8" y="4" width="3.2" height="16" rx="0.6" />
        </>,
    ),
    x: svg(<path d="M18.901 1.153h3.68l-8.04 9.19L24 22.846h-7.406l-5.8-7.584-6.638 7.584H.474l8.6-9.83L0 1.154h7.594l5.243 6.932ZM17.61 20.644h2.039L6.486 3.24H4.298Z" />, 13),
    openrouter: <Route size={15} strokeWidth={1.8} aria-hidden />,
    openai: <HugeiconsIcon icon={ChatGptIcon} size={16} strokeWidth={1.6} aria-hidden />,
    github: <HugeiconsIcon icon={Github01Icon} size={16} strokeWidth={1.6} aria-hidden />,
    vercel: svg(<path d="M12 3 22.5 21h-21Z" />, 13),
    supabase: svg(<path d="M13.4 2.2c.4-.5 1.2-.2 1.2.4V10h6.1c.7 0 1 .8.6 1.3l-9.8 10.5c-.4.5-1.2.2-1.2-.4V14H4.2c-.7 0-1-.8-.6-1.3Z" />),
};

type Key = { id: string; name: string; use: string; masked?: string; problem?: string; signIn?: boolean };

// ponytail: kept in the module, so a key added here is still there when Settings opens again. Gone on a reload.
let kept: Key[] = [
    { id: "elevenlabs", name: "ElevenLabs", use: "Talk, the voice agent", masked: "sk_••••7c1e" },
    { id: "x", name: "X", use: "Bookmarks from X", signIn: true },
    { id: "openrouter", name: "OpenRouter", use: "Other models: DeepSeek, Kimi, GLM", masked: "sk-or-v1-••••91ab", problem: "Limit reached" },
    { id: "openai", name: "OpenAI", use: "Voice and images, paid by use" },
    { id: "github", name: "GitHub", use: "Pull requests where gh is not signed in", masked: "github_pat_••••Q2mZ" },
    { id: "vercel", name: "Vercel", use: "Deploys and build logs", masked: "••••Hq8x" },
    { id: "supabase", name: "Supabase", use: "Migrations and logs", masked: "sbp_••••0d4e" },
];

/** How a key starts stays readable, so its kind does; the rest is hidden but for the last four characters. */
const mask = (value: string) => `${/^[a-z]+(?:[-_][a-z0-9]+)*[-_]/i.exec(value.slice(0, 12))?.[0] ?? ""}••••${value.slice(-4)}`;

function KeyField({ label, onSave, onCancel }: { label: string; onSave: (value: string) => void; onCancel: () => void }) {
    const [value, setValue] = useState("");
    const ok = value.trim() !== "" && !/\s/.test(value.trim());
    const save = () => ok && onSave(value.trim());
    return (
        <>
            <input
                type="password"
                autoFocus
                autoComplete="off"
                spellCheck={false}
                aria-label={label}
                placeholder="Paste the key"
                value={value}
                onChange={(event) => setValue(event.target.value)}
                onKeyDown={(event) => {
                    if (event.key === "Enter") save();
                    if (event.key === "Escape") onCancel();
                }}
                className="h-[30px] w-[220px] shrink-0 rounded-[8px] px-3 font-[family-name:var(--code-font)] text-[12.5px] outline-none placeholder:font-[family-name:var(--font-sans)] placeholder:text-[var(--mute)] focus:shadow-[inset_0_0_0_1px_rgba(255,255,255,0.22)]"
                style={{ background: c.field, color: c.text, boxShadow: `inset 0 0 0 1px ${c.line}` }}
            />
            <button type="button" disabled={!ok} onClick={save} className="h-[30px] shrink-0 rounded-[8px] px-3 text-[13px] font-medium transition-opacity duration-150 hover:opacity-90 disabled:opacity-40" style={{ background: c.blue, color: "#fff" }}>
                Save
            </button>
        </>
    );
}

function Row({ k, onSave }: { k: Key; onSave: (masked: string) => void }) {
    const [editing, setEditing] = useState(false);
    const status = k.problem ? { color: "#EB7A6E", text: k.problem } : k.masked ? { color: c.green, text: "Works" } : null;
    return (
        <div data-demo={`vault-${k.id}`} className="-mx-3 flex h-[56px] items-center gap-3 rounded-[10px] px-3">
            <span className="flex size-8 shrink-0 items-center justify-center rounded-[9px]" style={{ background: c.press, color: c.text }}>
                {marks[k.id] ?? <KeyRound size={15} strokeWidth={stroke} aria-hidden />}
            </span>
            <div className="min-w-0 flex-1">
                <p className="text-[13.5px] leading-5" style={{ color: c.text }}>
                    {k.name}
                </p>
                <p className="truncate text-[12.5px] leading-[18px]" style={{ color: c.mute }}>
                    {k.use}
                </p>
            </div>
            {editing ? (
                <KeyField
                    label={`The ${k.name} key`}
                    onCancel={() => setEditing(false)}
                    onSave={(value) => {
                        onSave(mask(value));
                        setEditing(false);
                        say(`${k.name} key saved in the Keychain`);
                    }}
                />
            ) : (
                <>
                    <code className="w-[150px] shrink-0 truncate font-[family-name:var(--code-font)] text-[12px]" style={{ color: c.soft }}>
                        {k.masked ?? ""}
                    </code>
                    <span className="flex w-[110px] shrink-0 items-center gap-2 text-[12.5px]" style={{ color: k.problem ? "#EB7A6E" : c.mute }}>
                        {status ? <span className="size-[7px] shrink-0 rounded-full" style={{ background: status.color }} /> : null}
                        {status?.text ?? "Not set"}
                    </span>
                    <span className="flex w-[84px] shrink-0 justify-end">
                        <Button
                            onClick={() => {
                                if (!k.signIn) return setEditing(true);
                                onSave("Signed in");
                                say("Signed in to X. Bookmarks start with your 100 newest.");
                            }}
                        >
                            {k.signIn ? (k.masked ? "Sign in" : "Connect") : k.masked ? "Replace" : "Add"}
                        </Button>
                    </span>
                </>
            )}
        </div>
    );
}

export function VaultSection() {
    const [keys, setKeysState] = useState(kept);
    const setKeys = (next: Key[]) => setKeysState((kept = next));
    const [adding, setAdding] = useState(false);
    const [name, setName] = useState("");

    return (
        <>
            <div className="flex items-center gap-6 pb-3">
                <p className="max-w-[440px] text-[12.5px] leading-[1.5]" style={{ color: c.mute }}>
                    Saved in the Keychain of each Mac. A Linux VM has no Keychain: there, a file only Bastion can read. A saved key never shows again.
                </p>
                <span className="ml-auto">
                    <Button onClick={() => say("Keychain Access opens on Bastion’s keys")}>Open Keychain Access</Button>
                </span>
            </div>
            <div className="h-px" style={{ background: c.line }} />
            {keys.map((key) => (
                <Row key={key.id} k={key} onSave={(masked) => setKeys(keys.map((item) => (item.id === key.id ? { ...item, masked, problem: undefined } : item)))} />
            ))}
            {adding ? (
                <div className="-mx-3 flex h-[56px] items-center gap-3 px-3">
                    <span className="flex size-8 shrink-0 items-center justify-center rounded-[9px]" style={{ background: c.press, color: c.soft }}>
                        <KeyRound size={15} strokeWidth={stroke} aria-hidden />
                    </span>
                    <input
                        autoFocus
                        aria-label="Its name"
                        placeholder="Name, like Mapbox"
                        value={name}
                        onChange={(event) => setName(event.target.value)}
                        className="h-[30px] min-w-0 flex-1 rounded-[8px] px-3 text-[13px] outline-none placeholder:text-[var(--mute)] focus:shadow-[inset_0_0_0_1px_rgba(255,255,255,0.22)]"
                        style={{ background: c.field, color: c.text, boxShadow: `inset 0 0 0 1px ${c.line}` }}
                    />
                    <KeyField
                        label="The key"
                        onCancel={() => setAdding(false)}
                        onSave={(value) => {
                            const title = name.trim() || "Key";
                            setKeys([...keys, { id: `key-${Date.now()}`, name: title, use: "Added by you", masked: mask(value) }]);
                            setAdding(false);
                            setName("");
                            say(`${title} key saved in the Keychain`);
                        }}
                    />
                </div>
            ) : (
                <button type="button" onClick={() => setAdding(true)} className="-mx-3 mt-1 flex h-10 items-center gap-3 rounded-[10px] px-3 text-[13.5px] transition-colors duration-150 hover:bg-[var(--tint)]" style={{ color: c.soft }}>
                    <span className="flex size-8 items-center justify-center">
                        <Plus size={16} strokeWidth={stroke} />
                    </span>
                    Add a key
                </button>
            )}
        </>
    );
}
