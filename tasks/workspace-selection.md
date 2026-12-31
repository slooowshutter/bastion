# Mac workspace selection

Extend CONTRACTS-22 §5 and CONTRACTS-30 §10.2. When only the selection or the place in front changes, keep the workspace and conversation rows mounted in the Sidebar and Classic list. Update the highlight, accessibility selection, archive button and footer. Keep the existing visit checks for menus and delayed replies. A change to the list or host, including a change to the visible folds or filter, must still rebuild it.

This ships with the Mac client. Chief still waits for the host to create a missing home or thread and shows the existing progress and failure notices. No change to protocol, storage, older hosts, chat subscriptions or review refreshes.

Selecting a workspace from Chief should show the destination directly. Close a pending or failed setup notice as before. Only the dock draws its chat tabs. Use the same host snapshot for all rows in a pass, including newly made chats awaiting their first listing. Preserve the order of workspaces and of chats within each one.

Reuse matching composer pickers while replacing the list, attachment controls and chat actions. A retained button cannot send to the next chat. Model, capability, account and theme changes still rebuild the pickers.

Verify row identity and accessibility through workspace, chat, Home and Chief selections. Exercise both layouts, a host change, creation, filters, folds, drag, archive and recent chat tests. Compare click through layout in the same offscreen window with small and large workspace lists. Use row identity for regression checks so machine load cannot decide the result.
