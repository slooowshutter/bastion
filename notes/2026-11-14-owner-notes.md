# Notes of the owner, 14 Nov 2026

Word for word, as PLAN.md section 7 asks. The numbers go on from `2026-11-13-owner-notes.md` (note 62 is the last there).

## Note 63: Grok Bot in Pitwall, webhook first (idea only, no build)

> Grok Bot in Pitwall: webhook first, unofficial bridge later. Use Grok Bot (Marc's desktop assistant app) from inside Pitwall. Start with an official, supported route (e.g. webhook/routine triggers or an official API if one exists); an unofficial bridge (e.g. driving the app UI) only later and only if no supported route exists. Respect PLAN.md §6: never reuse a vendor login/session token.

Answer: added as `docs/TODO.md` section 29.1, under section 29. Official route first (a webhook, a routine trigger, or an official API if one exists). Driving the app is only if no supported route exists. PLAN.md section 6: never reuse a vendor login or a session token. On 12 Nov the app had no public API; a webhook was not checked on 14 Nov. Pointers in section 6 and at the start of section 29. Idea only, not started. "Still to do for this list" stays section 34.

## Note 64: Grok Bot's VM as a Pitwall machine (idea only, no build)

> Grok Bot's VM as a Pitwall machine. Grok Bot has its own persistent Linux VM ('the box'). Idea: install pitwalld (Linux build) on that VM so it becomes one more connected computer in Pitwall, alongside the 14" home Mac, the 16" Mac and the iPhone, and can run workloads there. Networking via Tailscale: Grok Bot offers a Tailscale connector that joins its VM to the user's tailnet so it reaches tailnet hosts by name. Open questions to note: whether the Grok Bot VM can be a full tailnet node reachable from the other devices (inbound) or only reach out; Linux build/packaging of pitwalld; auth/pairing of the VM as a machine without reusing vendor logins; what workloads make sense there (always-on jobs, scheduled/cron agents from section 15, CVE watch) vs on the home Mac; security of exposing it on the tailnet (ACLs/tags).

Answer: added as `docs/TODO.md` section 3.6, under section 3. One sentence in 3.1 points at it. The five open questions are listed there and left open. 15.9 point 15 asks whether a habit or the CVE watch runs on that VM; it does not change 15.9 point 2. Idea only, not started. "Still to do for this list" stays section 34. On 20 Nov this subsection was renumbered to 3.7, because the 15 Nov guest idea was also numbered 3.6, and that 15.9 item is now point 16.
