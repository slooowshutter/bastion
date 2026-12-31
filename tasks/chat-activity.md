# Chat activity and reasoning summaries

Extend CONTRACTS-5 §§5.1 and 6.2 and the A18, A19, A20 and A4661 presentation rules.

- Request automatic summaries for built-in Codex chats at process start when the account and project have no override. Leave custom providers, voice, probes, user files and the turn protocol alone. No retry on failure. Existing processes pick this up at their next start.
- Some agents start a thought and finish it with no displayable text. Once a later item arrives, an empty transient placeholder must no longer divide consecutive tools. Preserve the journal and let late text restore its row. Keep redaction, stored rows, approvals, answers and the existing visibility settings.
- On Mac show the incoming summary while it streams. Allow folding it during updates. Keep a preview and a visible disclosure for completed summaries. Explain missing text and never infer it from token counts. Align related activity, give live work a moving indicator and animate arrivals without moving the table, replaying history or flashing on each delta. Honor Motion and Reduce Motion.
- In the default Mac chat, count available reasoning summaries separately in folded activity. Each tool opens to labeled Input and Output, including Chief calls. Show the recorded arguments, available output, and a distinct waiting, missing, cut or hidden state as appropriate. Wrap text and allow expanding long results. Never run a tool to fetch output. Preserve Classic disclosures and terminal transcripts.
- Check the replay runner, grouped tools, late text, folding, redaction, empty events, settings, accessibility, narrow panes, animation and scrolling. Run affected gates and check the rendered chat. No migration or backfill.
