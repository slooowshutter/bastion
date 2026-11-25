# Owner notes, a side chat on highlighted text, from 25 Nov 2026

Word for word, as PLAN.md section 7 asks. Numbered sc-1, so that they do not collide with the notes of other workspaces. The design is in `docs/TODO.md` section 105.

## sc-1, 25 Nov 2026: highlight text in an answer, and a tiny chat about it on the side

> would be nice to hightlight text in answer and get tiny chat about this to side questions for details specifics without having to send in the chat

Answer: added as `docs/TODO.md` section 105, before "Still to do for this list", which moved from 104 to 106 (103 is PR #130). The owner selects words in an answer of the agent, clicks **Ask** (or ⌘L), and a small card opens next to them: the quote, a text box, and an answer that streams in, with more questions in the same card. The engine answers from a fork of the chat's own session, with the chat's model and no tools, like `/btw` of Claude Code, so it knows the whole chat, reads it from the prompt cache, and the agent of the chat sees nothing and keeps working. The passage keeps a tint and opens the card again. "Send to chat" puts the quote and a summary in the composer, not sent; "Keep" puts a line in the chat notepad (59.1). Tried on this Mac on 25 Nov: the Claude fork left the chat's session file unchanged (38 lines before and after), 5.2 s in all; Codex's `exec resume --ephemeral` wrote the side question into the chat's session (14 to 26 lines), so Codex needs a copy or a real fork. Read "hightlight" as "highlight". Idea only.
