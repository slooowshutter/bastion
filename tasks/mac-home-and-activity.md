# Mac Home and chat activity

This extends CONTRACTS-22 §5–6 and the Mac chat presentation. Ordinary launches open Home on Overview before displaying the window. Existing terminals can reconnect behind Home without taking focus. Opening a terminal remains explicit. First-run Get Started and scripted launch targets keep their existing behavior.

Remember the last machine explicitly picked in the sidebar by host record ID in local defaults. Only restore it on a Home launch. With no valid choice, prefer a sole paired remote on that launch. Otherwise use the existing project and host order. A connection arriving late cannot replace a newer choice. No credentials, host order, workspace layouts or Home navigation history are stored by this choice.

The default Quiet design widens a standard left sidebar, respects customized widths, shows project icons, keeps line counts in help and accessibility text and reveals Archive on hover or via the existing menu. Increase the initial text size without overriding saved sizes. Classic keeps its previous presentation.

Quiet groups tools and intervening assistant activity up to the last call in a stretch of work. Keep final replies, approvals, recorded decisions, notices, active questions, and turn boundaries outside folds. Respect chat display settings. Each kind has a symbol and a concise label. A disclosure opens the recorded detail. Files use the existing verified file actions. No parsing or executing commands from chat. No changes to the protocol or host.

Verify launch and reconnection, remembered and missing hosts, sidebar placement and hover, chat grouping, toggles, keyboard and accessibility labels, and narrow layouts. Compare Mac fixture screenshots and run the Mac Swift gate.

## Workspace design previews

The five layouts at `testing-ui/app/preview/workspace` use the same sample conversation, workspace list and review data. The development picker switches between Studio, Focus, Ink, Split and Paper. It remembers the design and position locally. Drafts, test messages, archive actions and machine changes live only in browser memory. The preview has no engine connection and does not change native appearance preferences.

Verify the picker with click, drag, keyboard navigation, Escape and reload. Switch layouts with a draft and tool output open. Follow an edit to the file inspector. Check Home, Needs you and the archive action with a pointer and keyboard. Compare full windows and narrow drawers, including reduced motion. Check the three direct links with `show=dashboard:home`, `show=sidebar:workspaces` and `show=chat:tools`.

## Studio and Paper on Mac and iPhone

Use Studio for dark and Paper for light, following system appearance. Preserve custom Mac themes and Classic. On Home, put review actions and active agents before recent workspaces. Keep direct access to projects, connected sources, limits, servers, and the full agents page. On iPhone the dashboard stacks in reading order and tool disclosures work by touch. Keep approval, connection, and selected-workspace checks in the existing owners.

On the phone, a missing app host file may be restored from the device’s existing App Group copy only with its matching device keys and pinned host identities. Never replace an explicit empty file, unreadable file or pending pairing. A failure to read saved state must not erase the shared copy. The normal authenticated connection remains mandatory before receiving workspaces. Tailscale supplies connectivity. New devices still need a Mac-approved pairing.

Exercise both appearances and compact widths, verify the existing record and reconnect paths and the recovery boundary with real files. Build a local signed Mac bundle, check the installed signature and launch, and submit the signed iOS build to TestFlight only.
