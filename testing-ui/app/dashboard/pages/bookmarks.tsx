"use client";

// Bookmarks: the posts the owner saved on X (TODO.md section 63), drawn as X draws a post: the photo, the name and its
// check, the text, then replies, reposts, likes and views. When Chief sees an idea for one of his projects, it says so
// in one line under the post, with Try it. Made-up posts; nothing calls X, and the counts are not buttons: Bastion only
// reads X, it never likes or reposts for him.

import { useState } from "react";
import { Bookmark as BookmarkIcon, ChartNoAxesColumn, Heart, MessageCircle, Repeat2, Share, type LucideIcon } from "lucide-react";
import { say } from "../../data-area/kit";
import { Button, Page as NotionPage, Status, n } from "../../notion-layout/notion";
import { workspaceById } from "../data";
import { AgentMark } from "../kit";
import { ProjectName, projectOfWorkspace, useProjects } from "../../shared/project-tools";

type Bookmark = {
    id: string;
    name: string;
    handle: string;
    verified?: boolean;
    text: string;
    /** When it was posted, as X writes it. */
    when: string;
    replies: string;
    reposts: string;
    likes: string;
    views: string;
    idea?: { text: string; workspace: string };
};

const bookmarks: Bookmark[] = [
    {
        id: "2124171199002345472",
        name: "Sam Rivera",
        handle: "samrivera",
        verified: true,
        text: "Claude Code hooks can stop a git push before it happens.\n12 lines in settings.json, and no agent of ours has force-pushed since.",
        when: "3h",
        replies: "41",
        reposts: "186",
        likes: "1.9K",
        views: "112K",
        idea: { text: "Would stop any Bastion agent from force-pushing.", workspace: "ide-rebuild" },
    },
    {
        id: "2124160442118455296",
        name: "Yuki Tanaka",
        handle: "yukitanaka",
        text: "Design tokens straight from Figma variables into Tailwind 4, with one script and no plugin.",
        when: "5h",
        replies: "12",
        reposts: "64",
        likes: "702",
        views: "38K",
    },
    {
        id: "2124118306529101824",
        name: "Lena Ortiz",
        handle: "lenaortiz_dev",
        verified: true,
        text: "We stopped merging what one agent wrote alone.\nA second agent, with no memory of the first, reads the diff and says what it would reject. It caught 9 of our last 30 bad merges.",
        when: "Nov 14",
        replies: "203",
        reposts: "1.1K",
        likes: "8.4K",
        views: "1.2M",
        idea: { text: "A second agent could review each diff before you do.", workspace: "ide-rebuild" },
    },
    {
        id: "2124001877410660352",
        name: "Noah Brandt",
        handle: "noahbrandt",
        text: "supabase-js 2.81 refreshes the session in the background on React Native.\nNo more users logged out after a night with the app closed.",
        when: "9h",
        replies: "18",
        reposts: "97",
        likes: "1.2K",
        views: "61K",
        idea: { text: "Would fix the morning logouts in FitFight.", workspace: "tie-break" },
    },
    {
        id: "2123877010265882624",
        name: "Mara Lindqvist",
        handle: "maralindqvist",
        verified: true,
        text: "We cut our Postgres bill by 58% in a week. No new database, no rewrite.\nA read replica, a connection pool, and the one index we forgot.",
        when: "Nov 14",
        replies: "96",
        reposts: "540",
        likes: "4.7K",
        views: "402K",
        idea: { text: "A read replica may beat autoscaling for the voice agent.", workspace: "scaleway" },
    },
    {
        id: "2123790123488317440",
        name: "Clara Mendes",
        handle: "claramendes",
        text: "SwiftUI: .scrollTargetBehavior(.viewAligned) with .containerRelativeFrame gives you a paging carousel in 4 lines.",
        when: "Nov 13",
        replies: "27",
        reposts: "148",
        likes: "2.3K",
        views: "97K",
    },
    {
        id: "2123020566781374464",
        name: "Jonas Weber",
        handle: "jonasweber",
        text: "Any OpenAPI file into an MCP server, in one command.\nEvery route becomes a tool, with its schema and its errors.",
        when: "Nov 12",
        replies: "58",
        reposts: "412",
        likes: "3.6K",
        views: "251K",
        idea: { text: "Chief could call the 42 routes of Blend.", workspace: "blend" },
    },
];

const blue = "#1D9BF0";

/** X's blue check. */
function Verified() {
    return (
        <svg viewBox="0 0 24 24" width={17} height={17} aria-label="Verified account" role="img" className="shrink-0 self-center" style={{ fill: blue }}>
            <path d="M22.25 12c0-1.43-.88-2.67-2.19-3.34.46-1.39.2-2.9-.81-3.91s-2.52-1.27-3.91-.81c-.66-1.31-1.91-2.19-3.34-2.19s-2.67.88-3.33 2.19c-1.4-.46-2.91-.2-3.92.81s-1.26 2.52-.8 3.91c-1.31.67-2.2 1.91-2.2 3.34s.89 2.67 2.2 3.34c-.46 1.39-.21 2.9.8 3.91s2.52 1.26 3.91.81c.67 1.31 1.91 2.19 3.34 2.19s2.68-.88 3.34-2.19c1.39.45 2.9.2 3.91-.81s1.27-2.52.81-3.91c1.31-.67 2.19-1.91 2.19-3.34zm-11.71 4.2L6.8 12.46l1.41-1.42 2.26 2.26 4.8-5.23 1.47 1.36-6.2 6.77z" />
        </svg>
    );
}

/** One count of the post, as X shows it under the text. */
function Count({ icon: Icon, value, label }: { icon: LucideIcon; value: string; label: string }) {
    return (
        <span className="flex items-center gap-1 text-[13px] tabular-nums" style={{ color: n.soft }} aria-label={`${value} ${label}`}>
            <Icon size={17} strokeWidth={1.75} aria-hidden />
            {value}
        </span>
    );
}

export function Page() {
    const [trying, setTrying] = useState<Set<string>>(new Set());
    const projects = useProjects();
    const tryIt = (post: Bookmark) => {
        setTrying(new Set(trying).add(post.id));
        const project = projectOfWorkspace(projects, post.idea?.workspace);
        say(`Chief starts a try in ${workspaceById.get(post.idea?.workspace ?? "")?.title}${project ? `, with ${project.name}'s tools` : ""}.`);
    };
    return (
        <div className="h-full" data-dashboard-page="bookmarks" data-layout="notion">
            <NotionPage top={16}>
                <div className="mx-auto max-w-[600px]">
                    <p className="text-[15px]" style={{ color: n.soft }}>
                        <span className="font-semibold" style={{ color: n.text }}>
                            {bookmarks.length} bookmarks
                        </span>{" "}
                        from X, synced 4 min ago.
                    </p>
                    <ul data-demo="bookmarks-list" className="mt-4" style={{ boxShadow: `inset 0 1px 0 ${n.line}` }}>
                        {bookmarks.map((post) => {
                            const link = `https://x.com/${post.handle}/status/${post.id}`;
                            return (
                                <li key={post.id} className="flex gap-3 px-4 py-3 transition-colors duration-100 hover:bg-[color-mix(in_srgb,var(--theme-text)_3%,transparent)]" style={{ boxShadow: `inset 0 -1px 0 ${n.line}` }}>
                                    {/* eslint-disable-next-line @next/next/no-img-element -- a 40 px photo from public/ */}
                                    <img src={`/bookmarks/${post.handle}.jpg`} alt="" width={40} height={40} className="size-10 shrink-0 rounded-full object-cover" />
                                    <div className="min-w-0 flex-1">
                                        <p className="flex min-w-0 items-baseline gap-1 text-[15px] leading-5">
                                            <span className="shrink-0 font-bold" style={{ color: n.text }}>
                                                {post.name}
                                            </span>
                                            {post.verified ? <Verified /> : null}
                                            <span className="min-w-0 truncate" style={{ color: n.soft }}>
                                                @{post.handle}
                                            </span>
                                            <span aria-hidden style={{ color: n.soft }}>
                                                ·
                                            </span>
                                            <a href={link} target="_blank" rel="noreferrer" className="shrink-0 hover:underline" style={{ color: n.soft }}>
                                                {post.when}
                                            </a>
                                        </p>
                                        <p className="mt-0.5 whitespace-pre-line text-[15px] leading-5" style={{ color: n.text }}>
                                            {post.text}
                                        </p>
                                        <div className="-ml-0.5 mt-3 flex items-center justify-between">
                                            <Count icon={MessageCircle} value={post.replies} label="replies" />
                                            <Count icon={Repeat2} value={post.reposts} label="reposts" />
                                            <Count icon={Heart} value={post.likes} label="likes" />
                                            <Count icon={ChartNoAxesColumn} value={post.views} label="views" />
                                            <span className="flex items-center gap-3" style={{ color: n.soft }}>
                                                <BookmarkIcon size={17} strokeWidth={1.75} style={{ color: blue, fill: blue }} aria-label="Bookmarked" />
                                                <Share size={17} strokeWidth={1.75} aria-hidden />
                                            </span>
                                        </div>
                                        {post.idea ? (
                                            <div className="mt-3 flex items-center gap-2.5 rounded-[8px] py-1.5 pl-2.5 pr-1.5" style={{ background: n.tint }}>
                                                <AgentMark agent={{ id: "chief", name: "Chief", status: "idle" }} size={20} />
                                                {(() => {
                                                    // The idea is for a workspace; its project says whose repositories and tools the try uses.
                                                    const project = projectOfWorkspace(projects, post.idea.workspace);
                                                    return project ? <ProjectName project={project} size={14} className="shrink-0 text-[13.5px] font-medium text-[var(--theme-text)]" /> : null;
                                                })()}
                                                <p className="min-w-0 flex-1 text-[13.5px]" style={{ color: n.soft }}>
                                                    {post.idea.text}
                                                </p>
                                                {trying.has(post.id) ? (
                                                    <Status tone="green">Trying</Status>
                                                ) : (
                                                    <Button small onClick={() => tryIt(post)}>
                                                        Try it
                                                    </Button>
                                                )}
                                            </div>
                                        ) : null}
                                    </div>
                                </li>
                            );
                        })}
                    </ul>
                </div>
            </NotionPage>
        </div>
    );
}
