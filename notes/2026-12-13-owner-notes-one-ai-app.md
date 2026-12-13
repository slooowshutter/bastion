# Owner notes, one main AI app, from 13 Dec 2026

Word for word, as PLAN.md section 7 asks. Numbered oa-1, so that they do not collide with the notes of other workspaces.

## oa-1, 13 Dec 2026: one main AI app, a better Siri

> the thing is that now i think of changing it to be ONE MAIN AI app to do any ai stuff. can build app in it with artifact, can give the ios app access to reminders, music, call, anythign and the agent would be able to do all that. so on my phone i can press the action button talk to voice agent (the goal is to make a better siri) that can do stuff (what apple allows me) on my phone, can start workspaces for coding, can also look at all my photos and find some that i request (this photo of my friend at the park in seattle), it can also be baking hemes, can do my grocereis can do ton of things like this. what do you think

Answer: yes, as "Chief everywhere", not a new app. The engine and Chief stay; coding becomes one skill among others. The phone adds device tools (reminders, music, photos, the Action button); charlot does the heavy work (its Photos library for people and places, Messages, a browser for groceries). One agent with tools and artifacts, no new page for each idea. Every send, call and payment asks first. A fast voice model in front, Claude Code behind (shape B, `docs/TODO.md` 5.8). Proposed first test: Action button, voice, Chief, three tools (a reminder, a new workspace, a photo search). Proposal only; not yet in `docs/TODO.md`, waiting for the owner's answer.

## oa-2, 13 Dec 2026: answers to the first proposal

> for my friens at the park i was thinking about just reindexing all my photos tbh. passing them in a model for OCR text, segmenation, face detection, image embedding label and object, all that stuf
>
> call text can also be prompted to the user so they confirm it. but yeah youre idea was right
>
> other apps have deep link but that's just to open them right?
>
> can't we have a vocal in accessibility to start it?
>
> wdym one agent not a new app? and wdym the phone just adds it's own tools? stills runs on charlot right?
>
> yeah charlot is signed in on icloud photos and messge
>
> yeah we have claude code but also the voice agent which isn't claude code
>
> why does it goes head on against apple opena i ang google?

Answer: an own photo index on charlot (Vision for OCR, labels, objects and faces; open image embeddings; the people names already set in Photos as the start for faces; GPS for places), with "Download Originals" to check. Calls and texts confirmed by the owner. Deep links mostly only open an app; Shortcuts run by name are the way to act in other apps. Vocal Shortcuts (Accessibility) and Back Tap can start Talk. The brain stays on charlot; through iCloud, charlot reaches reminders, calendar, contacts, notes, photos and iMessages itself, and the phone does only what must happen on it (calls, its music, location, alarms). The voice agent already hands work to Chief with `ask_chief` (part 30). Head-on: Apple, OpenAI and Google each build a voice assistant that acts on the phone, and Apple keeps the side button, "Hey Siri" and other apps' actions for itself; this matters only for a sale.

## oa-3, 13 Dec 2026: why "head on"

> 8 but why would they be against it? what is the issue? why is it head on against it? is it agains tos? you havent' pointed the issue just said they make the sam eproduct

Answer: "head on" meant only the same market, not that they object. Nothing here is against a ToS for the owner's own use. Points only if sold: Apple keeps the side button, "Hey Siri" and other apps' actions for Siri, and the name "Siri" is theirs; Anthropic's rule that each user signs in with their own account (or pays the API); faces of friends are biometric data under GDPR, exempt for household use only. One point for own use: grocery sites may forbid bots in their terms, so the account can be blocked.

## oa-4, 13 Dec 2026: agreed

> sick so we're good all points 1-7 pls add them to the todo

Answer: written as `docs/TODO.md` section 119 (117 and 118 are held by other workspaces), with the seven points in 119.1, the terms of oa-3 in 119.2, the first test in 119.3 and the cards in 119.4. One sentence in section 5 and one entry in 108 point at it.

## oa-5, 13 Dec 2026: which tools for the voice agent, which for Chief

> sick. im scared the voice agent isn't that good comapred to the chief. and idk what tools to give to the voice agent vs the chief. i think sometimes the voice agen tshould have some tools but some harder complex ones should be by chief only and the voice agent should talk to the chief. what do you think? how could i set that up? what logic to put? how to choose all that? was thinking read only for voice and read + write for chief. but then i feel some tools might be limited... idk tbh

Answer: split by speed and steps, not by read and write. The voice agent gets a tool only when it is one step, fast, and harmless or behind the engine's yes; everything else goes to Chief through `ask_chief`. Safety stays in the engine for both agents (part 30). One list of tools in the engine with two marks (voice, asks); Chief gets all of them. Each voice turn is logged (did it, handed to Chief, corrected), and tools move between the lists after a week. Proposal only, waiting for the owner's answer.

## oa-6, 13 Dec 2026: hundreds of tools, and swapping the voice agent

> this is smart though ther emight be hundreds of tools how do i do that for all...? also we might often swap voice agents. i was thinking since google realeased gemini live couple days ago we might use it. dont addgemini yet it's jus tfor fyi

Answer: marks on about fifteen groups, not on each tool; `asks` from the tools' own MCP annotations; speed measured by the engine; a new tool starts on Chief only. The voice agent keeps about 20 tools plus `ask_chief`; Chief loads tools on demand. The tools and marks live in the engine, so any voice agent gets the same list. Gemini is not added, as asked.

## oa-7, 13 Dec 2026: write it down

> yeah sure add it in the 119.5

Answer: `docs/TODO.md` 119.5, with oa-5 and oa-6. One sentence in 5.8.3 points at it.
