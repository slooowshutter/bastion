import type { ComponentType } from "react";
import Pitwall from "./v01-pitwall";
import SplitCenter from "./v02-split-center";
import CodeFirst from "./v03-code-first";
import ArcTabs from "./v04-arc-tabs";
import ZedMinimal from "./v05-zed-minimal";
import Tiling from "./v06-tiling";
import StatusBoard from "./v07-status-board";
import Inbox from "./v08-inbox";
import Document from "./v09-document";
import Paper from "./v10-paper";
import NativeMac from "./v11-native-mac";
import Glass from "./v12-glass";
import BottomDock from "./v13-bottom-dock";
import UnifiedTree from "./v14-unified-tree";
import FocusPeek from "./v15-focus-peek";
import Timeline from "./v16-timeline";
import ReviewDesk from "./v17-review-desk";
import PitWall from "./v18-pit-wall";
import DensePro from "./v19-dense-pro";
import Canvas from "./v20-canvas";

export type VariantEntry = { id: string; name: string; pitch: string; when: string; Component: ComponentType };

export const variants: VariantEntry[] = [
    { id: "v01", name: "Pitwall", pitch: "Conductor's three columns. Code opens as a tab next to the chats.", when: "Right when you want Conductor as it is, plus a real editor.", Component: Pitwall },
    { id: "v02", name: "Split Center", pitch: "Chat and code side by side in the middle. Terminal under both.", when: "Right when you read the code while the agent works.", Component: SplitCenter },
    { id: "v03", name: "Code First", pitch: "Cursor layout: big editor, agent chat on the right, workspaces in the activity bar.", when: "Right when you write code more than you chat.", Component: CodeFirst },
    { id: "v04", name: "Arc Sidebar", pitch: "Arc-style sidebar: organizations as spaces, workspaces as tabs, chats nested under them.", when: "Right when you jump between many workspaces.", Component: ArcTabs },
    { id: "v05", name: "Hairline", pitch: "Monochrome, hairline borders, no boxes, keyboard hints everywhere.", when: "Right when you want calm and speed.", Component: ZedMinimal },
    { id: "v06", name: "Tiling", pitch: "Tiled panes: two chats, the editor and the terminal at once, each tile with its machine.", when: "Right when two chats run in one workspace.", Component: Tiling },
    { id: "v07", name: "Status Board", pitch: "Workspaces as a board across the top. The open workspace fills the rest.", when: "Right when you lead many agents like a team.", Component: StatusBoard },
    { id: "v08", name: "Agent Inbox", pitch: "Workspaces as an inbox. Needs you comes first, with the last message of each agent.", when: "Right when agents ping you and you answer one by one.", Component: Inbox },
    { id: "v09", name: "Document", pitch: "The chat reads like a document. Edits sit inline as live code you can open.", when: "Right when you read what the agent did like a report.", Component: Document },
    { id: "v10", name: "Paper", pitch: "Light, warm paper and ink. Conductor's layout with air.", when: "Right for daytime and bright rooms.", Component: Paper },
    { id: "v11", name: "Native Mac", pitch: "A real macOS 26 app: source list, unified toolbar, inspector like Xcode.", when: "Right when it must feel like an Apple app.", Component: NativeMac },
    { id: "v12", name: "Liquid Glass", pitch: "Floating glass panels over a deep gradient. The composer is a floating pill.", when: "Right when you want it beautiful first.", Component: Glass },
    { id: "v13", name: "Bottom Dock", pitch: "Editor on top. Chats live in the bottom panel next to the terminal, like VS Code.", when: "Right when code is the main view but chats stay visible.", Component: BottomDock },
    { id: "v14", name: "One Tree", pitch: "One navigator: organization, workspace, chats and files in a single tree.", when: "Right when you think in one hierarchy.", Component: UnifiedTree },
    { id: "v15", name: "Focus", pitch: "Only the chat. Panels slide in from the edges. Code opens as a peek window.", when: "Right when the conversation is all you want to see.", Component: FocusPeek },
    { id: "v16", name: "Timeline", pitch: "Every agent action on a timeline. Pick a step to see the file at that step.", when: "Right when you check what the agent did, step by step.", Component: Timeline },
    { id: "v17", name: "Review Desk", pitch: "The diff is in the middle with chat comments inline, like a PR review.", when: "Right when the workspace is in review.", Component: ReviewDesk },
    { id: "v18", name: "Pit Wall", pitch: "F1 timing tower for workspaces, telemetry panels, dense data.", when: "Right when the name Pitwall should mean something.", Component: PitWall },
    { id: "v19", name: "Dense Pro", pitch: "JetBrains density: tool windows on every edge, everything visible at once.", when: "Right on a big screen for long sessions.", Component: DensePro },
    { id: "v20", name: "Canvas", pitch: "A spatial board: chats, files and terminals are cards with links between them.", when: "Right when you think visually.", Component: Canvas },
];
