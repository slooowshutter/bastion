# First chat in a new Mac workspace

Extend A911 and CONTRACTS-17 §4.3 for blank workspaces created from the
Sidebar, including groups, the Classic list, Add project and Home.
Keep Setup available while the host prepares the workspace. Once ready,
open one empty chat with the defaults of New chat. Center and focus its
composer without the starter buttons, chat strip or workspace stage.
Hide the tools and terminal groups without closing them or saving a new
layout. Explicit requests to open a group still work. Late Setup events
must preserve focus and the draft. On the first message show the usual
workspace, including its stage and the transcript above the composer.
If Setup holds a command waiting for the user's Return, leave Setup in
front and let the user open a chat.
Opening the chat sends no prompt and runs no setup command.

In the Sidebar layout, including Quiet, keep the Sidebar and review
sections fixed. No close, drag, maximize or generic add control on these
sections. Switching sections, resizing columns and toggling visibility
remain available. Once started, the chat group offers New chat and the
terminal group offers New terminal. Preserve file close and individual
terminal close. Keep the legacy Classic dock and its saved layouts.

Bind the request to the returned workspace, project, Mac and connection.
Only start it if that workspace is still selected, ready and has no chats.
Consume the request once. A failed setup, lost connection or change of
selection cancels it. On a refusal or uncertain reply, keep the workspace
and Setup available, report the failure and leave New chat available.

Ship with the Mac client. No migration or protocol change. Existing
workspaces, restored layouts, scripted creation and Home's reviewed first
message keep their current behavior. Verify both orders of the host event
and reply, repeated renders, focus, setup access, sending and cancellation
using the mounted Mac dock and the Swift gate.
