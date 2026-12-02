"use client";

// Artifacts: every page an agent made that the owner saved, from any workspace, open or archived. An artifact that was
// not saved goes with its workspace; "Archived" looks through every archived workspace and finds those too, so one can
// still be saved. Made-up data (app/shared/artifacts.tsx); each page is a real file in public/artifacts/.

import { useCallback, useRef, useState } from "react";
import { Archive } from "lucide-react";
import { ArtifactThumb, ArtifactViewer, SaveButton, archivedWorkspaces, artifacts, kindIcons, placeOf, useSaved, type Artifact } from "../../shared/artifacts";
import { Callout, Page as NotionPage, Segmented, Spinner, Tag, n, stroke } from "../../notion-layout/notion";

type View = "saved" | "archived";

/** One artifact: the page as a thumbnail, then its name, where it came from, and Save. */
function Tile({ artifact, onOpen }: { artifact: Artifact; onOpen: (artifact: Artifact) => void }) {
    const Icon = kindIcons[artifact.kind];
    const place = placeOf(artifact);
    return (
        <article data-artifact={artifact.id} className="flex min-w-0 flex-col overflow-hidden rounded-[10px]" style={{ background: n.raised, boxShadow: `0 0 0 1px ${n.line}` }}>
            <button type="button" onClick={() => onOpen(artifact)} aria-label={`Open ${artifact.title}`} className="group block w-full outline-none focus-visible:outline-2 focus-visible:outline-offset-[-2px] focus-visible:outline-[var(--theme-accent)]">
                <ArtifactThumb artifact={artifact} className="transition-opacity duration-150 group-hover:opacity-90" />
            </button>
            <div className="flex items-start gap-2.5 px-3.5 pb-3 pt-2.5" style={{ boxShadow: `inset 0 1px 0 ${n.line}` }}>
                <Icon size={16} strokeWidth={stroke} className="mt-[2px] shrink-0" style={{ color: n.soft }} aria-hidden />
                <div className="min-w-0 flex-1">
                    <button type="button" onClick={() => onOpen(artifact)} className="block max-w-full truncate text-left text-[14px] font-medium hover:underline hover:decoration-1 hover:underline-offset-[3px]" style={{ color: n.text }}>
                        {artifact.title}
                    </button>
                    <p className="mt-0.5 flex min-w-0 items-center gap-2 text-[12.5px]" style={{ color: n.soft }}>
                        <span className="truncate">{place.title}</span>
                        {/* A live page reads Bastion each time it opens: its thumbnail shows today's numbers. */}
                        {artifact.reads?.length ? <Tag tone="blue">Live</Tag> : null}
                        {place.archived ? <Tag>Archived {place.archived}</Tag> : null}
                    </p>
                    <p className="text-[12.5px] tabular-nums" style={{ color: n.faint }}>
                        {artifact.made}
                        {artifact.versions > 1 ? `, ${artifact.versions} versions` : ""}
                    </p>
                </div>
                <SaveButton artifact={artifact} />
            </div>
        </article>
    );
}

function Grid({ items, onOpen }: { items: Artifact[]; onOpen: (artifact: Artifact) => void }) {
    return (
        <div className="mt-4 grid grid-cols-1 gap-4 @[640px]:grid-cols-2 @[1040px]:grid-cols-3">
            {items.map((artifact) => (
                <Tile key={artifact.id} artifact={artifact} onOpen={onOpen} />
            ))}
        </div>
    );
}

export function Page() {
    const saved = useSaved();
    const [view, setView] = useState<View>("saved");
    // The archived workspaces are looked through once, the first time Archived is asked; then the results stay.
    const [looked, setLooked] = useState(false);
    const [looking, setLooking] = useState(false);
    const timer = useRef(0);
    const [open, setOpen] = useState<Artifact | null>(null);
    const close = useCallback(() => setOpen(null), []);

    const pick = (next: View) => {
        setView(next);
        if (next === "archived" && !looked && !looking) {
            setLooking(true);
            window.clearTimeout(timer.current);
            timer.current = window.setTimeout(() => {
                setLooking(false);
                setLooked(true);
            }, 900);
        }
    };

    const savedItems = artifacts.filter((artifact) => saved.has(artifact.id));
    const savedFrom = new Set(savedItems.map((artifact) => artifact.workspace)).size;
    const found = archivedWorkspaces.map((workspace) => ({ workspace, items: artifacts.filter((artifact) => artifact.workspace === workspace.id) }));
    const withItems = found.filter((group) => group.items.length);
    const empty = found.length - withItems.length;
    const foundCount = withItems.reduce((sum, group) => sum + group.items.length, 0);
    const unsavedFound = withItems.reduce((sum, group) => sum + group.items.filter((artifact) => !saved.has(artifact.id)).length, 0);

    return (
        <div className="h-full" data-dashboard-page="artifacts" data-layout="notion">
            <NotionPage top={16}>
                <div className="mx-auto max-w-[1180px]">
                    <div className="flex flex-wrap items-center gap-x-4 gap-y-2">
                        <p className="min-w-0 text-[15px]" style={{ color: n.soft }}>
                            {view === "saved" ? (
                                <>
                                    <span className="font-semibold" style={{ color: n.text }}>
                                        {savedItems.length === 1 ? "1 saved artifact" : `${savedItems.length} saved artifacts`}
                                    </span>{" "}
                                    {savedItems.length ? `from ${savedFrom === 1 ? "1 workspace" : `${savedFrom} workspaces`}. They stay when a workspace is archived.` : null}
                                </>
                            ) : looking ? (
                                <>Looking through {archivedWorkspaces.length} archived workspaces.</>
                            ) : (
                                <>
                                    <span className="font-semibold" style={{ color: n.text }}>
                                        {foundCount} artifacts
                                    </span>{" "}
                                    in {withItems.length} of {archivedWorkspaces.length} archived workspaces{unsavedFound ? `, ${unsavedFound} not saved yet.` : ", all saved."}
                                </>
                            )}
                        </p>
                        <div className="ml-auto" data-demo="artifacts-views">
                            <Segmented
                                label="Which artifacts"
                                value={view}
                                onChange={pick}
                                options={[
                                    { id: "saved", label: "Saved" },
                                    { id: "archived", label: "Archived" },
                                ]}
                            />
                        </div>
                    </div>

                    {view === "saved" ? (
                        <div data-demo="artifacts-saved">
                            {savedItems.length ? (
                                <Grid items={savedItems} onOpen={setOpen} />
                            ) : (
                                <div className="mt-5">
                                    <Callout icon={<Archive size={17} strokeWidth={stroke} />}>Nothing is saved yet. Save an artifact from its chat, or find one in Archived.</Callout>
                                </div>
                            )}
                        </div>
                    ) : looking ? (
                        <div className="flex items-center gap-2.5 py-16 text-[14px]" style={{ color: n.soft }} role="status">
                            <Spinner size={13} label="" />
                            Looking through the archived workspaces on Home Mac
                        </div>
                    ) : (
                        <div data-demo="artifacts-archived">
                            {/* Newest archive first; each tile says which workspace it came from and when it was archived. */}
                            <Grid items={withItems.flatMap((group) => group.items)} onOpen={setOpen} />
                            {empty ? (
                                <p className="mt-8 text-[13px]" style={{ color: n.faint }}>
                                    {empty === 1 ? "1 more archived workspace has" : `${empty} more archived workspaces have`} no artifacts.
                                </p>
                            ) : null}
                        </div>
                    )}
                </div>
            </NotionPage>
            <ArtifactViewer artifact={open} onClose={close} />
        </div>
    );
}
