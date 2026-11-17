# CC The HTTPS chain of part 4
Status: building
Part: 4   Writer: builder, then the lead's Opus writer, in this one folder

This folder already holds card E406 (the MCP client), built by a builder. It now builds more cards of `CONTRACTS-4.md` one after another, with no merge between them. Each round names its cards. For each card, in the order given:

1. Read `tasks/<ID>.md` (the card) and the contract sections it names. The card is your instruction for that card: its "You may change", its tests, its traps. Rule 2 of AGENTS.md applies to the union of the "You may change" lists of the cards of this round.
2. Build it until its tests pass: `scripts/gate.sh <ID> --rust`. The tests of E406 and of every card built before it here must still pass.
3. Write a short note for that card in `chain-notes/<ID>.md`: what you did, what you did not, what you are not sure of, and the last lines of its gate. Then go on.

If a card cannot pass because of a fault of the contract or of a card built before, fix the smallest thing that is clearly wrong, and say so in the note. Do not start sub-agents. One file per write, at most about 12 KB for each write. At the end, write the report: Done, Not done, Not sure, for each card.

## Round 1 (builder)

Build `E407`.
