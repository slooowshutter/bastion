# Owner notes, bandwidth between the Macs, from 21 Nov 2026

Each message of the owner about bandwidth, word for word. Numbered bw-1, so that they do not collide with the notes of other workspaces. The design is in `docs/TODO.md` section 57.

## bw-1, 21 Nov 2026: how much data, and of what kind

> since we do have to stream everything rom remote to local computer how much data you think well send per second/minute and bandwidth necessary? waht data thype would we send?

Answer: under 1 Mbit/s with 8 agents at work. Measured on the owner's own Claude Code chats: a typical busy minute of one chat is 50 KB, a heavy one 450 KB, the worst one 11.6 MB. Images (screenshots in tool results) are 58% of all bytes and make every peak. The heavy kinds are the dev server preview through the port forward and the Simulator in Screen Sharing. The numbers are in `docs/TODO.md` section 57.1.

## bw-2, 21 Nov 2026: where the chats came from, and a page that shows the numbers

> how come we had 357 sessions with claude? qwhend? i alswasy use lcoal computer with conductor no?
>
> also add in the todo.md how much bndwidth or add it in a paplce wehre we record bandiwtch and show it tot he user we hsould hav those table we here we log all that stuff and show it for the user no? also cna show other similar metrics what do you think?

Answer: yes, all local. The chats are the Claude Code transcripts on the 16, the laptop (`~/.claude/projects`, which `~/.claude-b` links to), from 17 Jul to 21 Nov 2026, 651 of the 709 large ones from Conductor workspaces. Nothing went over the network: their size is what the chat stream will carry once the agents run on a host. The page and the other numbers are `docs/TODO.md` section 57.
