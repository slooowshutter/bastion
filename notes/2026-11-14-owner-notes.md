# Notes of the owner, 14 Nov 2026

Word for word, as PLAN.md section 7 asks. The numbers go on from `2026-11-13-owner-notes.md` (note 62 is the last there).

## Note 63: a server that receives the activity log of the users (question, no build yet)

> is the coce built rn so you can build this on top?
>
> we need a server that cna receive activities log from the. users so we cna go in there and see what hapened more in details

Answer: not yet. Part 4 still has about 200 empty function bodies (123 in the engine, 77 in the app: tool hub, MCP, devices), and part 5 is open as PR #13. Nothing exists to send either: the app logs nothing, and the engine writes plain text to `state/pitwalld.log`. The log itself (clicks, one trace ID from the click to each program, JSON lines, the laptop's copy sent to the host) is designed in `docs/TODO.md` section 17, with no code. The server only receives what section 17 makes, so section 17 comes first. Three points with a proposed default for each: who the users are (default: the owner first, the owner's laptop sends to the home Mac as 17.4 says; other people later, the same lines to a public server), our own receiver or a service (default: our own, one route on the engine's existing `axum`, JSON lines for each user and day, read with `pitwall logs`; PostHog or Sentry is less code but the data leaves our machines), and when (default: 17.7 step 1, the engine only, now; the protocol change after parts 4 and 5 merge, because it touches `proto/`).

## Note 64: should we build the log server (question)

> should we build this?

Answer: yes for the log itself (`docs/TODO.md` section 17, steps 1 to 3), with the home Mac as the server: it is what the agents need to debug every later part, and the owner asked for it on 12 Nov (note 42). Not yet for a public server: no one else runs Pitwall, so it would receive nothing. It is the same receiver on a public machine, a small step once testers exist (part 8).

## Note 65: are the logs built already (question)

> dont we have the logs built already?

Answer: only a basic part. The engine writes about 217 log lines (errors and steps) as plain text to one file, `state/pitwalld.log`, through `tracing`. The app writes about 15 error lines to the macOS system log (`NSLog`, and one `Logger` in the port forward), not to a file. Missing, as section 17 designs: the clicks and screens, one trace ID from the click to each program, JSON lines that an agent can filter, a line for each program that the engine starts, the laptop's copy sent to the home Mac, `pitwall logs`, and the cleanup by age. Correction of note 63: the app does log, but only these few errors.

## Note 66: put the log server in the to-do list

> sure add it in the todo md pls

Answer: added as `docs/TODO.md` section 17.11, "A server that receives the logs of other people". The same lines and the same `pitwall logs` as our own log, sent by the app and each engine of other people to one small server of ours in the EU (`pitwall-collect`, on the engine's `axum`, no new dependency). A question at the first start (Off, Errors only, Everything; Errors only chosen in advance), "What was sent" and "Delete what was sent" in the settings, and "Mark a problem" that sends the last 30 minutes with a ref, like `tailscale bugreport`. 30 days kept, a cap for each install and day, no IP address, secrets masked on the machine and again at the server. What Tailscale, VS Code, Zed, Sentry and OpenTelemetry do is in a table, with sources. Seven points to confirm, each with a proposal. It comes after steps 1 to 3 of 17.7 and before the first person outside (part 8). "What exists today" in section 17 now has the counts of 14 Nov: the app does log about 15 errors, to the macOS system log only.
