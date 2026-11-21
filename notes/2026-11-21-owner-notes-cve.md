# Owner notes, watching for CVEs and reviewing the projects folder, from 21 Nov 2026

Word for word, as PLAN.md section 7 asks. Numbered cve-1, so that they do not collide with the notes of other workspaces.

## cve-1, 21 Nov 2026: watch the CVEs, say it first, with the size of the fix (idea only, no build)

> we should monitor cves to tell you preventively that you have issues in your code and propose you an action and tell user estiate of line count on this change and impact
> add thsi in todo.md

Answer: `docs/TODO.md` section 54. The engine watches the lock files of each project against OSV.dev every hour, an agent checks if the code calls the part that has the hole, and each alert gives the fix, a range of lines it changes, and its impact. Nothing checks this repository for known holes today (`gate.sh` runs `cargo deny` for licenses only). "Still to do for this list" is now section 55.

## cve-2, 21 Nov 2026: the projects folder, a review of each project, big rocks and small rocks (idea only, no build)

> also we should recommend the user to share with the app the document when they generally put all their projectsand we can list them and propose to review them check for optimization security stuff like that bit and small rocks

Answer: `docs/TODO.md` section 55. "Set up this Mac" asks where the projects are, with a guess. The list and the free checks (known holes, no remote, old changes not committed, secrets) need no agent. The review is proposed for the projects with a commit in the last 90 days (30 of the owner's 169), and each finding is a big rock (a plan, the owner's yes) or a small rock (one draft PR). "Big and small rocks" is read as the jar of rocks, to confirm. "Still to do for this list" is now section 56.
