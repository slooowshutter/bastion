# Owner notes, the host pill and the list of devices, from 25 Nov 2026

Word for word, as PLAN.md section 7 asks. Numbered hp-1, so that they do not collide with the notes of other workspaces. The answer is in `docs/TODO.md` section 3.1, "Where the list opens".

## hp-1, 25 Nov

> do we have something in the desktop/iphone app that when the server/host is not joinable then we show it ? aso an option to click on the list generally shows greeen dot and 14 top right or mac 14 we should be abel to click on it and see the list of all devices connected on network!

Answer:

1. **A host that does not answer: yes, both apps show it.**
   - iPhone: a card "Can't reach <name>. Check that <name> is awake and on Tailscale." with "Try again", on Workspaces, a chat, a terminal and a new workspace. The dot of the pill top right turns grey (`hostMuted`).
   - Mac: after a few seconds, a notice "<name> does not answer. Check that Tailscale is connected on both Macs." The Machine item of the status bar (bottom left) turns red, and its terminal tabs say "offline".
2. **The pill top right of the iPhone ("● 14-inch") does nothing on a tap.** Its dot is the color of the machine, not its state: green does not mean "connected".
3. **The Mac has a list already:** a click on the Machine item of the status bar lists every Mac with its state, and "Open Machines settings" opens the Machines page.
4. **The list of every device (phones too, and who is connected now) is `docs/TODO.md` section 3.1, not started.** The engine has no command that lists its devices to an app: only `pitwall token list` on the host.
