# Notes of the owner, 15 Nov 2026

Word for word, as PLAN.md section 7 asks. The numbers go on from `2026-11-13-owner-notes.md` (note 62 is the last there).

## Note 63: computer use in a macOS guest, or a remote sandbox (idea only, no build)

> X post by @mdlahfir (Lahfir), 13 Nov 2026, https://x.com/mdlahfir/status/2121383886773264890 — text: "New in agent-desktop - sandboxes 📦 Your agents can now install, create, start, and drive their own macOS VM, or run in a remote Sandbox". It quotes his 31 Oct 2026 post https://x.com/mdlahfir/status/2116645005913915900: "if you're on a mac and want computer use without the agent touching your personal stuff, here's how i do it: run agent-desktop inside a macOS VM. Apple's Virtualization framework boots a full guest in a window, and the agent only sees what's inside it. you keep working on your [host]..."

Answer: added as `docs/TODO.md` section 3.6, under section 3. Agents on the 14-inch could do computer-use work inside a macOS guest (Apple's Virtualization framework, as the 31 Oct post describes it) or a remote sandbox, so they never touch the personal host session. Pitwall would stream and resume that sandbox from the other devices. The posts are quoted only as far as they were shared. Licence, price and what the remote Sandbox is are left open. PLAN.md section 6: a vendor login is not copied into the guest. One sentence in 3.1, and pointers in sections 6, 9 and 29. Idea only, not started. "Still to do for this list" is now section 35.

## Note 64: prompt to prod, only the owner sees it first (idea only, no build)

> X post by Marc Lou (@marclou), 14 Nov 2026, https://x.com/marclou/status/2121571094411067537 — full text: "I haven't touched localhost in month. I ask AI to make the feature only visible to me in production, so I can assess and iterate. If it's good, I release it to users, and ask the agent to set hourly/daily reminders to check logs and database to fix any issues. My AGENTS·md also has rules to force the agent to test everything. Now AI is so good, everything goes straight from prompt to prod."

Answer: added as `docs/TODO.md` section 34. Four steps: a feature on only for the owner on the live build, a release he approves that flips the flag for everyone, an hourly or daily check of logs and the database that opens a fix, and test rules the engine enforces before that release. `pitwalld` on the home Mac runs the work. The Swift app on the other devices streams it and resumes it. Nothing ships without him. No secrets in the logs (17.6). PLAN.md section 6: a vendor login is not reused to see the site as him. Pointers in 7.4, 12.4, 15.9 point 15, 17.6 and 30.2. Idea only, not started. "Still to do for this list" stays section 35, at the end.
