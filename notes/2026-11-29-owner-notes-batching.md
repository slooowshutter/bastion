# Owner notes, events arrive one by one when a long chat opens, from 29 Nov 2026

Word for word, as PLAN.md section 7 asks. Numbered bt-1, so that they do not collide with the notes of other workspaces. Findings: `.context/batching/` of the sun-valley-v1 workspace (engine.md, mac.md, phone.md, streams.md).

## bt-1, 29 Nov 2026: batch the events, everywhere in the app

> Hey, so you know, I think we send every small events, like tiny events by tiny events to the phones and to the computer. The thing is that when we have, for example, when I load a conversation, I have like a hundred or a thousand of tool calls. It loads, like, it loads them so, I mean, it's kind of slow but also fast because there's like five to ten messages or tool call per second. But then it does this for like, I don't know, like a minute. It's so annoying. We should do something. So like sometimes we can send batch, or I don't know what, we need to find something to optimize this. Can you use multiple sub-agents, like talk together, and then find a way to do all this? And for like everywhere in the app, not just, for example, the message, but like if there's other things. Yeah, that's one thing that I want to work on right now with you.

Answer given: four investigators (engine, Mac, phone, every other stream) found that the engine sends a 1,000-tool-call chat in about 50 ms and nothing on the wire waits per event. Both apps take one event per main-thread pass and rebuild the whole chat after each one: 20 to 34 s of main-thread work on a Mac, where one rebuild costs about 50 ms. Fix in the apps first, with no protocol change: hand the main thread every waiting event at once (`AsyncStream.batches()` in BastionKit), draw once per batch, cache each tool row. A batched wire message and a replay capped by bytes stay open for later.

## bt-2, 1 Dec 2026: merging to main, and the Mac app

> Okay, so what should I do then? Should I just merge this to develop, merge them to main? It will rebuild, make a new release, I download it and then I test it. Is that all I have to do?

> Yeah, but wait, I thought, like, all those things, the test flight and then the MacBook Pro and everything was done automatically when we make a new PR, no? When we make, sorry, yeah, when we merge to main, because I thought now there was, like, an automatic thing that used to, that does this, no, on GitHub. I don't know. Can you check?

> Why doesn't it update in other MacBook? Isn't there something that does that? I don't want to run deploy, build, Mac, whatever. I just want to update on my Mac normally. Normally.

> I mean, maybe the feature is not built, so maybe we should build it. But then for the first time, you can run deploy build app yourself if you want.

Answer given: a push to main builds TestFlight every time, and an engine release when engine files change (the 14 installs it itself). Nothing updates the Mac app (CONTRACTS-24.md left it out). The batching fix was merged with develop and installed on the MacBook by hand (`build-app.sh`, build c4104cf2de7c). Part 25, the Mac app updating itself (Sparkle, built, signed and notarized by GitHub on a push to main), is being designed.

## bt-3, 1 Dec 2026: build part 25

> go!

Answer given: part 25 started on the branch `sun-valley-v1/part-25-mac-updates`, with every default of `tasks/part25.md` section 4. Three builders at once (S2501, A2501, A2502). Found on the way: FitFight's `fastlane/Fastfile` (`revoke_stale_certificates`) deletes every certificate of the team before each TestFlight archive, the Developer ID included if Apple allows it; its last such run was 2 Nov, before the Developer ID existed (27 Nov).

## bt-4, 1 Dec 2026: the PRs

> what's the status of this branch workspace?

> ready to merge make pr commit and all?

> it's talking a while what's up

Answer given: part 25's trial release passed on GitHub (built, signed, notarized, stapled; three earlier tries got no Mac runner or failed on a duplicate certificate import, fixed). Develop had taken #169, which also holds a chat's rows until its replay is in; the batching branch was merged with it, keeping #169's hold and dropping its own copy. Two PRs to develop: the batching fix first, then part 25.
