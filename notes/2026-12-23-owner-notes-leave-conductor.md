# Owner notes, what stops the move away from Conductor, 23 Dec 2026

Word for word, as PLAN.md section 7 asks. Numbered lc-1 and on. Given in the workspace curitiba (branch
`curitiba/workspace-ux-and-sidebar-improvements`).

## lc-1, 23 Dec 2026: a click, the archive and the icons (with ten pictures of the app and of Conductor)

> eeeeeeh it's very annoying when i click on a workspace on the left why is it like this text keeps switching very low user experience. like come on you see how its just normally usable in conductor no? like i really dontnw anan use it in this state... i haven't used it much even i started worksapce a while ago but that was it... also i can't archive it which im like wtf... this ap really is super unsuable right now. aslo you see the projects on the left sidebar compared to conductor there is no icon... why? i really wanna correct the bad stuff from the app cause we've beeen coding it for close to a month but still not using it. we got to correct the things that make it unsusable for me so that i can move away from conductor.

Answer: a click shows the chat in one draw, in under a second (it changed for up to five seconds). Each workspace has an
archive box on its row and "Archive Workspace" in its menu. Each project has its icon, or its first letter. A new
workspace opens on its first chat, ready to type in.

## lc-2, 23 Dec 2026: the archive sheet (with a picture: two `.build/` folders, "Keep with the archive")

> archive dialog is weird why we have that?

Answer: it came from point B21 of the plan: show the files that git does not keep before the folder goes. In real use
it asked about build junk, and it opened with nothing to choose for 20 of 28 workspaces. Now a click archives at once and
keeps every file; the list offers "Undo" for 7 seconds, and the host hears of it only after that. Open: `.build` in the
folders that a build makes again (CONTRACTS-6.md section 14), and the words of CONTRACTS-6.md 7.3 and ARCHITECTURE.md
22.6, which still describe the question.

## lc-3, 27 Dec 2026: is it done, what is next, can it merge

> Um, okay, can you check, dude, because I have a couple other workspaces going on. Can you check if the work was still not done? Otherwise, let me know what's next. And then if we're ready to commit PR merge or not

Answer: nobody else did it. #216 (workspace moroni) also opens a new workspace on its first chat, and does it better, so
that part of this work went. #216 merged at 16:42; this work now stands on top of it, tested again in full. The new test
by hand found a crash of this work: archiving a workspace closed the app when the next one in the list had a chat (rows
drawn before their first layout). Fixed: the build before crashed in round 2 of 60, the new one did all 60. Next: his yes
to install, commit, open the PR and merge; then a release from `main`, the last one is of 17 Dec.
