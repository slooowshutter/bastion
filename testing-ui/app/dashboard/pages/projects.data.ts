// Projects (Dashboard → Projects): Lexenso, Blend AI and Personal, each with its own repositories and its own tools.
// A tool is connected to one project, with the account and the part of it (Jira projects, Notion pages, Slack
// channels) that this project uses; the agents of the project's workspaces see that and nothing else. Made-up
// connections; the brand marks are Simple Icons' paths (CC0), drawn in the brand's color or, for a black mark, in
// the theme's text.

import type { HostId } from "../../shared/data";

export type ToolId = "jira" | "linear" | "notion" | "confluence" | "googledrive" | "slack" | "sentry" | "posthog" | "figma" | "vercel" | "supabase" | "stripe";
export type BrandId = ToolId | "github";

export const brands: Record<BrandId, { color: string | null; d: string }> = {
    github: { color: null, d: "M12 .297c-6.63 0-12 5.373-12 12 0 5.303 3.438 9.8 8.205 11.385.6.113.82-.258.82-.577 0-.285-.01-1.04-.015-2.04-3.338.724-4.042-1.61-4.042-1.61C4.422 18.07 3.633 17.7 3.633 17.7c-1.087-.744.084-.729.084-.729 1.205.084 1.838 1.236 1.838 1.236 1.07 1.835 2.809 1.305 3.495.998.108-.776.417-1.305.76-1.605-2.665-.3-5.466-1.332-5.466-5.93 0-1.31.465-2.38 1.235-3.22-.135-.303-.54-1.523.105-3.176 0 0 1.005-.322 3.3 1.23.96-.267 1.98-.399 3-.405 1.02.006 2.04.138 3 .405 2.28-1.552 3.285-1.23 3.285-1.23.645 1.653.24 2.873.12 3.176.765.84 1.23 1.91 1.23 3.22 0 4.61-2.805 5.625-5.475 5.92.42.36.81 1.096.81 2.22 0 1.606-.015 2.896-.015 3.286 0 .315.21.69.825.57C20.565 22.092 24 17.592 24 12.297c0-6.627-5.373-12-12-12" },
    jira: { color: "#2684FF", d: "M11.571 11.513H0a5.218 5.218 0 0 0 5.232 5.215h2.13v2.057A5.215 5.215 0 0 0 12.575 24V12.518a1.005 1.005 0 0 0-1.005-1.005zm5.723-5.756H5.736a5.215 5.215 0 0 0 5.215 5.214h2.129v2.058a5.218 5.218 0 0 0 5.215 5.214V6.758a1.001 1.001 0 0 0-1.001-1.001zM23.013 0H11.455a5.215 5.215 0 0 0 5.215 5.215h2.129v2.057A5.215 5.215 0 0 0 24 12.483V1.005A1.001 1.001 0 0 0 23.013 0Z" },
    linear: { color: "#7C86EC", d: "M2.886 4.18A11.982 11.982 0 0 1 11.99 0C18.624 0 24 5.376 24 12.009c0 3.64-1.62 6.903-4.18 9.105L2.887 4.18ZM1.817 5.626l16.556 16.556c-.524.33-1.075.62-1.65.866L.951 7.277c.247-.575.537-1.126.866-1.65ZM.322 9.163l14.515 14.515c-.71.172-1.443.282-2.195.322L0 11.358a12 12 0 0 1 .322-2.195Zm-.17 4.862 9.823 9.824a12.02 12.02 0 0 1-9.824-9.824Z" },
    notion: { color: null, d: "M4.459 4.208c.746.606 1.026.56 2.428.466l13.215-.793c.28 0 .047-.28-.046-.326L17.86 1.968c-.42-.326-.981-.7-2.055-.607L3.01 2.295c-.466.046-.56.28-.374.466zm.793 3.08v13.904c0 .747.373 1.027 1.214.98l14.523-.84c.841-.046.935-.56.935-1.167V6.354c0-.606-.233-.933-.748-.887l-15.177.887c-.56.047-.747.327-.747.933zm14.337.745c.093.42 0 .84-.42.888l-.7.14v10.264c-.608.327-1.168.514-1.635.514-.748 0-.935-.234-1.495-.933l-4.577-7.186v6.952L12.21 19s0 .84-1.168.84l-3.222.186c-.093-.186 0-.653.327-.746l.84-.233V9.854L7.822 9.76c-.094-.42.14-1.026.793-1.073l3.456-.233 4.764 7.279v-6.44l-1.215-.139c-.093-.514.28-.887.747-.933zM1.936 1.035l13.31-.98c1.634-.14 2.055-.047 3.082.7l4.249 2.986c.7.513.934.653.934 1.213v16.378c0 1.026-.373 1.634-1.68 1.726l-15.458.934c-.98.047-1.448-.093-1.962-.747l-3.129-4.06c-.56-.747-.793-1.306-.793-1.96V2.667c0-.839.374-1.54 1.447-1.632z" },
    confluence: { color: "#2684FF", d: "M.87 18.257c-.248.382-.53.875-.763 1.245a.764.764 0 0 0 .255 1.04l4.965 3.054a.764.764 0 0 0 1.058-.26c.199-.332.454-.763.733-1.221 1.967-3.247 3.945-2.853 7.508-1.146l4.957 2.337a.764.764 0 0 0 1.028-.382l2.364-5.346a.764.764 0 0 0-.382-1 599.851 599.851 0 0 1-4.965-2.361C10.911 10.97 5.224 11.185.87 18.257zM23.131 5.743c.249-.405.531-.875.764-1.25a.764.764 0 0 0-.256-1.034L18.675.404a.764.764 0 0 0-1.058.26c-.195.335-.451.763-.734 1.225-1.966 3.246-3.945 2.85-7.508 1.146L4.437.694a.764.764 0 0 0-1.027.382L1.046 6.422a.764.764 0 0 0 .382 1c1.039.49 3.105 1.467 4.965 2.361 6.698 3.246 12.392 3.029 16.738-4.04z" },
    googledrive: { color: "#4C8DF6", d: "M12.01 1.485c-2.082 0-3.754.02-3.743.047.01.02 1.708 3.001 3.774 6.62l3.76 6.574h3.76c2.081 0 3.753-.02 3.742-.047-.005-.02-1.708-3.001-3.775-6.62l-3.76-6.574zm-4.76 1.73a789.828 789.861 0 0 0-3.63 6.319L0 15.868l1.89 3.298 1.885 3.297 3.62-6.335 3.618-6.33-1.88-3.287C8.1 4.704 7.255 3.22 7.25 3.214zm2.259 12.653-.203.348c-.114.198-.96 1.672-1.88 3.287a423.93 423.948 0 0 1-1.698 2.97c-.01.026 3.24.042 7.222.042h7.244l1.796-3.157c.992-1.734 1.85-3.23 1.906-3.323l.104-.167h-7.249z" },
    slack: { color: null, d: "M5.042 15.165a2.528 2.528 0 0 1-2.52 2.523A2.528 2.528 0 0 1 0 15.165a2.527 2.527 0 0 1 2.522-2.52h2.52v2.52zM6.313 15.165a2.527 2.527 0 0 1 2.521-2.52 2.527 2.527 0 0 1 2.521 2.52v6.313A2.528 2.528 0 0 1 8.834 24a2.528 2.528 0 0 1-2.521-2.522v-6.313zM8.834 5.042a2.528 2.528 0 0 1-2.521-2.52A2.528 2.528 0 0 1 8.834 0a2.528 2.528 0 0 1 2.521 2.522v2.52H8.834zM8.834 6.313a2.528 2.528 0 0 1 2.521 2.521 2.528 2.528 0 0 1-2.521 2.521H2.522A2.528 2.528 0 0 1 0 8.834a2.528 2.528 0 0 1 2.522-2.521h6.312zM18.956 8.834a2.528 2.528 0 0 1 2.522-2.521A2.528 2.528 0 0 1 24 8.834a2.528 2.528 0 0 1-2.522 2.521h-2.522V8.834zM17.688 8.834a2.528 2.528 0 0 1-2.523 2.521 2.527 2.527 0 0 1-2.52-2.521V2.522A2.527 2.527 0 0 1 15.165 0a2.528 2.528 0 0 1 2.523 2.522v6.312zM15.165 18.956a2.528 2.528 0 0 1 2.523 2.522A2.528 2.528 0 0 1 15.165 24a2.527 2.527 0 0 1-2.52-2.522v-2.522h2.52zM15.165 17.688a2.527 2.527 0 0 1-2.52-2.523 2.526 2.526 0 0 1 2.52-2.52h6.313A2.527 2.527 0 0 1 24 15.165a2.528 2.528 0 0 1-2.522 2.523h-6.313z" },
    sentry: { color: null, d: "M13.91 2.505c-.873-1.448-2.972-1.448-3.844 0L6.904 7.92a15.478 15.478 0 0 1 8.53 12.811h-2.221A13.301 13.301 0 0 0 5.784 9.814l-2.926 5.06a7.65 7.65 0 0 1 4.435 5.848H2.194a.365.365 0 0 1-.298-.534l1.413-2.402a5.16 5.16 0 0 0-1.614-.913L.296 19.275a2.182 2.182 0 0 0 .812 2.999 2.24 2.24 0 0 0 1.086.288h6.983a9.322 9.322 0 0 0-3.845-8.318l1.11-1.922a11.47 11.47 0 0 1 4.95 10.24h5.915a17.242 17.242 0 0 0-7.885-15.28l2.244-3.845a.37.37 0 0 1 .504-.13c.255.14 9.75 16.708 9.928 16.9a.365.365 0 0 1-.327.543h-2.287c.029.612.029 1.223 0 1.831h2.297a2.206 2.206 0 0 0 1.922-3.31z" },
    posthog: { color: null, d: "M9.854 14.5 5 9.647.854 5.5A.5.5 0 0 0 0 5.854V8.44a.5.5 0 0 0 .146.353L5 13.647l.147.146L9.854 18.5l.146.147v-.049c.065.03.134.049.207.049h2.586a.5.5 0 0 0 .353-.854L9.854 14.5zm0-5-4-4a.487.487 0 0 0-.409-.144.515.515 0 0 0-.356.21.493.493 0 0 0-.089.288V8.44a.5.5 0 0 0 .147.353l9 9a.5.5 0 0 0 .853-.354v-2.585a.5.5 0 0 0-.146-.354l-5-5zm1-4a.5.5 0 0 0-.854.354V8.44a.5.5 0 0 0 .147.353l4 4a.5.5 0 0 0 .853-.354V9.854a.5.5 0 0 0-.146-.354l-4-4zm12.647 11.515a3.863 3.863 0 0 1-2.232-1.1l-4.708-4.707a.5.5 0 0 0-.854.354v6.585a.5.5 0 0 0 .5.5H23.5a.5.5 0 0 0 .5-.5v-.6c0-.276-.225-.497-.499-.532zm-5.394.032a.8.8 0 1 1 0-1.6.8.8 0 0 1 0 1.6zM.854 15.5a.5.5 0 0 0-.854.354v2.293a.5.5 0 0 0 .5.5h2.293c.222 0 .39-.135.462-.309a.493.493 0 0 0-.109-.545L.854 15.501zM5 14.647.854 10.5a.5.5 0 0 0-.854.353v2.586a.5.5 0 0 0 .146.353L4.854 18.5l.146.147h2.793a.5.5 0 0 0 .353-.854L5 14.647z" },
    figma: { color: "#F24E1E", d: "M15.852 8.981h-4.588V0h4.588c2.476 0 4.49 2.014 4.49 4.49s-2.014 4.491-4.49 4.491zM12.735 7.51h3.117c1.665 0 3.019-1.355 3.019-3.019s-1.355-3.019-3.019-3.019h-3.117V7.51zm0 1.471H8.148c-2.476 0-4.49-2.014-4.49-4.49S5.672 0 8.148 0h4.588v8.981zm-4.587-7.51c-1.665 0-3.019 1.355-3.019 3.019s1.354 3.02 3.019 3.02h3.117V1.471H8.148zm4.587 15.019H8.148c-2.476 0-4.49-2.014-4.49-4.49s2.014-4.49 4.49-4.49h4.588v8.98zM8.148 8.981c-1.665 0-3.019 1.355-3.019 3.019s1.355 3.019 3.019 3.019h3.117V8.981H8.148zM8.172 24c-2.489 0-4.515-2.014-4.515-4.49s2.014-4.49 4.49-4.49h4.588v4.441c0 2.503-2.047 4.539-4.563 4.539zm-.024-7.51a3.023 3.023 0 0 0-3.019 3.019c0 1.665 1.365 3.019 3.044 3.019 1.705 0 3.093-1.376 3.093-3.068v-2.97H8.148zm7.704 0h-.098c-2.476 0-4.49-2.014-4.49-4.49s2.014-4.49 4.49-4.49h.098c2.476 0 4.49 2.014 4.49 4.49s-2.014 4.49-4.49 4.49zm-.097-7.509c-1.665 0-3.019 1.355-3.019 3.019s1.355 3.019 3.019 3.019h.098c1.665 0 3.019-1.355 3.019-3.019s-1.355-3.019-3.019-3.019h-.098z" },
    vercel: { color: null, d: "m12 1.608 12 20.784H0Z" },
    supabase: { color: "#3FCF8E", d: "M11.9 1.036c-.015-.986-1.26-1.41-1.874-.637L.764 12.05C-.33 13.427.65 15.455 2.409 15.455h9.579l.113 7.51c.014.985 1.259 1.408 1.873.636l9.262-11.653c1.093-1.375.113-3.403-1.645-3.403h-9.642z" },
    stripe: { color: "#7A73FF", d: "M13.976 9.15c-2.172-.806-3.356-1.426-3.356-2.409 0-.831.683-1.305 1.901-1.305 2.227 0 4.515.858 6.09 1.631l.89-5.494C18.252.975 15.697 0 12.165 0 9.667 0 7.589.654 6.104 1.872 4.56 3.147 3.757 4.992 3.757 7.218c0 4.039 2.467 5.76 6.476 7.219 2.585.92 3.445 1.574 3.445 2.583 0 .98-.84 1.545-2.354 1.545-1.875 0-4.965-.921-6.99-2.109l-.9 5.555C5.175 22.99 8.385 24 11.714 24c2.641 0 4.843-.624 6.328-1.813 1.664-1.305 2.525-3.236 2.525-5.732 0-4.128-2.524-5.851-6.594-7.305h.003z" },
};

export type Tool = {
    id: ToolId;
    name: string;
    /** Its group in "Add a tool". */
    group: string;
    /** What it holds, in a few words. */
    holds: string;
    /** Who the owner signs in with. */
    company: string;
    /** What a project picks from it: "projects", "pages", "channels". */
    noun: string;
    /** What the agents may do with "Read" and with "Read and write". */
    read: string;
    write: string;
};

export const tools: Tool[] = [
    { id: "jira", name: "Jira", group: "Issues", holds: "Issues and sprints", company: "Atlassian", noun: "Jira projects", read: "Read issues, sprints and comments.", write: "Also create issues, move them and comment." },
    { id: "linear", name: "Linear", group: "Issues", holds: "Issues, cycles and projects", company: "Linear", noun: "Linear teams", read: "Read issues, cycles and comments.", write: "Also create issues, change their state and comment." },
    { id: "notion", name: "Notion", group: "Docs", holds: "Pages and databases", company: "Notion", noun: "pages", read: "Read pages and databases.", write: "Also edit pages and add rows." },
    { id: "confluence", name: "Confluence", group: "Docs", holds: "Spaces and pages", company: "Atlassian", noun: "spaces", read: "Read pages.", write: "Also edit pages and add new ones." },
    { id: "googledrive", name: "Google Drive", group: "Docs", holds: "Docs, Sheets and files", company: "Google", noun: "folders", read: "Read docs, sheets and files.", write: "Also edit them and add files." },
    { id: "slack", name: "Slack", group: "Chat", holds: "Channels and threads", company: "Slack", noun: "channels", read: "Read messages and threads.", write: "Also post and answer in threads." },
    { id: "sentry", name: "Sentry", group: "Errors and analytics", holds: "Errors and releases", company: "Sentry", noun: "Sentry projects", read: "Read errors, traces and releases.", write: "Also resolve and assign issues." },
    { id: "posthog", name: "PostHog", group: "Errors and analytics", holds: "Events, funnels and flags", company: "PostHog", noun: "PostHog projects", read: "Read events, insights and flags.", write: "Also change feature flags." },
    { id: "figma", name: "Figma", group: "Design", holds: "Files and comments", company: "Figma", noun: "Figma files", read: "Read frames, styles and comments.", write: "Also comment on files." },
    { id: "vercel", name: "Vercel", group: "Hosting and data", holds: "Deploys and logs", company: "Vercel", noun: "Vercel projects", read: "Read deploys and logs.", write: "Also deploy previews and roll back." },
    { id: "supabase", name: "Supabase", group: "Hosting and data", holds: "Tables, logs and functions", company: "Supabase", noun: "Supabase projects", read: "Read tables and logs.", write: "Also write rows and run migrations." },
    { id: "stripe", name: "Stripe", group: "Payments", holds: "Payments and subscriptions", company: "Stripe", noun: "modes", read: "Read payments, customers and subscriptions.", write: "Also refund and change subscriptions." },
];
export const toolById = new Map(tools.map((tool) => [tool.id, tool]));

/** One use of a tool by an agent: what it did, in which workspace, when. */
export type Use = { what: string; where: string; when: string };

export type Connection = {
    tool: ToolId;
    /** The place of the account this project uses: a Jira site, a Slack workspace. */
    place: string;
    /** Who the owner signed in as. */
    who: string;
    /** Everything the account has, and what this project picked from it. */
    all: string[];
    sees: string[];
    write: boolean;
    used: Use[];
    /** Why its sign in no longer works; absent while it works. */
    expired?: string;
};

export type Project = {
    id: string;
    name: string;
    color: string;
    /** Its name in the places it signs in to: lexenso.atlassian.net. */
    handle: string;
    /** Who the owner is there. */
    who: string;
    host: HostId;
    account: string;
    tools: Connection[];
};

/** A repository on GitHub. It is in one project at most; `world` is its name in the app's workspaces. */
export type Repo = { owner: string; name: string; title: string; world?: string; project: string | null };

export const projects: Project[] = [
    {
        id: "lexenso",
        name: "Lexenso",
        color: "#8FB8E8",
        handle: "lexenso",
        who: "Marc at Lexenso",
        host: "work",
        account: "Claude account a",
        tools: [
            {
                tool: "jira",
                place: "lexenso.atlassian.net",
                who: "Marc at Lexenso",
                all: ["Voice agent", "Console", "Operations", "Support", "People"],
                sees: ["Voice agent", "Console"],
                write: true,
                used: [
                    { what: "Read VOX-214", where: "Police Nationale glossary", when: "12 min ago" },
                    { what: "Moved VOX-209 to In review", where: "Voice agent call architecture", when: "1 h ago" },
                ],
            },
            {
                tool: "notion",
                place: "Lexenso workspace",
                who: "Marc at Lexenso",
                all: ["Engineering", "Product specs", "Customers", "Company wiki", "Hiring"],
                sees: ["Engineering", "Product specs"],
                write: false,
                used: [{ what: "Read Call flow v3", where: "Voice agent call architecture", when: "40 min ago" }],
            },
            {
                tool: "slack",
                place: "lexenso.slack.com",
                who: "Marc at Lexenso",
                all: ["#general", "#eng", "#voice-alerts", "#customers", "#random"],
                sees: ["#eng", "#voice-alerts"],
                write: true,
                used: [{ what: "Posted the load test results in #eng", where: "Scaleway auto scaling database", when: "2 h ago" }],
            },
            {
                tool: "sentry",
                place: "lexenso on sentry.io",
                who: "Marc at Lexenso",
                all: ["voice-agent", "console"],
                sees: ["voice-agent"],
                write: false,
                used: [{ what: "Read 3 new errors", where: "Voice agent call architecture", when: "Yesterday" }],
                expired: "Its sign in ended on 28 Nov. Agents cannot read errors until you sign in again.",
            },
        ],
    },
    {
        id: "blend",
        name: "Blend AI",
        color: "#E8B07A",
        handle: "blend-ai",
        who: "Marc at Blend AI",
        host: "home",
        account: "Claude account b",
        tools: [
            {
                tool: "linear",
                place: "linear.app/blend-ai",
                who: "Marc at Blend AI",
                all: ["Blend", "Site", "Growth"],
                sees: ["Blend", "Site"],
                write: true,
                used: [{ what: "Made BLD-88 from a bookmark", where: "Blend replacement", when: "3 h ago" }],
            },
            {
                tool: "notion",
                place: "Blend AI workspace",
                who: "Marc at Blend AI",
                all: ["Roadmap", "Model notes", "Launch plan", "Investors"],
                sees: ["Roadmap", "Model notes"],
                write: false,
                used: [{ what: "Read Model notes", where: "Blend replacement", when: "Yesterday" }],
            },
            {
                tool: "posthog",
                place: "Blend AI, EU cloud",
                who: "Marc at Blend AI",
                all: ["Blend app", "Site"],
                sees: ["Blend app"],
                write: false,
                used: [],
            },
            {
                tool: "stripe",
                place: "Blend AI",
                who: "Marc at Blend AI",
                all: ["Live mode", "Test mode"],
                sees: ["Test mode"],
                write: false,
                used: [],
            },
        ],
    },
    {
        id: "personal",
        name: "Personal",
        color: "#8CC7A1",
        handle: "marc",
        who: "Marc",
        host: "home",
        account: "Claude account b",
        tools: [
            {
                tool: "supabase",
                place: "FitFight organization",
                who: "Marc",
                all: ["fitfight", "fitfight-staging"],
                sees: ["fitfight", "fitfight-staging"],
                write: false,
                used: [{ what: "Read the standings table", where: "Standings tie-break", when: "25 min ago" }],
            },
            {
                tool: "figma",
                place: "Personal team",
                who: "Marc",
                all: ["FitFight app", "Bastion icons", "Pitlane"],
                sees: ["FitFight app", "Bastion icons"],
                write: false,
                used: [{ what: "Read the Tie badge frame", where: "Standings tie-break", when: "1 h ago" }],
            },
            {
                tool: "vercel",
                place: "Hobby team",
                who: "Marc",
                all: ["fitfight-web", "pitlane"],
                sees: ["pitlane"],
                write: true,
                used: [{ what: "Deployed a preview", where: "F1 realtime dashboard", when: "Yesterday" }],
            },
        ],
    },
];

export const repos: Repo[] = [
    { owner: "lexenso", name: "voice-agent", title: "Voice agent", world: "voice-agent", project: "lexenso" },
    { owner: "lexenso", name: "console", title: "Console", project: "lexenso" },
    { owner: "lexenso", name: "infra", title: "Infra", project: null },
    { owner: "blend-ai", name: "blend", title: "Blend", world: "blend", project: "blend" },
    { owner: "blend-ai", name: "site", title: "Site", project: "blend" },
    { owner: "marc", name: "fitfight", title: "FitFight", world: "fitfight", project: "personal" },
    { owner: "marc", name: "bastion", title: "Bastion", world: "bastion", project: "personal" },
    { owner: "marc", name: "pitlane", title: "Pitlane", world: "pitlane", project: "personal" },
    { owner: "marc", name: "dotfiles", title: "dotfiles", project: null },
];

/** A new connection's place, from the project's name in that tool. */
export function placeOf(tool: ToolId, project: Project): string {
    const at: Record<ToolId, string> = {
        jira: `${project.handle}.atlassian.net`,
        confluence: `${project.handle}.atlassian.net`,
        linear: `linear.app/${project.handle}`,
        notion: `${project.name} workspace`,
        googledrive: `${project.name} shared drive`,
        slack: `${project.handle}.slack.com`,
        sentry: `${project.handle} on sentry.io`,
        posthog: `${project.name}, EU cloud`,
        figma: `${project.name} team`,
        vercel: `${project.handle} team`,
        supabase: `${project.name} organization`,
        stripe: project.name,
    };
    return at[tool];
}

/** What a new connection offers to pick: the project's own repositories where the tool follows them, else what such an account usually holds. */
export function optionsOf(tool: ToolId, titles: string[], names: string[]): string[] {
    const fallback = titles.length ? titles : ["Main"];
    const at: Record<ToolId, string[]> = {
        jira: [...fallback, "Operations", "Support"],
        linear: [...fallback, "Design"],
        notion: ["Engineering", "Product specs", "Meeting notes", "Company wiki"],
        confluence: ["Engineering", "Product", "Support"],
        googledrive: ["Specs", "Designs", "Contracts", "Finance"],
        slack: ["#general", "#eng", "#alerts", "#releases", "#random"],
        sentry: names.length ? names : ["main"],
        posthog: fallback,
        figma: [...fallback, "Brand"],
        vercel: names.length ? names : ["main"],
        supabase: names.length ? names.flatMap((name) => [name, `${name}-staging`]) : ["main"],
        stripe: ["Live mode", "Test mode"],
    };
    return at[tool];
}

/** "a", "a and b", "a, b and c", "a, b and 2 more". */
export function and(items: string[]): string {
    if (items.length <= 1) return items[0] ?? "";
    if (items.length > 3) return `${items.slice(0, 2).join(", ")} and ${items.length - 2} more`;
    return `${items.slice(0, -1).join(", ")} and ${items.at(-1)}`;
}
