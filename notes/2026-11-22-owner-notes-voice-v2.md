# Owner notes, the voice agent version 2: charlot does everything, from 22 Nov 2026

Word for word, as PLAN.md section 7 asks. Numbered vv-1, so that they do not collide with the notes of other workspaces. The design is in `CONTRACTS-11.md`.

## vv-1, 22 Nov 2026: charlot makes the request to ElevenLabs, runs the tools, keeps every talk and every setting (design first)

> Voice agent, version 2: charlot does everything. Design it first and show me the plan before building anything.
>
> ## Where we are (merged into `develop` in PR #93, 22 Nov)
> - The voice agent works on my iPhone: I talk with music on and the phone locked, and it saves ideas. TestFlight build 202611221716.
> - Today the **iPhone** opens the live connection to ElevenLabs. Charlot only holds the API key, hands the phone a one-time signed URL (`start_voice`), and stores the ideas.
> - Read first: `CONTRACTS-10.md`, `docs/TODO.md` sections 59, 60 and 40.1, `deploy/voice-agent/agent.json` and `apply.sh`, `engine/work/src/voice.rs` and `ideas.rs`, and `apple/PhoneApp/Sources/PitwallPhoneUI/Voice/` and `Ideas/`.
> - charlot = my 14-inch MacBook Pro, the home Mac. Its host engine is `/opt/pitwall`, port 7433, reached with `ssh charlot`. My phone is paired to it.
>   - ElevenLabs agent `agent_7801m81m459qf3zs9tgme6a0jx8k`, voice Emma, LLM Claude Sonnet 5.5.
>   - The key is in `~/.elevenlabs-key` on this MacBook and in `/opt/pitwall/state/voice.json` on charlot.
>
> ## What I want (my decisions)
> 1. **Charlot makes the request to ElevenLabs, not the phone.** The phone is only mic + speaker + screen. It streams my voice to charlot over its existing connection to the engine. Charlot opens the ElevenLabs Agents WebSocket and relays the audio both ways. The engine already has `tokio-tungstenite`.
> 2. **Charlot runs the tools itself** (`save_idea`, `find_ideas`, `workspaces_status`), directly in its own database, not through the phone.
> 3. **Charlot stores every conversation**: the full transcript of every talk, not only the saved ideas. I want to see the past talks in the app. and those should be linked with key in the table
> 4. **Every setting lives on charlot**, including the music level ("Lower it a little / more / a lot", today saved only on the phone) and the agent's voice and speed. The app pulls the settings when it opens and writes any change back to charlot, so a new phone gets everything automatically. The phone still applies the music level to its own sound.
> 5. **Nothing breaks**: music keeps playing and lowers while someone talks, and the talk goes on with the phone locked.
>
> ## Before building
> - Measure the extra delay of phone → charlot → ElevenLabs on 4G over Tailscale. It may go through a relay. Tell me the numbers.
> - Decide what the phone shows when charlot can't be reached. By default charlot is always on.
> - Write the design as a contract update (CONTRACTS-10 or a new CONTRACTS-11) and a short plan, then show me before building.
>
> ## Not in scope
> Chief, PRs by voice, and `/opt` vs `~/.pitwall` (still undecided).
>
> ## How I work
> - Branch from `develop`; PRs go to `develop`.
> - **Ask me before merging or pushing to `staging`.** A push to `staging` builds TestFlight on GitHub.
> - Test against charlot's real engine before any TestFlight upload. Deploy with `deploy/deploy-host.sh charlot`.
> - Explain things simply, with a table or a vertical diagram, and keep messages short.

Answer: the design is `CONTRACTS-11.md` (part 11, cards E1101, A1101, A1102), not built yet. The voice sections of `docs/TODO.md` that he names as 59, 60 and 40.1 are 69 and 70 on the branch `claude/voice-agent-later` (not merged into `develop`), and 40.1 is the feedback part of section 40; `CONTRACTS-10.md` holds what version 1 built.

## vv-2, 22 Nov 2026: his answers to the design (keep v4 Turbo, resume past talks, the key can read voices)

> Two-sided effects, you say the phone sends about  twenty-five percent less data on 4G which just keeps sending the right data for the active function, right? What do you mean by this? Do you mean it just the speed or what do you, why would we have less data for the app to work? I don't understand. Yeah, I think it should be dimmed when, when the computer is not working. Yeah I like the type IDs that are kept and sent later. Is it automatic to send later whenever it's back on connection? Also or no? Or is it not It's fine for the speed. They need different voice model. We don't need the different voice model. That's totally fine. That's great for one talk at a time. That's really awesome. And yeah, the pass talk show on the phone, and that should be able to resume them, of course. That's that's a great idea. I think this is great. This is really, really great. And also Bastion yeah need to change my API key you said
> Also, um, let me look right now I'm on the API key of ElevenLabs so  I'm giving voices and I'm giving the read access Um, and so we has the voice. I just gave the voice read access. That's it. Save change. You should have it now. And  please  I'm I'm I think And so, my question but then after that we will be able to start the work.

Answer: the 25 % is the same sound sent in a smaller wrapping (raw bytes to charlot in place of text to ElevenLabs), not a change of speed or quality. Typed ideas are sent again by themselves when the connection is back (`IdeasStore.connected`, while the app is open). Kept `eleven_v4_turbo` and removed the speed setting (v4 has no speed control). Added Resume of a past talk as `CONTRACTS-11.md` 3.7: talks get parts, the host gives the earlier talk to the new conversation. Checked the key: it lists 22 voices, the same key is on charlot, and the previews play without a key. Points 2 to 6 of the first answer are taken as agreed.
