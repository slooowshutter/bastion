# Owner notes, workspace groups, from 2 Dec 2026

Word for word, as PLAN.md section 7 asks. Numbered wg-1, so that they do not collide with the notes of other workspaces. What they answer is section 116 of `docs/TODO.md`.

## wg-1, 2 Dec 2026: group workspaces by theme

> we need to be able to group workspaces by themes/action/department/part of the system like if we re doing ui stuff we put in there if we're doing thigns connected we can make them in a group etc...

Answer: the Sidebar gets the owner's own groups (UI, Voice, Engine…), across every project, designed in testing-ui (`app/variants/v11-sidebar.tsx`, `v11-groups.ts`). Decisions and the build plan for the app are in 116.

## wg-2, 4 Dec 2026: how to add a workspace

> i like that though how do i. add a new workspace
> not folder, workspace

Answer: the Mac app has New workspace under Needs you; the web design did not, and its "+" made a group. The design now has New workspace under Needs you, and a "+" on each group that makes the workspace inside it (116.2).
