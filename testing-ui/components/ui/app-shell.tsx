"use client";
/* oxlint-disable react/only-export-components -- the shell ships its hooks, helpers and sample data in its one file, next to its components */

import {
  createContext,
  Fragment,
  use,
  useEffect,
  useId,
  useLayoutEffect,
  useMemo,
  useRef,
  useState,
  type CSSProperties,
  type DragEvent as ReactDragEvent,
  type KeyboardEvent as ReactKeyboardEvent,
  type PointerEvent as ReactPointerEvent,
  type ReactNode,
} from "react";
import { HugeiconsIcon, type IconSvgElement } from "@hugeicons/react";
import {
  Add01Icon,
  Analytics01Icon,
  Archive02Icon,
  ArrowDataTransferHorizontalIcon,
  ArrowDown01Icon,
  ArrowLeft01Icon,
  ArrowRight01Icon,
  ArrowUp01Icon,
  ArrowUpRight01Icon,
  BookOpen01Icon,
  Cancel01Icon,
  ChartLineData02Icon,
  CheckListIcon,
  ClipboardPasteIcon,
  Clock01Icon,
  ComputerIcon,
  ComputerTerminal01Icon,
  Copy01Icon,
  CreditCardIcon,
  DashboardSquare02Icon,
  Delete02Icon,
  DeleteColumnIcon,
  DeleteRowIcon,
  DollarCircleIcon,
  Download04Icon,
  EraserIcon,
  File01Icon,
  Folder01Icon,
  FolderAddIcon,
  FolderOpenIcon,
  Globe02Icon,
  GridTableIcon,
  GridViewIcon,
  HashtagIcon,
  Heading01Icon,
  Heading02Icon,
  Heading03Icon,
  HelpCircleIcon,
  ImageActualSizeIcon,
  InformationCircleIcon,
  InsertColumnLeftIcon,
  InsertColumnRightIcon,
  InsertRowDownIcon,
  InsertRowUpIcon,
  LanguageSkillIcon,
  Layers01Icon,
  LeftToRightListBulletIcon,
  LeftToRightListNumberIcon,
  Link01Icon,
  Logout01Icon,
  MailOpen01Icon,
  Maximize02Icon,
  Menu01Icon,
  Moon02Icon,
  MoreHorizontalIcon,
  NoteEditIcon,
  PaintBoardIcon,
  PencilEdit02Icon,
  PercentIcon,
  PinIcon,
  PinOffIcon,
  Plug01Icon,
  QuoteDownIcon,
  Redo02Icon,
  ScissorIcon,
  Search01Icon,
  Settings01Icon,
  Share08Icon,
  SidebarLeftIcon,
  SidebarRightIcon,
  Sorting01Icon,
  SortingAZ01Icon,
  SortingZA01Icon,
  SourceCodeIcon,
  SquareArrowUpRightIcon,
  Sun03Icon,
  TextBoldIcon,
  TextFontIcon,
  TextIcon,
  TextItalicIcon,
  TextSelectionIcon,
  TextStrikethroughIcon,
  TextUnderlineIcon,
  TextWrapIcon,
  Tick02Icon,
  Undo02Icon,
  UserAdd01Icon,
  UserGroupIcon,
  ViewIcon,
  WindowsNewIcon,
  ZoomInIcon,
  ZoomOutIcon,
} from "@hugeicons/core-free-icons";

/*
 * App Shell – the frame every affectUI screen sits in, in a single self-contained file.
 * A collapsible, resizable sidebar on the left (workspace, search, menu, projects or chats, what's new, getting
 * started and the account), the page in the middle (the scroll container – put any screen inside) and a resizable
 * work area on the right with tabs: New tabs with Tools and Suggested, your own tabs, and artifacts in shared viewers.
 * Two looks: inset (the page as a rounded panel on the gray page) and flat (edge to edge, split by hairlines).
 * Below 900px both sides become drawers. The shared loading and empty states (Spinner, Skeleton, Loading,
 * EmptyState) live here too, so every screen built on the shell looks and waits the same way.
 * The styles are injected below, so no extra files are needed.
 */

/* ======================================================================================================== */
/* Types                                                                                                    */
/* ======================================================================================================== */

/** An icon from Hugeicons, e.g. `import { Folder01Icon } from "@hugeicons/core-free-icons"` */
export type ShellIcon = IconSvgElement;

export type ShellNavItem = {
  label: string;
  /** A 16px Hugeicons icon before the label */
  icon?: ShellIcon;
  /** A small count after the label, e.g. unread items */
  count?: number;
};

export type ShellUser = {
  name: string;
  /** Picture URL (http, https or a data:image) – without it the account shows initials */
  avatar?: string;
  /** Shown under the name in the account menu – default: first name @ workspace .com */
  email?: string;
};

export type ShellChat = {
  id: string;
  title: string;
  /** The project (one of `projects`) it sits in – it shows inside that folder */
  project?: string;
  /** Listed under Pinned */
  pinned?: boolean;
  /** A dot and a heavier title until it's opened */
  unread?: boolean;
  /** A section of your own instead of Chats, e.g. "Research" */
  section?: string;
};

export type ShellGroup = {
  /** The small heading, e.g. "Tools" or "Pipelines" */
  label: string;
  /** Its items: labels, or { label, icon, count } */
  items: (string | ShellNavItem)[];
};

/** A size in px: what it starts at, and how far its edge can be dragged */
export type ShellSize = { default?: number; min?: number; max?: number };

/** A header across the whole app: the page's title (usually a BarTitle) and actions on its right */
export type ShellHeader = { title: ReactNode; actions?: ReactNode };

/** A row under Tools in a New tab */
export type WorkspaceTool = {
  id: string;
  label: string;
  icon?: ShellIcon;
  /** Shown as a key cap on the right, e.g. "⌘⇧B" – wire the keys up yourself */
  shortcut?: string;
};

/** A row under Suggested in a New tab */
export type WorkspaceSource = {
  id: string;
  title: string;
  /** The line under the title – where it lives, e.g. "notion.so" */
  source: string;
  /** A mark in the tile on the left – default: the first letter of the source */
  mark?: ReactNode;
  /** An artifact's file name: in a New tab it opens in that tab, in the shared viewers */
  artifact?: string;
};

/** A file or folder in a files artifact; a name without an extension is a folder */
export type ShellFile = {
  name: string;
  /** e.g. "24 KB" */
  size?: string;
  /** e.g. "Yesterday" or "Sep 12" */
  modified?: string;
  /** e.g. "PDF document" – default: from the extension */
  kind?: string;
  /** What a folder holds */
  files?: (string | ShellFile)[];
};

export type ShellCellFormat = "general" | "number" | "percent" | "currency";
export type ShellCellStyle = { bold?: boolean; format?: ShellCellFormat };

/** One gray block of an image placeholder, on a 120 × 80 grid */
export type ShellImageBlock = { x: number; y: number; w: number; h: number; /** 1 lightest – 3 darkest */ shade?: 1 | 2 | 3; round?: boolean };

/** What an artifact shows, by its kind – one of doc, table, code, image, files or preview */
export type ShellArtifact = {
  /** "yesterday" → "Updated yesterday" under the name */
  updated?: string;
  /** A page you write in like Word. Bullets starting with "[ ] " or "[x] " make a checklist; html (simple tags only) wins over the rest */
  doc?: { title: string; paragraphs?: string[]; bullets?: string[]; html?: string };
  /** Rows of strings, the first the header; a cell starting with = is a formula (SUM, AVERAGE, MIN, MAX, COUNT, IF, ROUND …) */
  table?: string[][];
  /** How the table looks: column widths in px and cell styles by "row:col" (0-based) */
  sheet?: { widths?: number[]; styles?: Record<string, ShellCellStyle> };
  /** Shown as is, in a monospace page with line numbers */
  code?: string;
  /** Gray blocks on a 120 × 80 grid – true for a default picture */
  image?: ShellImageBlock[] | boolean;
  /** A folder you browse like Finder */
  files?: (string | ShellFile)[];
  /** Your own node, shown as is */
  preview?: ReactNode;
};

/** A tab of the work area: your own content, or an artifact by file name */
export type WorkAreaTab =
  | {
      id: string;
      /** Its name – in the tab, its tooltip and "Close <title>" */
      title: string;
      /** What the tab shows instead of the title, e.g. "Brief / Summer launch" */
      label?: ReactNode;
      icon?: ShellIcon;
      /** A small count after the name */
      count?: number;
      content: ReactNode;
    }
  | {
      /** The artifact's file name – a key of `artifacts` */
      artifact: string;
      /** The line under its name, e.g. "notion.so" */
      from?: string;
      /** Its tab id – default: the file name */
      id?: string;
    };

/** What a New tab offers: its Tools, its Suggested, and what happens on a click */
export type WorkAreaNewTab = {
  tools?: WorkspaceTool[];
  sources?: WorkspaceSource[];
  onOpen?: (id: string) => void;
};

export type WorkAreaOptions = {
  /** Your own tabs and artifact tabs, in order */
  tabs?: WorkAreaTab[];
  /** Tab ids open at the start, and whenever the work area opens again after its last tab closed – "new" adds a New tab. Default: every tab, or one New tab */
  defaultTabs?: string[];
  /** Tab ids open at the very start, when that differs from defaultTabs */
  initialTabs?: string[];
  /** What each artifact shows, by file name */
  artifacts?: Record<string, ShellArtifact>;
  /** Called when an artifact's tab opens */
  onOpenArtifact?: (name: string) => void;
  /** Called with the whole artifact whenever it changes in its tab – save it here */
  onArtifactChange?: (name: string, artifact: ShellArtifact) => void;
  /** A New tab's Tools, Suggested and onOpen – or false for no + and no New tabs */
  newTab?: WorkAreaNewTab | false;
  /** Start folded away (default: open) – AppShell's defaultPanelOpen does the same */
  defaultOpen?: boolean;
};

/** An open tab of the work area */
export type WorkAreaOpenTab = {
  id: string;
  kind: "tab" | "artifact" | "new";
  /** The file name, for an artifact tab */
  artifact?: string;
  /** The line under an artifact's name */
  from?: string;
};

/** The work area's state – from useWorkArea(options), or useShellWorkArea() inside the page */
export type WorkArea = {
  readonly options: WorkAreaOptions;
  /** Open tabs, in order */
  readonly tabs: WorkAreaOpenTab[];
  /** The tab in front */
  readonly active: string | null;
  /** Whether the work area is open (not folded away) */
  readonly isOpen: boolean;
  /** Opens an artifact in its own tab (or brings its tab to the front) and unfolds the work area; from is the line under its name */
  open: (name: string, from?: string) => void;
  /** Brings a tab to the front by id (and unfolds the work area) */
  show: (id: string) => void;
  /** Opens a New tab */
  openNew: () => void;
  /** Closes a tab; closing the last one folds the work area away */
  close: (id: string) => void;
  /** An artifact with every change made in its tab */
  artifact: (name: string) => ShellArtifact | undefined;
  /** Replaces an artifact – the viewers call this on every edit */
  update: (name: string, artifact: ShellArtifact) => void;
  /** Folds the work area away (false) or brings it back (true) */
  setOpen: (open: boolean) => void;
};

export type AppShellProps = {
  /** The page shown next to the sidebar */
  children?: ReactNode;
  /** Label of the menu item, project or chat (title or id) that is open */
  active?: string;
  /** Called with the label of a menu item or project when it is clicked – and with "Settings", "Integrations" … from the menus */
  onNavigate?: (label: string) => void;
  /** Workspace name; its first letter becomes the logo */
  workspace?: string;
  /** Account at the bottom; without an avatar it shows initials */
  user?: ShellUser;
  /** Menu items, each { label, icon } */
  nav?: ShellNavItem[];
  /** Project list under the menu */
  projects?: string[];
  /** Lists under the menu instead of Projects, e.g. Tools or Pipelines */
  groups?: ShellGroup[];
  /** Chats in the sidebar – projects become folders that hold their chats; the rest under Pinned and Chats */
  chats?: ShellChat[];
  /** Called when a chat is clicked (default: onNavigate with its title) */
  onOpenChat?: (chat: ShellChat) => void;
  /** Called with every chat after a rename, pin, move, archive or drag */
  onChatsChange?: (chats: ShellChat[]) => void;
  /** Sidebar width in px – drag its edge between min and max, double-click it for the default */
  sidebarWidth?: ShellSize;
  /** Start with the sidebar folded to a rail of icons */
  defaultSidebarCollapsed?: boolean;
  /** A header across the whole app: sidebar toggle and search, the page's title and actions, the work area's tabs */
  header?: ShellHeader | false;
  /**
   * Replaces the workspace switcher at the top of the sidebar, e.g. a "‹ Settings" back button (give it the class
   * ui-as-sidetop for the switcher's look). The collapse toggle stays on its right; folded to a rail, the slot hides
   */
  sidebarTop?: ReactNode;
  /** The cards at the bottom of the sidebar – what's new and Getting started; false hides both */
  sideCards?: boolean;
  /** The work area on the right: its options, or the result of useWorkArea(options) */
  workArea?: WorkAreaOptions | WorkArea;
  /** Plain content for the work area – it becomes its one tab, named by panelTitle */
  panel?: ReactNode;
  /** Name of the work area – its tablist, its open / close buttons and a plain panel's tab */
  panelTitle?: string;
  /** What the tab of a plain panel shows instead of panelTitle */
  panelHeading?: ReactNode;
  /** false: start with the work area folded away – its icon waits in the top right corner */
  defaultPanelOpen?: boolean;
  /** Width of the work area in px; on apps wider than 1440px the default and the max grow in proportion */
  panelWidth?: ShellSize;
  /** inset: the page as a rounded panel on the gray page · flat: edge to edge. Default: data-shell on an ancestor, else inset */
  layout?: "inset" | "flat";
  /** Called with menu actions that aren't pages: "Log out", "Invite people", "Language" (value), "Appearance" (value), "Changelog" … */
  onAction?: (action: string, value?: string) => void;
  /** Extra class on the root */
  className?: string;
};

/* ======================================================================================================== */
/* Small helpers                                                                                            */
/* ======================================================================================================== */

const cx = (...c: (string | false | null | undefined)[]) => c.filter(Boolean).join(" ");
const clamp = (n: number, lo: number, hi: number) => Math.min(hi, Math.max(lo, n));
const initials = (name: string) =>
  name
    .trim()
    .split(/\s+/)
    .slice(0, 2)
    .map((p) => p[0]?.toUpperCase() ?? "")
    .join("") || "?";
/** Only pictures we can trust: http(s) and inline images */
const safeSrc = (src?: string) => (src && /^(https?:|data:image\/)/i.test(src.trim()) ? src : undefined);
const isMac = () => typeof navigator !== "undefined" && /Mac|iPhone|iPad/.test(navigator.platform || navigator.userAgent);

/** A Hugeicons icon, decorative */
function Ico({ icon, size = 16, className, stroke = 1.5 }: { icon: ShellIcon; size?: number; className?: string; stroke?: number }) {
  return <HugeiconsIcon icon={icon} size={size} strokeWidth={stroke} className={className} aria-hidden="true" focusable="false" />;
}

/**
 * Scrolls one box just enough to show an element inside it – never the boxes around it, so a tab or a cell coming
 * to the front can't pull the page or a clipped drawer sideways. `inset` keeps it clear of sticky headers.
 */
function reveal(el: Element | null | undefined, box: HTMLElement | null | undefined, inset = { top: 0, left: 0 }) {
  if (!el || !box) return;
  const e = el.getBoundingClientRect();
  const b = box.getBoundingClientRect();
  const left = b.left + inset.left;
  const top = b.top + inset.top;
  if (e.left < left) box.scrollLeft -= left - e.left;
  else if (e.right > b.right) box.scrollLeft += Math.min(e.right - b.right, e.left - left);
  if (e.top < top) box.scrollTop -= top - e.top;
  else if (e.bottom > b.bottom) box.scrollTop += Math.min(e.bottom - b.bottom, e.top - top);
}

/** Labels a button for screen readers and shows a quiet tooltip on hover (through title) */
const tip = (label: string) => ({ "aria-label": label, title: label });

/* ======================================================================================================== */
/* Menu – the App Shell's menu: icons, checks, shortcuts, dividers, submenus, keyboard                     */
/* ======================================================================================================== */

export type ShellMenuItem = {
  label: string;
  /** A 15px glyph before the label */
  icon?: ShellIcon;
  /** A second, quieter line */
  description?: string;
  /** A shortcut on the right, e.g. "⌘C" – shown only */
  shortcut?: string;
  /** Makes it a choice: a check when true */
  checked?: boolean;
  /** Red, for what can't be undone */
  danger?: boolean;
  /** Shown, but can't be picked */
  disabled?: boolean;
  /** A line above this item */
  divider?: boolean;
  /** Items that open to the side on hover, → or Enter */
  submenu?: ShellMenuItem[];
  /** Stay open after the pick */
  keepOpen?: boolean;
  onSelect?: () => void;
};

export type ShellMenuAnchor = HTMLElement | { x: number; y: number };

export type ShellMenuProps = {
  items: ShellMenuItem[];
  /** Where it opens: under (or beside) an element, or at a point – a context menu */
  anchor: ShellMenuAnchor | null;
  /** Called when it should close – after a pick, Escape, Tab or a click outside. The focus goes back to the anchor on a pick or Escape */
  onClose: (reason: "pick" | "escape" | "outside" | "tab") => void;
  /** Names the menu for screen readers */
  label?: string;
  /** Anything above the items, e.g. who is signed in */
  header?: ReactNode;
  side?: "bottom" | "top" | "right";
  align?: "start" | "end";
  /** The menu's width in px – by default it fits its items */
  width?: number;
  /** Where the focus starts: the first item (keyboard), the last, or the menu itself (pointer) */
  focus?: "first" | "last" | "menu";
  className?: string;
};

/** The App Shell's menu, in the top layer: pass an anchor to open it, null to close it */
export function ShellMenu({ items, anchor, onClose, label, header, side = "bottom", align = "start", width, focus = "first", className }: ShellMenuProps) {
  const panel = useRef<HTMLDivElement>(null);
  const uid = useId();
  const open = anchor != null;
  const anchorRef = useRef(anchor);
  const closeRef = useRef(onClose);
  useLayoutEffect(() => {
    anchorRef.current = anchor;
    closeRef.current = onClose;
  });

  useLayoutEffect(() => {
    const el = panel.current;
    if (!open || !el) return;
    showLayer(el);
    const update = () => {
      const a = anchorRef.current;
      if (!a) return;
      const r = a instanceof HTMLElement ? a.getBoundingClientRect() : new DOMRect(a.x, a.y, 0, 0);
      placePanel(el, r, a instanceof HTMLElement ? side : "bottom", align, a instanceof HTMLElement ? 6 : 2);
    };
    update();
    window.addEventListener("resize", update);
    window.addEventListener("scroll", update, true);
    return () => {
      window.removeEventListener("resize", update);
      window.removeEventListener("scroll", update, true);
      hideLayer(el);
    };
  }, [open, side, align]);

  // A press outside closes it
  useEffect(() => {
    if (!open) return;
    const down = (e: PointerEvent) => {
      const t = e.target as Node;
      if (panel.current?.contains(t)) return;
      if (document.getElementById(`${uid}-sub`)?.contains(t)) return;
      const a = anchorRef.current;
      if (a instanceof HTMLElement && a.contains(t)) return;
      closeRef.current("outside");
    };
    document.addEventListener("pointerdown", down, true);
    return () => document.removeEventListener("pointerdown", down, true);
  }, [open, uid]);

  if (!open) return null;
  const done = (reason: "pick" | "escape" | "tab") => {
    const a = anchorRef.current;
    closeRef.current(reason);
    if ((reason === "pick" || reason === "escape") && a instanceof HTMLElement) {
      requestAnimationFrame(() => {
        const at = document.activeElement;
        if (a.isConnected && (!at || at === document.body || panel.current?.contains(at) || !at.isConnected)) a.focus({ preventScroll: true });
      });
    }
  };
  return (
    <div ref={panel} className={cx("ui-as-solo ui-as__menu", className)} popover="manual" style={width ? { width } : undefined} data-side={side}>
      {header}
      <MenuList id={`${uid}-list`} subId={`${uid}-sub`} items={items} label={label} focus={focus} onDone={done} />
    </div>
  );
}

function MenuList({
  id,
  subId,
  items,
  label,
  focus,
  onDone,
  onBack,
}: {
  id: string;
  subId: string;
  items: ShellMenuItem[];
  label?: string;
  focus: "first" | "last" | "menu";
  onDone: (reason: "pick" | "escape" | "tab") => void;
  onBack?: () => void;
}) {
  const list = useRef<HTMLDivElement>(null);
  const [sub, setSub] = useState<{ index: number; focus: boolean } | null>(null);
  const timer = useRef(0);
  const typed = useRef({ text: "", at: 0 });
  const nested = useId();

  useEffect(() => {
    const el = list.current;
    if (!el) return;
    const rows = rowsOf(el);
    if (focus === "menu") el.focus({ preventScroll: true });
    else (focus === "last" ? rows[rows.length - 1] : rows[0])?.focus({ preventScroll: true });
    return () => window.clearTimeout(timer.current);
  }, []); // eslint-disable-line react-hooks/exhaustive-deps

  const activate = (i: number, keyboard: boolean) => {
    const item = items[i];
    if (!item || item.disabled) return;
    if (item.submenu) return setSub({ index: i, focus: keyboard });
    item.onSelect?.();
    if (!item.keepOpen) onDone("pick");
  };

  const onKeyDown = (e: ReactKeyboardEvent<HTMLDivElement>) => {
    if (e.target !== list.current && (e.target as HTMLElement).parentElement !== list.current) return;
    const rows = rowsOf(list.current);
    const at = rows.indexOf(document.activeElement as HTMLElement);
    const index = at >= 0 ? Number(rows[at].dataset.index) : -1;
    const stop = () => {
      e.preventDefault();
      e.stopPropagation();
    };
    const go = (i: number) => {
      stop();
      setSub(null);
      if (rows.length) rows[(i + rows.length) % rows.length].focus({ preventScroll: true });
    };
    switch (e.key) {
      case "ArrowDown":
        return go(at + 1);
      case "ArrowUp":
        return go(at < 0 ? -1 : at - 1);
      case "Home":
        return go(0);
      case "End":
        return go(-1);
      case "ArrowRight":
        if (items[index]?.submenu) {
          stop();
          setSub({ index, focus: true });
        }
        return;
      case "ArrowLeft":
        if (onBack) {
          stop();
          onBack();
        }
        return;
      case "Escape":
        stop();
        return onBack ? onBack() : onDone("escape");
      case "Enter":
      case " ":
        stop();
        return activate(index, true);
      case "Tab":
        e.preventDefault();
        return onDone("tab");
      default:
        if (e.key.length === 1 && !e.metaKey && !e.ctrlKey && !e.altKey) {
          stop();
          const now = Date.now();
          typed.current.text = now - typed.current.at > 700 ? e.key : typed.current.text + e.key;
          typed.current.at = now;
          const q = typed.current.text.toLowerCase();
          const from = q.length === 1 ? at + 1 : Math.max(at, 0);
          for (let k = 0; k < rows.length; k++) {
            const row = rows[(from + k) % rows.length];
            if ((items[Number(row.dataset.index)]?.label ?? "").toLowerCase().startsWith(q)) return row.focus({ preventScroll: true });
          }
        }
    }
  };

  const subItems = sub ? items[sub.index]?.submenu : undefined;
  return (
    <>
      <div
        ref={list}
        id={id}
        className="ui-as__menu-list"
        role="menu"
        aria-label={label}
        aria-orientation="vertical"
        tabIndex={-1}
        onKeyDown={onKeyDown}
        onPointerLeave={() => window.clearTimeout(timer.current)}
      >
        {items.map((item, i) => {
          const choice = item.checked !== undefined && !item.submenu;
          const isOpen = sub?.index === i;
          return (
            <Fragment key={`${i}-${item.label}`}>
              {item.divider && i > 0 && <span className="ui-as__menu-sep" role="separator" />}
              <div
                className="ui-as__menu-item"
                role={choice ? "menuitemradio" : "menuitem"}
                tabIndex={-1}
                data-index={i}
                aria-checked={choice ? Boolean(item.checked) : undefined}
                aria-disabled={item.disabled || undefined}
                aria-haspopup={item.submenu ? "menu" : undefined}
                aria-expanded={item.submenu ? isOpen : undefined}
                data-danger={item.danger || undefined}
                data-open={isOpen || undefined}
                data-rich={item.description ? "" : undefined}
                onPointerDown={(e) => e.preventDefault()}
                onPointerMove={(e) => {
                  const row = e.currentTarget;
                  if (item.disabled) return;
                  if (document.activeElement !== row) row.focus({ preventScroll: true });
                  window.clearTimeout(timer.current);
                  if (item.submenu && !isOpen) timer.current = window.setTimeout(() => setSub({ index: i, focus: false }), 110);
                  else if (!item.submenu && sub) timer.current = window.setTimeout(() => setSub(null), 200);
                }}
                onClick={(e) => activate(i, e.detail === 0)}
              >
                <span className="ui-as__menu-icon" aria-hidden="true">
                  {item.icon && <Ico icon={item.icon} size={15} />}
                </span>
                <span className="ui-as__menu-label">
                  <span className="ui-as__menu-text">{item.label}</span>
                  {item.description && <span className="ui-as__menu-desc">{item.description}</span>}
                </span>
                {item.shortcut && <kbd className="ui-as__menu-kbd">{item.shortcut}</kbd>}
                {item.submenu && <Ico icon={ArrowRight01Icon} size={13} className="ui-as__menu-more" />}
                {choice && <span className="ui-as__menu-check">{item.checked && <Ico icon={Tick02Icon} size={14} stroke={1.8} />}</span>}
              </div>
            </Fragment>
          );
        })}
      </div>
      {sub && subItems && (
        <SubMenu
          id={subId}
          nestedId={nested}
          row={() => list.current?.querySelector<HTMLElement>(`:scope > [data-index="${sub.index}"]`) ?? null}
          items={subItems}
          label={items[sub.index]?.label}
          focus={sub.focus}
          onEnter={() => window.clearTimeout(timer.current)}
          onBack={() => {
            const i = sub.index;
            setSub(null);
            list.current?.querySelector<HTMLElement>(`:scope > [data-index="${i}"]`)?.focus({ preventScroll: true });
          }}
          onDone={onDone}
        />
      )}
    </>
  );
}

function SubMenu({
  id,
  nestedId,
  row,
  items,
  label,
  focus,
  onEnter,
  onBack,
  onDone,
}: {
  id: string;
  nestedId: string;
  row: () => HTMLElement | null;
  items: ShellMenuItem[];
  label?: string;
  focus: boolean;
  onEnter: () => void;
  onBack: () => void;
  onDone: (reason: "pick" | "escape" | "tab") => void;
}) {
  const panel = useRef<HTMLDivElement>(null);
  useLayoutEffect(() => {
    const el = panel.current;
    if (!el) return;
    showLayer(el);
    const r = row()?.getBoundingClientRect();
    if (r) placePanel(el, new DOMRect(r.left - 5, r.top - 5, r.width + 10, r.height + 10), "right", "start", 2);
    return () => hideLayer(el);
  }, []); // eslint-disable-line react-hooks/exhaustive-deps
  return (
    <div ref={panel} id={id} className="ui-as-solo ui-as__menu" data-sub="" popover="manual" onPointerEnter={onEnter}>
      <MenuList id={`${id}-list`} subId={`${nestedId}-sub`} items={items} label={label} focus={focus ? "first" : "menu"} onDone={onDone} onBack={onBack} />
    </div>
  );
}

const rowsOf = (menu: Element | null) => (menu ? [...menu.querySelectorAll<HTMLElement>(':scope > [role^="menuitem"]:not([aria-disabled="true"])')] : []);

function showLayer(el: HTMLElement) {
  if ("showPopover" in el && !el.matches(":popover-open")) el.showPopover();
}
function hideLayer(el: HTMLElement) {
  if ("hidePopover" in el && el.isConnected && el.matches(":popover-open")) el.hidePopover();
}

/** Puts a fixed panel next to a rectangle, on the side with room, inside the window */
function placePanel(el: HTMLElement, r: DOMRect, side: "top" | "bottom" | "right", align: "start" | "end", gap: number) {
  const pad = 8;
  const vw = document.documentElement.clientWidth || window.innerWidth;
  const vh = window.innerHeight;
  el.style.maxHeight = "";
  const w = el.offsetWidth;
  const h = el.offsetHeight;
  let top: number;
  let left: number;
  let s: string = side;
  if (side === "right") {
    left = r.right + gap;
    if (left + w > vw - pad) {
      left = r.left - gap - w;
      s = "left";
    }
    if (left < pad) {
      left = clamp(r.left + 16, pad, vw - pad - w);
      top = r.bottom;
      s = "bottom";
    } else top = r.top;
    if (top + h > vh - pad) top = Math.max(pad, vh - pad - h);
  } else {
    const below = vh - r.bottom - gap - pad;
    const above = r.top - gap - pad;
    const want = side === "top" ? above : below;
    const other = side === "top" ? below : above;
    s = want < h && other > want ? (side === "top" ? "bottom" : "top") : side;
    const room = s === "bottom" ? below : above;
    const fit = Math.min(h, Math.max(120, room));
    top = s === "bottom" ? r.bottom + gap : r.top - gap - fit;
    left = align === "start" ? r.left : r.right - w;
    left = clamp(left, pad, vw - pad - w);
    if (h > fit) el.style.maxHeight = `${fit}px`;
  }
  el.style.top = `${Math.round(top)}px`;
  el.style.left = `${Math.round(left)}px`;
  el.dataset.side = s;
}

/** Open / close state for one menu and the props for its trigger */
function useMenu() {
  const [state, setState] = useState<{ anchor: ShellMenuAnchor; focus: "first" | "last" | "menu" } | null>(null);
  return {
    anchor: state?.anchor ?? null,
    focus: state?.focus ?? "first",
    isOpen: state != null,
    openAt: (anchor: ShellMenuAnchor, focus: "first" | "last" | "menu" = "first") => setState({ anchor, focus }),
    close: () => setState(null),
    /** Toggle from a click: a pointer focuses the menu, Enter or Space the first item */
    toggle: (e: { currentTarget: HTMLElement; detail: number }) => {
      const t = e.currentTarget;
      const focus = e.detail ? "menu" : "first";
      setState((s) => (s ? null : { anchor: t, focus }));
    },
  };
}

/* ======================================================================================================== */
/* Spinner, Skeleton, Loading, EmptyState                                                                    */
/* ======================================================================================================== */

export type SpinnerProps = {
  /** Size in px (default 14) */
  size?: number;
  /** Announced as a status ("Saving"); without it the spinner is silent next to text that says what happens */
  label?: string;
  className?: string;
};

/** One spinner for every screen – an arc on a faint ring, in the text color */
export function Spinner({ size = 14, label, className }: SpinnerProps) {
  return (
    <>
      <style href="ui-app-shell" precedence="default">
        {css}
      </style>
      <span
        className={cx("ui-as-spinner", className)}
        role={label ? "status" : undefined}
        aria-label={label}
        aria-hidden={label ? undefined : true}
        style={{ width: size, height: size }}
      >
        <svg viewBox="0 0 16 16" width={size} height={size} fill="none" aria-hidden="true">
          <circle cx="8" cy="8" r="6.25" stroke="currentColor" strokeWidth="1.5" opacity="0.18" />
          <path d="M8 1.75a6.25 6.25 0 0 1 6.25 6.25" stroke="currentColor" strokeWidth="1.5" strokeLinecap="round" />
        </svg>
      </span>
    </>
  );
}

export type SkeletonProps = {
  /** Width – a number in px or any CSS length (default 100%) */
  width?: number | string;
  /** Height in px (default 12 – one line of 13px text) */
  height?: number | string;
  /** Corner radius in px (default 4; height / 2 makes a pill or a circle) */
  radius?: number | string;
  className?: string;
  style?: CSSProperties;
};

/** A gray bar or shape a soft sheen sweeps across – the size of the text or shape it stands in for */
export function Skeleton({ width = "100%", height = 12, radius = 4, className, style }: SkeletonProps) {
  return (
    <>
      <style href="ui-app-shell" precedence="default">
        {css}
      </style>
      <span className={cx("ui-as-solo ui-as-skel", className)} aria-hidden="true" style={{ width, height, borderRadius: radius, ...style }} />
    </>
  );
}

export type LoadingProps = {
  /** Announced while it shows (default "Loading") */
  label?: string;
  className?: string;
  style?: CSSProperties;
  /** The skeletons of one area, inside the real grid or list class */
  children?: ReactNode;
};

/** Wraps the skeletons of one area – a status that fades in after 150ms, so a fast load never flashes */
export function Loading({ label = "Loading", className, style, children }: LoadingProps) {
  return (
    <>
      <style href="ui-app-shell" precedence="default">
        {css}
      </style>
      <div className={cx("ui-as-loading", className)} role="status" aria-busy="true" aria-label={label} style={style}>
        {children}
      </div>
    </>
  );
}

export type EmptyStateProps = {
  title: ReactNode;
  /** One line on how to fill it */
  text?: ReactNode;
  /** An optional button: { label, onClick, icon? } or your own node */
  action?: { label: string; onClick: () => void; icon?: ShellIcon } | ReactNode;
  /** The glyph in the tile (default: a document) */
  icon?: ShellIcon;
  /** More room around it – for a whole page or a tall panel */
  tall?: boolean;
  /** Without the frame, when it's the page's only content */
  bare?: boolean;
  className?: string;
};

/** What a list or page shows when there's nothing in it: an icon tile, a title, one line and an optional button */
export function EmptyState({ title, text, action, icon = File01Icon, tall, bare, className }: EmptyStateProps) {
  const isAction = (a: unknown): a is { label: string; onClick: () => void; icon?: ShellIcon } =>
    typeof a === "object" && a !== null && "label" in a && "onClick" in a && typeof (a as { onClick: unknown }).onClick === "function";
  return (
    <>
      <style href="ui-app-shell" precedence="default">
        {css}
      </style>
      <div className={cx("ui-as-solo ui-as-empty", className)} data-tall={tall || undefined} data-bare={bare || undefined}>
        <span className="ui-as-empty__tile" aria-hidden="true">
          <Ico icon={icon} size={16} />
        </span>
        <p className="ui-as-empty__title">{title}</p>
        {text && <p className="ui-as-empty__text">{text}</p>}
        {action != null &&
          (isAction(action) ? (
            <button type="button" className="ui-as-empty__btn" onClick={action.onClick}>
              {action.icon && <Ico icon={action.icon} size={14} />}
              {action.label}
            </button>
          ) : (
            <div className="ui-as-empty__action">{action as ReactNode}</div>
          ))}
      </div>
    </>
  );
}

/* ======================================================================================================== */
/* BarTitle – the page's title in the header                                                                */
/* ======================================================================================================== */

export type BarTitleProps = {
  /** The page's name */
  children: ReactNode;
  /** A 16px glyph before the name */
  icon?: ShellIcon;
  /** A quieter part before the name, e.g. the project: "Q3 Campaign / " */
  prefix?: ReactNode;
  /** With items, the title is a button with a chevron that opens this menu (rename, share …) */
  menu?: ShellMenuItem[];
  /** Called on a click when there's no menu */
  onClick?: () => void;
  className?: string;
};

/** The page's title in the header: one line, a chevron when it opens a menu */
export function BarTitle({ children, icon, prefix, menu, onClick, className }: BarTitleProps) {
  const m = useMenu();
  const interactive = Boolean(menu?.length || onClick);
  const body = (
    <>
      {icon && <Ico icon={icon} size={16} className="ui-as-bartitle__icon" />}
      {prefix && <span className="ui-as-bartitle__prefix">{prefix}</span>}
      <span className="ui-as-bartitle__text" dir="auto">
        {children}
      </span>
      {menu?.length ? <Ico icon={ArrowDown01Icon} size={13} className="ui-as-bartitle__chev" /> : null}
    </>
  );
  return (
    <>
      <style href="ui-app-shell" precedence="default">
        {css}
      </style>
      {interactive ? (
        <button
          type="button"
          className={cx("ui-as-solo ui-as-bartitle", className)}
          data-button=""
          aria-haspopup={menu?.length ? "menu" : undefined}
          aria-expanded={menu?.length ? m.isOpen : undefined}
          onClick={(e) => (menu?.length ? m.toggle(e) : onClick?.())}
        >
          {body}
        </button>
      ) : (
        <h1 className={cx("ui-as-solo ui-as-bartitle", className)}>{body}</h1>
      )}
      {menu?.length ? <ShellMenu items={menu} anchor={m.anchor} focus={m.focus} onClose={m.close} label={typeof children === "string" ? children : undefined} /> : null}
    </>
  );
}

/* ======================================================================================================== */
/* Artifacts: kinds, glyphs, chips                                                                          */
/* ======================================================================================================== */

export type ArtifactKind = "doc" | "sheet" | "code" | "image" | "folder" | "pdf" | "preview" | "file";

const ext = (name: string) => (/\.([a-z0-9]+)$/i.exec(name)?.[1] ?? "").toLowerCase();

/** The kind of an artifact: from its content, else from its file name */
export function artifactKind(name: string, artifact?: ShellArtifact): ArtifactKind {
  if (artifact?.doc) return "doc";
  if (artifact?.table) return "sheet";
  if (artifact?.code != null) return "code";
  if (artifact?.image) return "image";
  if (artifact?.files) return "folder";
  if (artifact?.preview) return "preview";
  const e = ext(name);
  if (!e) return "folder";
  if (["md", "txt", "doc", "docx", "rtf", "pages", "note"].includes(e)) return "doc";
  if (["csv", "xls", "xlsx", "numbers", "tsv"].includes(e)) return "sheet";
  if (["png", "jpg", "jpeg", "gif", "webp", "svg", "heic", "fig"].includes(e)) return "image";
  if (e === "pdf") return "pdf";
  if (["ts", "tsx", "js", "jsx", "json", "py", "rb", "go", "rs", "css", "html", "sh", "yml", "yaml", "sql", "swift", "kt", "java", "c", "cpp", "h", "toml", "xml"].includes(e)) return "code";
  return "file";
}

/** A small colored file glyph by kind – the same in tabs, chips, lists and headers */
export function ArtifactGlyph({ kind, size = 16 }: { kind: ArtifactKind; size?: number }) {
  const s = size;
  return (
    <svg className="ui-as-glyph" data-kind={kind} viewBox="0 0 16 16" width={s} height={s} fill="none" aria-hidden="true">
      {kind === "folder" ? (
        <>
          <path d="M1.75 4.25c0-.83.67-1.5 1.5-1.5h2.8c.4 0 .78.16 1.06.44l.88.88c.14.14.33.22.53.22h4.23c.83 0 1.5.67 1.5 1.5v6.46c0 .83-.67 1.5-1.5 1.5H3.25c-.83 0-1.5-.67-1.5-1.5Z" fill="var(--g-fill)" />
          <path d="M1.75 6.25h12.5" stroke="var(--g-ink)" strokeOpacity=".35" strokeWidth="1" />
        </>
      ) : kind === "image" ? (
        <>
          <rect x="1.75" y="2.75" width="12.5" height="10.5" rx="2" fill="var(--g-fill)" />
          <circle cx="5.5" cy="6.25" r="1.25" fill="var(--g-ink)" />
          <path d="m2.5 12 3.6-3.4c.4-.38 1-.38 1.4 0L9.5 10.5l1.4-1.3c.4-.37 1-.37 1.4 0L14 10.8" stroke="var(--g-ink)" strokeWidth="1.2" strokeLinejoin="round" />
        </>
      ) : (
        <>
          <path d="M3.25 2.25c0-.55.45-1 1-1h5.1l3.4 3.4v9.1c0 .55-.45 1-1 1h-7.5c-.55 0-1-.45-1-1Z" fill="var(--g-fill)" />
          <path d="M9.25 1.25v2.5c0 .55.45 1 1 1h2.5" fill="var(--g-fold)" />
          {kind === "sheet" && <path d="M5.25 7.25h5.5v4.5h-5.5zM5.25 9.5h5.5M8 7.25v4.5" stroke="var(--g-ink)" strokeWidth="1" />}
          {kind === "doc" && <path d="M5.5 7.5h5M5.5 9.5h5M5.5 11.5h3" stroke="var(--g-ink)" strokeWidth="1.1" strokeLinecap="round" />}
          {kind === "code" && <path d="M6.6 7.4 5.1 9l1.5 1.6M9.4 7.4 10.9 9l-1.5 1.6" stroke="var(--g-ink)" strokeWidth="1.1" strokeLinecap="round" strokeLinejoin="round" />}
          {kind === "pdf" && <path d="M5.25 9.75h5.5M5.25 11.5h3.5M5.25 7.75h2" stroke="var(--g-ink)" strokeWidth="1.1" strokeLinecap="round" />}
          {(kind === "file" || kind === "preview") && <path d="M5.5 8.5h5M5.5 10.5h3.5" stroke="var(--g-ink)" strokeWidth="1.1" strokeLinecap="round" />}
        </>
      )}
    </svg>
  );
}

export type ArtifactChipsProps = {
  /** File names, e.g. ["q3-launch-budget.csv", "brand-guide.md"] */
  names: string[];
  /** Called with the name of the chip that was clicked – e.g. useShellWorkArea()?.open */
  onOpen: (name: string) => void;
  /** Contents by file name, so a chip's glyph follows what it really is */
  artifacts?: Record<string, ShellArtifact>;
  className?: string;
};

/** Artifacts as soft gray file chips with a glyph by type – e.g. a task's or a message's files */
export function ArtifactChips({ names, onOpen, artifacts, className }: ArtifactChipsProps) {
  const wa = use(WorkAreaContext);
  return (
    <>
      <style href="ui-app-shell" precedence="default">
        {css}
      </style>
      <ul className={cx("ui-as-solo ui-as-chips", className)} aria-label="Files">
        {names.map((name) => (
          <li key={name}>
            <button type="button" className="ui-as-chip" title={`Open ${name}`} onClick={() => onOpen(name)}>
              <ArtifactGlyph kind={artifactKind(name, artifacts?.[name] ?? wa?.artifact(name))} size={14} />
              <span className="ui-as-chip__name" dir="auto">
                {name}
              </span>
            </button>
          </li>
        ))}
      </ul>
    </>
  );
}

/* ======================================================================================================== */
/* Work area state                                                                                          */
/* ======================================================================================================== */

const WORK_AREA = Symbol.for("ui-app-shell.work-area");
const WorkAreaContext = createContext<WorkArea | null>(null);
const isWorkArea = (x: unknown): x is WorkArea => typeof x === "object" && x !== null && (x as Record<symbol, unknown>)[WORK_AREA] === true;

type WAState = { tabs: WorkAreaOpenTab[]; active: string | null; open: boolean | undefined; edits: Record<string, ShellArtifact>; seq: number };

const tabId = (t: WorkAreaTab) => ("artifact" in t ? (t.id ?? t.artifact) : t.id);

function tabsFor(ids: string[] | undefined, options: WorkAreaOptions, seq: number): { tabs: WorkAreaOpenTab[]; seq: number } {
  const own = options.tabs ?? [];
  const list = ids ?? (own.length ? own.map(tabId) : options.newTab === false ? [] : ["new"]);
  const tabs: WorkAreaOpenTab[] = [];
  for (const id of list) {
    if (id === "new" || id.startsWith("new:")) {
      if (options.newTab === false) continue;
      seq += 1;
      tabs.push({ id: `new:${seq}`, kind: "new" });
      continue;
    }
    const t = own.find((x) => tabId(x) === id);
    if (t && "artifact" in t) tabs.push({ id, kind: "artifact", artifact: t.artifact, from: t.from });
    else if (t) tabs.push({ id, kind: "tab" });
    else if (options.artifacts?.[id]) tabs.push({ id, kind: "artifact", artifact: id });
  }
  return { tabs, seq };
}

/**
 * The work area's state in your screen – which tabs are open, the one in front, and every change to an artifact,
 * kept by file name while the screen lives. Pass the result to AppShell's workArea; inside the page
 * useShellWorkArea() returns the same.
 */
export function useWorkArea(options: WorkAreaOptions = {}): WorkArea {
  const opts = useRef(options);
  useLayoutEffect(() => {
    opts.current = options;
  });
  const [state, setState] = useState<WAState>(() => {
    const { tabs, seq } = tabsFor(options.initialTabs ?? options.defaultTabs, options, 0);
    return { tabs, active: tabs[0]?.id ?? null, open: options.defaultOpen, edits: {}, seq };
  });

  return useMemo<WorkArea>(() => {
    const o = () => opts.current;
    const reopen = (s: WAState): WAState => {
      if (s.tabs.length) return { ...s, open: true };
      const { tabs, seq } = tabsFor(o().defaultTabs, o(), s.seq);
      return { ...s, tabs, active: tabs[0]?.id ?? null, seq, open: true };
    };
    const api: WorkArea & { [WORK_AREA]: true; openState: boolean | undefined } = {
      [WORK_AREA]: true,
      openState: state.open,
      options,
      tabs: state.tabs,
      active: state.active,
      isOpen: state.open ?? true,
      open: (name, from) => {
        o().onOpenArtifact?.(name);
        setState((s0) => {
          const s = s0.tabs.length ? s0 : { ...s0, tabs: [], active: null };
          const found = s.tabs.find((t) => t.kind === "artifact" && t.artifact === name);
          if (found) return { ...s, open: true, active: found.id, tabs: from ? s.tabs.map((t) => (t === found ? { ...t, from } : t)) : s.tabs };
          const own = (o().tabs ?? []).find((t) => "artifact" in t && t.artifact === name) as { from?: string } | undefined;
          const tab: WorkAreaOpenTab = { id: name, kind: "artifact", artifact: name, from: from ?? own?.from };
          const at = s.tabs.findIndex((t) => t.id === s.active);
          const tabs = [...s.tabs];
          tabs.splice(at < 0 ? tabs.length : at + 1, 0, tab);
          return { ...s, tabs, active: tab.id, open: true };
        });
      },
      show: (id) =>
        setState((s) => {
          if (s.tabs.some((t) => t.id === id)) return { ...s, active: id, open: true };
          const { tabs, seq } = tabsFor([id], o(), s.seq);
          if (!tabs.length) return reopen(s);
          return { ...s, tabs: [...s.tabs, ...tabs], active: tabs[0].id, seq, open: true };
        }),
      openNew: () =>
        setState((s) => {
          if (o().newTab === false) return reopen(s);
          const seq = s.seq + 1;
          const tab: WorkAreaOpenTab = { id: `new:${seq}`, kind: "new" };
          return { ...s, tabs: [...s.tabs, tab], active: tab.id, seq, open: true };
        }),
      close: (id) =>
        setState((s) => {
          const i = s.tabs.findIndex((t) => t.id === id);
          if (i < 0) return s;
          const tabs = s.tabs.filter((t) => t.id !== id);
          const active = s.active === id ? (tabs[Math.min(i, tabs.length - 1)]?.id ?? null) : s.active;
          return { ...s, tabs, active, open: tabs.length ? s.open : false };
        }),
      artifact: (name) => state.edits[name] ?? o().artifacts?.[name],
      update: (name, artifact) => {
        setState((s) => ({ ...s, edits: { ...s.edits, [name]: artifact } }));
        o().onArtifactChange?.(name, artifact);
      },
      setOpen: (open) => setState((s) => (open ? reopen(s) : { ...s, open: false })),
    };
    return api;
  }, [state, options]);
}

/** Inside the page: the shell's work area (open artifacts, show tabs) – null outside an AppShell with a work area */
export function useShellWorkArea(): WorkArea | null {
  return use(WorkAreaContext);
}

/** Replaces one tab (a New tab) with an artifact, in place */
function replaceWith(wa: WorkArea, tabId: string, name: string, from?: string) {
  const internal = wa as WorkArea & { replace?: (id: string, name: string, from?: string) => void };
  if (internal.replace) return internal.replace(tabId, name, from);
  wa.close(tabId);
  wa.open(name, from);
}

/* ======================================================================================================== */
/* WorkspacePanel – a New tab: address field, Tools and Suggested                                          */
/* ======================================================================================================== */

export type WorkspacePanelProps = {
  /** Rows under Tools (default: Terminal, Browser, Notes) */
  tools?: WorkspaceTool[];
  /** Rows under Suggested */
  sources?: WorkspaceSource[];
  /** A tool or a suggestion was clicked – or Enter in the address field with what was typed */
  onOpen?: (id: string) => void;
  /** A suggestion with an artifact was clicked (a New tab opens it in place) */
  onOpenArtifact?: (name: string, from: string) => void;
  className?: string;
};

export const defaultTools: WorkspaceTool[] = [
  { id: "terminal", label: "Terminal", icon: ComputerTerminal01Icon, shortcut: "⌃`" },
  { id: "browser", label: "Browser", icon: Globe02Icon, shortcut: "⌘⇧B" },
  { id: "notes", label: "Notes", icon: NoteEditIcon, shortcut: "⌘⇧N" },
];

/** The start of a New tab: an address field, Tools and Suggested – usable on its own too */
export function WorkspacePanel({ tools = defaultTools, sources = [], onOpen, onOpenArtifact, className }: WorkspacePanelProps) {
  const [q, setQ] = useState("");
  const [menuFor, setMenuFor] = useState<string | null>(null);
  const m = useMenu();
  const uid = useId();
  const query = q.trim().toLowerCase();
  const shownTools = query ? tools.filter((t) => t.label.toLowerCase().includes(query)) : tools;
  const shownSources = query ? sources.filter((s) => `${s.title} ${s.source}`.toLowerCase().includes(query)) : sources;
  const pick = (s: WorkspaceSource) => {
    if (s.artifact && onOpenArtifact) onOpenArtifact(s.artifact, s.source);
    else onOpen?.(s.id);
  };
  const tool = tools.find((t) => t.id === menuFor);
  return (
    <>
      <style href="ui-app-shell" precedence="default">
        {css}
      </style>
      <div className={cx("ui-as-solo ui-as-wp", className)}>
        <label className="ui-as-wp__field">
          <Ico icon={Search01Icon} size={14} />
          <input
            type="text"
            value={q}
            placeholder="Search or enter URL"
            aria-label="Search or enter URL"
            spellCheck={false}
            onChange={(e) => setQ(e.target.value)}
            onKeyDown={(e) => {
              if (e.key === "Escape" && q) {
                e.preventDefault();
                setQ("");
              }
              if (e.key !== "Enter" || !query) return;
              e.preventDefault();
              if (shownSources.length === 1 && !shownTools.length) pick(shownSources[0]);
              else if (shownTools.length === 1 && !shownSources.length) onOpen?.(shownTools[0].id);
              else onOpen?.(q.trim());
            }}
          />
        </label>
        {shownTools.length > 0 && (
          <section className="ui-as-wp__section" aria-labelledby={`${uid}-tools`}>
            <h3 id={`${uid}-tools`} className="ui-as-wp__head">
              Tools
            </h3>
            <div className="ui-as-wp__card">
              {shownTools.map((t) => (
                <div key={t.id} className="ui-as-wp__row" data-menu={menuFor === t.id || undefined}>
                  <button type="button" className="ui-as-wp__main" onClick={() => onOpen?.(t.id)}>
                    <span className="ui-as-wp__tile" aria-hidden="true">
                      <Ico icon={t.icon ?? ComputerTerminal01Icon} size={15} />
                    </span>
                    <span className="ui-as-wp__label">{t.label}</span>
                    {t.shortcut && <kbd className="ui-as-wp__kbd">{t.shortcut}</kbd>}
                  </button>
                  <button
                    type="button"
                    className="ui-as-wp__more"
                    aria-label={`More for ${t.label}`}
                    aria-haspopup="menu"
                    aria-expanded={menuFor === t.id}
                    onClick={(e) => {
                      setMenuFor(t.id);
                      m.toggle(e);
                    }}
                  >
                    <Ico icon={MoreHorizontalIcon} size={15} />
                  </button>
                </div>
              ))}
            </div>
          </section>
        )}
        {shownSources.length > 0 && (
          <section className="ui-as-wp__section" aria-labelledby={`${uid}-sources`}>
            <h3 id={`${uid}-sources`} className="ui-as-wp__head">
              Suggested
            </h3>
            <div className="ui-as-wp__card">
              {shownSources.map((s) => (
                <button key={s.id} type="button" className="ui-as-wp__row ui-as-wp__source" onClick={() => pick(s)}>
                  <span className="ui-as-wp__tile ui-as-wp__mark" aria-hidden="true">
                    {s.mark ?? (s.source.replace(/^www\./, "")[0] ?? "?").toUpperCase()}
                  </span>
                  <span className="ui-as-wp__text">
                    <span className="ui-as-wp__label" dir="auto">
                      {s.title}
                    </span>
                    <span className="ui-as-wp__sub" dir="auto">
                      {s.source}
                    </span>
                  </span>
                  <span className="ui-as-wp__go" aria-hidden="true">
                    {s.artifact && onOpenArtifact ? <ArtifactGlyph kind={artifactKind(s.artifact)} size={14} /> : <Ico icon={ArrowUpRight01Icon} size={14} />}
                  </span>
                </button>
              ))}
            </div>
          </section>
        )}
        {!shownTools.length && !shownSources.length && (
          <p className="ui-as-wp__none">
            Nothing matches “{q.trim()}” – press Enter to open it.
          </p>
        )}
      </div>
      <ShellMenu
        anchor={m.anchor}
        focus={m.focus}
        onClose={() => {
          m.close();
          setMenuFor(null);
        }}
        label={tool ? `More for ${tool.label}` : undefined}
        align="end"
        items={
          tool
            ? [
                { label: `Open ${tool.label}`, icon: tool.icon ?? ComputerTerminal01Icon, shortcut: tool.shortcut, onSelect: () => onOpen?.(tool.id) },
                { label: "Open in new window", icon: WindowsNewIcon, onSelect: () => onOpen?.(`${tool.id}:window`) },
                { label: "Pin to sidebar", icon: PinIcon, divider: true, onSelect: () => onOpen?.(`${tool.id}:pin`) },
              ]
            : []
        }
      />
    </>
  );
}

/* ======================================================================================================== */
/* Sample content – the official preview's suggestions and artifacts, for demos and screens               */
/* ======================================================================================================== */

/** The four suggestions of the official preview – three open sample artifacts */
export const sampleSources: WorkspaceSource[] = [
  { id: "geo", title: "GEO: Generative Engine Optimization", source: "arxiv.org" },
  { id: "tokens", title: "Design tokens – naming guide", source: "notion.so", artifact: "design-tokens-naming.md" },
  { id: "checklist", title: "Q3 launch checklist", source: "linear.app", artifact: "q3-launch-checklist.md" },
  { id: "budget", title: "Q3 launch budget", source: "sheets.google.com", artifact: "q3-launch-budget.csv" },
];

/** Sample artifacts: two documents (one a checklist) and a sheet with formulas */
export const sampleArtifacts: Record<string, ShellArtifact> = {
  "design-tokens-naming.md": {
    updated: "Mon",
    doc: {
      title: "Design tokens – naming guide",
      paragraphs: ["Tokens are named for what they do, not for how they look: color-text-muted, not gray-500. A name reads from the general to the specific."],
      bullets: ["Category first: color, space, radius, shadow", "Then the role: text, surface, line", "State last: hover, pressed, disabled"],
    },
  },
  "q3-launch-checklist.md": {
    updated: "2h ago",
    doc: {
      title: "Q3 launch checklist",
      paragraphs: ["Everything that has to be true before the launch on Sep 30. Tick it off as it lands."],
      bullets: ["[x] Pricing page copy final", "[x] Changelog drafted", "[ ] Onboarding emails scheduled", "[ ] Support macros updated", "[ ] Launch post reviewed"],
    },
  },
  "q3-launch-budget.csv": {
    updated: "yesterday",
    table: [
      ["Channel", "Weekly", "Weeks", "Total"],
      ["Search", "1200", "6", "=B2*C2"],
      ["Social", "800", "6", "=B3*C3"],
      ["Newsletter", "300", "4", "=B4*C4"],
      ["Events", "2500", "1", "=B5*C5"],
      ["Total", "=SUM(B2:B5)", "", "=SUM(D2:D5)"],
    ],
    sheet: {
      styles: {
        "1:1": { format: "number" },
        "2:1": { format: "number" },
        "3:1": { format: "number" },
        "4:1": { format: "number" },
        "5:1": { format: "number" },
        "1:3": { format: "currency" },
        "2:3": { format: "currency" },
        "3:3": { format: "currency" },
        "4:3": { format: "currency" },
        "5:3": { format: "currency", bold: true },
        "5:0": { bold: true },
      },
    },
  },
};

/* ======================================================================================================== */
/* The work area view: tab strip and panels                                                                 */
/* ======================================================================================================== */

function WorkAreaView({
  wa,
  title,
  plainHeading,
  onFold,
  headerMode,
  onTabsKeyClose,
}: {
  wa: WorkArea;
  title: string;
  plainHeading?: ReactNode;
  onFold: () => void;
  headerMode: boolean;
  onTabsKeyClose: () => void;
}) {
  const uid = useId();
  const strip = useRef<HTMLDivElement>(null);
  const o = wa.options;
  const own = o.tabs ?? [];
  const [live, setLive] = useState("");

  const nameOf = (t: WorkAreaOpenTab) => {
    if (t.kind === "new") return "New tab";
    if (t.kind === "artifact") return t.artifact ?? t.id;
    const x = own.find((y) => tabId(y) === t.id);
    return x && !("artifact" in x) ? x.title : t.id;
  };

  // Names that don't fit fade out at their end instead of ending in a hard cut
  useLayoutEffect(() => {
    const el = strip.current;
    if (!el) return;
    const check = () =>
      el.querySelectorAll<HTMLElement>(".ui-as__tab-name").forEach((n) => {
        n.removeAttribute("data-clip");
        if (n.scrollWidth > n.clientWidth + 1) n.setAttribute("data-clip", "");
      });
    check();
    const ro = new ResizeObserver(check);
    ro.observe(el);
    return () => ro.disconnect();
  });

  // The tab in front scrolls into view in the strip
  useEffect(() => {
    reveal(strip.current?.querySelector<HTMLElement>(`[data-tab="${CSS.escape(wa.active ?? "")}"]`), strip.current);
  }, [wa.active, wa.tabs.length]);

  const focusTab = (id: string | null | undefined) =>
    requestAnimationFrame(() => strip.current?.querySelector<HTMLElement>(`[data-tab="${CSS.escape(id ?? "")}"] [role="tab"]`)?.focus({ preventScroll: true }));

  const closeTab = (id: string, viaKeys: boolean) => {
    const i = wa.tabs.findIndex((t) => t.id === id);
    const t = wa.tabs[i];
    if (!t) return;
    setLive(`${nameOf(t)} closed`);
    const rest = wa.tabs.filter((x) => x.id !== id);
    wa.close(id);
    if (!rest.length) onTabsKeyClose();
    else if (viaKeys) focusTab(rest[Math.min(i, rest.length - 1)]?.id);
  };

  const onKeyDown = (e: ReactKeyboardEvent<HTMLDivElement>) => {
    const tabs = wa.tabs;
    const i = tabs.findIndex((t) => t.id === (e.target as HTMLElement).closest<HTMLElement>("[data-tab]")?.dataset.tab);
    if (i < 0 || (e.target as HTMLElement).getAttribute("role") !== "tab") return;
    const go = (j: number) => {
      e.preventDefault();
      const t = tabs[(j + tabs.length) % tabs.length];
      wa.show(t.id);
      focusTab(t.id);
    };
    if (e.key === "ArrowRight") go(i + 1);
    else if (e.key === "ArrowLeft") go(i - 1);
    else if (e.key === "Home") go(0);
    else if (e.key === "End") go(tabs.length - 1);
    else if (e.key === "Delete" || e.key === "Backspace") {
      e.preventDefault();
      closeTab(tabs[i].id, true);
    }
  };

  const plus = o.newTab !== false;
  return (
    <>
      <div className="ui-as__wa-head" data-header={headerMode || undefined}>
        <div ref={strip} className="ui-as__tabs" role="tablist" aria-label={title} onKeyDown={onKeyDown}>
          {wa.tabs.map((t, i) => {
            const selected = t.id === wa.active;
            const name = nameOf(t);
            const x = t.kind === "tab" ? own.find((y) => tabId(y) === t.id) : undefined;
            const custom = x && !("artifact" in x) ? x : undefined;
            const kind = t.kind === "artifact" ? artifactKind(t.artifact ?? "", wa.artifact(t.artifact ?? "")) : null;
            return (
              <div key={t.id} className="ui-as__tab" data-tab={t.id} data-selected={selected || undefined} data-after-selected={wa.tabs[i - 1]?.id === wa.active || undefined}>
                <button
                  type="button"
                  role="tab"
                  id={`${uid}-tab-${i}`}
                  aria-selected={selected}
                  aria-controls={`${uid}-panel-${t.id}`}
                  tabIndex={selected ? 0 : -1}
                  className="ui-as__tab-btn"
                  title={name}
                  onClick={() => wa.show(t.id)}
                  onAuxClick={(e) => {
                    if (e.button === 1) closeTab(t.id, false);
                  }}
                >
                  {/* A plain panel's heading brings its own mark – no default icon before it */}
                  {!(t.id === "panel" && plainHeading != null) && (
                    <span className="ui-as__tab-icon" aria-hidden="true">
                      {t.kind === "new" ? <Ico icon={Globe02Icon} size={14} /> : kind ? <ArtifactGlyph kind={kind} size={14} /> : <Ico icon={custom?.icon ?? Layers01Icon} size={14} />}
                    </span>
                  )}
                  <span className="ui-as__tab-name" dir="auto">
                    {custom?.label ?? (t.id === "panel" && plainHeading ? plainHeading : name)}
                  </span>
                  {custom?.count != null && <span className="ui-as__tab-count">{custom.count}</span>}
                </button>
                <button type="button" className="ui-as__tab-x" tabIndex={-1} aria-label={`Close ${name}`} onClick={() => closeTab(t.id, false)}>
                  <Ico icon={Cancel01Icon} size={10} stroke={2} />
                </button>
              </div>
            );
          })}
        </div>
        {plus && (
          <button
            type="button"
            className="ui-as__icon-btn ui-as__tab-plus"
            {...tip("New tab")}
            onClick={() => {
              wa.openNew();
              setLive("New tab opened");
              requestAnimationFrame(() => strip.current?.querySelector<HTMLElement>('[data-selected] [role="tab"]')?.focus({ preventScroll: true }));
            }}
          >
            <Ico icon={Add01Icon} size={14} />
          </button>
        )}
        <span className="ui-as__wa-gap" />
        <button type="button" className="ui-as__icon-btn ui-as__wa-fold" {...tip(`Close ${title.toLowerCase() === "workspace" ? "workspace" : title}`)} onClick={onFold}>
          <Ico icon={SidebarRightIcon} size={16} />
        </button>
      </div>
      <div className="ui-as__wa-body">
        {wa.tabs.map((t, i) => {
          const selected = t.id === wa.active;
          return (
            <div
              key={t.id}
              id={`${uid}-panel-${t.id}`}
              className="ui-as__wa-panel"
              role="tabpanel"
              aria-labelledby={`${uid}-tab-${i}`}
              hidden={!selected}
              data-kind={t.kind}
              tabIndex={-1}
            >
              <TabContent wa={wa} tab={t} />
            </div>
          );
        })}
      </div>
      <span className="ui-as__sr" role="status" aria-live="polite">
        {live}
      </span>
    </>
  );
}

function TabContent({ wa, tab }: { wa: WorkArea; tab: WorkAreaOpenTab }) {
  const o = wa.options;
  if (tab.kind === "new") {
    const nt = o.newTab || {};
    return (
      <div className="ui-as__wa-scroll ui-as__wa-new">
        <WorkspacePanel
          tools={nt.tools}
          sources={nt.sources}
          onOpen={nt.onOpen}
          onOpenArtifact={(name, from) => {
            if (!wa.artifact(name)) return nt.onOpen?.(name);
            replaceWith(wa, tab.id, name, from);
          }}
        />
      </div>
    );
  }
  if (tab.kind === "tab") {
    const x = (o.tabs ?? []).find((y) => tabId(y) === tab.id);
    return <div className="ui-as__wa-scroll ui-as__wa-own">{x && !("artifact" in x) ? x.content : null}</div>;
  }
  const name = tab.artifact ?? tab.id;
  return <ArtifactView name={name} from={tab.from} artifact={wa.artifact(name)} onChange={(next) => wa.update(name, next)} onOpenFile={(file) => wa.open(file, name)} artifactOf={(n) => wa.artifact(n)} />;
}

/* ======================================================================================================== */
/* Artifact viewers                                                                                          */
/* ======================================================================================================== */

type ViewerProps = {
  name: string;
  from?: string;
  artifact?: ShellArtifact;
  onChange: (next: ShellArtifact) => void;
  /** A file inside a folder was opened */
  onOpenFile: (name: string) => void;
  /** Another artifact by file name – for Quick Look */
  artifactOf: (name: string) => ShellArtifact | undefined;
};

function ArtifactHead({ name, kind, from, updated, children }: { name: string; kind: ArtifactKind; from?: string; updated?: string; children?: ReactNode }) {
  const sub = [from, updated && `Updated ${updated}`].filter(Boolean).join(" · ");
  return (
    <header className="ui-as__art-head">
      <div className="ui-as__art-id">
        <span className="ui-as__art-tile" aria-hidden="true">
          <ArtifactGlyph kind={kind} size={16} />
        </span>
        <span className="ui-as__art-names">
          <span className="ui-as__art-name" dir="auto" title={name}>
            {name}
          </span>
          {sub && (
            <span className="ui-as__art-sub" dir="auto">
              {sub}
            </span>
          )}
        </span>
      </div>
      {children}
    </header>
  );
}

function ArtifactView(props: ViewerProps) {
  const { name, from, artifact } = props;
  const kind = artifactKind(name, artifact);
  if (!artifact) {
    return (
      <div className="ui-as__art">
        <ArtifactHead name={name} kind={kind} from={from} />
        <div className="ui-as__art-empty">
          <EmptyState title="No preview for this file" text="It opens in its own app – download it or open it where it lives." icon={File01Icon} bare />
        </div>
      </div>
    );
  }
  if (kind === "doc") return <DocViewer {...props} />;
  if (kind === "sheet") return <SheetViewer {...props} />;
  if (kind === "folder") return <FolderViewer {...props} />;
  if (kind === "code") return <CodeViewer {...props} />;
  if (kind === "image") return <ImageViewer {...props} />;
  return (
    <div className="ui-as__art">
      <ArtifactHead name={name} kind={kind} from={from} updated={artifact.updated} />
      <div className="ui-as__art-scroll ui-as__art-preview">{artifact.preview}</div>
    </div>
  );
}

/* ---------- Shared by the viewers: keys, toolbars, menus ---------- */

/** ⌘ on a Mac, Ctrl elsewhere */
const modKey = (e: { metaKey: boolean; ctrlKey: boolean }) => (isMac() ? e.metaKey : e.ctrlKey);
/** "⇧⌘X" on a Mac, "Ctrl+Shift+X" elsewhere */
const keyLabel = (s: string) => (isMac() ? s : s.replace(/⇧/g, "Shift+").replace(/⌥/g, "Alt+").replace(/⌘/g, "Ctrl+").replace(/⌫/g, "Backspace"));

/** A role="toolbar" with one Tab stop: the arrow keys move between its buttons */
function Toolbar({ label, children, className }: { label: string; children: ReactNode; className?: string }) {
  const ref = useRef<HTMLDivElement>(null);
  const tools = () => [...(ref.current?.querySelectorAll<HTMLButtonElement>("[data-tool]") ?? [])];
  useLayoutEffect(() => {
    const all = tools();
    const stop = all.find((b) => b.tabIndex === 0 && !b.disabled && b.dataset.stop) ?? all.find((b) => !b.disabled);
    all.forEach((b) => {
      b.tabIndex = b === stop ? 0 : -1;
      if (b === stop) b.dataset.stop = "";
      else delete b.dataset.stop;
    });
  });
  return (
    <div
      ref={ref}
      className={cx("ui-as__toolbar", className)}
      role="toolbar"
      aria-label={label}
      onFocus={(e) => {
        const t = (e.target as HTMLElement).closest<HTMLButtonElement>("[data-tool]");
        if (!t) return;
        tools().forEach((b) => {
          b.tabIndex = b === t ? 0 : -1;
          if (b === t) b.dataset.stop = "";
          else delete b.dataset.stop;
        });
      }}
      onKeyDown={(e) => {
        const list = tools().filter((b) => !b.disabled);
        const i = list.indexOf(document.activeElement as HTMLButtonElement);
        if (i < 0) return;
        let j = -1;
        if (e.key === "ArrowRight") j = (i + 1) % list.length;
        else if (e.key === "ArrowLeft") j = (i - 1 + list.length) % list.length;
        else if (e.key === "Home") j = 0;
        else if (e.key === "End") j = list.length - 1;
        if (j < 0) return;
        e.preventDefault();
        list[j].focus();
      }}
    >
      {children}
    </div>
  );
}

type ToolProps = {
  label: string;
  icon?: ShellIcon;
  shortcut?: string;
  onClick: (e: { currentTarget: HTMLElement; detail: number }) => void;
  pressed?: boolean;
  disabled?: boolean;
  /** Opens a menu: a chevron and aria-haspopup */
  popup?: boolean;
  expanded?: boolean;
  /** Keeps the focus (and the selection) where it is – for the document's buttons */
  keepFocus?: boolean;
  children?: ReactNode;
};

function Tool({ label, icon, shortcut, onClick, pressed, disabled, popup, expanded, keepFocus, children }: ToolProps) {
  return (
    <button
      type="button"
      data-tool=""
      className="ui-as__tool"
      aria-label={label}
      title={shortcut ? `${label}   ${keyLabel(shortcut)}` : label}
      aria-pressed={pressed}
      aria-haspopup={popup ? "menu" : undefined}
      aria-expanded={popup ? Boolean(expanded) : undefined}
      disabled={disabled}
      data-popup={popup || undefined}
      onPointerDown={keepFocus ? (e) => e.preventDefault() : undefined}
      onClick={onClick}
    >
      {icon && <Ico icon={icon} size={16} />}
      {children}
      {popup && <Ico icon={ArrowDown01Icon} size={11} className="ui-as__tool-chev" />}
    </button>
  );
}

const ToolGap = () => <span className="ui-as__tool-gap" aria-hidden="true" />;

/** Where a context menu opens from the keyboard: under an element */
const below = (el: Element | null | undefined): ShellMenuAnchor => {
  const r = el?.getBoundingClientRect();
  return r ? { x: r.left + Math.min(16, r.width / 2), y: r.bottom } : { x: 0, y: 0 };
};

/* ---------- Document – a page you write in like Word ---------- */

const DOC_DROP = new Set(["SCRIPT", "STYLE", "IFRAME", "OBJECT", "EMBED", "TEMPLATE", "NOSCRIPT", "SVG", "MATH", "IMG", "VIDEO", "AUDIO", "CANVAS", "INPUT", "BUTTON", "SELECT", "TEXTAREA", "FORM", "LINK", "META", "HEAD", "TITLE"]);
const DOC_KEEP: Record<string, string> = {
  P: "p",
  DIV: "p",
  H1: "h1",
  H2: "h2",
  H3: "h3",
  H4: "h3",
  UL: "ul",
  OL: "ol",
  LI: "li",
  BLOCKQUOTE: "blockquote",
  B: "strong",
  STRONG: "strong",
  I: "em",
  EM: "em",
  U: "u",
  S: "s",
  STRIKE: "s",
  DEL: "s",
  CODE: "code",
  A: "a",
  BR: "br",
};
const safeHref = (h: string) => (/^(https?:|mailto:)/i.test(h.trim()) ? h.trim() : null);

/** Copies only simple, safe markup: blocks, lists, checklists, inline styles and http(s) / mailto links */
function sanitizeDoc(src: ParentNode, dst: Node) {
  for (const n of Array.from(src.childNodes)) {
    if (n.nodeType === Node.TEXT_NODE) {
      dst.appendChild(document.createTextNode(n.textContent ?? ""));
      continue;
    }
    if (n.nodeType !== Node.ELEMENT_NODE) continue;
    const el = n as Element;
    const tag = el.tagName.toUpperCase();
    if (DOC_DROP.has(tag)) continue;
    const to = DOC_KEEP[tag];
    if (!to) {
      sanitizeDoc(el, dst);
      continue;
    }
    const out = document.createElement(to);
    if (to === "a") {
      const href = safeHref(el.getAttribute("href") ?? "");
      if (!href) {
        sanitizeDoc(el, dst);
        continue;
      }
      out.setAttribute("href", href);
      out.setAttribute("target", "_blank");
      out.setAttribute("rel", "noopener noreferrer");
    }
    if (to === "ul" && el.hasAttribute("data-checklist")) out.setAttribute("data-checklist", "");
    if (to === "li" && el.hasAttribute("data-checked")) out.setAttribute("data-checked", el.getAttribute("data-checked") === "true" ? "true" : "false");
    sanitizeDoc(el, out);
    dst.appendChild(out);
  }
}

/** The document's first content, built with DOM calls – text stays text */
function docNodes(doc: NonNullable<ShellArtifact["doc"]>) {
  const frag = document.createDocumentFragment();
  if (doc.html) {
    sanitizeDoc(new DOMParser().parseFromString(doc.html, "text/html").body, frag);
    return frag;
  }
  const h = document.createElement("h1");
  h.textContent = doc.title;
  frag.append(h);
  for (const t of doc.paragraphs ?? []) {
    const p = document.createElement("p");
    p.textContent = t;
    frag.append(p);
  }
  if (doc.bullets?.length) {
    const ul = document.createElement("ul");
    const check = doc.bullets.some((b) => /^\[( |x)\] /i.test(b));
    if (check) ul.setAttribute("data-checklist", "");
    for (const b of doc.bullets) {
      const li = document.createElement("li");
      const m = /^\[( |x)\] /i.exec(b);
      if (check) li.setAttribute("data-checked", m && m[1].toLowerCase() === "x" ? "true" : "false");
      li.textContent = m ? b.slice(4) : b;
      ul.append(li);
    }
    frag.append(ul);
  }
  return frag;
}

const escText = (s: string) => s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");

type DocState = { bold: boolean; italic: boolean; underline: boolean; strike: boolean; code: boolean; link: boolean; block: string; list: "ul" | "ol" | "check" | null };
const BLOCKS: [string, string, ShellIcon][] = [
  ["p", "Text", TextIcon],
  ["h1", "Heading 1", Heading01Icon],
  ["h2", "Heading 2", Heading02Icon],
  ["h3", "Heading 3", Heading03Icon],
  ["blockquote", "Quote", QuoteDownIcon],
];

function DocViewer({ name, from, artifact, onChange }: ViewerProps) {
  const editor = useRef<HTMLDivElement>(null);
  const range = useRef<Range | null>(null);
  const timer = useRef(0);
  const enterFrom = useRef<HTMLElement | null>(null);
  const [state, setState] = useState<DocState>({ bold: false, italic: false, underline: false, strike: false, code: false, link: false, block: "p", list: null });
  const [count, setCount] = useState({ words: 0, chars: 0 });
  const [menu, setMenu] = useState<{ kind: "block" | "more" | "ctx"; anchor: ShellMenuAnchor; focus: "first" | "menu"; hasText?: boolean } | null>(null);
  const [link, setLink] = useState<{ value: string; editing: boolean } | null>(null);
  const [live, setLive] = useState("");
  const latest = useRef({ artifact, onChange, name });
  useLayoutEffect(() => {
    latest.current = { artifact, onChange, name };
  });

  const recount = () => {
    const text = editor.current?.innerText ?? "";
    setCount({ words: text.trim().split(/\s+/).filter(Boolean).length, chars: text.replace(/\n/g, "").length });
  };

  /** Keeps the markup tidy: checklist items have a state, links open safely */
  const normalize = () => {
    const ed = editor.current;
    if (!ed) return;
    ed.querySelectorAll("ul[data-checklist] ul:not([data-checklist])").forEach((u) => u.setAttribute("data-checklist", ""));
    ed.querySelectorAll("ul[data-checklist] > li:not([data-checked])").forEach((li) => li.setAttribute("data-checked", "false"));
    ed.querySelectorAll(":is(ol, ul:not([data-checklist])) > li[data-checked]").forEach((li) => li.removeAttribute("data-checked"));
    ed.querySelectorAll("a").forEach((a) => {
      const href = safeHref(a.getAttribute("href") ?? "");
      if (!href) a.replaceWith(...Array.from(a.childNodes));
      else {
        a.setAttribute("target", "_blank");
        a.setAttribute("rel", "noopener noreferrer");
      }
    });
  };

  const flush = () => {
    timer.current = 0;
    const ed = editor.current;
    if (!ed) return;
    const tmp = document.createElement("div");
    sanitizeDoc(ed, tmp);
    const { artifact: a, onChange: change, name: n } = latest.current;
    const title = ed.querySelector("h1")?.textContent?.trim() || a?.doc?.title || n;
    change({ ...a, doc: { title, html: tmp.innerHTML } });
  };
  const saveSoon = () => {
    window.clearTimeout(timer.current);
    timer.current = window.setTimeout(flush, 350);
  };

  // The first content, once – after that the page is yours
  useLayoutEffect(() => {
    const ed = editor.current;
    if (!ed) return;
    ed.replaceChildren(docNodes(artifact?.doc ?? { title: name }));
    // New lines make paragraphs, not bare divs
    document.execCommand("defaultParagraphSeparator", false, "p");
    recount();
    return () => {
      if (timer.current) {
        window.clearTimeout(timer.current);
        flush();
      }
    };
  }, []); // eslint-disable-line react-hooks/exhaustive-deps

  const blockOf = (node: Node | null): HTMLElement | null => {
    const ed = editor.current;
    let el = node && (node.nodeType === Node.ELEMENT_NODE ? (node as HTMLElement) : node.parentElement);
    while (el && el !== ed) {
      if (/^(P|H1|H2|H3|LI|BLOCKQUOTE|DIV)$/.test(el.tagName)) return el;
      el = el.parentElement;
    }
    return null;
  };

  const refresh = () => {
    const sel = document.getSelection();
    const ed = editor.current;
    if (!sel || !ed || !sel.rangeCount || !ed.contains(sel.anchorNode)) return;
    range.current = sel.getRangeAt(0).cloneRange();
    const at = sel.anchorNode?.nodeType === Node.ELEMENT_NODE ? (sel.anchorNode as HTMLElement) : sel.anchorNode?.parentElement;
    const block = blockOf(sel.anchorNode);
    const list = at?.closest("ul, ol");
    setState({
      bold: document.queryCommandState("bold"),
      italic: document.queryCommandState("italic"),
      underline: document.queryCommandState("underline"),
      strike: document.queryCommandState("strikeThrough"),
      code: Boolean(at?.closest("code")),
      link: Boolean(at?.closest("a")),
      block: block?.closest("blockquote") ? "blockquote" : block && /^H[123]$/.test(block.tagName) ? block.tagName.toLowerCase() : "p",
      list: list && ed.contains(list) ? (list.tagName === "OL" ? "ol" : list.hasAttribute("data-checklist") ? "check" : "ul") : null,
    });
  };
  useEffect(() => {
    document.addEventListener("selectionchange", refresh);
    return () => document.removeEventListener("selectionchange", refresh);
  });

  /** Runs a command on the saved selection, with the focus in the page */
  const run = (fn: () => void, say?: string) => {
    const ed = editor.current;
    if (!ed) return;
    ed.focus({ preventScroll: true });
    const sel = document.getSelection();
    if (sel && range.current && !ed.contains(sel.anchorNode)) {
      sel.removeAllRanges();
      sel.addRange(range.current);
    }
    fn();
    normalize();
    recount();
    refresh();
    saveSoon();
    if (say) setLive(say);
  };
  const exec = (cmd: string, value?: string, say?: string) => run(() => document.execCommand(cmd, false, value), say);

  const setBlock = (tag: string) => {
    const label = BLOCKS.find((b) => b[0] === tag)?.[1] ?? "Text";
    run(() => {
      if (state.block === "blockquote" && tag !== "blockquote") document.execCommand("formatBlock", false, "<p>");
      document.execCommand("formatBlock", false, `<${tag}>`);
    }, label);
  };
  const toggleList = (kind: "ul" | "ol" | "check") =>
    run(() => {
      const sel = document.getSelection();
      const at = sel?.anchorNode?.nodeType === Node.ELEMENT_NODE ? (sel.anchorNode as HTMLElement) : sel?.anchorNode?.parentElement;
      const list = at?.closest("ul, ol");
      const current = list ? (list.tagName === "OL" ? "ol" : list.hasAttribute("data-checklist") ? "check" : "ul") : null;
      if (kind === "check") {
        if (current === "check") return void document.execCommand("insertUnorderedList");
        if (current !== "ul") document.execCommand("insertUnorderedList");
        const s2 = document.getSelection();
        const el = s2?.anchorNode?.nodeType === Node.ELEMENT_NODE ? (s2.anchorNode as HTMLElement) : s2?.anchorNode?.parentElement;
        el?.closest("ul")?.setAttribute("data-checklist", "");
        return;
      }
      if (current === "check" && kind === "ul") return void list?.removeAttribute("data-checklist");
      document.execCommand(kind === "ul" ? "insertUnorderedList" : "insertOrderedList");
    }, kind === "check" ? "Checklist" : kind === "ul" ? "Bulleted list" : "Numbered list");

  const toggleCode = () =>
    run(() => {
      const sel = document.getSelection();
      const at = sel?.anchorNode?.nodeType === Node.ELEMENT_NODE ? (sel.anchorNode as HTMLElement) : sel?.anchorNode?.parentElement;
      const code = at?.closest("code");
      if (code && editor.current?.contains(code)) {
        code.replaceWith(document.createTextNode(code.textContent ?? ""));
        return;
      }
      const text = sel?.toString() ?? "";
      if (text) document.execCommand("insertHTML", false, `<code>${escText(text)}</code>`);
    }, "Inline code");

  const toggleCheck = (li: HTMLElement) => {
    const next = li.getAttribute("data-checked") !== "true";
    li.setAttribute("data-checked", String(next));
    recount();
    saveSoon();
    setLive(`${li.textContent?.trim() ?? "Item"} ${next ? "done" : "not done"}`);
  };

  const openLink = () => {
    const sel = document.getSelection();
    if (sel?.rangeCount && editor.current?.contains(sel.anchorNode)) range.current = sel.getRangeAt(0).cloneRange();
    const at = range.current?.startContainer;
    const a = (at?.nodeType === Node.ELEMENT_NODE ? (at as HTMLElement) : at?.parentElement)?.closest("a");
    setLink({ value: a?.getAttribute("href") ?? "", editing: Boolean(a) });
  };
  const applyLink = (raw: string) => {
    let url = raw.trim();
    if (url && !/^[a-z]+:/i.test(url)) url = url.includes("@") && !url.includes("/") ? `mailto:${url}` : `https://${url}`;
    const href = safeHref(url);
    setLink(null);
    if (!href) return run(() => undefined);
    run(() => {
      const sel = document.getSelection();
      if (!sel || sel.isCollapsed) document.execCommand("insertHTML", false, `<a href="${escText(href)}">${escText(raw.trim())}</a>`);
      else document.execCommand("createLink", false, href);
    }, "Link added");
  };

  const markdown: Record<string, () => void> = {
    "#": () => document.execCommand("formatBlock", false, "<h1>"),
    "##": () => document.execCommand("formatBlock", false, "<h2>"),
    "###": () => document.execCommand("formatBlock", false, "<h3>"),
    ">": () => document.execCommand("formatBlock", false, "<blockquote>"),
    "-": () => document.execCommand("insertUnorderedList"),
    "*": () => document.execCommand("insertUnorderedList"),
    "1.": () => document.execCommand("insertOrderedList"),
    "[]": () => {
      document.execCommand("insertUnorderedList");
      const s = document.getSelection();
      const el = s?.anchorNode?.nodeType === Node.ELEMENT_NODE ? (s.anchorNode as HTMLElement) : s?.anchorNode?.parentElement;
      el?.closest("ul")?.setAttribute("data-checklist", "");
    },
  };
  markdown["[ ]"] = markdown["[]"];

  const onKeyDown = (e: ReactKeyboardEvent<HTMLDivElement>) => {
    const m = modKey(e);
    const sel = document.getSelection();
    const at = sel?.anchorNode?.nodeType === Node.ELEMENT_NODE ? (sel.anchorNode as HTMLElement) : sel?.anchorNode?.parentElement;
    const li = at?.closest("li");
    if ((e.shiftKey && e.key === "F10") || e.key === "ContextMenu") {
      e.preventDefault();
      const r = sel?.rangeCount ? sel.getRangeAt(0).getBoundingClientRect() : null;
      return setMenu({ kind: "ctx", anchor: r && (r.width || r.height) ? { x: r.left, y: r.bottom + 4 } : below(blockOf(sel?.anchorNode ?? null) ?? editor.current), focus: "first", hasText: Boolean(sel && !sel.isCollapsed) });
    }
    if (m && !e.altKey) {
      const k = e.key.toLowerCase();
      const code = e.code;
      if (e.shiftKey && code === "Digit7") return e.preventDefault(), toggleList("ol");
      if (e.shiftKey && code === "Digit8") return e.preventDefault(), toggleList("ul");
      if (e.shiftKey && code === "Digit9") return e.preventDefault(), toggleList("check");
      if (e.shiftKey && k === "x") return e.preventDefault(), exec("strikeThrough", undefined, "Strikethrough");
      if (!e.shiftKey && k === "b") return e.preventDefault(), exec("bold");
      if (!e.shiftKey && k === "i") return e.preventDefault(), exec("italic");
      if (!e.shiftKey && k === "u") return e.preventDefault(), exec("underline");
      if (!e.shiftKey && k === "e") return e.preventDefault(), toggleCode();
      if (!e.shiftKey && k === "k") return e.preventDefault(), openLink();
      if (e.key === "Enter" && li?.hasAttribute("data-checked")) return e.preventDefault(), toggleCheck(li);
      if (k === "z") return e.preventDefault(), exec(e.shiftKey ? "redo" : "undo");
    }
    if (e.key === "Tab" && li && !m) {
      e.preventDefault();
      return exec(e.shiftKey ? "outdent" : "indent");
    }
    if (e.key === "Enter" && li?.getAttribute("data-checked") === "true") enterFrom.current = li;
    if (e.key === " " && !m && sel?.isCollapsed && sel.anchorNode) {
      const block = blockOf(sel.anchorNode);
      if (!block) return;
      const r = document.createRange();
      r.selectNodeContents(block);
      r.setEnd(sel.anchorNode, sel.anchorOffset);
      const before = r.toString();
      const rule = markdown[before];
      if (!rule || (block.tagName === "LI" && !before.startsWith("["))) return;
      e.preventDefault();
      run(() => {
        for (let i = 0; i < before.length; i++) sel.modify("extend", "backward", "character");
        document.execCommand("delete");
        rule();
      });
    }
  };

  const onInput = () => {
    // A new item made with Enter from a ticked one starts unticked
    const sel = document.getSelection();
    const at = sel?.anchorNode?.nodeType === Node.ELEMENT_NODE ? (sel.anchorNode as HTMLElement) : sel?.anchorNode?.parentElement;
    const li = at?.closest("li");
    if (enterFrom.current && li && li !== enterFrom.current && li.getAttribute("data-checked") === "true") li.setAttribute("data-checked", "false");
    enterFrom.current = null;
    normalize();
    recount();
    saveSoon();
  };

  const menuItems = (): ShellMenuItem[] => {
    if (menu?.kind === "block") return BLOCKS.map(([tag, label, icon]) => ({ label, icon, checked: state.block === tag && !state.list, onSelect: () => setBlock(tag) }));
    if (menu?.kind === "more")
      return [
        { label: "Bulleted list", icon: LeftToRightListBulletIcon, shortcut: keyLabel("⇧⌘8"), checked: state.list === "ul", onSelect: () => toggleList("ul") },
        { label: "Numbered list", icon: LeftToRightListNumberIcon, shortcut: keyLabel("⇧⌘7"), checked: state.list === "ol", onSelect: () => toggleList("ol") },
        { label: "Checklist", icon: CheckListIcon, shortcut: keyLabel("⇧⌘9"), checked: state.list === "check", onSelect: () => toggleList("check") },
        { label: "Strikethrough", icon: TextStrikethroughIcon, shortcut: keyLabel("⇧⌘X"), divider: true, checked: state.strike, onSelect: () => exec("strikeThrough") },
        { label: "Inline code", icon: SourceCodeIcon, shortcut: keyLabel("⌘E"), checked: state.code, onSelect: toggleCode },
        { label: "Clear formatting", icon: EraserIcon, divider: true, onSelect: () => exec("removeFormat", undefined, "Formatting cleared") },
      ];
    const hasText = Boolean(menu?.hasText);
    return [
      { label: "Cut", icon: ScissorIcon, shortcut: keyLabel("⌘X"), disabled: !hasText, onSelect: () => exec("cut") },
      { label: "Copy", icon: Copy01Icon, shortcut: keyLabel("⌘C"), disabled: !hasText, onSelect: () => exec("copy") },
      {
        label: "Paste",
        icon: ClipboardPasteIcon,
        shortcut: keyLabel("⌘V"),
        onSelect: () => {
          navigator.clipboard
            ?.readText()
            .then((t) => run(() => document.execCommand("insertText", false, t)))
            .catch(() => setLive(`Press ${keyLabel("⌘V")} to paste`));
        },
      },
      { label: "Bold", icon: TextBoldIcon, shortcut: keyLabel("⌘B"), divider: true, checked: state.bold, onSelect: () => exec("bold") },
      { label: "Italic", icon: TextItalicIcon, shortcut: keyLabel("⌘I"), checked: state.italic, onSelect: () => exec("italic") },
      { label: state.link ? "Edit link" : "Link", icon: Link01Icon, shortcut: keyLabel("⌘K"), onSelect: openLink },
      {
        label: "Turn into",
        icon: TextFontIcon,
        divider: true,
        submenu: [
          ...BLOCKS.map(([tag, label, icon]) => ({ label, icon, checked: state.block === tag && !state.list, onSelect: () => setBlock(tag) })),
          { label: "Bulleted list", icon: LeftToRightListBulletIcon, divider: true, checked: state.list === "ul", onSelect: () => toggleList("ul") },
          { label: "Numbered list", icon: LeftToRightListNumberIcon, checked: state.list === "ol", onSelect: () => toggleList("ol") },
          { label: "Checklist", icon: CheckListIcon, checked: state.list === "check", onSelect: () => toggleList("check") },
        ],
      },
      { label: "Select all", icon: TextSelectionIcon, shortcut: keyLabel("⌘A"), divider: true, onSelect: () => exec("selectAll") },
    ];
  };

  const blockLabel = BLOCKS.find((b) => b[0] === state.block)?.[1] ?? "Text";
  return (
    <div className="ui-as__art">
      <ArtifactHead name={name} kind="doc" from={from} updated={artifact?.updated}>
        <Toolbar label="Formatting">
          <Tool label="Undo" icon={Undo02Icon} shortcut="⌘Z" keepFocus onClick={() => exec("undo")} />
          <Tool label="Redo" icon={Redo02Icon} shortcut="⇧⌘Z" keepFocus onClick={() => exec("redo")} />
          <ToolGap />
          <Tool label="Block style" icon={TextIcon} popup expanded={menu?.kind === "block"} keepFocus onClick={(e) => setMenu(menu?.kind === "block" ? null : { kind: "block", anchor: e.currentTarget, focus: e.detail ? "menu" : "first" })}>
            <span className="ui-as__sr">{blockLabel}</span>
          </Tool>
          <ToolGap />
          <Tool label="Bold" icon={TextBoldIcon} shortcut="⌘B" pressed={state.bold} keepFocus onClick={() => exec("bold")} />
          <Tool label="Italic" icon={TextItalicIcon} shortcut="⌘I" pressed={state.italic} keepFocus onClick={() => exec("italic")} />
          <Tool label="Underline" icon={TextUnderlineIcon} shortcut="⌘U" pressed={state.underline} keepFocus onClick={() => exec("underline")} />
          <Tool label="Link" icon={Link01Icon} shortcut="⌘K" pressed={state.link} keepFocus onClick={openLink} />
          <ToolGap />
          <Tool label="More formatting" icon={MoreHorizontalIcon} popup expanded={menu?.kind === "more"} keepFocus onClick={(e) => setMenu(menu?.kind === "more" ? null : { kind: "more", anchor: e.currentTarget, focus: e.detail ? "menu" : "first" })} />
        </Toolbar>
        {link && (
          <form
            className="ui-as__linkbar"
            onSubmit={(e) => {
              e.preventDefault();
              applyLink(link.value);
            }}
          >
            <Ico icon={Link01Icon} size={14} />
            <input
              autoFocus
              aria-label="Link address"
              placeholder="Paste or type a link"
              value={link.value}
              onChange={(e) => setLink({ ...link, value: e.target.value })}
              onKeyDown={(e) => {
                if (e.key === "Escape") {
                  e.preventDefault();
                  setLink(null);
                  run(() => undefined);
                }
              }}
            />
            {link.editing && (
              <button type="button" className="ui-as__linkbar-btn" onClick={() => (setLink(null), exec("unlink", undefined, "Link removed"))}>
                Remove
              </button>
            )}
            <button type="submit" className="ui-as__linkbar-btn" data-primary="">
              Apply
            </button>
          </form>
        )}
      </ArtifactHead>
      <div className="ui-as__art-scroll ui-as__doc-scroll">
        <div
          ref={editor}
          className="ui-as__doc"
          role="textbox"
          aria-multiline="true"
          aria-label={`${name}, document`}
          contentEditable
          suppressContentEditableWarning
          spellCheck
          tabIndex={0}
          onKeyDown={onKeyDown}
          onInput={onInput}
          onPaste={(e) => {
            e.preventDefault();
            const t = e.clipboardData.getData("text/plain");
            if (t) document.execCommand("insertText", false, t);
          }}
          onPointerDown={(e) => {
            const li = (e.target as HTMLElement).closest?.("li[data-checked]") as HTMLElement | null;
            if (li && e.clientX - li.getBoundingClientRect().left < 22) {
              e.preventDefault();
              toggleCheck(li);
            }
          }}
          onContextMenu={(e) => {
            e.preventDefault();
            refresh();
            const s2 = document.getSelection();
            setMenu({ kind: "ctx", anchor: { x: e.clientX, y: e.clientY }, focus: "menu", hasText: Boolean(s2 && !s2.isCollapsed && editor.current?.contains(s2.anchorNode)) });
          }}
        />
        <p className="ui-as__art-foot">
          <span>{count.words} words</span>
          <span aria-hidden="true">·</span>
          <span>{count.chars} characters</span>
        </p>
      </div>
      <span className="ui-as__sr" role="status" aria-live="polite">
        {live}
      </span>
      <ShellMenu
        anchor={menu?.anchor ?? null}
        focus={menu?.focus}
        label={menu?.kind === "block" ? "Block style" : menu?.kind === "more" ? "More formatting" : "Document"}
        onClose={(why) => {
          const kind = menu?.kind;
          setMenu(null);
          if (kind === "ctx" || why === "pick") requestAnimationFrame(() => editor.current?.focus({ preventScroll: true }));
        }}
        items={menuItems()}
      />
    </div>
  );
}

/* ---------- Sheet – a sheet you work in like Excel ---------- */

type Pos = { r: number; c: number };
type SheetData = { cells: string[][]; styles: Record<string, ShellCellStyle>; widths: number[] };
type Edge = "single" | "start" | "end";
type Abs = { r: boolean; c: boolean };

const COL_W = 80;
const colIndex = (s: string) => {
  let c = 0;
  for (const ch of s.toUpperCase()) c = c * 26 + (ch.charCodeAt(0) - 64);
  return c - 1;
};
const cellRef = (p: Pos) => `${colName(p.c)}${p.r + 1}`;
const readRef = (s: string): Pos | null => {
  const m = /^\s*\$?([A-Za-z]{1,3})\$?(\d{1,5})\s*$/.exec(s);
  return m ? { r: Number(m[2]) - 1, c: colIndex(m[1]) } : null;
};
const rawAt = (cells: string[][], r: number, c: number) => cells[r]?.[c] ?? "";
const setRawAt = (cells: string[][], r: number, c: number, v: string) => {
  while (cells.length <= r) cells.push([]);
  const row = cells[r];
  while (row.length <= c) row.push("");
  row[c] = v;
};
const dataSize = (cells: string[][]) => {
  let rows = 0;
  let cols = 0;
  cells.forEach((row, r) =>
    row.forEach((v, c) => {
      if (v !== "" && v != null) {
        rows = Math.max(rows, r + 1);
        cols = Math.max(cols, c + 1);
      }
    }),
  );
  return { rows, cols };
};
const trimCells = (cells: string[][]) => {
  const { rows, cols } = dataSize(cells);
  return Array.from({ length: rows }, (_, r) => Array.from({ length: cols }, (_, c) => rawAt(cells, r, c)));
};
const cloneSheet = (d: SheetData): SheetData => ({ cells: d.cells.map((r) => [...r]), styles: { ...d.styles }, widths: [...d.widths] });

const REF_RE = /("[^"]*")|(\$?)([A-Za-z]{1,3})(\$?)(\d{1,5})(?::(\$?)([A-Za-z]{1,3})(\$?)(\d{1,5}))?(?![\w(])/g;

/** Rewrites the references of a formula – not inside quoted text, not function names; ranges keep their order */
function mapRefs(text: string, map: (p: Pos, edge: Edge, abs: Abs) => Pos | null): string {
  if (!text.startsWith("=")) return text;
  const body = text.slice(1).replace(REF_RE, (m: string, str: string | undefined, a1: string, ac: string, a2: string, ar: string, b1: string | undefined, bc: string | undefined, b2: string | undefined, br: string | undefined, offset: number, whole: string) => {
    if (str) return str;
    const prev = whole[offset - 1];
    if (prev && /[A-Za-z0-9_.]/.test(prev)) return m;
    const fmt = (d1: string, p: Pos, d2: string) => `${d1}${colName(p.c)}${d2}${p.r + 1}`;
    const A = { r: Number(ar) - 1, c: colIndex(ac) };
    if (bc === undefined || br === undefined) {
      const q = map(A, "single", { c: Boolean(a1), r: Boolean(a2) });
      return q && q.r >= 0 && q.c >= 0 ? fmt(a1, q, a2) : "#REF!";
    }
    const B = { r: Number(br) - 1, c: colIndex(bc) };
    const qa = map(A, "start", { c: Boolean(a1), r: Boolean(a2) });
    const qb = map(B, "end", { c: Boolean(b1), r: Boolean(b2) });
    if (!qa || !qb || qa.r < 0 || qa.c < 0 || qa.r > qb.r || qa.c > qb.c) return "#REF!";
    return `${fmt(a1, qa, a2)}:${fmt(b1 ?? "", qb, b2 ?? "")}`;
  });
  return `=${body}`;
}

/** Applies a cell move to every formula and style of the sheet */
function remapSheet(d: SheetData, map: (p: Pos, edge: Edge, abs: Abs) => Pos | null, cells: string[][]): SheetData {
  const styles: Record<string, ShellCellStyle> = {};
  for (const [k, v] of Object.entries(d.styles)) {
    const [r, c] = k.split(":").map(Number);
    const q = map({ r, c }, "single", { r: false, c: false });
    if (q) styles[`${q.r}:${q.c}`] = v;
  }
  return { cells: cells.map((row) => row.map((v) => mapRefs(v, map))), styles, widths: d.widths };
}

const cmpValues = (a: CellValue | undefined, b: CellValue | undefined) => {
  const empty = (v: CellValue | undefined) => v == null || v === "";
  if (empty(a) && empty(b)) return 0;
  if (empty(a)) return 1;
  if (empty(b)) return -1;
  if (typeof a === "number" && typeof b === "number") return a - b;
  if (typeof a === "number") return -1;
  if (typeof b === "number") return 1;
  return String(a).localeCompare(String(b), undefined, { numeric: true, sensitivity: "base" });
};

const FORMATS: [ShellCellFormat, string, ShellIcon][] = [
  ["general", "General", TextFontIcon],
  ["number", "Number", HashtagIcon],
  ["percent", "Percent", PercentIcon],
  ["currency", "Currency", DollarCircleIcon],
];

function SheetViewer({ name, from, artifact, onChange }: ViewerProps) {
  const uid = useId().replace(/:/g, "");
  const [data, setData] = useState<SheetData>(() => ({
    cells: (artifact?.table ?? []).map((r) => [...r]),
    styles: { ...(artifact?.sheet?.styles ?? {}) },
    widths: [...(artifact?.sheet?.widths ?? [])],
  }));
  const [hist, setHist] = useState<{ past: SheetData[]; future: SheetData[] }>({ past: [], future: [] });
  const [active, setActive] = useState<Pos>({ r: 1, c: 0 });
  const [end, setEnd] = useState<Pos>({ r: 1, c: 0 });
  const [edit, setEdit] = useState<{ value: string; where: "cell" | "bar"; mode: "replace" | "edit" } | null>(null);
  const [menu, setMenu] = useState<{ kind: "ctx" | "format" | "rows"; anchor: ShellMenuAnchor; focus: "first" | "menu" } | null>(null);
  const [nameBox, setNameBox] = useState<string | null>(null);
  const [live, setLive] = useState("");
  const [box, setBox] = useState<{ active: DOMRect | null; range: DOMRect | null }>({ active: null, range: null });
  const grid = useRef<HTMLTableElement>(null);
  const wrap = useRef<HTMLDivElement>(null);
  const cellInput = useRef<HTMLInputElement>(null);
  const barInput = useRef<HTMLInputElement>(null);
  const clip = useRef<{ text: string; raw: string[][]; origin: Pos } | null>(null);
  const latest = useRef({ artifact, onChange });
  useLayoutEffect(() => {
    latest.current = { artifact, onChange };
  });

  const values = useMemo(() => evaluateSheet(data.cells), [data.cells]);
  const size = dataSize(data.cells);
  const rows = Math.max(10, size.rows + 4);
  const cols = Math.max(6, size.cols + 2);
  const top = Math.min(active.r, end.r);
  const bottom = Math.max(active.r, end.r);
  const left = Math.min(active.c, end.c);
  const right = Math.max(active.c, end.c);
  const multi = top !== bottom || left !== right;
  const cellId = (p: Pos) => `${uid}-${p.r}-${p.c}`;
  const styleAt = (p: Pos) => data.styles[`${p.r}:${p.c}`];
  const shown = (p: Pos, d = data, vals = values) => formatValue(vals[p.r]?.[p.c], d.styles[`${p.r}:${p.c}`]?.format);

  const emit = (next: SheetData) => {
    const { artifact: a, onChange: change } = latest.current;
    change({ ...a, table: trimCells(next.cells), sheet: { ...a?.sheet, styles: next.styles, widths: next.widths } });
  };
  const save = (next: SheetData, say?: string) => {
    setHist((h) => ({ past: [...h.past.slice(-99), data], future: [] }));
    setData(next);
    emit(next);
    if (say) setLive(say);
  };
  const undo = () => {
    const prev = hist.past[hist.past.length - 1];
    if (!prev) return;
    setHist({ past: hist.past.slice(0, -1), future: [data, ...hist.future] });
    setData(prev);
    emit(prev);
    setLive("Undone");
  };
  const redo = () => {
    const next = hist.future[0];
    if (!next) return;
    setHist({ past: [...hist.past, data], future: hist.future.slice(1) });
    setData(next);
    emit(next);
    setLive("Redone");
  };

  // The outline of the active cell and the selection follow the cells, whatever their size
  useLayoutEffect(() => {
    const w = wrap.current;
    if (!w) return;
    const measure = () => {
      const base = w.getBoundingClientRect();
      const rel = (el: Element | null) => {
        if (!el) return null;
        const r = el.getBoundingClientRect();
        return new DOMRect(r.left - base.left, r.top - base.top, r.width, r.height);
      };
      const a = rel(document.getElementById(cellId(active)));
      const tl = rel(document.getElementById(cellId({ r: top, c: left })));
      const br = rel(document.getElementById(cellId({ r: bottom, c: right })));
      setBox({ active: a, range: multi && tl && br ? new DOMRect(tl.left, tl.top, br.right - tl.left, br.bottom - tl.top) : null });
    };
    measure();
    const ro = new ResizeObserver(measure);
    if (grid.current) ro.observe(grid.current);
    return () => ro.disconnect();
  }, [active.r, active.c, top, bottom, left, right, multi, data.widths, rows, cols]); // eslint-disable-line react-hooks/exhaustive-deps

  const focusGrid = () => requestAnimationFrame(() => grid.current?.focus({ preventScroll: true }));
  const go = (p: Pos, extend = false) => {
    const q = { r: clamp(p.r, 0, rows - 1), c: clamp(p.c, 0, cols - 1) };
    if (extend) setEnd(q);
    else {
      setActive(q);
      setEnd(q);
    }
    setNameBox(null);
    requestAnimationFrame(() => reveal(document.getElementById(cellId(q)), wrap.current?.parentElement, { top: 27, left: 31 }));
  };
  const filled = (r: number, c: number) => rawAt(data.cells, r, c) !== "";
  /** ⌘ + arrow: to the end of the run of data, or the next data, or the edge */
  const jump = (from: Pos, dr: number, dc: number): Pos => {
    const inside = (r: number, c: number) => r >= 0 && r < rows && c >= 0 && c < cols;
    let { r, c } = from;
    if (!inside(r + dr, c + dc)) return from;
    if (filled(r, c) && filled(r + dr, c + dc)) {
      while (inside(r + dr, c + dc) && filled(r + dr, c + dc)) {
        r += dr;
        c += dc;
      }
      return { r, c };
    }
    r += dr;
    c += dc;
    while (inside(r, c) && !filled(r, c)) {
      if (!inside(r + dr, c + dc)) return { r, c };
      r += dr;
      c += dc;
    }
    return { r, c };
  };

  const startEdit = (value: string, mode: "replace" | "edit", where: "cell" | "bar" = "cell") => {
    setEdit({ value, mode, where });
    if (where === "cell")
      requestAnimationFrame(() => {
        const el = cellInput.current;
        if (!el) return;
        el.focus({ preventScroll: true });
        el.setSelectionRange(el.value.length, el.value.length);
      });
  };
  const commitEdit = (dr = 0, dc = 0) => {
    if (!edit) return;
    const v = edit.value;
    const prev = rawAt(data.cells, active.r, active.c);
    setEdit(null);
    if (v !== prev) {
      const next = cloneSheet(data);
      setRawAt(next.cells, active.r, active.c, v);
      const vals = evaluateSheet(next.cells);
      const out = shown(active, next, vals);
      save(next, v === "" ? `${cellRef(active)} cleared` : v.startsWith("=") ? `${cellRef(active)} is ${out}` : `${cellRef(active)} set to ${out}`);
    }
    go({ r: active.r + dr, c: active.c + dc });
    focusGrid();
  };
  const cancelEdit = () => {
    setEdit(null);
    focusGrid();
  };

  const selection = () => {
    const out: Pos[] = [];
    for (let r = top; r <= bottom; r++) for (let c = left; c <= right; c++) out.push({ r, c });
    return out;
  };
  const clearSel = () => {
    const next = cloneSheet(data);
    let n = 0;
    for (const p of selection())
      if (rawAt(next.cells, p.r, p.c) !== "") {
        setRawAt(next.cells, p.r, p.c, "");
        n++;
      }
    if (n) save(next, multi ? `Cleared ${n} cells` : `${cellRef(active)} cleared`);
  };
  const toggleBold = () => {
    const on = !styleAt(active)?.bold;
    const next = cloneSheet(data);
    for (const p of selection()) next.styles[`${p.r}:${p.c}`] = { ...next.styles[`${p.r}:${p.c}`], bold: on || undefined };
    save(next, on ? "Bold" : "Not bold");
  };
  const setFormat = (format: ShellCellFormat) => {
    const next = cloneSheet(data);
    for (const p of selection()) next.styles[`${p.r}:${p.c}`] = { ...next.styles[`${p.r}:${p.c}`], format: format === "general" ? undefined : format };
    save(next, `Format: ${FORMATS.find((f) => f[0] === format)?.[1]}`);
  };

  const sortBy = (dir: 1 | -1) => {
    const c = active.c;
    let last = size.rows - 1;
    while (last > 1 && (data.cells[last] ?? []).some((v) => v.startsWith("=") && v.includes(":"))) last--;
    const first = 1;
    if (last <= first) return setLive("Nothing to sort");
    const order = Array.from({ length: last - first + 1 }, (_, i) => first + i);
    order.sort((a, b) => {
      const x = cmpValues(values[a]?.[c], values[b]?.[c]);
      const empty = (v: CellValue | undefined) => v == null || v === "";
      return empty(values[a]?.[c]) || empty(values[b]?.[c]) ? x : x * dir;
    });
    const newIndex: Record<number, number> = {};
    order.forEach((old, k) => (newIndex[old] = first + k));
    const map = (p: Pos, edge: Edge) => (edge === "single" && p.r >= first && p.r <= last ? { r: newIndex[p.r], c: p.c } : p);
    const cells = data.cells.map((row) => [...row]);
    order.forEach((old, k) => (cells[first + k] = [...(data.cells[old] ?? [])]));
    save(remapSheet(data, map, cells), `Sorted rows ${first + 1} to ${last + 1} by ${colName(c)}, ${dir === 1 ? "A to Z" : "Z to A"}`);
  };

  const insertRow = (at: number) => {
    const cells = data.cells.map((r) => [...r]);
    if (at <= cells.length) cells.splice(at, 0, []);
    save(remapSheet(data, (p) => (p.r >= at ? { r: p.r + 1, c: p.c } : p), cells), `Row inserted at ${at + 1}`);
    go({ r: at, c: active.c });
  };
  const insertCol = (at: number) => {
    const cells = data.cells.map((r) => {
      const row = [...r];
      if (at <= row.length) row.splice(at, 0, "");
      return row;
    });
    const widths = [...data.widths];
    if (at <= widths.length) widths.splice(at, 0, COL_W);
    save({ ...remapSheet(data, (p) => (p.c >= at ? { r: p.r, c: p.c + 1 } : p), cells), widths }, `Column inserted at ${colName(at)}`);
    go({ r: active.r, c: at });
  };
  const deleteRows = (from: number, count: number) => {
    const cells = data.cells.map((r) => [...r]);
    cells.splice(from, count);
    const map = (p: Pos, edge: Edge) => {
      if (p.r < from) return p;
      if (p.r >= from + count) return { r: p.r - count, c: p.c };
      return edge === "start" ? { r: from, c: p.c } : edge === "end" ? { r: from - 1, c: p.c } : null;
    };
    save(remapSheet(data, map, cells), count > 1 ? `Rows ${from + 1} to ${from + count} deleted` : `Row ${from + 1} deleted`);
    go({ r: Math.min(from, rows - 1), c: active.c });
  };
  const deleteCols = (from: number, count: number) => {
    const cells = data.cells.map((r) => {
      const row = [...r];
      row.splice(from, count);
      return row;
    });
    const widths = [...data.widths];
    widths.splice(from, count);
    const map = (p: Pos, edge: Edge) => {
      if (p.c < from) return p;
      if (p.c >= from + count) return { r: p.r, c: p.c - count };
      return edge === "start" ? { r: p.r, c: from } : edge === "end" ? { r: p.r, c: from - 1 } : null;
    };
    save({ ...remapSheet(data, map, cells), widths }, count > 1 ? `Columns ${colName(from)} to ${colName(from + count - 1)} deleted` : `Column ${colName(from)} deleted`);
    go({ r: active.r, c: Math.min(from, cols - 1) });
  };

  // Copy, cut and paste as tab-separated text; a paste of your own copy keeps its formulas, moved like Excel does
  const copySelection = () => {
    const raw: string[][] = [];
    const text: string[] = [];
    for (let r = top; r <= bottom; r++) {
      const rr: string[] = [];
      const tt: string[] = [];
      for (let c = left; c <= right; c++) {
        rr.push(rawAt(data.cells, r, c));
        tt.push(shown({ r, c }));
      }
      raw.push(rr);
      text.push(tt.join("\t"));
    }
    const t = text.join("\n");
    clip.current = { text: t, raw, origin: { r: top, c: left } };
    return t;
  };
  const pasteText = (text: string) => {
    const mine = clip.current && clip.current.text === text.replace(/\r\n/g, "\n").replace(/\n$/, "") ? clip.current : null;
    const rowsIn = mine ? mine.raw : text.replace(/\r\n/g, "\n").replace(/\n$/, "").split("\n").map((l) => l.split("\t"));
    if (!rowsIn.length) return;
    const next = cloneSheet(data);
    const dr = top - (mine?.origin.r ?? top);
    const dc = left - (mine?.origin.c ?? left);
    rowsIn.forEach((row, i) =>
      row.forEach((v, j) => {
        const val = mine ? mapRefs(v, (p, _e, abs) => ({ r: abs.r ? p.r : p.r + dr, c: abs.c ? p.c : p.c + dc })) : v;
        setRawAt(next.cells, top + i, left + j, val);
      }),
    );
    save(next, `Pasted ${rowsIn.length} × ${Math.max(...rowsIn.map((r) => r.length))} cells`);
    setActive({ r: top, c: left });
    setEnd({ r: top + rowsIn.length - 1, c: left + Math.max(...rowsIn.map((r) => r.length)) - 1 });
  };
  const pasteFromMenu = () => {
    focusGrid();
    navigator.clipboard
      ?.readText()
      .then(pasteText)
      .catch(() => (clip.current ? pasteText(clip.current.text) : setLive(`Press ${keyLabel("⌘V")} to paste`)));
  };

  const onGridKey = (e: ReactKeyboardEvent<HTMLTableElement>) => {
    if (edit) {
      // Keys typed before the cell's field has the focus still land in it
      if (e.key.length === 1 && !e.metaKey && !e.ctrlKey && !e.altKey) {
        e.preventDefault();
        setEdit({ ...edit, value: edit.value + e.key });
      } else if (e.key === "Enter" || e.key === "Tab" || e.key === "Escape") onEditKey(e);
      return;
    }
    const m = modKey(e);
    const k = e.key;
    const dirs: Record<string, [number, number]> = { ArrowUp: [-1, 0], ArrowDown: [1, 0], ArrowLeft: [0, -1], ArrowRight: [0, 1] };
    if (dirs[k]) {
      e.preventDefault();
      const [dr, dc] = dirs[k];
      const from = e.shiftKey ? end : active;
      return go(m ? jump(from, dr, dc) : { r: from.r + dr, c: from.c + dc }, e.shiftKey);
    }
    if (k === "Tab") {
      const c = active.c + (e.shiftKey ? -1 : 1);
      if (c < 0 || c >= cols) return;
      e.preventDefault();
      return go({ r: active.r, c });
    }
    if (k === "Enter") {
      e.preventDefault();
      return go({ r: active.r + (e.shiftKey ? -1 : 1), c: active.c });
    }
    if (k === "F2") {
      e.preventDefault();
      return startEdit(rawAt(data.cells, active.r, active.c), "edit");
    }
    if (k === "Delete" || k === "Backspace") {
      e.preventDefault();
      return clearSel();
    }
    if (k === "Escape" && multi) {
      e.preventDefault();
      return go(active);
    }
    if (k === "Home") {
      e.preventDefault();
      return go({ r: m ? 0 : active.r, c: 0 }, e.shiftKey);
    }
    if (k === "End") {
      e.preventDefault();
      return go({ r: m ? Math.max(0, size.rows - 1) : active.r, c: Math.max(0, size.cols - 1) }, e.shiftKey);
    }
    if (k === "PageDown" || k === "PageUp") {
      e.preventDefault();
      return go({ r: active.r + (k === "PageDown" ? 10 : -10), c: active.c }, e.shiftKey);
    }
    if ((e.shiftKey && k === "F10") || k === "ContextMenu") {
      e.preventDefault();
      return setMenu({ kind: "ctx", anchor: below(document.getElementById(cellId(active))), focus: "first" });
    }
    if (m && !e.altKey) {
      const l = k.toLowerCase();
      if (l === "a") {
        e.preventDefault();
        setActive({ r: 0, c: 0 });
        setEnd({ r: rows - 1, c: cols - 1 });
        return setLive("All cells selected");
      }
      if (l === "z") return e.preventDefault(), e.shiftKey ? redo() : undo();
      if (l === "y") return e.preventDefault(), redo();
      if (l === "b") return e.preventDefault(), toggleBold();
      return;
    }
    if (k.length === 1 && !e.altKey && !e.ctrlKey && !e.metaKey) {
      e.preventDefault();
      startEdit(k, "replace");
    }
  };

  const onEditKey = (e: ReactKeyboardEvent<HTMLElement>) => {
    if (!edit) return;
    if (e.key === "Enter") {
      e.preventDefault();
      return commitEdit(e.shiftKey ? -1 : 1, 0);
    }
    if (e.key === "Tab") {
      e.preventDefault();
      return commitEdit(0, e.shiftKey ? -1 : 1);
    }
    if (e.key === "Escape") {
      e.preventDefault();
      return cancelEdit();
    }
    if (edit.mode === "replace" && edit.where === "cell" && e.key.startsWith("Arrow") && !edit.value.startsWith("=")) {
      e.preventDefault();
      const d: Record<string, [number, number]> = { ArrowUp: [-1, 0], ArrowDown: [1, 0], ArrowLeft: [0, -1], ArrowRight: [0, 1] };
      return commitEdit(...d[e.key]);
    }
    if (modKey(e) && e.key.toLowerCase() === "b") {
      e.preventDefault();
      toggleBold();
    }
  };

  // While a formula is typed, a click on a cell adds its name at the caret
  const insertRef = (p: Pos) => {
    if (!edit) return false;
    const input = edit.where === "cell" ? cellInput.current : barInput.current;
    const v = edit.value;
    const s = input?.selectionStart ?? v.length;
    const t = input?.selectionEnd ?? v.length;
    if (!v.startsWith("=") || !/[=(,+\-*/^&:<>]$/.test(v.slice(0, s).trimEnd())) return false;
    const ref = cellRef(p);
    const next = v.slice(0, s) + ref + v.slice(t);
    setEdit({ ...edit, value: next });
    requestAnimationFrame(() => {
      input?.focus({ preventScroll: true });
      input?.setSelectionRange(s + ref.length, s + ref.length);
    });
    return true;
  };

  const drag = useRef<"cells" | null>(null);
  useEffect(() => {
    const up = () => (drag.current = null);
    document.addEventListener("pointerup", up);
    return () => document.removeEventListener("pointerup", up);
  }, []);

  const onCellDown = (e: ReactPointerEvent<HTMLTableCellElement>, p: Pos) => {
    if (e.button === 2) {
      if (!(p.r >= top && p.r <= bottom && p.c >= left && p.c <= right)) go(p);
      return;
    }
    if (e.button !== 0) return;
    if (edit && insertRef(p)) return e.preventDefault();
    if (edit) commitEdit();
    e.preventDefault();
    grid.current?.focus({ preventScroll: true });
    if (e.shiftKey) setEnd(p);
    else {
      setActive(p);
      setEnd(p);
    }
    setNameBox(null);
    drag.current = "cells";
  };

  // Columns get wider or narrower from the edge of their header
  const resizeCol = (e: ReactPointerEvent<HTMLSpanElement>, c: number) => {
    e.preventDefault();
    e.stopPropagation();
    const el = e.currentTarget;
    el.setPointerCapture(e.pointerId);
    const x0 = e.clientX;
    const w0 = data.widths[c] ?? COL_W;
    const before = data;
    let last = w0;
    const move = (ev: PointerEvent) => {
      last = Math.max(36, Math.round(w0 + ev.clientX - x0));
      setData((d) => {
        const widths = [...d.widths];
        while (widths.length <= c) widths.push(COL_W);
        widths[c] = last;
        return { ...d, widths };
      });
    };
    const up = () => {
      el.removeEventListener("pointermove", move);
      el.removeEventListener("pointerup", up);
      if (last !== w0) {
        setHist((h) => ({ past: [...h.past.slice(-99), before], future: [] }));
        setData((d) => {
          emit(d);
          return d;
        });
        setLive(`Column ${colName(c)} is ${last} pixels wide`);
      }
    };
    el.addEventListener("pointermove", move);
    el.addEventListener("pointerup", up);
  };

  const menuItems = (): ShellMenuItem[] => {
    const fmt = styleAt(active)?.format ?? "general";
    const formatItems = FORMATS.map(([f, label, icon]) => ({ label, icon, checked: fmt === f, onSelect: () => setFormat(f) }));
    if (menu?.kind === "format") return formatItems;
    const rowItems: ShellMenuItem[] = [
      { label: "Insert row above", icon: InsertRowUpIcon, onSelect: () => insertRow(top) },
      { label: "Insert column left", icon: InsertColumnLeftIcon, onSelect: () => insertCol(left) },
      { label: bottom > top ? `Delete rows ${top + 1}–${bottom + 1}` : "Delete row", icon: DeleteRowIcon, divider: true, onSelect: () => deleteRows(top, bottom - top + 1) },
      { label: right > left ? `Delete columns ${colName(left)}–${colName(right)}` : "Delete column", icon: DeleteColumnIcon, onSelect: () => deleteCols(left, right - left + 1) },
    ];
    if (menu?.kind === "rows") return rowItems;
    return [
      {
        label: "Cut",
        icon: ScissorIcon,
        shortcut: keyLabel("⌘X"),
        onSelect: () => {
          grid.current?.focus({ preventScroll: true });
          if (!document.execCommand("cut")) {
            copySelection();
            clearSel();
          }
        },
      },
      {
        label: "Copy",
        icon: Copy01Icon,
        shortcut: keyLabel("⌘C"),
        onSelect: () => {
          grid.current?.focus({ preventScroll: true });
          if (!document.execCommand("copy")) navigator.clipboard?.writeText(copySelection());
        },
      },
      { label: "Paste", icon: ClipboardPasteIcon, shortcut: keyLabel("⌘V"), onSelect: pasteFromMenu },
      {
        label: "Insert",
        icon: Add01Icon,
        divider: true,
        submenu: [
          { label: "Row above", icon: InsertRowUpIcon, onSelect: () => insertRow(top) },
          { label: "Row below", icon: InsertRowDownIcon, onSelect: () => insertRow(bottom + 1) },
          { label: "Column left", icon: InsertColumnLeftIcon, onSelect: () => insertCol(left) },
          { label: "Column right", icon: InsertColumnRightIcon, onSelect: () => insertCol(right + 1) },
        ],
      },
      {
        label: "Delete",
        icon: Delete02Icon,
        submenu: [
          { label: "Clear contents", icon: EraserIcon, shortcut: "⌫", onSelect: clearSel },
          { label: "Delete row", icon: DeleteRowIcon, divider: true, onSelect: () => deleteRows(top, bottom - top + 1) },
          { label: "Delete column", icon: DeleteColumnIcon, onSelect: () => deleteCols(left, right - left + 1) },
        ],
      },
      {
        label: "Sort",
        icon: SortingAZ01Icon,
        submenu: [
          { label: `A to Z by ${colName(active.c)}`, icon: SortingAZ01Icon, onSelect: () => sortBy(1) },
          { label: `Z to A by ${colName(active.c)}`, icon: SortingZA01Icon, onSelect: () => sortBy(-1) },
        ],
      },
      { label: "Format", icon: TextFontIcon, submenu: [...formatItems, { label: "Bold", icon: TextBoldIcon, shortcut: keyLabel("⌘B"), divider: true, checked: Boolean(styleAt(active)?.bold), onSelect: toggleBold }] },
    ];
  };

  const ref = multi ? `${cellRef({ r: top, c: left })}:${cellRef({ r: bottom, c: right })}` : cellRef(active);
  const barValue = edit ? edit.value : rawAt(data.cells, active.r, active.c);
  const widthOf = (c: number) => data.widths[c] ?? COL_W;
  const fmt = styleAt(active)?.format ?? "general";
  return (
    <div className="ui-as__art">
      <ArtifactHead name={name} kind="sheet" from={from} updated={artifact?.updated}>
        <Toolbar label="Sheet">
          <Tool label="Undo" icon={Undo02Icon} shortcut="⌘Z" disabled={!hist.past.length} onClick={undo} />
          <Tool label="Redo" icon={Redo02Icon} shortcut="⇧⌘Z" disabled={!hist.future.length} onClick={redo} />
          <ToolGap />
          <Tool label="Bold" icon={TextBoldIcon} shortcut="⌘B" pressed={Boolean(styleAt(active)?.bold)} onClick={toggleBold} />
          <Tool label="Number format" icon={FORMATS.find((f) => f[0] === fmt)?.[2] ?? TextFontIcon} popup expanded={menu?.kind === "format"} onClick={(e) => setMenu(menu?.kind === "format" ? null : { kind: "format", anchor: e.currentTarget, focus: e.detail ? "menu" : "first" })} />
          <ToolGap />
          <Tool label={`Sort A to Z by ${colName(active.c)}`} icon={SortingAZ01Icon} onClick={() => sortBy(1)} />
          <Tool label={`Sort Z to A by ${colName(active.c)}`} icon={SortingZA01Icon} onClick={() => sortBy(-1)} />
          <ToolGap />
          <Tool label="Rows and columns" icon={GridTableIcon} popup expanded={menu?.kind === "rows"} onClick={(e) => setMenu(menu?.kind === "rows" ? null : { kind: "rows", anchor: e.currentTarget, focus: e.detail ? "menu" : "first" })} />
        </Toolbar>
      </ArtifactHead>
      <div className="ui-as__fbar">
        <input
          className="ui-as__fbar-ref"
          aria-label="Cell reference – type one to go there"
          value={nameBox ?? ref}
          spellCheck={false}
          onFocus={(e) => e.currentTarget.select()}
          onChange={(e) => setNameBox(e.target.value)}
          onBlur={() => setNameBox(null)}
          onKeyDown={(e) => {
            if (e.key === "Escape") {
              e.preventDefault();
              setNameBox(null);
              return focusGrid();
            }
            if (e.key !== "Enter") return;
            e.preventDefault();
            const [a, b] = (nameBox ?? ref).split(":").map((s) => readRef(s));
            if (!a) return setLive(`${nameBox} isn't a cell`);
            go(a);
            if (b) setEnd({ r: clamp(b.r, 0, rows - 1), c: clamp(b.c, 0, cols - 1) });
            focusGrid();
          }}
        />
        <span className="ui-as__fbar-fx" aria-hidden="true">
          fx
        </span>
        <input
          ref={barInput}
          className="ui-as__fbar-input"
          aria-label={`Contents of ${cellRef(active)}`}
          value={barValue}
          spellCheck={false}
          onFocus={() => {
            if (!edit) setEdit({ value: rawAt(data.cells, active.r, active.c), mode: "edit", where: "bar" });
            else if (edit.where === "cell") setEdit({ ...edit, where: "bar" });
          }}
          onChange={(e) => setEdit({ value: e.target.value, mode: "edit", where: "bar" })}
          onKeyDown={onEditKey}
          onBlur={(e) => {
            if (edit?.where === "bar" && !wrap.current?.contains(e.relatedTarget as Node)) commitEdit();
          }}
        />
      </div>
      <div className="ui-as__art-scroll ui-as__sheet-scroll">
        <div ref={wrap} className="ui-as__sheet-wrap">
          <table
            ref={grid}
            className="ui-as__sheet"
            role="grid"
            aria-label={`${name}, sheet`}
            aria-rowcount={rows + 1}
            aria-colcount={cols + 1}
            aria-multiselectable="true"
            aria-activedescendant={cellId(active)}
            tabIndex={0}
            onKeyDown={onGridKey}
            onCopy={(e) => {
              if (edit) return;
              e.preventDefault();
              e.clipboardData.setData("text/plain", copySelection());
              setLive(multi ? `Copied ${(bottom - top + 1) * (right - left + 1)} cells` : `Copied ${cellRef(active)}`);
            }}
            onCut={(e) => {
              if (edit) return;
              e.preventDefault();
              e.clipboardData.setData("text/plain", copySelection());
              clearSel();
            }}
            onPaste={(e) => {
              if (edit) return;
              e.preventDefault();
              pasteText(e.clipboardData.getData("text/plain"));
            }}
            onContextMenu={(e) => {
              e.preventDefault();
              setMenu({ kind: "ctx", anchor: { x: e.clientX, y: e.clientY }, focus: "menu" });
            }}
          >
            <colgroup>
              <col style={{ width: 30 }} />
              {Array.from({ length: cols }, (_, c) => (
                <col key={c} style={{ width: widthOf(c) }} />
              ))}
            </colgroup>
            <thead>
              <tr>
                <th className="ui-as__sheet-corner" aria-label="Select all" onPointerDown={(e) => (e.preventDefault(), setActive({ r: 0, c: 0 }), setEnd({ r: rows - 1, c: cols - 1 }), grid.current?.focus())} />
                {Array.from({ length: cols }, (_, c) => (
                  <th
                    key={c}
                    scope="col"
                    aria-label={`Column ${colName(c)}`}
                    data-on={(c >= left && c <= right) || undefined}
                    onPointerDown={(e) => {
                      if (e.button !== 0) return;
                      e.preventDefault();
                      grid.current?.focus({ preventScroll: true });
                      if (e.shiftKey) setEnd({ r: rows - 1, c });
                      else {
                        setActive({ r: 0, c });
                        setEnd({ r: rows - 1, c });
                      }
                    }}
                  >
                    {colName(c)}
                    <span className="ui-as__col-grip" aria-hidden="true" onPointerDown={(e) => resizeCol(e, c)} onDoubleClick={() => save({ ...data, widths: data.widths.map((w, i) => (i === c ? COL_W : w)) })} />
                  </th>
                ))}
              </tr>
            </thead>
            <tbody>
              {Array.from({ length: rows }, (_, r) => (
                <tr key={r}>
                  <th
                    scope="row"
                    aria-label={`Row ${r + 1}`}
                    data-on={(r >= top && r <= bottom) || undefined}
                    onPointerDown={(e) => {
                      if (e.button !== 0) return;
                      e.preventDefault();
                      grid.current?.focus({ preventScroll: true });
                      if (e.shiftKey) setEnd({ r, c: cols - 1 });
                      else {
                        setActive({ r, c: 0 });
                        setEnd({ r, c: cols - 1 });
                      }
                    }}
                  >
                    {r + 1}
                  </th>
                  {Array.from({ length: cols }, (_, c) => {
                    const p = { r, c };
                    const v = values[r]?.[c];
                    const st = data.styles[`${r}:${c}`];
                    const text = edit && edit.where === "bar" && r === active.r && c === active.c ? edit.value : formatValue(v, st?.format);
                    const sel = r >= top && r <= bottom && c >= left && c <= right;
                    return (
                      <td
                        key={c}
                        id={cellId(p)}
                        role="gridcell"
                        aria-label={`${text || "Empty"}, ${cellRef(p)}`}
                        aria-selected={sel}
                        data-num={typeof v === "number" || undefined}
                        data-bold={st?.bold || undefined}
                        data-error={(typeof v === "string" && /^#[A-Z/0!?]+[!?]?$/.test(v)) || undefined}
                        data-sel={(sel && multi) || undefined}
                        onPointerDown={(e) => onCellDown(e, p)}
                        onPointerEnter={() => drag.current === "cells" && setEnd(p)}
                        onDoubleClick={() => startEdit(rawAt(data.cells, r, c), "edit")}
                      >
                        {text}
                      </td>
                    );
                  })}
                </tr>
              ))}
            </tbody>
          </table>
          {box.range && <span className="ui-as__sel-range" aria-hidden="true" style={{ left: box.range.left, top: box.range.top, width: box.range.width, height: box.range.height }} />}
          {box.active && (
            <span className="ui-as__sel-active" aria-hidden="true" data-editing={edit?.where === "cell" || undefined} style={{ left: box.active.left, top: box.active.top, width: box.active.width, height: box.active.height }}>
              {!edit && <span className="ui-as__sel-handle" />}
            </span>
          )}
          {edit?.where === "cell" && box.active && (
            <input
              ref={cellInput}
              className="ui-as__cell-input"
              aria-label={`Edit ${cellRef(active)}`}
              value={edit.value}
              spellCheck={false}
              data-num={typeof values[active.r]?.[active.c] === "number" && !edit.value.startsWith("=") ? "" : undefined}
              data-bold={styleAt(active)?.bold || undefined}
              style={{ left: box.active.left, top: box.active.top, minWidth: box.active.width, height: box.active.height }}
              onChange={(e) => setEdit({ ...edit, value: e.target.value })}
              onKeyDown={onEditKey}
              onBlur={(e) => {
                if (e.relatedTarget === barInput.current) return;
                if (edit && !wrap.current?.contains(e.relatedTarget as Node)) commitEdit();
              }}
            />
          )}
        </div>
      </div>
      <span className="ui-as__sr" role="status" aria-live="polite">
        {live}
      </span>
      <ShellMenu
        anchor={menu?.anchor ?? null}
        focus={menu?.focus}
        label={menu?.kind === "format" ? "Number format" : menu?.kind === "rows" ? "Rows and columns" : ref}
        onClose={(why) => {
          const kind = menu?.kind;
          setMenu(null);
          if (kind === "ctx" || why === "pick") focusGrid();
        }}
        items={menuItems()}
      />
    </div>
  );
}


/* ---------- The formula engine ---------- */

const colName = (c: number) => {
  let s = "";
  let n = c + 1;
  while (n > 0) {
    const m = (n - 1) % 26;
    s = String.fromCharCode(65 + m) + s;
    n = Math.floor((n - 1) / 26);
  }
  return s;
};

type CellValue = number | string | boolean | null;

/** Evaluates every cell: numbers, text and formulas (= with + - * / ^, &, comparisons, ranges and functions) */
function evaluateSheet(table: string[][]): CellValue[][] {
  const cache = new Map<string, CellValue>();
  const visiting = new Set<string>();
  const raw = (r: number, c: number) => table[r]?.[c] ?? "";
  const valueAt = (r: number, c: number): CellValue => {
    const key = `${r}:${c}`;
    if (cache.has(key)) return cache.get(key)!;
    if (visiting.has(key)) return "#CYCLE!";
    visiting.add(key);
    const v = parseCell(raw(r, c), valueAt);
    visiting.delete(key);
    cache.set(key, v);
    return v;
  };
  const rows = table.length;
  return Array.from({ length: rows }, (_, r) => Array.from({ length: table[r]?.length ?? 0 }, (_, c) => valueAt(r, c)));
}

function parseCell(text: string, valueAt: (r: number, c: number) => CellValue): CellValue {
  const t = text.trim();
  if (t === "") return null;
  if (t.startsWith("=")) {
    try {
      return evalFormula(t.slice(1), valueAt);
    } catch (e) {
      return e instanceof Error && e.message.startsWith("#") ? e.message : "#ERROR!";
    }
  }
  const num = toNumber(t);
  return num ?? text;
}

function toNumber(t: string): number | null {
  const s = t.replace(/[,\s$€£]/g, "");
  if (/^-?\d+(\.\d+)?%$/.test(s)) return Number(s.slice(0, -1)) / 100;
  if (/^-?(\d+\.?\d*|\.\d+)(e-?\d+)?$/i.test(s)) return Number(s);
  return null;
}

/** A small recursive-descent parser for spreadsheet formulas */
function evalFormula(src: string, valueAt: (r: number, c: number) => CellValue): CellValue {
  const tokens = src.match(/\s*(\d+\.?\d*%?|\.\d+%?|"[^"]*"|[A-Za-z]+\d+:[A-Za-z]+\d+|[A-Za-z_][A-Za-z0-9_.]*|<=|>=|<>|[-+*/^&(),<>=:])/g)?.map((x) => x.trim()) ?? [];
  let i = 0;
  const peek = () => tokens[i];
  const next = () => tokens[i++];
  const ref = (s: string) => {
    const m = /^([A-Za-z]+)(\d+)$/.exec(s);
    if (!m) return null;
    let c = 0;
    for (const ch of m[1].toUpperCase()) c = c * 26 + (ch.charCodeAt(0) - 64);
    return { r: Number(m[2]) - 1, c: c - 1 };
  };
  const range = (s: string): CellValue[] => {
    const [a, b] = s.split(":").map(ref);
    if (!a || !b) throw new Error("#REF!");
    const out: CellValue[] = [];
    for (let r = Math.min(a.r, b.r); r <= Math.max(a.r, b.r); r++) for (let c = Math.min(a.c, b.c); c <= Math.max(a.c, b.c); c++) out.push(valueAt(r, c));
    return out;
  };
  const num = (v: CellValue | CellValue[]): number => {
    if (Array.isArray(v)) return num(v[0] ?? null);
    if (typeof v === "number") return v;
    if (typeof v === "boolean") return v ? 1 : 0;
    if (v == null || v === "") return 0;
    if (typeof v === "string" && v.startsWith("#")) throw new Error(v);
    const n = toNumber(String(v));
    if (n == null) throw new Error("#VALUE!");
    return n;
  };
  const flat = (args: (CellValue | CellValue[])[]) => args.flatMap((a) => (Array.isArray(a) ? a : [a]));
  const nums = (args: (CellValue | CellValue[])[]) => flat(args).filter((v): v is number => typeof v === "number");
  const fns: Record<string, (args: (CellValue | CellValue[])[]) => CellValue> = {
    SUM: (a) => nums(a).reduce((s, n) => s + n, 0),
    AVERAGE: (a) => {
      const n = nums(a);
      if (!n.length) throw new Error("#DIV/0!");
      return n.reduce((s, x) => s + x, 0) / n.length;
    },
    MIN: (a) => (nums(a).length ? Math.min(...nums(a)) : 0),
    MAX: (a) => (nums(a).length ? Math.max(...nums(a)) : 0),
    COUNT: (a) => nums(a).length,
    COUNTA: (a) => flat(a).filter((v) => v !== null && v !== "").length,
    ROUND: (a) => {
      const p = 10 ** num(a[1] ?? 0);
      return Math.round(num(a[0]) * p) / p;
    },
    ABS: (a) => Math.abs(num(a[0])),
    IF: (a) => {
      const c = a[0];
      const truthy = Array.isArray(c) ? Boolean(c[0]) : typeof c === "string" ? c !== "" : Boolean(c);
      const v = truthy ? a[1] : a[2];
      return Array.isArray(v) ? (v[0] ?? null) : (v ?? (truthy ? true : false));
    },
    AND: (a) => flat(a).every(Boolean),
    OR: (a) => flat(a).some(Boolean),
    NOT: (a) => !num(a[0]),
    CONCAT: (a) => flat(a).map((v) => (v == null ? "" : String(v))).join(""),
  };

  const primary = (): CellValue | CellValue[] => {
    const t = next();
    if (t == null) throw new Error("#ERROR!");
    if (t === "(") {
      const v = compare();
      if (next() !== ")") throw new Error("#ERROR!");
      return v;
    }
    if (t === "-") return -num(primary());
    if (t === "+") return num(primary());
    if (t.startsWith('"')) return t.slice(1, -1);
    if (/^\d|^\./.test(t)) return t.endsWith("%") ? Number(t.slice(0, -1)) / 100 : Number(t);
    if (t.includes(":")) return range(t);
    const upper = t.toUpperCase();
    if (upper === "TRUE") return true;
    if (upper === "FALSE") return false;
    if (peek() === "(") {
      next();
      const args: (CellValue | CellValue[])[] = [];
      if (peek() !== ")") {
        args.push(compare());
        while (peek() === ",") {
          next();
          args.push(compare());
        }
      }
      if (next() !== ")") throw new Error("#ERROR!");
      const fn = fns[upper];
      if (!fn) throw new Error("#NAME?");
      return fn(args);
    }
    const cell = ref(t);
    if (!cell) throw new Error("#NAME?");
    return valueAt(cell.r, cell.c);
  };
  const power = (): CellValue | CellValue[] => {
    let v = primary();
    while (peek() === "^") {
      next();
      v = num(v) ** num(primary());
    }
    return v;
  };
  const term = (): CellValue | CellValue[] => {
    let v = power();
    while (peek() === "*" || peek() === "/") {
      const op = next();
      const r = num(power());
      if (op === "/" && r === 0) throw new Error("#DIV/0!");
      v = op === "*" ? num(v) * r : num(v) / r;
    }
    return v;
  };
  const sum = (): CellValue | CellValue[] => {
    let v = term();
    while (peek() === "+" || peek() === "-") {
      const op = next();
      const r = num(term());
      v = op === "+" ? num(v) + r : num(v) - r;
    }
    return v;
  };
  const concat = (): CellValue | CellValue[] => {
    let v = sum();
    while (peek() === "&") {
      next();
      const r = sum();
      const s = (x: CellValue | CellValue[]) => {
        const y = Array.isArray(x) ? x[0] : x;
        return y == null ? "" : String(y);
      };
      v = s(v) + s(r);
    }
    return v;
  };
  const compare = (): CellValue | CellValue[] => {
    const v = concat();
    const op = peek();
    if (op === "=" || op === "<" || op === ">" || op === "<=" || op === ">=" || op === "<>") {
      next();
      const r = concat();
      const a = Array.isArray(v) ? v[0] : v;
      const b = Array.isArray(r) ? r[0] : r;
      const x = typeof a === "number" && typeof b === "number" ? [a, b] : [String(a ?? ""), String(b ?? "")];
      switch (op) {
        case "=":
          return x[0] === x[1];
        case "<>":
          return x[0] !== x[1];
        case "<":
          return x[0] < x[1];
        case ">":
          return x[0] > x[1];
        case "<=":
          return x[0] <= x[1];
        default:
          return x[0] >= x[1];
      }
    }
    return v;
  };
  const out = compare();
  if (i < tokens.length) throw new Error("#ERROR!");
  return Array.isArray(out) ? (out[0] ?? null) : out;
}

function formatValue(v: CellValue | undefined, format: ShellCellFormat = "general"): string {
  if (v == null) return "";
  if (typeof v === "boolean") return v ? "TRUE" : "FALSE";
  if (typeof v === "string") return v;
  if (format === "currency") return new Intl.NumberFormat("en-US", { style: "currency", currency: "USD" }).format(v);
  if (format === "percent") return new Intl.NumberFormat("en-US", { style: "percent", maximumFractionDigits: 2 }).format(v);
  if (format === "number") return new Intl.NumberFormat("en-US", { maximumFractionDigits: 2 }).format(v);
  return String(Math.round(v * 1e10) / 1e10);
}

/* ---------- Folder – a folder you browse like Finder ---------- */

type FNode = { name: string; size?: string; modified?: string; kind?: string; files?: FNode[] };
const toNode = (f: string | ShellFile): FNode =>
  typeof f === "string" ? (ext(f) ? { name: f } : { name: f, files: [] }) : { ...f, files: f.files ? f.files.map(toNode) : ext(f.name) ? undefined : [] };
const isFolder = (n: FNode) => Array.isArray(n.files);
const kindLabel = (n: FNode) => {
  if (n.kind) return n.kind;
  if (isFolder(n)) return "Folder";
  const k = artifactKind(n.name);
  return k === "doc" ? "Document" : k === "sheet" ? "Spreadsheet" : k === "code" ? "Code" : k === "image" ? "Image" : k === "pdf" ? "PDF document" : `${ext(n.name).toUpperCase() || "Plain"} file`;
};
const byName = (a: FNode, b: FNode) => (isFolder(a) === isFolder(b) ? a.name.localeCompare(b.name, undefined, { numeric: true, sensitivity: "base" }) : isFolder(a) ? -1 : 1);
const sizeBytes = (s?: string) => {
  const m = /^([\d.]+)\s*(b|kb|mb|gb)?/i.exec(s ?? "");
  if (!m) return -1;
  return Number(m[1]) * ({ b: 1, kb: 1e3, mb: 1e6, gb: 1e9 }[(m[2] ?? "b").toLowerCase() as "b"] ?? 1);
};
const uniqueName = (taken: string[], want: string) => {
  if (!taken.includes(want)) return want;
  const e = ext(want);
  const stem = e ? want.slice(0, -(e.length + 1)) : want;
  for (let i = 2; ; i++) {
    const n = `${stem} ${i}${e ? `.${e}` : ""}`;
    if (!taken.includes(n)) return n;
  }
};
const copyName = (taken: string[], name: string) => {
  const e = ext(name);
  const stem = e ? name.slice(0, -(e.length + 1)) : name;
  return uniqueName(taken, `${stem} copy${e ? `.${e}` : ""}`);
};

/** A small preview: what Quick Look shows */
function MiniPreview({ name, node, artifact }: { name: string; node?: FNode; artifact?: ShellArtifact }) {
  const kind = artifactKind(name, artifact);
  if (artifact?.doc)
    return (
      <div className="ui-as__ql-doc">
        <strong>{artifact.doc.title}</strong>
        {(artifact.doc.paragraphs ?? []).slice(0, 3).map((p, i) => (
          <p key={i}>{p}</p>
        ))}
        {artifact.doc.bullets?.length ? (
          <ul>
            {artifact.doc.bullets.slice(0, 6).map((b, i) => (
              <li key={i}>{b.replace(/^\[( |x)\] /i, "")}</li>
            ))}
          </ul>
        ) : null}
        {artifact.doc.html && !artifact.doc.paragraphs && <p>{new DOMParser().parseFromString(artifact.doc.html, "text/html").body.textContent?.slice(0, 400)}</p>}
      </div>
    );
  if (artifact?.table) {
    const vals = evaluateSheet(artifact.table);
    return (
      <table className="ui-as__ql-table">
        <tbody>
          {artifact.table.slice(0, 8).map((row, r) => (
            <tr key={r}>
              {row.slice(0, 5).map((_, c) => (
                <td key={c} data-num={typeof vals[r]?.[c] === "number" || undefined}>
                  {formatValue(vals[r]?.[c], artifact.sheet?.styles?.[`${r}:${c}`]?.format)}
                </td>
              ))}
            </tr>
          ))}
        </tbody>
      </table>
    );
  }
  if (artifact?.code != null) return <pre className="ui-as__ql-code">{artifact.code.split("\n").slice(0, 16).join("\n")}</pre>;
  if (artifact?.image || kind === "image") return <ImageArt name={name} blocks={Array.isArray(artifact?.image) ? artifact.image : defaultImage} />;
  if (artifact?.preview) return <div className="ui-as__ql-own">{artifact.preview}</div>;
  return (
    <div className="ui-as__ql-file">
      <ArtifactGlyph kind={node && isFolder(node) ? "folder" : kind} size={48} />
      <span>{node && isFolder(node) ? `${node.files?.length ?? 0} items` : [node?.size, node && kindLabel(node)].filter(Boolean).join(" · ")}</span>
    </div>
  );
}

function FolderViewer({ name, from, artifact, onChange, onOpenFile, artifactOf }: ViewerProps) {
  const uid = useId().replace(/:/g, "");
  const [tree, setTree] = useState<FNode[]>(() => (artifact?.files ?? []).map(toNode));
  const [path, setPath] = useState<string[]>([]);
  const [hist, setHist] = useState<{ back: string[][]; fwd: string[][] }>({ back: [], fwd: [] });
  const [sel, setSel] = useState<string[]>([]);
  const [focus, setFocus] = useState<string | null>(null);
  const [anchor, setAnchor] = useState<string | null>(null);
  const [view, setView] = useState<"list" | "icons">("list");
  const [query, setQuery] = useState<string | null>(null);
  const [sort, setSort] = useState<{ by: "name" | "modified" | "size"; dir: 1 | -1 }>({ by: "name", dir: 1 });
  const [renaming, setRenaming] = useState<string | null>(null);
  const [look, setLook] = useState<string | null>(null);
  const [menu, setMenu] = useState<{ anchor: ShellMenuAnchor; focus: "first" | "menu"; on: string | null } | null>(null);
  const [live, setLive] = useState("");
  const list = useRef<HTMLDivElement>(null);
  const lookRef = useRef<HTMLDivElement>(null);
  const typed = useRef({ text: "", at: 0 });
  const latest = useRef({ artifact, onChange });
  useLayoutEffect(() => {
    latest.current = { artifact, onChange };
  });

  const folderAt = (nodes: FNode[], p: string[]): FNode[] => {
    let cur = nodes;
    for (const seg of p) cur = cur.find((n) => n.name === seg && isFolder(n))?.files ?? [];
    return cur;
  };
  const here = folderAt(tree, path);
  const q = query?.trim().toLowerCase() ?? "";
  const items = [...here]
    .filter((n) => !q || n.name.toLowerCase().includes(q))
    .sort((a, b) => {
      if (sort.by === "name") return byName(a, b) * sort.dir;
      if (isFolder(a) !== isFolder(b)) return isFolder(a) ? -1 : 1;
      if (sort.by === "size") return (sizeBytes(a.size) - sizeBytes(b.size)) * sort.dir;
      return (a.modified ?? "").localeCompare(b.modified ?? "") * sort.dir;
    });
  const names = items.map((n) => n.name);
  const optId = (n: string) => `${uid}-${encodeURIComponent(n).replace(/[^a-zA-Z0-9-_]/g, "_")}`;
  const title = path[path.length - 1] ?? name;

  /** Replaces the open folder's list and saves the tree */
  const writeHere = (next: FNode[], say?: string) => {
    const put = (nodes: FNode[], p: string[]): FNode[] => (p.length ? nodes.map((n) => (n.name === p[0] && isFolder(n) ? { ...n, files: put(n.files ?? [], p.slice(1)) } : n)) : next);
    const t = put(tree, path);
    setTree(t);
    const { artifact: a, onChange: change } = latest.current;
    change({ ...a, files: t as ShellFile[] });
    if (say) setLive(say);
  };

  const goTo = (p: string[], record = true) => {
    if (record) setHist((h) => ({ back: [...h.back, path], fwd: [] }));
    setPath(p);
    setSel([]);
    setFocus(null);
    setAnchor(null);
    setLook(null);
    setQuery(null);
    setLive(p.length ? `${p[p.length - 1]}, ${folderAt(tree, p).length} items` : `${name}, ${tree.length} items`);
    requestAnimationFrame(() => list.current?.focus({ preventScroll: true }));
  };
  const back = () => {
    const prev = hist.back[hist.back.length - 1];
    if (!prev) return;
    setHist({ back: hist.back.slice(0, -1), fwd: [path, ...hist.fwd] });
    goTo(prev, false);
  };
  const forward = () => {
    const next = hist.fwd[0];
    if (!next) return;
    setHist({ back: [...hist.back, path], fwd: hist.fwd.slice(1) });
    goTo(next, false);
  };
  const up = () => path.length && goTo(path.slice(0, -1));

  const open = (n: FNode | undefined) => {
    if (!n) return;
    if (isFolder(n)) return goTo([...path, n.name]);
    onOpenFile(n.name);
  };
  const pick = (n: string, how: "only" | "toggle" | "range") => {
    if (how === "toggle") {
      setSel((s) => (s.includes(n) ? s.filter((x) => x !== n) : [...s, n]));
      setAnchor(n);
    } else if (how === "range" && anchor && names.includes(anchor)) {
      const [a, b] = [names.indexOf(anchor), names.indexOf(n)].sort((x, y) => x - y);
      setSel(names.slice(a, b + 1));
    } else {
      setSel([n]);
      setAnchor(n);
    }
    setFocus(n);
    requestAnimationFrame(() => reveal(document.getElementById(optId(n)), list.current?.parentElement));
  };

  const duplicate = () => {
    if (!sel.length) return;
    const taken = here.map((n) => n.name);
    const copies: FNode[] = [];
    for (const n of here.filter((x) => sel.includes(x.name))) {
      const c = { ...n, name: copyName([...taken, ...copies.map((x) => x.name)], n.name), modified: "Just now" };
      copies.push(c);
    }
    writeHere([...here, ...copies], copies.length > 1 ? `Duplicated ${copies.length} items` : `Duplicated as ${copies[0].name}`);
    setSel(copies.map((c) => c.name));
    setFocus(copies[copies.length - 1].name);
  };
  const trash = () => {
    if (!sel.length) return;
    const i = Math.max(0, names.indexOf(focus ?? sel[0]));
    const rest = here.filter((n) => !sel.includes(n.name));
    writeHere(rest, sel.length > 1 ? `Moved ${sel.length} items to the trash` : `Moved ${sel[0]} to the trash`);
    const left = names.filter((n) => !sel.includes(n));
    const next = left[Math.min(i, left.length - 1)];
    setSel(next ? [next] : []);
    setFocus(next ?? null);
    setAnchor(next ?? null);
  };
  const newFolder = () => {
    const n = uniqueName(
      here.map((x) => x.name),
      "untitled folder",
    );
    writeHere([...here, { name: n, files: [], modified: "Just now" }], `New folder ${n}`);
    setSel([n]);
    setFocus(n);
    setRenaming(n);
  };
  const rename = (from: string, to: string) => {
    setRenaming(null);
    const v = to.trim();
    requestAnimationFrame(() => list.current?.focus({ preventScroll: true }));
    if (!v || v === from) return;
    if (here.some((n) => n.name === v)) return setLive(`There's already an item named ${v}`);
    writeHere(
      here.map((n) => (n.name === from ? { ...n, name: v } : n)),
      `Renamed to ${v}`,
    );
    setSel([v]);
    setFocus(v);
  };

  const columns = () => {
    if (view === "list" || !list.current) return 1;
    const first = list.current.querySelector<HTMLElement>('[role="option"]');
    return first ? Math.max(1, Math.round(list.current.clientWidth / (first.offsetWidth + 6))) : 1;
  };

  const onKey = (e: ReactKeyboardEvent<HTMLDivElement>) => {
    if (renaming) return;
    const m = modKey(e);
    const k = e.key;
    const at = focus ? names.indexOf(focus) : -1;
    const move = (to: number) => {
      e.preventDefault();
      if (!names.length) return;
      const n = names[clamp(to, 0, names.length - 1)];
      pick(n, e.shiftKey ? "range" : "only");
    };
    if (m && k === "[") return e.preventDefault(), back();
    if (m && k === "]") return e.preventDefault(), forward();
    if (m && k === "ArrowUp") return e.preventDefault(), up();
    if (m && k === "ArrowDown") return e.preventDefault(), open(items[at]);
    if (m && (k === "Backspace" || k === "Delete")) return e.preventDefault(), trash();
    if (m && !e.shiftKey && k.toLowerCase() === "d") return e.preventDefault(), duplicate();
    if (m && e.shiftKey && k.toLowerCase() === "n") return e.preventDefault(), newFolder();
    if (m && k === "1") return e.preventDefault(), setView("list");
    if (m && k === "2") return e.preventDefault(), setView("icons");
    if (m && k.toLowerCase() === "f") return e.preventDefault(), setQuery(query ?? "");
    if (m && k.toLowerCase() === "a") {
      e.preventDefault();
      setSel(names);
      return setLive(`${names.length} items selected`);
    }
    const cols = columns();
    if (k === "ArrowDown") return move(at < 0 ? 0 : at + cols);
    if (k === "ArrowUp") return move(at < 0 ? 0 : at - cols);
    if (k === "ArrowRight" && view === "icons") return move(at + 1);
    if (k === "ArrowLeft" && view === "icons") return move(at - 1);
    if (k === "Home") return move(0);
    if (k === "End") return move(names.length - 1);
    if (k === "Enter") return e.preventDefault(), open(items[at]);
    if (k === " ") {
      e.preventDefault();
      if (focus) setLook(look ? null : focus);
      return;
    }
    if (k === "F2" && focus) return e.preventDefault(), setRenaming(focus);
    if (k === "Escape") {
      if (query != null) return e.preventDefault(), setQuery(null);
      if (sel.length) return e.preventDefault(), setSel([]);
      return;
    }
    if ((e.shiftKey && k === "F10") || k === "ContextMenu") {
      e.preventDefault();
      return setMenu({ anchor: below(focus ? document.getElementById(optId(focus)) : list.current), focus: "first", on: focus });
    }
    if (k.length === 1 && !m && !e.altKey) {
      e.preventDefault();
      const now = e.timeStamp;
      typed.current.text = now - typed.current.at > 700 ? k : typed.current.text + k;
      typed.current.at = now;
      const t = typed.current.text.toLowerCase();
      const hit = names.find((n) => n.toLowerCase().startsWith(t));
      if (hit) pick(hit, "only");
    }
  };

  // Quick Look takes the focus and follows the selection; Space or Esc closes it
  useEffect(() => {
    if (look) lookRef.current?.focus({ preventScroll: true });
  }, [look]);
  const lookNode = here.find((n) => n.name === look);

  const menuItems = (): ShellMenuItem[] => {
    if (menu?.on) {
      const n = here.find((x) => x.name === menu.on);
      return [
        { label: n && isFolder(n) ? "Open" : "Open in a tab", icon: n && isFolder(n) ? FolderOpenIcon : SquareArrowUpRightIcon, shortcut: "↵", onSelect: () => open(n) },
        { label: "Quick Look", icon: ViewIcon, shortcut: "Space", onSelect: () => setLook(menu.on) },
        { label: "Rename", icon: PencilEdit02Icon, shortcut: "F2", divider: true, disabled: sel.length > 1, onSelect: () => setRenaming(menu.on) },
        { label: "Duplicate", icon: Copy01Icon, shortcut: keyLabel("⌘D"), onSelect: duplicate },
        { label: "Copy name", icon: Link01Icon, onSelect: () => navigator.clipboard?.writeText(sel.join("\n")).then(() => setLive("Name copied")) },
        { label: sel.length > 1 ? `Move ${sel.length} items to trash` : "Move to trash", icon: Delete02Icon, shortcut: keyLabel("⌘⌫"), danger: true, divider: true, onSelect: trash },
      ];
    }
    return [
      { label: "New folder", icon: FolderAddIcon, shortcut: keyLabel("⇧⌘N"), onSelect: newFolder },
      { label: "as List", icon: Menu01Icon, shortcut: keyLabel("⌘1"), divider: true, checked: view === "list", onSelect: () => setView("list") },
      { label: "as Icons", icon: GridViewIcon, shortcut: keyLabel("⌘2"), checked: view === "icons", onSelect: () => setView("icons") },
      {
        label: "Sort by",
        icon: Sorting01Icon,
        divider: true,
        submenu: (
          [
            ["name", "Name"],
            ["modified", "Date modified"],
            ["size", "Size"],
          ] as const
        ).map(([by, label]) => ({ label, checked: sort.by === by, onSelect: () => setSort({ by, dir: 1 }) })),
      },
    ];
  };

  const sortHead = (by: "name" | "modified" | "size", label: string) => (
    <button type="button" className="ui-as__fhead-btn" data-on={sort.by === by || undefined} onClick={() => setSort((s) => ({ by, dir: s.by === by ? ((-s.dir) as 1 | -1) : 1 }))} aria-label={`Sort by ${label}`}>
      {label}
      {sort.by === by && <Ico icon={sort.dir === 1 ? ArrowDown01Icon : ArrowUp01Icon} size={11} />}
    </button>
  );

  return (
    <div className="ui-as__art ui-as__folder-view">
      <ArtifactHead name={name} kind="folder" from={from} updated={artifact?.updated}>
        <Toolbar label="Folder">
          <Tool label="Back" icon={ArrowLeft01Icon} shortcut="⌘[" disabled={!hist.back.length} onClick={back} />
          <Tool label="Forward" icon={ArrowRight01Icon} shortcut="⌘]" disabled={!hist.fwd.length} onClick={forward} />
          <Tool label="Enclosing folder" icon={ArrowUp01Icon} shortcut="⌘↑" disabled={!path.length} onClick={up} />
          <ToolGap />
          <Tool label="View as list" icon={Menu01Icon} shortcut="⌘1" pressed={view === "list"} onClick={() => setView("list")} />
          <Tool label="View as icons" icon={GridViewIcon} shortcut="⌘2" pressed={view === "icons"} onClick={() => setView("icons")} />
          <ToolGap />
          <Tool label="New folder" icon={FolderAddIcon} shortcut="⇧⌘N" onClick={newFolder} />
          <Tool label="Search" icon={Search01Icon} shortcut="⌘F" pressed={query != null} onClick={() => setQuery(query == null ? "" : null)} />
        </Toolbar>
      </ArtifactHead>
      <div className="ui-as__fpath">
        <nav aria-label="Path" className="ui-as__crumbs">
          {[name, ...path].map((seg, i, all) => (
            <Fragment key={`${i}-${seg}`}>
              {i > 0 && <Ico icon={ArrowRight01Icon} size={11} className="ui-as__crumb-sep" />}
              {i === all.length - 1 ? (
                <span className="ui-as__crumb" aria-current="location">
                  {seg}
                </span>
              ) : (
                <button type="button" className="ui-as__crumb" onClick={() => goTo(path.slice(0, i))}>
                  {seg}
                </button>
              )}
            </Fragment>
          ))}
        </nav>
        {query != null && (
          <label className="ui-as__fsearch">
            <Ico icon={Search01Icon} size={13} />
            <input
              autoFocus
              aria-label={`Search ${title}`}
              placeholder={`Search ${title}`}
              value={query}
              onChange={(e) => setQuery(e.target.value)}
              onKeyDown={(e) => {
                if (e.key === "Escape") {
                  e.preventDefault();
                  setQuery(null);
                  list.current?.focus({ preventScroll: true });
                }
                if (e.key === "ArrowDown" || e.key === "Enter") {
                  e.preventDefault();
                  if (names[0]) pick(names[0], "only");
                  list.current?.focus({ preventScroll: true });
                }
              }}
            />
          </label>
        )}
      </div>
      {view === "list" && (
        <div className="ui-as__fhead" aria-hidden="true">
          {sortHead("name", "Name")}
          {sortHead("modified", "Modified")}
          {sortHead("size", "Size")}
        </div>
      )}
      <div className="ui-as__art-scroll" onClick={(e) => e.target === e.currentTarget && setSel([])}>
        <div
          ref={list}
          className="ui-as__flist"
          data-view={view}
          role="listbox"
          aria-label={title}
          aria-multiselectable="true"
          aria-activedescendant={focus && names.includes(focus) ? optId(focus) : undefined}
          tabIndex={0}
          onKeyDown={onKey}
          onFocus={() => {
            if (!focus && names[0]) setFocus(names[0]);
          }}
          onClick={(e) => {
            if (e.target === e.currentTarget) setSel([]);
          }}
          onContextMenu={(e) => {
            e.preventDefault();
            const opt = (e.target as HTMLElement).closest<HTMLElement>('[role="option"]');
            const n = opt?.dataset.name ?? null;
            if (n && !sel.includes(n)) pick(n, "only");
            setMenu({ anchor: { x: e.clientX, y: e.clientY }, focus: "menu", on: n });
          }}
        >
          {items.map((n) => {
            const selected = sel.includes(n.name);
            const kind = isFolder(n) ? "folder" : artifactKind(n.name, artifactOf(n.name));
            return (
              <div
                key={n.name}
                id={optId(n.name)}
                role="option"
                aria-selected={selected}
                data-name={n.name}
                data-focus={focus === n.name || undefined}
                className="ui-as__fitem"
                onPointerDown={(e) => {
                  if (e.button !== 0 || renaming === n.name) return;
                  pick(n.name, e.shiftKey ? "range" : modKey(e) ? "toggle" : "only");
                }}
                onDoubleClick={() => open(n)}
              >
                <span className="ui-as__fitem-icon" aria-hidden="true">
                  <ArtifactGlyph kind={kind} size={view === "icons" ? 40 : 16} />
                </span>
                {renaming === n.name ? (
                  <input
                    className="ui-as__fitem-rename"
                    defaultValue={n.name}
                    aria-label={`Rename ${n.name}`}
                    autoFocus
                    onFocus={(e) => {
                      const dot = n.name.lastIndexOf(".");
                      e.currentTarget.setSelectionRange(0, dot > 0 && !isFolder(n) ? dot : n.name.length);
                    }}
                    onKeyDown={(e) => {
                      e.stopPropagation();
                      if (e.key === "Enter") rename(n.name, e.currentTarget.value);
                      if (e.key === "Escape") rename(n.name, n.name);
                    }}
                    onBlur={(e) => rename(n.name, e.currentTarget.value)}
                  />
                ) : (
                  <span className="ui-as__fitem-name" dir="auto" title={n.name}>
                    {n.name}
                  </span>
                )}
                {view === "list" && (
                  <>
                    <span className="ui-as__fitem-meta">{n.modified ?? "—"}</span>
                    <span className="ui-as__fitem-meta">{isFolder(n) ? `${n.files?.length ?? 0} items` : (n.size ?? "—")}</span>
                  </>
                )}
              </div>
            );
          })}
          {!items.length && (
            <div className="ui-as__fempty">
              <EmptyState bare icon={q ? Search01Icon : Folder01Icon} title={q ? `Nothing matches “${query?.trim()}”` : "This folder is empty"} text={q ? "Try another name." : "New folders and copies land here."} />
            </div>
          )}
        </div>
      </div>
      <p className="ui-as__art-foot">
        <span>{sel.length ? `${sel.length} of ${items.length} selected` : `${items.length} ${items.length === 1 ? "item" : "items"}`}</span>
      </p>
      {lookNode && (
        <div className="ui-as__ql-scrim" onPointerDown={(e) => e.target === e.currentTarget && (setLook(null), list.current?.focus())}>
          <div
            ref={lookRef}
            className="ui-as__ql"
            role="dialog"
            aria-modal="true"
            aria-label={`Quick Look: ${lookNode.name}`}
            tabIndex={-1}
            onKeyDown={(e) => {
              const at = names.indexOf(lookNode.name);
              if (e.key === " " || e.key === "Escape") {
                e.preventDefault();
                setLook(null);
                return list.current?.focus({ preventScroll: true });
              }
              if (e.key === "Enter") {
                e.preventDefault();
                setLook(null);
                return open(lookNode);
              }
              const d = e.key === "ArrowDown" || e.key === "ArrowRight" ? 1 : e.key === "ArrowUp" || e.key === "ArrowLeft" ? -1 : 0;
              if (d && names.length) {
                e.preventDefault();
                const n = names[clamp(at + d, 0, names.length - 1)];
                pick(n, "only");
                setLook(n);
              }
              if (e.key === "Tab") {
                e.preventDefault();
                lookRef.current?.querySelector<HTMLElement>("button")?.focus();
              }
            }}
          >
            <div className="ui-as__ql-head">
              <ArtifactGlyph kind={isFolder(lookNode) ? "folder" : artifactKind(lookNode.name, artifactOf(lookNode.name))} size={16} />
              <span className="ui-as__ql-name">{lookNode.name}</span>
              <span className="ui-as__ql-meta">{[kindLabel(lookNode), lookNode.size, lookNode.modified].filter(Boolean).join(" · ")}</span>
              <button type="button" className="ui-as__icon-btn" {...tip("Close Quick Look")} onClick={() => (setLook(null), list.current?.focus())}>
                <Ico icon={Cancel01Icon} size={14} />
              </button>
            </div>
            <div className="ui-as__ql-body">
              <MiniPreview name={lookNode.name} node={lookNode} artifact={artifactOf(lookNode.name)} />
            </div>
          </div>
        </div>
      )}
      <span className="ui-as__sr" role="status" aria-live="polite">
        {live}
      </span>
      <ShellMenu
        anchor={menu?.anchor ?? null}
        focus={menu?.focus}
        label={menu?.on ?? title}
        onClose={() => {
          setMenu(null);
          requestAnimationFrame(() => {
            if (!document.activeElement || document.activeElement === document.body) list.current?.focus({ preventScroll: true });
          });
        }}
        items={menuItems()}
      />
    </div>
  );
}

/* ---------- Code – shown as is ---------- */

function CodeViewer({ name, from, artifact }: ViewerProps) {
  const code = artifact?.code ?? "";
  const lines = code.replace(/\n$/, "").split("\n");
  const [wrap, setWrap] = useState(false);
  const [menu, setMenu] = useState<{ anchor: ShellMenuAnchor; focus: "first" | "menu"; text: string } | null>(null);
  const [live, setLive] = useState("");
  const box = useRef<HTMLDivElement>(null);
  const copy = (text: string, say: string) =>
    navigator.clipboard?.writeText(text).then(
      () => setLive(say),
      () => setLive("Couldn't copy"),
    );
  const selected = () => {
    const s = document.getSelection();
    return s && box.current?.contains(s.anchorNode) ? s.toString() : "";
  };
  const lang = ext(name).toUpperCase() || "Text";
  return (
    <div className="ui-as__art">
      <ArtifactHead name={name} kind="code" from={from} updated={artifact?.updated}>
        <Toolbar label="Code">
          <Tool label="Copy code" icon={Copy01Icon} onClick={() => copy(code, "Code copied")} />
          <Tool label="Wrap lines" icon={TextWrapIcon} pressed={wrap} onClick={() => setWrap((w) => !w)} />
        </Toolbar>
      </ArtifactHead>
      <div
        ref={box}
        className="ui-as__art-scroll ui-as__code"
        data-wrap={wrap || undefined}
        tabIndex={0}
        role="region"
        aria-label={`${name}, code`}
        onKeyDown={(e) => {
          if ((e.shiftKey && e.key === "F10") || e.key === "ContextMenu") {
            e.preventDefault();
            const r = box.current?.getBoundingClientRect();
            setMenu({ anchor: r ? { x: r.left + 24, y: r.top + 24 } : { x: 0, y: 0 }, focus: "first", text: selected() });
          }
          if (modKey(e) && e.key.toLowerCase() === "a") {
            e.preventDefault();
            document.getSelection()?.selectAllChildren(box.current?.querySelector("pre") ?? box.current!);
          }
        }}
        onContextMenu={(e) => {
          e.preventDefault();
          setMenu({ anchor: { x: e.clientX, y: e.clientY }, focus: "menu", text: selected() });
        }}
      >
        <pre>
          {lines.map((l, i) => (
            <span key={i} className="ui-as__code-line">
              <span className="ui-as__code-num" aria-hidden="true">
                {i + 1}
              </span>
              <span className="ui-as__code-text">{l || " "}</span>
            </span>
          ))}
        </pre>
      </div>
      <p className="ui-as__art-foot">
        <span>
          {lines.length} {lines.length === 1 ? "line" : "lines"}
        </span>
        <span aria-hidden="true">·</span>
        <span>{lang}</span>
      </p>
      <span className="ui-as__sr" role="status" aria-live="polite">
        {live}
      </span>
      <ShellMenu
        anchor={menu?.anchor ?? null}
        focus={menu?.focus}
        label="Code"
        onClose={() => (setMenu(null), requestAnimationFrame(() => box.current?.focus({ preventScroll: true })))}
        items={[
          { label: "Copy selection", icon: Copy01Icon, shortcut: keyLabel("⌘C"), disabled: !menu?.text, onSelect: () => copy(menu?.text ?? "", "Selection copied") },
          { label: "Copy all", icon: Copy01Icon, onSelect: () => copy(code, "Code copied") },
          { label: "Select all", icon: TextSelectionIcon, shortcut: keyLabel("⌘A"), onSelect: () => document.getSelection()?.selectAllChildren(box.current?.querySelector("pre") ?? box.current!) },
          { label: "Wrap lines", icon: TextWrapIcon, divider: true, checked: wrap, onSelect: () => setWrap((w) => !w) },
        ]}
      />
    </div>
  );
}

/* ---------- Image – gray blocks on a 120 × 80 grid ---------- */

const defaultImage: ShellImageBlock[] = [
  { x: 0, y: 0, w: 120, h: 80, shade: 1 },
  { x: 10, y: 46, w: 44, h: 26, shade: 2, round: true },
  { x: 62, y: 30, w: 48, h: 42, shade: 3, round: true },
  { x: 86, y: 10, w: 14, h: 14, shade: 2, round: true },
];

function ImageArt({ name, blocks }: { name: string; blocks: ShellImageBlock[] }) {
  return (
    <svg className="ui-as__img" viewBox="0 0 120 80" role="img" aria-label={name} preserveAspectRatio="xMidYMid meet">
      <rect width="120" height="80" className="ui-as__img-bg" />
      {blocks.map((b, i) => (
        <rect key={i} x={b.x} y={b.y} width={b.w} height={b.h} rx={b.round ? 2.5 : 0} data-shade={b.shade ?? 2} />
      ))}
    </svg>
  );
}

function ImageViewer({ name, from, artifact }: ViewerProps) {
  const blocks = Array.isArray(artifact?.image) ? artifact.image : defaultImage;
  const [zoom, setZoom] = useState<number | "fit">("fit");
  const [menu, setMenu] = useState<{ anchor: ShellMenuAnchor; focus: "first" | "menu" } | null>(null);
  const box = useRef<HTMLDivElement>(null);
  const steps = [0.5, 0.75, 1, 1.5, 2, 3, 4];
  const current = zoom === "fit" ? 1 : zoom;
  const zoomBy = (d: 1 | -1) => {
    const i = steps.findIndex((s) => s >= current - 0.001);
    setZoom(steps[clamp((i < 0 ? steps.length - 1 : i) + d, 0, steps.length - 1)]);
  };
  return (
    <div className="ui-as__art">
      <ArtifactHead name={name} kind="image" from={from} updated={artifact?.updated}>
        <Toolbar label="Image">
          <Tool label="Zoom out" icon={ZoomOutIcon} shortcut="−" disabled={zoom !== "fit" && zoom <= steps[0]} onClick={() => zoomBy(-1)} />
          <Tool label="Actual size" onClick={() => setZoom(1)}>
            <span className="ui-as__tool-text">{zoom === "fit" ? "Fit" : `${Math.round(zoom * 100)}%`}</span>
          </Tool>
          <Tool label="Zoom in" icon={ZoomInIcon} shortcut="+" disabled={zoom !== "fit" && zoom >= steps[steps.length - 1]} onClick={() => zoomBy(1)} />
          <ToolGap />
          <Tool label="Fit to panel" icon={Maximize02Icon} shortcut="0" pressed={zoom === "fit"} onClick={() => setZoom("fit")} />
        </Toolbar>
      </ArtifactHead>
      <div
        ref={box}
        className="ui-as__art-scroll ui-as__image"
        data-fit={zoom === "fit" || undefined}
        tabIndex={0}
        role="region"
        aria-label={`${name}, image`}
        onKeyDown={(e) => {
          if (e.key === "+" || e.key === "=") return e.preventDefault(), zoomBy(1);
          if (e.key === "-") return e.preventDefault(), zoomBy(-1);
          if (e.key === "0") return e.preventDefault(), setZoom("fit");
          if ((e.shiftKey && e.key === "F10") || e.key === "ContextMenu") {
            e.preventDefault();
            const r = box.current?.getBoundingClientRect();
            setMenu({ anchor: r ? { x: r.left + 24, y: r.top + 24 } : { x: 0, y: 0 }, focus: "first" });
          }
        }}
        onContextMenu={(e) => {
          e.preventDefault();
          setMenu({ anchor: { x: e.clientX, y: e.clientY }, focus: "menu" });
        }}
      >
        <div className="ui-as__img-frame" style={zoom === "fit" ? undefined : { width: 480 * zoom }}>
          <ImageArt name={name} blocks={blocks} />
        </div>
      </div>
      <p className="ui-as__art-foot">
        <span>1200 × 800</span>
        <span aria-hidden="true">·</span>
        <span>{ext(name).toUpperCase() || "Image"}</span>
      </p>
      <ShellMenu
        anchor={menu?.anchor ?? null}
        focus={menu?.focus}
        label="Image"
        onClose={() => (setMenu(null), requestAnimationFrame(() => box.current?.focus({ preventScroll: true })))}
        items={[
          { label: "Zoom in", icon: ZoomInIcon, shortcut: "+", onSelect: () => zoomBy(1) },
          { label: "Zoom out", icon: ZoomOutIcon, shortcut: "−", onSelect: () => zoomBy(-1) },
          { label: "Actual size", icon: ImageActualSizeIcon, checked: zoom === 1, onSelect: () => setZoom(1) },
          { label: "Fit to panel", icon: Maximize02Icon, shortcut: "0", checked: zoom === "fit", onSelect: () => setZoom("fit") },
          { label: "Copy name", icon: Copy01Icon, divider: true, onSelect: () => navigator.clipboard?.writeText(name) },
        ]}
      />
    </div>
  );
}

/* ======================================================================================================== */
/* Sidebar                                                                                                  */
/* ======================================================================================================== */

const defaultNav: ShellNavItem[] = [
  { label: "New chat", icon: PencilEdit02Icon },
  { label: "Folders", icon: Folder01Icon },
  { label: "Integrations", icon: DashboardSquare02Icon },
];

const announcements = [
  { id: "folders", title: "Shared folders" },
  { id: "runs", title: "Scheduled runs" },
];

const steps = [
  { group: "Set up your workspace", items: ["Name your workspace", "Invite your teammates", "Connect your first app"] },
  { group: "Start working", items: ["Start your first chat", "Open a file in the work area"] },
  { group: "Make it yours", items: ["Pick an appearance", "Add a profile picture", "Try the keyboard shortcuts"] },
];
const stepCount = steps.reduce((n, g) => n + g.items.length, 0);

type SidebarProps = {
  rail: boolean;
  headerMode: boolean;
  flat: boolean;
  workspace: string;
  user: ShellUser;
  nav: ShellNavItem[];
  projects?: string[];
  groups?: ShellGroup[];
  chats?: ShellChat[];
  active?: string;
  sideCards: boolean;
  onNavigate: (label: string) => void;
  onOpenChat: (chat: ShellChat) => void;
  onChatsChange?: (chats: ShellChat[]) => void;
  onAction: (action: string, value?: string) => void;
  onToggle: () => void;
  onSearch: (anchor: HTMLElement) => void;
  appearance: "system" | "light" | "dark";
  setAppearance: (v: "system" | "light" | "dark") => void;
  inDrawer: boolean;
  sidebarTop?: ReactNode;
};

/** The account's picture, or its initials on a soft accent */
function Avatar({ user, size }: { user: ShellUser; size: number }) {
  const src = safeSrc(user.avatar);
  return src ? (
    <img className="ui-as__avatar" src={src} alt="" width={size} height={size} style={{ width: size, height: size }} />
  ) : (
    <span className="ui-as__avatar" aria-hidden="true" style={{ width: size, height: size, fontSize: size * 0.45 }}>
      {initials(user.name)}
    </span>
  );
}

/** The workspace switcher: a logo tile and the name, with the workspace menu */
function WorkspaceButton({ workspace, rail, onNavigate, onAction }: { workspace: string; rail: boolean; onNavigate: (l: string) => void; onAction: (a: string, v?: string) => void }) {
  const m = useMenu();
  const letter = (workspace.trim()[0] ?? "A").toUpperCase();
  return (
    <>
      <button type="button" className="ui-as__ws" aria-haspopup="menu" aria-expanded={m.isOpen} aria-label={rail ? workspace : undefined} onClick={m.toggle}>
        <span className="ui-as__ws-logo" aria-hidden="true">
          {letter}
        </span>
        {!rail && (
          <>
            <span className="ui-as__ws-name" dir="auto">
              {workspace}
            </span>
            <Ico icon={ArrowDown01Icon} size={13} className="ui-as__ws-chev" />
          </>
        )}
      </button>
      <ShellMenu
        anchor={m.anchor}
        focus={m.focus}
        onClose={m.close}
        label={workspace}
        width={240}
        items={[
          { label: "Invite people", icon: UserAdd01Icon, onSelect: () => onAction("Invite people") },
          { label: "Workspace settings", icon: Settings01Icon, divider: true, onSelect: () => onNavigate("Workspace settings") },
          { label: "Analytics", icon: Analytics01Icon, onSelect: () => onNavigate("Analytics") },
          { label: "Billing", icon: CreditCardIcon, onSelect: () => onNavigate("Billing") },
          { label: "Usage & limits", icon: ChartLineData02Icon, onSelect: () => onNavigate("Usage & limits") },
          { label: "Members", icon: UserGroupIcon, onSelect: () => onNavigate("Members") },
          {
            label: "Learn more",
            icon: InformationCircleIcon,
            divider: true,
            submenu: [
              { label: "Documentation", icon: BookOpen01Icon, onSelect: () => onAction("Documentation") },
              { label: "Help & feedback", icon: HelpCircleIcon, onSelect: () => onAction("Help & feedback") },
            ],
          },
          {
            label: "Switch workspace",
            icon: ArrowDataTransferHorizontalIcon,
            divider: true,
            submenu: [
              { label: workspace, checked: true, onSelect: () => undefined },
              { label: "Create workspace", icon: Add01Icon, divider: true, onSelect: () => onAction("Create workspace") },
            ],
          },
        ]}
      />
    </>
  );
}

function Sidebar(p: SidebarProps) {
  const { rail, headerMode, flat } = p;
  const account = useMenu();
  const [lang, setLang] = useState("English");
  const [tipState, setTip] = useState<{ label: string; top: number; left: number } | null>(null);
  const tipEl = useRef<HTMLSpanElement>(null);

  // The rail's tooltips: a small label beside the hovered or focused icon
  useLayoutEffect(() => {
    const el = tipEl.current;
    if (!el) return;
    if (tipState) {
      showLayer(el);
      el.style.top = `${tipState.top}px`;
      el.style.left = `${tipState.left}px`;
    } else hideLayer(el);
  }, [tipState]);
  const railTip = (label: string) =>
    rail
      ? {
          onPointerEnter: (e: ReactPointerEvent<HTMLElement>) => {
            const r = e.currentTarget.getBoundingClientRect();
            setTip({ label, top: r.top + r.height / 2, left: r.right + 8 });
          },
          onPointerLeave: () => setTip(null),
          onFocus: (e: { currentTarget: HTMLElement }) => {
            if (!e.currentTarget.matches(":focus-visible")) return;
            const r = e.currentTarget.getBoundingClientRect();
            setTip({ label, top: r.top + r.height / 2, left: r.right + 8 });
          },
          onBlur: () => setTip(null),
        }
      : {};

  const email = p.user.email ?? `${(p.user.name.split(/\s+/)[0] ?? "you").toLowerCase()}@${p.workspace.toLowerCase().replace(/[^a-z0-9]+/g, "") || "acme"}.com`;

  const isActive = (label: string) => p.active === label;
  const navButton = (item: ShellNavItem, fallback: ShellIcon, key?: string) => (
    <button
      key={key ?? item.label}
      type="button"
      className="ui-as__item"
      aria-current={isActive(item.label) ? "page" : undefined}
      aria-label={rail ? item.label : undefined}
      onClick={() => p.onNavigate(item.label)}
      {...railTip(item.label)}
    >
      <Ico icon={item.icon ?? fallback} size={16} className="ui-as__item-icon" />
      {!rail && (
        <span className="ui-as__item-label" dir="auto">
          {item.label}
        </span>
      )}
      {!rail && item.count != null && item.count > 0 && <span className="ui-as__item-count">{item.count}</span>}
    </button>
  );

  const showSearchField = !(headerMode && !flat);
  const showTop = !headerMode;
  return (
    <>
      {showTop && (
        <div className="ui-as__side-top" data-slot={p.sidebarTop != null || undefined}>
          {p.sidebarTop != null ? (
            !rail && <div className="ui-as__side-slot">{p.sidebarTop}</div>
          ) : (
            <WorkspaceButton workspace={p.workspace} rail={rail} onNavigate={p.onNavigate} onAction={p.onAction} />
          )}
          <button type="button" className="ui-as__icon-btn ui-as__collapse" {...tip(p.inDrawer ? "Close sidebar" : rail ? "Expand sidebar" : "Collapse sidebar")} onClick={p.onToggle}>
            <Ico icon={SidebarLeftIcon} size={16} />
          </button>
        </div>
      )}
      {headerMode && !flat && !(p.sidebarTop != null && rail) && (
        <div className="ui-as__side-top ui-as__side-top--plain">
          {p.sidebarTop != null ? <div className="ui-as__side-slot">{p.sidebarTop}</div> : <WorkspaceButton workspace={p.workspace} rail={rail} onNavigate={p.onNavigate} onAction={p.onAction} />}
        </div>
      )}
      {showSearchField &&
        (rail ? (
          <button type="button" className="ui-as__item ui-as__search-rail" aria-label="Search ⌘K" aria-haspopup="dialog" aria-keyshortcuts="Meta+K" onClick={(e) => p.onSearch(e.currentTarget)} {...railTip("Search  ⌘K")}>
            <Ico icon={Search01Icon} size={16} className="ui-as__item-icon" />
          </button>
        ) : (
          <button type="button" className="ui-as__search" aria-haspopup="dialog" aria-keyshortcuts="Meta+K" onClick={(e) => p.onSearch(e.currentTarget)}>
            <Ico icon={Search01Icon} size={15} className="ui-as__search-icon" />
            <span className="ui-as__search-text">Search…</span>
            <kbd className="ui-as__kbd">{isMac() ? "⌘K" : "Ctrl K"}</kbd>
          </button>
        ))}

      <nav className="ui-as__nav" aria-label="Main menu">
        <div className="ui-as__list">{p.nav.map((item) => navButton(item, File01Icon))}</div>
        {p.groups?.length
          ? p.groups.map((g) => (
              <div key={g.label} className="ui-as__group">
                {rail ? <span className="ui-as__rule" aria-hidden="true" /> : <span className="ui-as__group-label">{g.label}</span>}
                <div className="ui-as__list">{g.items.map((it) => navButton(typeof it === "string" ? { label: it } : it, Layers01Icon, `${g.label}-${typeof it === "string" ? it : it.label}`))}</div>
              </div>
            ))
          : null}
        {p.chats ? (
          <ChatList
            rail={rail}
            projects={p.projects ?? []}
            chats={p.chats}
            active={p.active}
            onOpenChat={p.onOpenChat}
            onChatsChange={p.onChatsChange}
            onAction={p.onAction}
            onNavigate={p.onNavigate}
            railTip={railTip}
          />
        ) : p.projects?.length && !p.groups?.length ? (
          <div className="ui-as__group">
            {rail ? <span className="ui-as__rule" aria-hidden="true" /> : <span className="ui-as__group-label">Projects</span>}
            <div className="ui-as__list">{p.projects.map((name) => navButton({ label: name }, FolderOpenIcon, `p-${name}`))}</div>
          </div>
        ) : null}
      </nav>

      {!rail && p.sideCards && <SideCards workspace={p.workspace} onAction={p.onAction} />}

      <button
        type="button"
        className="ui-as__account"
        aria-haspopup="menu"
        aria-expanded={account.isOpen}
        aria-label={rail ? p.user.name : undefined}
        onClick={account.toggle}
        {...railTip(p.user.name)}
      >
        <Avatar user={p.user} size={21} />
        {!rail && (
          <>
            <span className="ui-as__account-name" dir="auto">
              {p.user.name}
            </span>
            <Ico icon={ArrowDown01Icon} size={13} className="ui-as__account-chev" />
          </>
        )}
      </button>
      <ShellMenu
        anchor={account.anchor}
        focus={account.focus}
        onClose={account.close}
        side="top"
        width={rail ? 260 : undefined}
        className="ui-as__menu--account"
        label="Account"
        header={
          <div className="ui-as__menu-who">
            <Avatar user={p.user} size={28} />
            <span className="ui-as__menu-who-text">
              <span className="ui-as__menu-who-name" dir="auto">
                {p.user.name}
              </span>
              <span className="ui-as__menu-who-mail" dir="auto">
                {email}
              </span>
            </span>
          </div>
        }
        items={[
          {
            label: "Language",
            icon: LanguageSkillIcon,
            submenu: ["English", "Deutsch", "Français", "Español"].map((l) => ({
              label: l,
              checked: lang === l,
              onSelect: () => {
                setLang(l);
                p.onAction("Language", l);
              },
            })),
          },
          {
            label: "Appearance",
            icon: PaintBoardIcon,
            submenu: (
              [
                ["system", "System", ComputerIcon],
                ["light", "Light", Sun03Icon],
                ["dark", "Dark", Moon02Icon],
              ] as const
            ).map(([v, l, icon]) => ({ label: l, icon, checked: p.appearance === v, onSelect: () => p.setAppearance(v) })),
          },
          { label: "Integrations", icon: Plug01Icon, onSelect: () => p.onNavigate("Integrations") },
          { label: "Settings", icon: Settings01Icon, shortcut: isMac() ? "⌘," : "Ctrl ,", onSelect: () => p.onNavigate("Settings") },
          { label: "Download apps", icon: Download04Icon, divider: true, onSelect: () => p.onAction("Download apps") },
          { label: "Changelog", icon: Clock01Icon, divider: true, onSelect: () => p.onAction("Changelog") },
          {
            label: "Learn more",
            icon: InformationCircleIcon,
            submenu: [
              { label: "Documentation", icon: BookOpen01Icon, onSelect: () => p.onAction("Documentation") },
              { label: "Help & feedback", icon: HelpCircleIcon, onSelect: () => p.onAction("Help & feedback") },
            ],
          },
          { label: "Log out", icon: Logout01Icon, divider: true, onSelect: () => p.onAction("Log out") },
        ]}
      />
      <span ref={tipEl} className="ui-as-solo ui-as__tip" popover="manual" role="tooltip" aria-hidden="true">
        {tipState?.label}
      </span>
    </>
  );
}

/* ---------- Side cards: what's new (a small deck) and Getting started ---------- */

function SideCards({ workspace, onAction }: { workspace: string; onAction: (a: string, v?: string) => void }) {
  const [gone, setGone] = useState<string[]>([]);
  const [leaving, setLeaving] = useState<string | null>(null);
  const [open, setOpen] = useState(false);
  const [done, setDone] = useState<string[]>(["Name your workspace"]);
  const [section, setSection] = useState(0);
  const [hidden, setHidden] = useState(false);
  const deck = announcements.filter((a) => !gone.includes(a.id));
  const pct = Math.round((done.length / stepCount) * 100);
  const cheer = pct >= 100 ? "All done!" : pct >= 60 ? "Almost there" : pct >= 30 ? "Keep going" : "Great start!";
  const dismiss = (id: string) => {
    setLeaving(id);
    window.setTimeout(() => {
      setGone((g) => [...g, id]);
      setLeaving(null);
    }, 220);
  };
  const front = deck[0];
  const back = deck[1];
  return (
    <div className="ui-as__cards">
      {!open && front && (
        <div className="ui-as__deck" data-two={back ? "" : undefined}>
          {back && (
            <div className="ui-as__card ui-as__card--back" aria-hidden="true">
              <span className="ui-as__card-kicker">
                New in <span>{workspace}</span>
              </span>
              <Ico icon={Cancel01Icon} size={12} stroke={1.8} className="ui-as__card-back-x" />
            </div>
          )}
          <div className="ui-as__card ui-as__card--front" data-leaving={leaving === front.id || undefined} key={front.id}>
            <div className="ui-as__card-row">
              <span className="ui-as__card-kicker">
                New in <span>{workspace}</span>
              </span>
              <button type="button" className="ui-as__card-x" {...tip("Dismiss")} onClick={() => dismiss(front.id)}>
                <Ico icon={Cancel01Icon} size={12} stroke={1.8} />
              </button>
            </div>
            <p className="ui-as__card-title">{front.title}</p>
            <button type="button" className="ui-as__card-link" onClick={() => onAction("Changelog", front.id)}>
              Full changelog
              <Ico icon={ArrowRight01Icon} size={13} />
            </button>
          </div>
        </div>
      )}
      {!hidden && (
        <div className="ui-as__card ui-as__card--start" data-open={open || undefined}>
          {open ? (
            <div className="ui-as__start">
              <div className="ui-as__start-head">
                <span className="ui-as__card-title">Getting started</span>
                <button type="button" className="ui-as__card-x" {...tip("Close Getting started")} onClick={() => setOpen(false)}>
                  <Ico icon={Cancel01Icon} size={12} stroke={1.8} />
                </button>
              </div>
              <div className="ui-as__start-progress">
                <span className="ui-as__bar-track">
                  <span className="ui-as__bar-fill" style={{ width: `${pct}%` }} />
                </span>
                <span className="ui-as__start-count">
                  {done.length}/{stepCount}
                </span>
              </div>
              <div className="ui-as__start-groups">
                {steps.map((g, gi) => (
                  <div key={g.group} className="ui-as__start-group" data-open={section === gi || undefined}>
                    <button type="button" className="ui-as__start-group-btn" aria-expanded={section === gi} onClick={() => setSection(section === gi ? -1 : gi)}>
                      {g.group}
                      <Ico icon={ArrowDown01Icon} size={12} />
                    </button>
                    <div className="ui-as__start-items">
                      <ul>
                        {g.items.map((s, si) => {
                          const isDone = done.includes(s);
                          const locked = si > 0 && !done.includes(g.items[si - 1]) && !isDone;
                          return (
                            <li key={s}>
                              <button
                                type="button"
                                className="ui-as__start-step"
                                data-done={isDone || undefined}
                                disabled={locked}
                                tabIndex={section === gi ? 0 : -1}
                                onClick={() => {
                                  if (isDone) return;
                                  setDone((d) => [...d, s]);
                                  onAction("Getting started", s);
                                }}
                              >
                                <span className="ui-as__start-check" aria-hidden="true">
                                  {isDone && <Ico icon={Tick02Icon} size={10} stroke={2.4} />}
                                </span>
                                {s}
                              </button>
                            </li>
                          );
                        })}
                      </ul>
                    </div>
                  </div>
                ))}
              </div>
              {pct >= 100 && (
                <button type="button" className="ui-as__card-link" onClick={() => setHidden(true)}>
                  Hide this card
                  <Ico icon={ArrowRight01Icon} size={13} />
                </button>
              )}
            </div>
          ) : (
            <button type="button" className="ui-as__start-btn" aria-expanded={false} onClick={() => setOpen(true)}>
              <span className="ui-as__card-row">
                <span className="ui-as__card-title">Getting started</span>
                <Ico icon={ArrowRight01Icon} size={13} className="ui-as__start-chev" />
              </span>
              <span className="ui-as__start-line">
                {pct}% done · <span className="ui-as__accent">{cheer}</span>
              </span>
              <span className="ui-as__bar-track">
                <span className="ui-as__bar-fill" style={{ width: `${pct}%` }} />
              </span>
            </button>
          )}
        </div>
      )}
    </div>
  );
}

/* ---------- Chats: folders by project, Pinned, sections and Chats ---------- */

function ChatList({
  rail,
  projects,
  chats: chatsProp,
  active,
  onOpenChat,
  onChatsChange,
  onAction,
  onNavigate,
  railTip,
}: {
  rail: boolean;
  projects: string[];
  chats: ShellChat[];
  active?: string;
  onOpenChat: (chat: ShellChat) => void;
  onChatsChange?: (chats: ShellChat[]) => void;
  onAction: (action: string, value?: string) => void;
  onNavigate: (label: string) => void;
  railTip: (label: string) => object;
}) {
  const [chats, setChats] = useState(chatsProp);
  const [prev, setPrev] = useState(chatsProp);
  if (prev !== chatsProp) {
    setPrev(chatsProp);
    setChats(chatsProp);
  }
  const activeChat = chats.find((c) => c.id === active || c.title === active);
  const [openFolders, setOpenFolders] = useState<string[]>(() => (activeChat?.project ? [activeChat.project] : projects.slice(0, 1)));
  const [renaming, setRenaming] = useState<string | null>(null);
  const [menu, setMenu] = useState<{ id: string; anchor: ShellMenuAnchor; focus: "first" | "menu" } | null>(null);
  const [drag, setDrag] = useState<{ id: string; over?: string; where?: "before" | "after" | "into" } | null>(null);
  const [live, setLive] = useState("");

  const commit = (next: ShellChat[], say?: string) => {
    setChats(next);
    onChatsChange?.(next);
    if (say) setLive(say);
  };
  const patch = (id: string, change: Partial<ShellChat>, say?: string) => commit(chats.map((c) => (c.id === id ? { ...c, ...change } : c)), say);
  const open = (c: ShellChat) => {
    if (c.unread) patch(c.id, { unread: false });
    onOpenChat(c);
  };
  const sections = [...new Set(chats.map((c) => c.section).filter((s): s is string => Boolean(s)))];
  const inFolder = (c: ShellChat) => Boolean(c.project && projects.includes(c.project));
  const pinned = chats.filter((c) => c.pinned && !inFolder(c));
  const loose = chats.filter((c) => !c.pinned && !inFolder(c));

  const move = (id: string, targetId: string, where: "before" | "after") => {
    const moving = chats.find((c) => c.id === id);
    const target = chats.find((c) => c.id === targetId);
    if (!moving || !target || id === targetId) return;
    const rest = chats.filter((c) => c.id !== id);
    const at = rest.findIndex((c) => c.id === targetId) + (where === "after" ? 1 : 0);
    const moved = { ...moving, project: target.project, pinned: target.pinned, section: target.section };
    rest.splice(at, 0, moved);
    commit(rest, `${moving.title} moved`);
  };

  const onDragStart = (e: ReactDragEvent<HTMLElement>, id: string) => {
    e.dataTransfer.effectAllowed = "move";
    e.dataTransfer.setData("text/plain", chats.find((c) => c.id === id)?.title ?? id);
    setDrag({ id });
  };
  const overRow = (e: ReactDragEvent<HTMLElement>, id: string) => {
    if (!drag) return;
    e.preventDefault();
    const r = e.currentTarget.getBoundingClientRect();
    const where = e.clientY < r.top + r.height / 2 ? "before" : "after";
    if (drag.over !== id || drag.where !== where) setDrag({ ...drag, over: id, where });
  };
  const overBox = (e: ReactDragEvent<HTMLElement>, key: string) => {
    if (!drag) return;
    e.preventDefault();
    if (drag.over !== key || drag.where !== "into") setDrag({ ...drag, over: key, where: "into" });
  };
  const drop = (e: ReactDragEvent<HTMLElement>) => {
    e.preventDefault();
    if (!drag?.over) return setDrag(null);
    const c = chats.find((x) => x.id === drag.id);
    if (!c) return setDrag(null);
    if (drag.where === "into") {
      const key = drag.over;
      if (key.startsWith("folder:")) {
        const project = key.slice(7);
        patch(c.id, { project, pinned: false }, `${c.title} moved to ${project}`);
        setOpenFolders((f) => (f.includes(project) ? f : [...f, project]));
      } else if (key === "pinned") patch(c.id, { pinned: true, project: undefined }, `${c.title} pinned`);
      else if (key.startsWith("section:")) patch(c.id, { section: key.slice(8) || undefined, pinned: false, project: undefined }, `${c.title} moved`);
    } else move(drag.id, drag.over, drag.where ?? "after");
    setDrag(null);
  };

  const menuChat = chats.find((c) => c.id === menu?.id);
  const row = (c: ShellChat, nested = false) => {
    const isActive = c.id === active || c.title === active;
    const dropMark = drag?.over === c.id && drag.where !== "into" ? drag.where : undefined;
    if (renaming === c.id) {
      return (
        <div key={c.id} className="ui-as__chat" data-nested={nested || undefined}>
          <input
            className="ui-as__rename"
            defaultValue={c.title}
            aria-label={`Rename ${c.title}`}
            autoFocus
            onFocus={(e) => e.currentTarget.select()}
            onKeyDown={(e) => {
              if (e.key === "Enter") e.currentTarget.blur();
              if (e.key === "Escape") {
                e.currentTarget.value = c.title;
                e.currentTarget.blur();
              }
            }}
            onBlur={(e) => {
              const v = e.currentTarget.value.trim();
              setRenaming(null);
              if (v && v !== c.title) patch(c.id, { title: v }, `Renamed to ${v}`);
              requestAnimationFrame(() => document.querySelector<HTMLElement>(`[data-chat="${CSS.escape(c.id)}"]`)?.focus());
            }}
          />
        </div>
      );
    }
    return (
      <div
        key={c.id}
        className="ui-as__chat"
        data-nested={nested || undefined}
        data-active={isActive || undefined}
        data-unread={c.unread || undefined}
        data-drop={dropMark}
        data-dragging={drag?.id === c.id || undefined}
        data-menu={menu?.id === c.id || undefined}
        draggable
        onDragStart={(e) => onDragStart(e, c.id)}
        onDragOver={(e) => overRow(e, c.id)}
        onDrop={drop}
        onDragEnd={() => setDrag(null)}
        onContextMenu={(e) => {
          e.preventDefault();
          setMenu({ id: c.id, anchor: { x: e.clientX, y: e.clientY }, focus: "menu" });
        }}
      >
        <button
          type="button"
          className="ui-as__chat-btn"
          data-chat={c.id}
          aria-current={isActive ? "page" : undefined}
          onClick={() => open(c)}
          onKeyDown={(e) => {
            if (e.key === "F2") {
              e.preventDefault();
              setRenaming(c.id);
            }
            if ((e.shiftKey && e.key === "F10") || e.key === "ContextMenu") {
              e.preventDefault();
              setMenu({ id: c.id, anchor: e.currentTarget, focus: "first" });
            }
          }}
        >
          <span className="ui-as__chat-title" dir="auto" title={c.title}>
            {c.title}
          </span>
          {c.unread && <span className="ui-as__chat-dot" aria-label="Unread" />}
        </button>
        <span className="ui-as__chat-acts">
          <button type="button" className="ui-as__chat-act" {...tip(c.pinned ? `Unpin ${c.title}` : `Pin ${c.title}`)} onClick={() => patch(c.id, { pinned: !c.pinned, project: c.pinned ? c.project : undefined }, c.pinned ? `${c.title} unpinned` : `${c.title} pinned`)}>
            <Ico icon={c.pinned ? PinOffIcon : PinIcon} size={13} />
          </button>
          <button
            type="button"
            className="ui-as__chat-act"
            aria-label={`More for ${c.title}`}
            aria-haspopup="menu"
            aria-expanded={menu?.id === c.id}
            onClick={(e) => setMenu(menu?.id === c.id ? null : { id: c.id, anchor: e.currentTarget, focus: e.detail ? "menu" : "first" })}
          >
            <Ico icon={MoreHorizontalIcon} size={14} />
          </button>
        </span>
      </div>
    );
  };

  if (rail) {
    return (
      <div className="ui-as__group">
        <span className="ui-as__rule" aria-hidden="true" />
        <div className="ui-as__list">
          {projects.map((name) => (
            <button key={name} type="button" className="ui-as__item" aria-label={name} onClick={() => onNavigate(name)} {...railTip(name)}>
              <Ico icon={FolderOpenIcon} size={16} className="ui-as__item-icon" />
            </button>
          ))}
        </div>
      </div>
    );
  }

  const head = (label: string, key: string) => (
    <span className="ui-as__group-label" data-drop={drag && drag.over === key ? "into" : undefined} onDragOver={(e) => overBox(e, key)} onDrop={drop}>
      {label}
    </span>
  );

  return (
    <>
      {(pinned.length > 0 || drag) && (
        <div className="ui-as__group" onDragOver={(e) => overBox(e, "pinned")} onDrop={drop}>
          {head("Pinned", "pinned")}
          <div className="ui-as__list">{pinned.map((c) => row(c))}</div>
        </div>
      )}
      {projects.length > 0 && (
        <div className="ui-as__group">
          <span className="ui-as__group-label">Projects</span>
          <div className="ui-as__list">
            {projects.map((name) => {
              const isOpen = openFolders.includes(name);
              const inside = chats.filter((c) => c.project === name);
              const key = `folder:${name}`;
              return (
                <div key={name} className="ui-as__folder" data-open={isOpen || undefined}>
                  <button
                    type="button"
                    className="ui-as__item ui-as__folder-btn"
                    aria-expanded={isOpen}
                    aria-current={active === name ? "page" : undefined}
                    data-drop={drag?.over === key ? "into" : undefined}
                    onDragOver={(e) => overBox(e, key)}
                    onDrop={drop}
                    onClick={() => setOpenFolders((f) => (isOpen ? f.filter((x) => x !== name) : [...f, name]))}
                  >
                    <span className="ui-as__folder-icon" aria-hidden="true">
                      <Ico icon={isOpen ? FolderOpenIcon : Folder01Icon} size={16} className="ui-as__item-icon" />
                      <Ico icon={ArrowRight01Icon} size={12} className="ui-as__folder-chev" />
                    </span>
                    <span className="ui-as__item-label" dir="auto">
                      {name}
                    </span>
                    {inside.length > 0 && <span className="ui-as__item-count">{inside.length}</span>}
                  </button>
                  <div className="ui-as__folder-body">
                    <div className="ui-as__folder-inner">
                      {inside.length ? inside.map((c) => row(c, true)) : <span className="ui-as__folder-empty">Drag a chat here</span>}
                    </div>
                  </div>
                </div>
              );
            })}
          </div>
        </div>
      )}
      {sections.map((s) => {
        const list = loose.filter((c) => c.section === s);
        return (
          <div key={s} className="ui-as__group">
            {head(s, `section:${s}`)}
            <div className="ui-as__list">{list.map((c) => row(c))}</div>
          </div>
        );
      })}
      <div className="ui-as__group">
        {head("Chats", "section:")}
        <div className="ui-as__list">{loose.filter((c) => !c.section).map((c) => row(c))}</div>
      </div>
      <span className="ui-as__sr" role="status" aria-live="polite">
        {live}
      </span>
      <ShellMenu
        anchor={menu?.anchor ?? null}
        focus={menu?.focus}
        onClose={() => setMenu(null)}
        label={menuChat?.title}
        width={224}
        items={
          menuChat
            ? [
                { label: "Rename", icon: PencilEdit02Icon, shortcut: "F2", onSelect: () => setRenaming(menuChat.id) },
                { label: menuChat.pinned ? "Unpin" : "Pin", icon: menuChat.pinned ? PinOffIcon : PinIcon, onSelect: () => patch(menuChat.id, { pinned: !menuChat.pinned }, menuChat.pinned ? "Unpinned" : "Pinned") },
                { label: menuChat.unread ? "Mark as read" : "Mark as unread", icon: MailOpen01Icon, onSelect: () => patch(menuChat.id, { unread: !menuChat.unread }) },
                {
                  label: "Move to project",
                  icon: Folder01Icon,
                  divider: true,
                  submenu: [
                    ...projects.map((pr) => ({ label: pr, icon: FolderOpenIcon, checked: menuChat.project === pr, onSelect: () => patch(menuChat.id, { project: pr, pinned: false }, `Moved to ${pr}`) })),
                    { label: "No project", divider: projects.length > 0, checked: !menuChat.project, onSelect: () => patch(menuChat.id, { project: undefined }, "Moved out of its project") },
                  ],
                },
                {
                  label: "Move to section",
                  icon: Layers01Icon,
                  submenu: [
                    { label: "Chats", checked: !menuChat.section, onSelect: () => patch(menuChat.id, { section: undefined, project: undefined }) },
                    ...sections.map((s) => ({ label: s, checked: menuChat.section === s, onSelect: () => patch(menuChat.id, { section: s, project: undefined }, `Moved to ${s}`) })),
                  ],
                },
                { label: "Share", icon: Share08Icon, divider: true, onSelect: () => onAction("Share chat", menuChat.id) },
                { label: "Copy link", icon: Link01Icon, onSelect: () => onAction("Copy link", menuChat.id) },
                { label: "Open in new window", icon: WindowsNewIcon, onSelect: () => onAction("Open in new window", menuChat.id) },
                {
                  label: "Archive",
                  icon: Archive02Icon,
                  divider: true,
                  onSelect: () => {
                    commit(
                      chats.filter((c) => c.id !== menuChat.id),
                      `${menuChat.title} archived`,
                    );
                    onAction("Archive chat", menuChat.id);
                  },
                },
              ]
            : []
        }
      />
    </>
  );
}

/* ======================================================================================================== */
/* Search – a command palette over the menu, projects and chats                                            */
/* ======================================================================================================== */

type Command = { id: string; label: string; hint?: string; icon: ShellIcon; group: string; run: () => void };

function SearchPalette({ open, onClose, commands: all }: { open: boolean; onClose: () => void; commands: () => Command[] }) {
  const dialog = useRef<HTMLDialogElement>(null);
  const [q, setQ] = useState("");
  const [at, setAt] = useState(0);
  const uid = useId();
  useEffect(() => {
    const d = dialog.current;
    if (!d) return;
    if (open && !d.open) {
      setQ("");
      setAt(0);
      d.showModal();
    } else if (!open && d.open) d.close();
  }, [open]);
  const query = q.trim().toLowerCase();
  const commands = open ? all() : [];
  const shown = query ? commands.filter((c) => `${c.label} ${c.hint ?? ""}`.toLowerCase().includes(query)) : commands;
  const groups = [...new Set(shown.map((c) => c.group))];
  const ordered = groups.flatMap((g) => shown.filter((c) => c.group === g));
  const current = ordered[Math.min(at, ordered.length - 1)];
  const run = (c: Command | undefined) => {
    if (!c) return;
    onClose();
    c.run();
  };
  return (
    <dialog
      ref={dialog}
      className="ui-as-solo ui-as__palette"
      aria-label="Search"
      onClose={onClose}
      onCancel={(e) => {
        e.preventDefault();
        onClose();
      }}
      onClick={(e) => {
        if (e.target === dialog.current) onClose();
      }}
    >
      <div className="ui-as__palette-box">
        <label className="ui-as__palette-field">
          <Ico icon={Search01Icon} size={16} />
          <input
            role="combobox"
            aria-expanded="true"
            aria-controls={`${uid}-list`}
            aria-activedescendant={current ? `${uid}-${current.id}` : undefined}
            aria-label="Search"
            placeholder="Search pages, projects and chats…"
            value={q}
            autoFocus
            onChange={(e) => {
              setQ(e.target.value);
              setAt(0);
            }}
            onKeyDown={(e) => {
              if (e.key === "ArrowDown") {
                e.preventDefault();
                setAt((a) => (a + 1) % Math.max(1, ordered.length));
              } else if (e.key === "ArrowUp") {
                e.preventDefault();
                setAt((a) => (a - 1 + ordered.length) % Math.max(1, ordered.length));
              } else if (e.key === "Enter") {
                e.preventDefault();
                run(current);
              }
            }}
          />
          <kbd className="ui-as__kbd">esc</kbd>
        </label>
        <div className="ui-as__palette-list" id={`${uid}-list`} role="listbox" aria-label="Results">
          {groups.map((g) => (
            <div key={g} role="group" aria-label={g}>
              <span className="ui-as__palette-group" aria-hidden="true">
                {g}
              </span>
              {shown
                .filter((c) => c.group === g)
                .map((c) => (
                  <div
                    key={c.id}
                    id={`${uid}-${c.id}`}
                    role="option"
                    aria-selected={c === current}
                    className="ui-as__palette-item"
                    onPointerMove={() => setAt(ordered.indexOf(c))}
                    onClick={() => run(c)}
                  >
                    <Ico icon={c.icon} size={15} />
                    <span className="ui-as__palette-label" dir="auto">
                      {c.label}
                    </span>
                    {c.hint && <span className="ui-as__palette-hint">{c.hint}</span>}
                    {c === current && <Ico icon={ArrowRight01Icon} size={13} className="ui-as__palette-go" />}
                  </div>
                ))}
            </div>
          ))}
          {!ordered.length && <p className="ui-as__palette-none">No results for “{q.trim()}”</p>}
        </div>
        <div className="ui-as__palette-foot" aria-hidden="true">
          <span>
            <kbd className="ui-as__kbd">↑</kbd>
            <kbd className="ui-as__kbd">↓</kbd> to move
          </span>
          <span>
            <kbd className="ui-as__kbd">↵</kbd> to open
          </span>
        </div>
      </div>
    </dialog>
  );
}

/* ======================================================================================================== */
/* AppShell                                                                                                 */
/* ======================================================================================================== */

const NARROW = 900;

/** The frame every screen sits in: sidebar, page and work area */
export function AppShell({
  children,
  active,
  onNavigate,
  workspace = "Acme",
  user = { name: "Alex Morgan" },
  nav = defaultNav,
  projects,
  groups,
  chats,
  onOpenChat,
  onChatsChange,
  sidebarWidth,
  defaultSidebarCollapsed = false,
  header,
  sidebarTop,
  sideCards = true,
  workArea,
  panel,
  panelTitle = "Workspace",
  panelHeading,
  defaultPanelOpen = true,
  panelWidth,
  layout,
  onAction,
  className,
}: AppShellProps) {
  const root = useRef<HTMLDivElement>(null);
  const [width, setWidth] = useState(1440);
  const [ancestorFlat, setAncestorFlat] = useState(false);
  const [collapsed, setCollapsed] = useState(defaultSidebarCollapsed);
  const [drawer, setDrawer] = useState<"side" | "panel" | null>(null);
  const [sideW, setSideW] = useState<number | null>(null);
  const [panelW, setPanelW] = useState<number | null>(null);
  const [resizing, setResizing] = useState(false);
  const [searchOpen, setSearchOpen] = useState(false);
  const [appearance, setAppearance] = useState<"system" | "light" | "dark">("system");
  const searchFrom = useRef<HTMLElement | null>(null);

  // The work area: the options (with a plain panel as its one tab), or a WorkArea from useWorkArea
  const plain: WorkAreaOptions | undefined = panel != null ? { tabs: [{ id: "panel", title: panelTitle, label: panelHeading, content: panel }], newTab: false } : undefined;
  const ownOptions: WorkAreaOptions = isWorkArea(workArea) ? {} : (workArea ?? plain ?? {});
  const own = useWorkArea({ ...ownOptions, defaultOpen: ownOptions.defaultOpen ?? defaultPanelOpen });
  const hasWork = workArea != null || panel != null;
  const wa0 = isWorkArea(workArea) ? workArea : own;
  const openState = (wa0 as WorkArea & { openState?: boolean }).openState;
  const panelOpen = hasWork && (openState ?? (isWorkArea(workArea) ? defaultPanelOpen : true));
  const wa = useMemo<WorkArea>(() => {
    const replace = (id: string, name: string, from?: string) => {
      // A New tab turns into the artifact, in place
      const at = wa0.tabs.findIndex((t) => t.id === id);
      const exists = wa0.tabs.some((t) => t.kind === "artifact" && t.artifact === name);
      if (at < 0 || exists) return wa0.open(name, from);
      wa0.close(id);
      wa0.open(name, from);
    };
    return Object.assign(Object.create(null), wa0, { isOpen: panelOpen, replace }) as WorkArea;
  }, [wa0, panelOpen]);

  // Size and look: the root's width drives the narrow layout and the work area's share on wide screens
  useLayoutEffect(() => {
    const el = root.current;
    if (!el) return;
    setAncestorFlat(el.parentElement?.closest("[data-shell]")?.getAttribute("data-shell") === "flat");
    // Measured from the box itself on every change; a 0 width (hidden, or mounted before layout) is never taken as narrow
    const measure = () => {
      const w = Math.round(el.getBoundingClientRect().width);
      if (w > 0) setWidth(w);
    };
    measure();
    const ro = new ResizeObserver(measure);
    ro.observe(el);
    if (el.parentElement) ro.observe(el.parentElement);
    window.addEventListener("resize", measure);
    return () => {
      ro.disconnect();
      window.removeEventListener("resize", measure);
    };
  }, []);
  const flat = (layout ?? (ancestorFlat ? "flat" : "inset")) === "flat";
  const narrow = width < NARROW;
  const headerMode = Boolean(header);

  const sMin = sidebarWidth?.min ?? 220;
  const sMax = sidebarWidth?.max ?? 380;
  const sDef = clamp(sidebarWidth?.default ?? 272, sMin, sMax);
  const scale = Math.max(1, width / 1440);
  const pMin = panelWidth?.min ?? 280;
  const pMax = Math.round((panelWidth?.max ?? 560) * scale);
  const pDef = clamp(Math.round((panelWidth?.default ?? 360) * scale), pMin, pMax);
  const side = clamp(sideW ?? sDef, sMin, sMax);
  // The page keeps at least 360px: the work area gives way first
  const pRoom = Math.max(pMin, width - (collapsed ? 48 : side) - 360);
  const pw = clamp(Math.min(panelW ?? pDef, pRoom), pMin, pMax);

  // Crossing 900px closes the drawers
  const [wasNarrow, setWasNarrow] = useState(narrow);
  if (wasNarrow !== narrow) {
    setWasNarrow(narrow);
    setDrawer(null);
  }

  // ⌘K / Ctrl K opens search in the shell you're in (the one with the focus, or under the pointer)
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (!(e.metaKey || e.ctrlKey) || e.key.toLowerCase() !== "k" || e.altKey || e.shiftKey) return;
      const el = root.current;
      if (!el) return;
      const mine = el.contains(document.activeElement) || el.matches(":hover");
      if (!mine) return;
      e.preventDefault();
      searchFrom.current = document.activeElement as HTMLElement;
      setSearchOpen((o) => !o);
    };
    document.addEventListener("keydown", onKey);
    return () => document.removeEventListener("keydown", onKey);
  }, []);

  const navigate = (label: string) => {
    onNavigate?.(label);
    if (narrow) setDrawer(null);
  };
  const openChat = (chat: ShellChat) => {
    if (onOpenChat) onOpenChat(chat);
    else onNavigate?.(chat.title);
    if (narrow) setDrawer(null);
  };
  const act = (a: string, v?: string) => onAction?.(a, v);
  const changeAppearance = (v: "system" | "light" | "dark") => {
    setAppearance(v);
    onAction?.("Appearance", v);
  };

  const toggleSide = () => {
    if (narrow) setDrawer((d) => (d === "side" ? null : "side"));
    else setCollapsed((c) => !c);
  };
  const foldPanel = () => {
    if (narrow) setDrawer(null);
    else wa.setOpen(false);
    requestAnimationFrame(() => root.current?.querySelector<HTMLElement>("[data-open-panel]")?.focus({ preventScroll: true }));
  };
  const unfoldPanel = () => {
    wa.setOpen(true);
    if (narrow) setDrawer("panel");
    requestAnimationFrame(() => root.current?.querySelector<HTMLElement>('.ui-as__wa [role="tab"][aria-selected="true"]')?.focus({ preventScroll: true }));
  };
  // A work area opened from code on a phone slides in as the drawer
  const lastOpen = useRef(panelOpen);
  useEffect(() => {
    if (narrow && panelOpen && !lastOpen.current) setDrawer("panel");
    lastOpen.current = panelOpen;
  }, [panelOpen, narrow]);

  // Resizing an edge: drag, arrow keys (Shift for bigger steps), Home / End, double-click for the default
  const startDrag = (which: "side" | "panel") => (e: ReactPointerEvent<HTMLDivElement>) => {
    if (e.button !== 0) return;
    e.preventDefault();
    const el = e.currentTarget;
    el.setPointerCapture(e.pointerId);
    const x0 = e.clientX;
    const w0 = which === "side" ? (collapsed ? 48 : side) : pw;
    setResizing(true);
    const move = (ev: PointerEvent) => {
      const dx = ev.clientX - x0;
      if (which === "side") {
        const w = w0 + dx;
        if (w < sMin - 60) setCollapsed(true);
        else {
          setCollapsed(false);
          setSideW(clamp(w, sMin, sMax));
        }
      } else setPanelW(clamp(w0 - dx, pMin, Math.min(pMax, pRoom)));
    };
    const up = () => {
      setResizing(false);
      el.removeEventListener("pointermove", move);
      el.removeEventListener("pointerup", up);
      el.removeEventListener("pointercancel", up);
    };
    el.addEventListener("pointermove", move);
    el.addEventListener("pointerup", up);
    el.addEventListener("pointercancel", up);
  };
  const edgeKeys = (which: "side" | "panel") => (e: ReactKeyboardEvent<HTMLDivElement>) => {
    const step = e.shiftKey ? 40 : 10;
    const [lo, hi, cur, set] = which === "side" ? [sMin, sMax, side, setSideW] : [pMin, Math.min(pMax, pRoom), pw, setPanelW];
    const grow = which === "side" ? 1 : -1;
    let next: number | null = null;
    if (e.key === "ArrowRight") next = cur + step * grow;
    else if (e.key === "ArrowLeft") next = cur - step * grow;
    else if (e.key === "Home") next = lo;
    else if (e.key === "End") next = hi;
    else if (e.key === "Enter") {
      e.preventDefault();
      if (which === "side") toggleSide();
      else foldPanel();
      return;
    }
    if (next == null) return;
    e.preventDefault();
    if (which === "side") setCollapsed(false);
    set(clamp(next, lo, hi));
  };

  const commands = (): Command[] => {
    const list: Command[] = [];
    nav.forEach((n) => list.push({ id: `nav-${n.label}`, label: n.label, icon: n.icon ?? File01Icon, group: "Go to", run: () => navigate(n.label) }));
    (groups ?? []).forEach((g) =>
      g.items.forEach((it) => {
        const item = typeof it === "string" ? { label: it } : it;
        list.push({ id: `g-${g.label}-${item.label}`, label: item.label, hint: g.label, icon: item.icon ?? Layers01Icon, group: "Go to", run: () => navigate(item.label) });
      }),
    );
    (projects ?? []).forEach((pr) => list.push({ id: `p-${pr}`, label: pr, hint: "Project", icon: FolderOpenIcon, group: "Projects", run: () => navigate(pr) }));
    (chats ?? []).forEach((c) => list.push({ id: `c-${c.id}`, label: c.title, hint: c.project, icon: PencilEdit02Icon, group: "Chats", run: () => openChat(c) }));
    if (hasWork && (wa.options.newTab ?? {}) !== false)
      list.push({ id: "a-newtab", label: "New tab in the work area", icon: Add01Icon, group: "Actions", run: () => (wa.openNew(), narrow && setDrawer("panel")) });
    if (hasWork) list.push({ id: "a-panel", label: panelOpen ? `Close ${panelTitle.toLowerCase()}` : `Open ${panelTitle.toLowerCase()}`, icon: SidebarRightIcon, group: "Actions", run: () => (panelOpen ? foldPanel() : unfoldPanel()) });
    list.push({ id: "a-side", label: collapsed ? "Expand sidebar" : "Collapse sidebar", icon: SidebarLeftIcon, group: "Actions", run: toggleSide });
    list.push({ id: "a-settings", label: "Settings", icon: Settings01Icon, group: "Actions", run: () => navigate("Settings") });
    return list;
  };

  const rail = collapsed && !narrow;
  const sideOpenNarrow = narrow && drawer === "side";
  const panelOpenNarrow = narrow && drawer === "panel" && panelOpen;
  const panelShown = hasWork && (narrow ? panelOpenNarrow : panelOpen);

  const openSearch = (from: HTMLElement) => {
    searchFrom.current = from;
    setSearchOpen(true);
  };

  const sideToggleBtn = (
    <button type="button" className="ui-as__icon-btn" {...tip(narrow ? "Open sidebar" : collapsed ? "Expand sidebar" : "Collapse sidebar")} aria-expanded={narrow ? sideOpenNarrow : !collapsed} onClick={toggleSide}>
      <Ico icon={SidebarLeftIcon} size={16} />
    </button>
  );
  const openPanelBtn = hasWork && (!panelOpen || narrow) && (
    <button type="button" className="ui-as__icon-btn" data-open-panel="" {...tip(`Open ${panelTitle.toLowerCase() === "workspace" ? "workspace" : panelTitle}`)} onClick={unfoldPanel}>
      <Ico icon={SidebarRightIcon} size={16} />
    </button>
  );

  const sidebar = (
    <Sidebar
      rail={rail}
      headerMode={headerMode && !narrow}
      flat={flat}
      workspace={workspace}
      user={user}
      nav={nav}
      projects={projects}
      groups={groups}
      chats={chats}
      active={active}
      sideCards={sideCards}
      onNavigate={navigate}
      onOpenChat={openChat}
      onChatsChange={onChatsChange}
      onAction={act}
      onToggle={toggleSide}
      onSearch={openSearch}
      appearance={appearance}
      setAppearance={changeAppearance}
      inDrawer={narrow}
      sidebarTop={sidebarTop}
    />
  );

  const vars = {
    "--ui-as-sw": narrow ? "0px" : `${rail ? 48 : side}px`,
    "--ui-as-pw": narrow || !panelOpen || !hasWork ? "0px" : `${pw}px`,
    "--ui-as-pw-open": `${narrow ? Math.min(420, width - 40) : pw}px`,
    "--ui-as-reserve-start": !headerMode && narrow ? "48px" : "0px",
    "--ui-as-reserve-end": !headerMode && hasWork && (narrow || !panelOpen) ? "48px" : "0px",
  } as CSSProperties;

  return (
    <WorkAreaContext.Provider value={hasWork ? wa : null}>
      <style href="ui-app-shell" precedence="default">
        {css}
      </style>
      <div
        ref={root}
        className={cx("ui-as", className)}
        data-look={flat ? "flat" : "inset"}
        data-rail={rail || undefined}
        data-narrow={narrow || undefined}
        data-header={headerMode || undefined}
        data-panel={hasWork ? (panelOpen ? "open" : "closed") : undefined}
        data-resizing={resizing || undefined}
        data-drawer={narrow ? (drawer ?? undefined) : undefined}
        data-theme={appearance === "system" ? undefined : appearance}
        style={vars}
        onKeyDown={(e) => {
          if (e.key === "Escape" && narrow && drawer && !e.defaultPrevented) {
            const which = drawer;
            setDrawer(null);
            requestAnimationFrame(() => root.current?.querySelector<HTMLElement>(which === "side" ? "[data-open-side]" : "[data-open-panel]")?.focus({ preventScroll: true }));
          }
        }}
      >
        {/* The sidebar */}
        <aside className="ui-as__side" aria-label="Sidebar" data-open={sideOpenNarrow || undefined} inert={narrow && !sideOpenNarrow}>
          {headerMode && !narrow && (
            <div className="ui-as__bar ui-as__bar--side">
              {flat ? (
                <>
                  {sidebarTop != null ? !rail && <div className="ui-as__side-slot">{sidebarTop}</div> : <WorkspaceButton workspace={workspace} rail={rail} onNavigate={navigate} onAction={act} />}
                  {!rail && sideToggleBtn}
                </>
              ) : (
                <>
                  {sideToggleBtn}
                  {!rail && (
                    <button type="button" className="ui-as__icon-btn" {...tip("Search ⌘K")} aria-haspopup="dialog" onClick={(e) => openSearch(e.currentTarget)}>
                      <Ico icon={Search01Icon} size={16} />
                    </button>
                  )}
                </>
              )}
            </div>
          )}
          <div className="ui-as__side-body">{sidebar}</div>
        </aside>
        {!narrow && (
          <div
            className="ui-as__edge ui-as__edge--side"
            role="separator"
            aria-orientation="vertical"
            aria-label="Resize sidebar"
            aria-valuenow={rail ? 48 : side}
            aria-valuemin={sMin}
            aria-valuemax={sMax}
            tabIndex={0}
            onPointerDown={startDrag("side")}
            onKeyDown={edgeKeys("side")}
            onDoubleClick={() => {
              setCollapsed(false);
              setSideW(null);
            }}
          />
        )}

        {/* The page */}
        <div className="ui-as__main">
          {headerMode && (
            <div className="ui-as__bar ui-as__bar--main">
              {(narrow || (rail && flat)) && (
                <span className="ui-as__bar-lead" data-open-side="">
                  {narrow ? sideToggleBtn : rail && flat ? sideToggleBtn : null}
                </span>
              )}
              <div className="ui-as__bar-title">{header && header.title}</div>
              {header && header.actions && <div className="ui-as__bar-actions">{header.actions}</div>}
              {openPanelBtn}
            </div>
          )}
          <main className="ui-as__page">
            {!headerMode && narrow && (
              <span className="ui-as__corner ui-as__corner--start" data-open-side="">
                <button type="button" className="ui-as__icon-btn" {...tip("Open sidebar")} aria-expanded={sideOpenNarrow} onClick={toggleSide}>
                  <Ico icon={SidebarLeftIcon} size={16} />
                </button>
              </span>
            )}
            {!headerMode && openPanelBtn && <span className="ui-as__corner ui-as__corner--end">{openPanelBtn}</span>}
            <div className="ui-as__view">{children}</div>
          </main>
        </div>

        {/* The work area */}
        {hasWork && !narrow && (
          <div
            className="ui-as__edge ui-as__edge--panel"
            role="separator"
            aria-orientation="vertical"
            aria-label={`Resize ${panelTitle.toLowerCase()}`}
            aria-valuenow={pw}
            aria-valuemin={pMin}
            aria-valuemax={pMax}
            tabIndex={panelOpen ? 0 : -1}
            hidden={!panelOpen}
            onPointerDown={startDrag("panel")}
            onKeyDown={edgeKeys("panel")}
            onDoubleClick={() => setPanelW(null)}
          />
        )}
        {hasWork && (
          <div className="ui-as__wa-col" data-open={panelShown || undefined}>
            <aside className="ui-as__wa" aria-label={panelTitle} inert={!panelShown}>
              <WorkAreaView
                wa={wa}
                title={panelTitle}
                plainHeading={panelHeading}
                headerMode={headerMode && !narrow}
                onFold={foldPanel}
                onTabsKeyClose={() => requestAnimationFrame(() => root.current?.querySelector<HTMLElement>("[data-open-panel]")?.focus({ preventScroll: true }))}
              />
            </aside>
          </div>
        )}
        {narrow && <div className="ui-as__scrim" data-show={(sideOpenNarrow || panelOpenNarrow) || undefined} onClick={() => setDrawer(null)} aria-hidden="true" />}

        <SearchPalette
          open={searchOpen}
          onClose={() => {
            setSearchOpen(false);
            requestAnimationFrame(() => searchFrom.current?.isConnected && searchFrom.current.focus({ preventScroll: true }));
          }}
          commands={commands}
        />
      </div>
    </WorkAreaContext.Provider>
  );
}

/* ======================================================================================================== */
/* Styles                                                                                                   */
/* ======================================================================================================== */

const css = /* css */ `
/* Tokens – the colors every screen on the shell uses; override them on .ui-as */
.ui-as, .ui-as-solo:not(.ui-as *), :where(.dark, [data-theme="dark"]) .ui-as[data-theme="light"] {
  --ui-as-bg: var(--aui-subtle, #f8f8f8);
  --ui-as-surface: var(--aui-surface, #ffffff);
  --ui-as-raised: var(--aui-surface, #ffffff);
  --ui-as-head: #fafafa;
  --ui-as-overlay: var(--aui-overlay, #ffffff);
  --ui-as-strong: var(--aui-ink, #000000);
  --ui-as-ink: var(--aui-ink, rgba(0, 0, 0, 0.88));
  --ui-as-text: rgba(0, 0, 0, 0.61);
  --ui-as-muted: var(--aui-muted, rgba(0, 0, 0, 0.45));
  --ui-as-faint: var(--aui-placeholder, rgba(0, 0, 0, 0.27));
  --ui-as-line: var(--aui-border, rgba(0, 0, 0, 0.06));
  --ui-as-line-strong: rgba(0, 0, 0, 0.1);
  --ui-as-hover: rgba(0, 0, 0, 0.04);
  --ui-as-selected: rgba(0, 0, 0, 0.055);
  --ui-as-chip: rgba(0, 0, 0, 0.04);
  --ui-as-skel: rgba(0, 0, 0, 0.055);
  --ui-as-sheen: rgba(255, 255, 255, 0.7);
  --ui-as-accent: var(--aui-accent, #0070d6);
  --ui-as-accent-wash: rgba(0, 96, 226, 0.08);
  --ui-as-track: #f0f0f0;
  --ui-as-danger: var(--aui-danger, #d92d20);
  --ui-as-danger-wash: rgba(240, 68, 56, 0.08);
  --ui-as-solid: var(--aui-primary, rgba(0, 0, 0, 0.88));
  --ui-as-on-solid: var(--aui-on-primary, #fcfcfc);
  --ui-as-scrim: rgba(0, 0, 0, 0.28);
  --ui-as-shadow-card: 0 0 0 0.5px rgba(0, 0, 0, 0.06), 0 1px 1px -1px rgba(0, 0, 0, 0.1), 0 1px 2px 0 rgba(0, 0, 0, 0.05);
  --ui-as-shadow-field: inset 0 0 0 0.5px rgba(0, 0, 0, 0.1), 0 1px 2px -1px rgba(0, 0, 0, 0.08);
  --ui-as-shadow-pop: 0 0 0 0.5px rgba(0, 0, 0, 0.08), 0 16px 36px -10px rgba(0, 0, 0, 0.18), 0 4px 12px -4px rgba(0, 0, 0, 0.06);
  --ui-as-shadow-drawer: 0 0 0 0.5px rgba(0, 0, 0, 0.08), 0 24px 64px -12px rgba(0, 0, 0, 0.28);
  --ui-as-focus: var(--aui-focus, rgba(0, 96, 226, 0.7));
  --ui-as-ease: var(--aui-ease, cubic-bezier(0.22, 1, 0.36, 1));
  --ui-as-font: var(--aui-font, "Inter", "InterVariable", ui-sans-serif, system-ui, -apple-system, "Segoe UI", Roboto, sans-serif);
  --ui-as-mono: var(--aui-mono, ui-monospace, "SF Mono", "JetBrains Mono", Menlo, Consolas, monospace);
  --ui-as-radius: 8px;
  --ui-as-radius-panel: 12px;
  color-scheme: light;
}

/* Dark mode: follows a .dark class or data-theme="dark" on any ancestor, e.g. <html> */
:where(.dark, [data-theme="dark"]) .ui-as, :where(.dark, [data-theme="dark"]) .ui-as-solo:not(.ui-as *), .ui-as[data-theme="dark"] {
  --ui-as-bg: var(--aui-subtle, #0e0e0f);
  --ui-as-surface: var(--aui-surface, #161618);
  --ui-as-raised: #1b1b1e;
  --ui-as-head: #121214;
  --ui-as-overlay: var(--aui-overlay, #1c1c1f);
  --ui-as-strong: var(--aui-ink, #ffffff);
  --ui-as-ink: var(--aui-ink, rgba(255, 255, 255, 0.9));
  --ui-as-text: rgba(255, 255, 255, 0.62);
  --ui-as-muted: var(--aui-muted, rgba(255, 255, 255, 0.46));
  --ui-as-faint: var(--aui-placeholder, rgba(255, 255, 255, 0.28));
  --ui-as-line: var(--aui-border, rgba(255, 255, 255, 0.07));
  --ui-as-line-strong: rgba(255, 255, 255, 0.12);
  --ui-as-hover: rgba(255, 255, 255, 0.045);
  --ui-as-selected: rgba(255, 255, 255, 0.075);
  --ui-as-chip: rgba(255, 255, 255, 0.06);
  --ui-as-skel: rgba(255, 255, 255, 0.06);
  --ui-as-sheen: rgba(255, 255, 255, 0.06);
  --ui-as-accent: var(--aui-accent, #4ea1ff);
  --ui-as-accent-wash: rgba(77, 161, 255, 0.14);
  --ui-as-track: rgba(255, 255, 255, 0.08);
  --ui-as-danger: var(--aui-danger, #ff8a7a);
  --ui-as-danger-wash: rgba(255, 107, 95, 0.14);
  --ui-as-solid: var(--aui-primary, rgba(255, 255, 255, 0.9));
  --ui-as-on-solid: var(--aui-on-primary, #161618);
  --ui-as-scrim: rgba(0, 0, 0, 0.5);
  --ui-as-shadow-card: 0 0 0 0.5px rgba(255, 255, 255, 0.08), 0 1px 2px 0 rgba(0, 0, 0, 0.4);
  --ui-as-shadow-field: inset 0 0 0 0.5px rgba(255, 255, 255, 0.1), 0 1px 2px rgba(0, 0, 0, 0.3);
  --ui-as-shadow-pop: 0 0 0 0.5px rgba(255, 255, 255, 0.1), 0 16px 40px -10px rgba(0, 0, 0, 0.7);
  --ui-as-shadow-drawer: 0 0 0 0.5px rgba(255, 255, 255, 0.08), 0 24px 64px -12px rgba(0, 0, 0, 0.8);
  --ui-as-focus: var(--aui-focus, rgba(77, 141, 255, 0.8));
  color-scheme: dark;
}

/* ---------- The frame ---------- */
.ui-as {
  position: relative;
  box-sizing: border-box;
  display: grid;
  grid-template-columns: var(--ui-as-sw) minmax(0, 1fr) var(--ui-as-pw);
  grid-template-rows: minmax(0, 1fr);
  width: 100%;
  height: 100%;
  min-height: 0;
  overflow: clip;
  isolation: isolate;
  container-type: inline-size;
  container-name: ui-as;
  background: var(--ui-as-bg);
  color: var(--ui-as-ink);
  font-family: var(--ui-as-font);
  font-size: 13px;
  line-height: 20px;
  font-weight: 400;
  text-align: left;
  -webkit-font-smoothing: antialiased;
  transition: grid-template-columns 300ms var(--ui-as-ease);
}
.ui-as[data-resizing] { transition: none; cursor: col-resize; user-select: none; }
.ui-as *, .ui-as *::before, .ui-as *::after, .ui-as-solo, .ui-as-solo *, .ui-as-solo *::before, .ui-as-solo *::after { box-sizing: border-box; }
:where(.ui-as, .ui-as-solo) :where(button) { margin: 0; padding: 0; border: 0; background: none; font: inherit; color: inherit; text-align: inherit; cursor: pointer; -webkit-tap-highlight-color: transparent; }
:where(.ui-as, .ui-as-solo) :where(button:disabled) { cursor: default; }
:where(.ui-as, .ui-as-solo) :where(input, textarea) { font: inherit; color: inherit; }
:where(.ui-as, .ui-as-solo) :where(svg) { display: block; flex: none; }
:where(.ui-as, .ui-as-solo) :where(kbd) { font-family: inherit; }
:where(.ui-as, .ui-as-solo) :where(p, h1, h2, h3, ul, ol) { margin: 0; }
.ui-as :focus-visible, .ui-as-solo :focus-visible, .ui-as-solo:focus-visible { outline: 2px solid var(--ui-as-focus); outline-offset: -2px; }
/* Text fields show their focus with their own edge, not a ring */
:where(.ui-as, .ui-as-solo) :where(input, textarea):focus-visible { outline: none; }
.ui-as__sr { position: absolute; width: 1px; height: 1px; overflow: hidden; clip-path: inset(50%); white-space: nowrap; }

/* Small square icon buttons */
.ui-as__icon-btn {
  display: inline-grid;
  place-items: center;
  flex: none;
  width: 28px;
  height: 28px;
  border-radius: var(--ui-as-radius);
  color: var(--ui-as-muted);
  transition: background-color 120ms ease, color 120ms ease;
}
.ui-as__icon-btn:hover { background: var(--ui-as-hover); color: var(--ui-as-ink); }
.ui-as__icon-btn:active { background: var(--ui-as-selected); }

/* ---------- Sidebar ---------- */
.ui-as__side {
  grid-column: 1;
  grid-row: 1;
  display: flex;
  flex-direction: column;
  min-width: 0;
  min-height: 0;
  overflow: clip;
  background: var(--ui-as-bg);
}
.ui-as__side-body {
  display: flex;
  flex: 1;
  flex-direction: column;
  min-height: 0;
  padding: 9px 10px 8px;
}
.ui-as[data-rail] .ui-as__side-body { padding-inline: 8px; align-items: stretch; }
.ui-as__side-top { display: flex; align-items: center; justify-content: space-between; gap: 6px; flex: none; min-height: 30px; margin-bottom: 11px; }
.ui-as__side-top--plain { margin-bottom: 8px; }
.ui-as[data-rail] .ui-as__side-top { position: relative; justify-content: center; }
.ui-as[data-rail] .ui-as__collapse {
  position: absolute;
  inset: 0;
  margin: auto;
  width: 30px;
  height: 30px;
  opacity: 0;
  background: var(--ui-as-bg);
  transition: opacity 140ms ease;
}
.ui-as[data-rail] .ui-as__side-top:hover .ui-as__collapse, .ui-as[data-rail] .ui-as__collapse:focus-visible { opacity: 1; }

/* A slot in place of the workspace switcher, and the look for a "‹ Settings" back button in it */
.ui-as__side-slot { display: flex; align-items: center; flex: 1; min-width: 0; }
.ui-as[data-rail] .ui-as__side-top[data-slot] .ui-as__collapse { position: static; opacity: 1; background: none; }
.ui-as-sidetop {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  min-width: 0;
  max-width: 100%;
  height: 30px;
  padding: 0 8px 0 4px;
  border-radius: var(--ui-as-radius, 8px);
  font-family: var(--ui-as-font);
  font-size: 14px;
  line-height: 20px;
  font-weight: 500;
  color: var(--ui-as-ink);
  white-space: nowrap;
  transition: background-color 120ms ease;
}
.ui-as-sidetop:hover { background: var(--ui-as-hover); }
.ui-as-sidetop > svg { flex: none; color: var(--ui-as-muted); transition: transform 200ms var(--ui-as-ease); }
.ui-as-sidetop:hover > svg { transform: translateX(-2px); color: var(--ui-as-ink); }
.ui-as-sidetop > span { min-width: 0; overflow: hidden; text-overflow: ellipsis; }
.ui-as__ws {
  display: inline-flex;
  align-items: center;
  gap: 7px;
  min-width: 0;
  height: 30px;
  padding: 0 6px;
  border-radius: var(--ui-as-radius);
  transition: background-color 120ms ease;
}
.ui-as__ws:hover, .ui-as__ws[aria-expanded="true"] { background: var(--ui-as-hover); }
.ui-as__ws-logo {
  display: grid;
  place-items: center;
  flex: none;
  width: 18px;
  height: 18px;
  border-radius: 5px;
  background: var(--ui-as-raised);
  box-shadow: var(--ui-as-shadow-card);
  font-size: 10.5px;
  line-height: 1;
  font-weight: 500;
  color: var(--ui-as-ink);
}
.ui-as__ws-name { overflow: hidden; white-space: nowrap; text-overflow: ellipsis; font-size: 14px; font-weight: 500; color: var(--ui-as-ink); }
.ui-as__ws-chev { color: var(--ui-as-faint); }

.ui-as__search {
  display: flex;
  align-items: center;
  gap: 8px;
  flex: none;
  height: 30px;
  padding: 0 6px 0 8px;
  border-radius: var(--ui-as-radius);
  background: var(--ui-as-raised);
  box-shadow: var(--ui-as-shadow-card);
  color: var(--ui-as-muted);
  transition: box-shadow 140ms ease, color 140ms ease;
}
.ui-as__search:hover { color: var(--ui-as-text); }
.ui-as__search-icon { color: var(--ui-as-faint); }
.ui-as__search-text { flex: 1; overflow: hidden; white-space: nowrap; text-overflow: ellipsis; }
.ui-as__kbd {
  display: inline-grid;
  place-items: center;
  min-width: 18px;
  height: 18px;
  padding: 0 4px;
  border-radius: 5px;
  box-shadow: inset 0 0 0 0.5px var(--ui-as-line-strong);
  font-size: 10.5px;
  line-height: 1;
  letter-spacing: 0.02em;
  color: var(--ui-as-faint);
}

.ui-as__nav {
  display: flex;
  flex: 1;
  flex-direction: column;
  min-height: 0;
  margin: 12px -10px 0;
  padding: 0 10px 12px;
  overflow-y: auto;
  overscroll-behavior: contain;
  scrollbar-width: none;
  /* A long list fades out above the cards instead of ending in a hard cut */
  mask-image: linear-gradient(to bottom, #000 calc(100% - 14px), transparent);
}
.ui-as[data-rail] .ui-as__nav { margin-inline: -8px; padding-inline: 8px; }
.ui-as__nav::-webkit-scrollbar { display: none; }
.ui-as__list { display: grid; gap: 0; }
.ui-as__group { display: grid; margin-top: 16px; }
.ui-as__group-label {
  display: block;
  height: 16px;
  margin-bottom: 4px;
  padding: 0 6px;
  border-radius: 6px;
  font-size: 12.5px;
  line-height: 16px;
  color: var(--ui-as-faint);
  white-space: nowrap;
  transition: background-color 120ms ease, color 120ms ease;
}
.ui-as__group-label[data-drop] { background: var(--ui-as-accent-wash); color: var(--ui-as-accent); }
.ui-as__rule { display: block; height: 1px; margin: 3px 6px 7px; background: var(--ui-as-line-strong); }

.ui-as__item {
  position: relative;
  display: flex;
  align-items: center;
  gap: 8px;
  width: 100%;
  min-width: 0;
  height: 30px;
  padding: 0 6px;
  border-radius: var(--ui-as-radius);
  color: var(--ui-as-text);
  white-space: nowrap;
  transition: background-color 120ms ease, color 120ms ease;
}
.ui-as[data-rail] .ui-as__item { justify-content: center; padding: 0; }
.ui-as__item-icon { color: var(--ui-as-muted); transition: color 120ms ease; }
.ui-as__item-label { flex: 1; min-width: 0; overflow: hidden; text-overflow: ellipsis; }
.ui-as__item-count { flex: none; font-size: 12px; color: var(--ui-as-faint); font-variant-numeric: tabular-nums; }
.ui-as__item:hover { background: var(--ui-as-hover); color: var(--ui-as-ink); }
.ui-as__item:hover .ui-as__item-icon { color: var(--ui-as-ink); }
.ui-as__item[aria-current="page"] { background: var(--ui-as-selected); color: var(--ui-as-ink); font-weight: 500; }
.ui-as__item[aria-current="page"] .ui-as__item-icon { color: var(--ui-as-ink); }
.ui-as__item[data-drop] { background: var(--ui-as-accent-wash); color: var(--ui-as-accent); }

/* Projects as folders: a chevron on hover, chats inside */
.ui-as__folder-icon { position: relative; display: grid; place-items: center; width: 16px; height: 16px; }
.ui-as__folder-icon > svg { grid-area: 1 / 1; transition: opacity 120ms ease, transform 200ms var(--ui-as-ease); }
.ui-as__folder-chev { opacity: 0; color: var(--ui-as-muted); }
.ui-as__folder-btn:hover .ui-as__folder-chev, .ui-as__folder-btn:focus-visible .ui-as__folder-chev { opacity: 1; }
.ui-as__folder-btn:hover .ui-as__item-icon, .ui-as__folder-btn:focus-visible .ui-as__item-icon { opacity: 0; }
.ui-as__folder[data-open] .ui-as__folder-chev { transform: rotate(90deg); }
.ui-as__folder-body { display: grid; grid-template-rows: 0fr; transition: grid-template-rows 260ms var(--ui-as-ease); }
.ui-as__folder[data-open] > .ui-as__folder-body { grid-template-rows: 1fr; }
.ui-as__folder-inner { min-height: 0; overflow: hidden; }
.ui-as__folder:not([data-open]) .ui-as__folder-inner { visibility: hidden; }
.ui-as__folder-empty { display: block; padding: 5px 6px 5px 30px; font-size: 12.5px; color: var(--ui-as-faint); }

/* Chats */
.ui-as__chat { position: relative; display: flex; align-items: center; height: 30px; border-radius: var(--ui-as-radius); transition: background-color 120ms ease; }
.ui-as__chat:hover, .ui-as__chat[data-menu] { background: var(--ui-as-hover); }
.ui-as__chat[data-active] { background: var(--ui-as-selected); }
.ui-as__chat[data-dragging] { opacity: 0.45; }
.ui-as__chat[data-drop="before"]::before, .ui-as__chat[data-drop="after"]::after {
  content: "";
  position: absolute;
  left: 6px;
  right: 6px;
  height: 2px;
  border-radius: 1px;
  background: var(--ui-as-accent);
  pointer-events: none;
}
.ui-as__chat[data-drop="before"]::before { top: -1px; }
.ui-as__chat[data-drop="after"]::after { bottom: -1px; }
.ui-as__chat-btn { display: flex; align-items: center; gap: 6px; flex: 1; min-width: 0; height: 100%; padding: 0 6px; border-radius: var(--ui-as-radius); color: var(--ui-as-text); }
.ui-as__chat[data-nested] .ui-as__chat-btn { padding-left: 30px; }
.ui-as__chat:hover .ui-as__chat-btn, .ui-as__chat[data-active] .ui-as__chat-btn { color: var(--ui-as-ink); }
.ui-as__chat[data-active] .ui-as__chat-btn { font-weight: 500; }
.ui-as__chat[data-unread] .ui-as__chat-title { color: var(--ui-as-ink); font-weight: 500; }
.ui-as__chat-title { flex: 1; min-width: 0; overflow: hidden; white-space: nowrap; text-overflow: ellipsis; }
.ui-as__chat-dot { flex: none; width: 6px; height: 6px; border-radius: 50%; background: var(--ui-as-accent); }
.ui-as__chat-acts { display: flex; gap: 0; flex: none; padding-right: 3px; opacity: 0; transition: opacity 120ms ease; }
.ui-as__chat:hover .ui-as__chat-acts, .ui-as__chat:focus-within .ui-as__chat-acts, .ui-as__chat[data-menu] .ui-as__chat-acts { opacity: 1; }
.ui-as__chat:not(:hover):not(:focus-within):not([data-menu]) .ui-as__chat-acts { width: 0; overflow: hidden; }
.ui-as__chat-act { display: grid; place-items: center; width: 24px; height: 24px; border-radius: 6px; color: var(--ui-as-muted); }
.ui-as__chat-act:hover { background: var(--ui-as-hover); color: var(--ui-as-ink); }
.ui-as__rename {
  width: 100%;
  height: 28px;
  padding: 0 6px;
  border: 0;
  border-radius: 7px;
  outline: none;
  background: var(--ui-as-raised);
  box-shadow: var(--ui-as-shadow-field), 0 0 0 2px var(--ui-as-accent-wash);
  font-size: 13px;
}
.ui-as__chat[data-nested] .ui-as__rename { margin-left: 24px; width: calc(100% - 24px); }

/* Side cards */
.ui-as__cards { display: grid; gap: 8px; flex: none; margin-top: 8px; }
.ui-as__card {
  position: relative;
  border-radius: var(--ui-as-radius-panel);
  background: var(--ui-as-raised);
  box-shadow: var(--ui-as-shadow-card);
}
.ui-as__deck { position: relative; display: grid; padding-top: 0; }
.ui-as__deck[data-two] { padding-top: 30px; }
.ui-as__card--back {
  position: absolute;
  top: 0;
  left: 10px;
  right: 10px;
  height: 48px;
  padding: 8px 10px 0 9px;
  animation: ui-as-rise 360ms var(--ui-as-ease) both;
}
.ui-as__card--back { display: flex; justify-content: space-between; gap: 8px; }
.ui-as__card--back .ui-as__card-kicker { display: block; }
.ui-as__card-back-x { margin-top: 1px; color: var(--ui-as-faint); }
.ui-as__card--front { padding: 10px 0 0; transition: opacity 220ms ease, transform 220ms var(--ui-as-ease); }
.ui-as__card--front[data-leaving] { opacity: 0; transform: translateY(8px) scale(0.98); }
.ui-as__card-row { display: flex; align-items: center; justify-content: space-between; gap: 8px; padding: 0 10px; }
.ui-as__card-kicker { font-size: 11.5px; line-height: 15px; font-weight: 500; color: var(--ui-as-accent); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.ui-as__card-x { display: grid; place-items: center; width: 18px; height: 18px; margin-right: -2px; border-radius: 6px; color: var(--ui-as-faint); }
.ui-as__card-x:hover { background: var(--ui-as-hover); color: var(--ui-as-ink); }
.ui-as__card-title { display: block; margin: 0; padding: 4px 10px 12px; font-size: 13px; line-height: 18px; font-weight: 500; color: var(--ui-as-ink); }
.ui-as__card-link {
  display: flex;
  align-items: center;
  justify-content: space-between;
  width: 100%;
  height: 34px;
  padding: 0 10px;
  border-top: 0.5px solid var(--ui-as-line-strong);
  border-radius: 0 0 var(--ui-as-radius-panel) var(--ui-as-radius-panel);
  font-size: 12.5px;
  color: var(--ui-as-muted);
  transition: color 120ms ease, background-color 120ms ease;
}
.ui-as__card-link:hover { color: var(--ui-as-ink); background: var(--ui-as-hover); }
.ui-as__start-btn { display: grid; gap: 1px; width: 100%; padding: 10px 0 12px; border-radius: var(--ui-as-radius-panel); }
.ui-as__start-btn .ui-as__card-title { padding: 0; }
.ui-as__start-btn:hover { background: var(--ui-as-hover); }
.ui-as__start-chev { color: var(--ui-as-faint); }
.ui-as__start-line { padding: 0 10px; font-size: 12.5px; line-height: 17px; color: var(--ui-as-muted); }
.ui-as__accent { color: var(--ui-as-accent); }
.ui-as__bar-track { display: block; height: 4px; margin: 9px 10px 0; border-radius: 2px; background: var(--ui-as-track); overflow: hidden; }
.ui-as__bar-fill { display: block; height: 100%; border-radius: inherit; background: var(--ui-as-accent); transition: width 500ms var(--ui-as-ease); }
.ui-as__card--start[data-open] { animation: ui-as-rise 320ms var(--ui-as-ease) both; }
.ui-as__start { display: grid; padding: 12px 0 6px; }
.ui-as__start-head { display: flex; align-items: center; justify-content: space-between; padding: 0 10px 0 14px; }
.ui-as__start-head .ui-as__card-title { padding: 0; }
.ui-as__start-progress { display: flex; align-items: center; gap: 8px; padding: 6px 10px 10px 14px; }
.ui-as__start-progress .ui-as__bar-track { flex: 1; margin: 0; }
.ui-as__start-count { font-size: 11px; color: var(--ui-as-muted); font-variant-numeric: tabular-nums; }
.ui-as__start-groups { display: grid; gap: 2px; padding: 4px 6px 0; border-top: 0.5px solid var(--ui-as-line-strong); }
.ui-as__start-group { border-radius: 8px; }
.ui-as__start-group[data-open] { background: var(--ui-as-hover); }
.ui-as__start-group-btn { display: flex; align-items: center; justify-content: space-between; width: 100%; height: 32px; padding: 0 8px; border-radius: 8px; font-size: 12px; font-weight: 500; color: var(--ui-as-ink); }
.ui-as__start-group-btn > svg { color: var(--ui-as-muted); transition: transform 220ms var(--ui-as-ease); }
.ui-as__start-group[data-open] .ui-as__start-group-btn > svg { transform: rotate(180deg); }
.ui-as__start-items { display: grid; grid-template-rows: 0fr; transition: grid-template-rows 260ms var(--ui-as-ease); }
.ui-as__start-group[data-open] .ui-as__start-items { grid-template-rows: 1fr; }
.ui-as__start-items > ul { min-height: 0; overflow: hidden; padding: 0 0 0; list-style: none; }
.ui-as__start-group[data-open] .ui-as__start-items > ul { padding-bottom: 4px; }
.ui-as__start-step { display: flex; align-items: center; gap: 8px; width: 100%; height: 27px; padding: 0 8px; border-radius: 6px; font-size: 11.5px; color: var(--ui-as-ink); }
.ui-as__start-step:hover:not(:disabled) { background: var(--ui-as-hover); }
.ui-as__start-step[data-done] { color: var(--ui-as-faint); text-decoration: line-through; }
.ui-as__start-step:disabled { color: var(--ui-as-faint); }
.ui-as__start-check { display: grid; place-items: center; flex: none; width: 13px; height: 13px; border-radius: 50%; box-shadow: inset 0 0 0 1px var(--ui-as-faint); color: #fff; }
.ui-as__start-step[data-done] .ui-as__start-check { background: var(--ui-as-accent); box-shadow: none; animation: ui-as-pop 260ms var(--ui-as-ease); }
.ui-as__start-step:disabled .ui-as__start-check { box-shadow: inset 0 0 0 1px var(--ui-as-line-strong); outline: 1px dashed var(--ui-as-faint); outline-offset: -1px; }

/* Account */
.ui-as__account {
  display: flex;
  align-items: center;
  gap: 7px;
  flex: none;
  height: 34px;
  margin-top: 8px;
  padding: 0 6px;
  border-radius: var(--ui-as-radius);
  transition: background-color 120ms ease;
}
.ui-as[data-rail] .ui-as__account { justify-content: center; padding: 0; }
.ui-as__account:hover, .ui-as__account[aria-expanded="true"] { background: var(--ui-as-hover); }
.ui-as__avatar {
  display: inline-grid;
  place-items: center;
  flex: none;
  border-radius: 50%;
  object-fit: cover;
  background: var(--ui-as-accent-wash);
  color: var(--ui-as-accent);
  font-weight: 500;
  line-height: 1;
  letter-spacing: 0.01em;
}
.ui-as__account-name { flex: 1; min-width: 0; overflow: hidden; white-space: nowrap; text-overflow: ellipsis; font-weight: 500; color: var(--ui-as-ink); }
.ui-as__account-chev { color: var(--ui-as-faint); }

/* Rail tooltips */
.ui-as__tip {
  position: fixed;
  inset: auto;
  margin: 0;
  padding: 3px 8px;
  border: 0;
  border-radius: 6px;
  background: var(--ui-as-solid);
  color: var(--ui-as-on-solid);
  font-family: var(--ui-as-font);
  font-size: 12px;
  line-height: 18px;
  white-space: pre;
  pointer-events: none;
  transform: translateY(-50%);
  animation: ui-as-fade 140ms ease both;
}

/* ---------- Edges ---------- */
.ui-as__edge {
  position: absolute;
  top: 0;
  bottom: 0;
  z-index: 3;
  width: 12px;
  cursor: col-resize;
  touch-action: none;
}
.ui-as__edge::after {
  content: "";
  position: absolute;
  top: 12px;
  bottom: 12px;
  left: 5px;
  width: 2px;
  border-radius: 1px;
  background: var(--ui-as-line-strong);
  opacity: 0;
  transition: opacity 160ms ease 0ms;
}
.ui-as__edge:hover::after { opacity: 1; transition-delay: 150ms; }
.ui-as__edge:focus-visible { outline: none; }
.ui-as__edge:focus-visible::after, .ui-as[data-resizing] .ui-as__edge:active::after { opacity: 1; background: var(--ui-as-focus); transition-delay: 0ms; }
.ui-as__edge--side { left: calc(var(--ui-as-sw) - 6px); transition: left 300ms var(--ui-as-ease); }
.ui-as__edge--panel { right: calc(var(--ui-as-pw) - 8px); transition: right 300ms var(--ui-as-ease); }
.ui-as[data-resizing] .ui-as__edge { transition: none; }
.ui-as[data-header] .ui-as__edge { top: 48px; }

/* ---------- Page ---------- */
.ui-as__main {
  position: relative;
  grid-column: 2;
  grid-row: 1;
  display: flex;
  flex-direction: column;
  min-width: 0;
  min-height: 0;
}
.ui-as__page {
  position: relative;
  display: flex;
  flex: 1;
  flex-direction: column;
  min-width: 0;
  min-height: 0;
  margin: 8px 0;
  border-radius: var(--ui-as-radius-panel);
  background: var(--ui-as-surface);
  box-shadow: 0 0 0 1px var(--ui-as-line);
  overflow: clip;
}
.ui-as__view {
  position: relative;
  flex: 1;
  min-height: 0;
  overflow: auto;
  overscroll-behavior: contain;
  container-type: inline-size;
  container-name: ui-as-page;
}
.ui-as__corner { position: absolute; top: 10px; z-index: 4; }
.ui-as__corner--start { left: 10px; }
.ui-as__corner--end { right: 10px; }
.ui-as__corner .ui-as__icon-btn { width: 32px; height: 32px; }

/* The header across the app */
.ui-as__bar {
  display: flex;
  align-items: center;
  gap: 4px;
  flex: none;
  height: 48px;
  min-width: 0;
  padding: 0 10px;
}
.ui-as[data-header]:not([data-look="flat"]) .ui-as__bar { box-shadow: inset 0 -1px 0 var(--ui-as-line); }
.ui-as__bar--side { justify-content: space-between; }
.ui-as[data-header]:not([data-look="flat"]) .ui-as__bar--side { justify-content: flex-start; }
.ui-as[data-rail] .ui-as__bar--side { justify-content: center; padding: 0; }
.ui-as__bar--main { padding: 0 10px 0 16px; }
.ui-as__bar-lead { display: flex; margin-left: -8px; }
.ui-as__bar-title { display: flex; align-items: center; flex: 1; min-width: 0; }
.ui-as__bar-actions { display: flex; align-items: center; gap: 2px; flex: none; }
.ui-as[data-header]:not([data-look="flat"]) .ui-as__page { margin-top: 8px; }

/* Page classes for the screens inside */
.ui-as-page {
  --ui-as-page-px: 32px;
  box-sizing: border-box;
  min-height: 100%;
  padding: 24px var(--ui-as-page-px) 40px;
}
.ui-as-page--narrow { max-width: 760px; margin-inline: auto; }
.ui-as-page--wide { max-width: 1120px; margin-inline: auto; }
.ui-as-page--full { display: flex; flex-direction: column; height: 100%; min-height: 0; padding: 0; }
.ui-as-page--center { display: grid; place-items: center; }
.ui-as-page-head {
  display: flex;
  align-items: center;
  gap: 12px;
  min-height: 32px;
  margin-bottom: 20px;
  margin-inline-start: max(0px, calc(var(--ui-as-reserve-start, 0px) - var(--ui-as-page-px, 32px)));
  margin-inline-end: max(0px, calc(var(--ui-as-reserve-end, 0px) - var(--ui-as-page-px, 32px)));
}
.ui-as-page-heading { display: grid; gap: 2px; flex: 1; min-width: 0; }
.ui-as-page-title { margin: 0; font-size: 18px; line-height: 26px; font-weight: 600; letter-spacing: -0.01em; color: var(--ui-as-ink); overflow-wrap: anywhere; }
.ui-as-page-desc { margin: 0; font-size: 13px; line-height: 20px; color: var(--ui-as-muted); }
.ui-as-page-actions { display: flex; align-items: center; gap: 8px; flex: none; margin-inline-start: auto; }
.ui-as-section { display: grid; gap: 10px; margin-top: 28px; }
.ui-as-section:first-child { margin-top: 0; }
.ui-as-section-title { margin: 0; font-size: 12px; line-height: 16px; font-weight: 500; color: var(--ui-as-muted); }
.ui-as-card { border-radius: var(--ui-as-radius-panel); background: var(--ui-as-raised); box-shadow: var(--ui-as-shadow-field); }
@container ui-as-page (max-width: 640px) {
  .ui-as-page { --ui-as-page-px: 16px; padding-top: 10px; padding-bottom: 28px; }
}

/* ---------- Work area ---------- */
.ui-as__wa-col {
  position: relative;
  grid-column: 3;
  grid-row: 1;
  min-width: 0;
  min-height: 0;
  overflow: clip;
}
.ui-as__wa {
  position: absolute;
  top: 8px;
  bottom: 8px;
  left: 4px;
  width: calc(var(--ui-as-pw-open) - 12px);
  display: flex;
  flex-direction: column;
  min-height: 0;
  border-radius: var(--ui-as-radius-panel);
  background: var(--ui-as-head);
  box-shadow: 0 0 0 1px var(--ui-as-line);
  overflow: clip;
  transition: opacity 240ms ease, transform 300ms var(--ui-as-ease);
}
.ui-as__wa-col:not([data-open]) .ui-as__wa { opacity: 0; transform: translateX(16px); }
.ui-as__wa-head { display: flex; align-items: center; gap: 2px; flex: none; height: 48px; padding: 0 6px 0 4px; }
.ui-as__wa-gap { flex: 1; min-width: 4px; }
.ui-as__wa-body {
  position: relative;
  display: flex;
  flex: 1;
  flex-direction: column;
  min-height: 0;
  border-radius: 10px 10px 0 0;
  background: var(--ui-as-surface);
  box-shadow: 0 -0.5px 0 0 var(--ui-as-line-strong), 0 -1px 2px 0 rgba(0, 0, 0, 0.03);
}
.ui-as__wa-panel { display: flex; flex: 1; flex-direction: column; min-height: 0; }
.ui-as__wa-panel[hidden] { display: none; }
.ui-as__wa-panel:focus { outline: none; }
.ui-as__wa-scroll { flex: 1; min-height: 0; overflow: auto; overscroll-behavior: contain; }
.ui-as__wa-new { padding: 16px 14px 24px; animation: ui-as-fade 200ms ease both; }

/* Tabs */
.ui-as__tabs {
  display: flex;
  align-items: center;
  gap: 0;
  min-width: 0;
  height: 100%;
  padding: 0 2px;
  overflow-x: auto;
  overscroll-behavior-x: contain;
  scrollbar-width: none;
  mask-image: linear-gradient(90deg, #000 calc(100% - 12px), transparent);
}
.ui-as__tabs::-webkit-scrollbar { display: none; }
.ui-as__tab {
  position: relative;
  display: flex;
  align-items: center;
  flex: 0 1 auto;
  min-width: 92px;
  max-width: 156px;
  height: 28px;
  border-radius: 7px;
  color: var(--ui-as-muted);
  transition: background-color 120ms ease, color 120ms ease, box-shadow 120ms ease;
  animation: ui-as-tab-in 260ms var(--ui-as-ease) both;
}
.ui-as__tab + .ui-as__tab::before {
  content: "";
  position: absolute;
  left: -0.5px;
  top: 8px;
  bottom: 8px;
  width: 1px;
  background: var(--ui-as-line-strong);
  transition: opacity 120ms ease;
}
.ui-as__tab[data-selected]::before, .ui-as__tab[data-after-selected]::before, .ui-as__tab:hover::before, .ui-as__tab:hover + .ui-as__tab::before { opacity: 0; }
.ui-as__tab:hover { background: var(--ui-as-hover); color: var(--ui-as-text); }
.ui-as__tab[data-selected] { background: var(--ui-as-raised); color: var(--ui-as-ink); box-shadow: var(--ui-as-shadow-card); }
.ui-as__tab-btn {
  display: flex;
  align-items: center;
  gap: 6px;
  flex: 1;
  min-width: 0;
  height: 100%;
  padding: 0 4px 0 10px;
  border-radius: 7px;
}
.ui-as__tab-icon { display: grid; place-items: center; flex: none; color: var(--ui-as-muted); }
.ui-as__tab:not([data-selected]) .ui-as__tab-icon { opacity: 0.8; }
.ui-as__tab-name {
  flex: 0 1 auto;
  min-width: 0;
  overflow: hidden;
  white-space: nowrap;
}
.ui-as__tab-name[data-clip] { flex: 1; mask-image: linear-gradient(90deg, #000 calc(100% - 16px), transparent); }
.ui-as__tab-count { flex: none; min-width: 16px; padding: 0 4px; border-radius: 8px; background: var(--ui-as-chip); font-size: 11px; line-height: 16px; text-align: center; color: var(--ui-as-muted); }
.ui-as__tab-x {
  display: grid;
  place-items: center;
  flex: none;
  width: 16px;
  height: 16px;
  margin-right: 6px;
  border-radius: 4px;
  color: var(--ui-as-muted);
  opacity: 0;
  transition: opacity 120ms ease, background-color 120ms ease;
}
.ui-as__tab[data-selected] .ui-as__tab-x, .ui-as__tab:hover .ui-as__tab-x, .ui-as__tab:focus-within .ui-as__tab-x { opacity: 1; }
.ui-as__tab-x:hover { background: var(--ui-as-hover); color: var(--ui-as-ink); }
.ui-as__tab-plus { width: 28px; height: 28px; border-radius: 7px; }
.ui-as__tab-plus > svg { width: 14px; height: 14px; }

/* Header mode: the work area's tabs stand in the header row; its body is the panel below */
.ui-as[data-header] .ui-as__wa { top: 0; left: 0; width: var(--ui-as-pw-open); bottom: 0; border-radius: 0; background: transparent; box-shadow: none; overflow: visible; }
.ui-as[data-header]:not([data-look="flat"]) .ui-as__wa-head { box-shadow: inset 0 -1px 0 var(--ui-as-line); padding-left: 10px; }
.ui-as[data-header]:not([data-look="flat"]) .ui-as__wa-body { margin: 8px 8px 8px 4px; border-radius: var(--ui-as-radius-panel); box-shadow: 0 0 0 1px var(--ui-as-line); overflow: hidden; }

/* ---------- Flat ---------- */
.ui-as[data-look="flat"] .ui-as__page { margin: 0; border-radius: 0; box-shadow: -1px 0 0 var(--ui-as-line), 1px 0 0 var(--ui-as-line); }
.ui-as[data-look="flat"] .ui-as__main { background: var(--ui-as-surface); box-shadow: -1px 0 0 var(--ui-as-line), 1px 0 0 var(--ui-as-line); }
.ui-as[data-look="flat"] .ui-as__page { box-shadow: none; }
.ui-as[data-look="flat"] .ui-as__wa { top: 0; bottom: 0; left: 0; width: var(--ui-as-pw-open); border-radius: 0; box-shadow: none; }
.ui-as[data-look="flat"] .ui-as__wa-head { padding-left: 6px; }
.ui-as[data-look="flat"] .ui-as__wa-body { border-radius: 10px 0 0 0; }
.ui-as[data-look="flat"] .ui-as__edge--panel { right: calc(var(--ui-as-pw) - 6px); }

/* ---------- Narrow: both sides become drawers ---------- */
.ui-as[data-narrow] { grid-template-columns: 0 minmax(0, 1fr) 0; }
.ui-as[data-narrow] .ui-as__side {
  position: absolute;
  top: 0;
  bottom: 0;
  left: 0;
  z-index: 20;
  width: min(300px, calc(100% - 48px));
  border-radius: 0 16px 16px 0;
  box-shadow: var(--ui-as-shadow-drawer);
  transform: translateX(calc(-100% - 24px));
  visibility: hidden;
  transition: transform 320ms var(--ui-as-ease), visibility 0s linear 320ms;
}
.ui-as[data-narrow] .ui-as__side[data-open] { transform: none; visibility: visible; transition: transform 320ms var(--ui-as-ease), visibility 0s; }
.ui-as[data-narrow] .ui-as__page { margin: 8px; }
.ui-as[data-narrow][data-look="flat"] .ui-as__page { margin: 0; }
.ui-as[data-narrow] .ui-as__wa-col {
  position: absolute;
  top: 0;
  bottom: 0;
  right: 0;
  z-index: 20;
  width: var(--ui-as-pw-open);
  overflow: visible;
  pointer-events: none;
}
.ui-as[data-narrow] .ui-as__wa {
  inset: 0;
  width: auto;
  border-radius: 16px 0 0 16px;
  box-shadow: var(--ui-as-shadow-drawer);
  transform: translateX(calc(100% + 24px));
  opacity: 1;
  visibility: hidden;
  pointer-events: auto;
  transition: transform 320ms var(--ui-as-ease), visibility 0s linear 320ms;
}
.ui-as[data-narrow] .ui-as__wa-col[data-open] .ui-as__wa { transform: none; visibility: visible; transition: transform 320ms var(--ui-as-ease), visibility 0s; }
.ui-as[data-narrow][data-header] .ui-as__wa-body { margin: 0; border-radius: 10px 10px 0 0; box-shadow: 0 -0.5px 0 0 var(--ui-as-line-strong); }
.ui-as__scrim {
  position: absolute;
  inset: 0;
  z-index: 15;
  background: var(--ui-as-scrim);
  opacity: 0;
  pointer-events: none;
  transition: opacity 280ms ease;
}
.ui-as__scrim[data-show] { opacity: 1; pointer-events: auto; }

/* ---------- Menu ---------- */
.ui-as__menu {
  position: fixed;
  inset: auto;
  z-index: 1000;
  display: flex;
  flex-direction: column;
  min-width: 200px;
  max-width: min(340px, calc(100vw - 16px));
  max-height: calc(100vh - 16px);
  margin: 0;
  padding: 5px;
  border: 0;
  border-radius: var(--ui-as-radius-panel);
  background: var(--ui-as-overlay);
  box-shadow: var(--ui-as-shadow-pop);
  color: var(--ui-as-ink);
  font-family: var(--ui-as-font);
  font-size: 13px;
  line-height: 20px;
  text-align: start;
  overflow: visible;
  -webkit-font-smoothing: antialiased;
  transform-origin: top left;
  animation: ui-as-menu-in 200ms var(--ui-as-ease) both;
}
.ui-as__menu::backdrop { display: none; }
.ui-as__menu[data-side="top"] { transform-origin: bottom left; animation-name: ui-as-menu-up; }
.ui-as__menu[data-side="right"], .ui-as__menu[data-side="left"] { animation-name: ui-as-fade; animation-duration: 140ms; }
.ui-as__menu-list { display: grid; grid-template-columns: minmax(0, 1fr); gap: 1px; min-height: 0; overflow-y: auto; overscroll-behavior: contain; scrollbar-width: thin; }
.ui-as__menu-list:focus { outline: none; }
.ui-as__menu-item {
  display: flex;
  align-items: center;
  gap: 9px;
  min-height: 32px;
  padding: 0 8px;
  border-radius: 8px;
  color: var(--ui-as-text);
  white-space: nowrap;
  cursor: pointer;
  user-select: none;
  transition: background-color 100ms ease, color 100ms ease;
}
.ui-as__menu-item[data-rich] { min-height: 44px; padding-block: 6px; }
.ui-as__menu-item:focus { outline: none; background: var(--ui-as-hover); color: var(--ui-as-ink); }
.ui-as__menu-item:focus-visible { box-shadow: inset 0 0 0 2px var(--ui-as-focus); }
.ui-as__menu-item[data-open] { background: var(--ui-as-hover); color: var(--ui-as-ink); }
.ui-as__menu-item[aria-checked="true"] { color: var(--ui-as-ink); }
.ui-as__menu-item[data-danger] { color: var(--ui-as-danger); }
.ui-as__menu-item[data-danger]:focus { background: var(--ui-as-danger-wash); color: var(--ui-as-danger); }
.ui-as__menu-item[aria-disabled="true"] { color: var(--ui-as-faint); cursor: default; }
.ui-as__menu-icon { display: grid; place-items: center; flex: none; width: 16px; height: 16px; color: var(--ui-as-muted); }
.ui-as__menu-item:focus .ui-as__menu-icon, .ui-as__menu-item[data-open] .ui-as__menu-icon { color: var(--ui-as-ink); }
.ui-as__menu-item[data-danger] .ui-as__menu-icon { color: var(--ui-as-danger); }
.ui-as__menu-item[aria-disabled="true"] .ui-as__menu-icon { opacity: 0.5; }
.ui-as__menu-label { display: grid; flex: 1; min-width: 0; }
.ui-as__menu-text, .ui-as__menu-desc { overflow: hidden; text-overflow: ellipsis; }
.ui-as__menu-desc { font-size: 12px; line-height: 16px; color: var(--ui-as-muted); }
.ui-as__menu-kbd { flex: none; padding-left: 16px; font-size: 12px; letter-spacing: 0.04em; color: var(--ui-as-faint); }
.ui-as__menu-more { color: var(--ui-as-faint); }
.ui-as__menu-check { display: grid; place-items: center; flex: none; width: 14px; color: var(--ui-as-ink); }
.ui-as__menu-sep { display: block; height: 1px; margin: 4px 6px; background: var(--ui-as-line); }
.ui-as__menu-who { display: flex; align-items: center; gap: 10px; padding: 8px 8px 9px; margin-bottom: 4px; border-bottom: 1px solid var(--ui-as-line); }
.ui-as__menu-who-text { display: grid; min-width: 0; }
.ui-as__menu-who-name { overflow: hidden; white-space: nowrap; text-overflow: ellipsis; font-weight: 500; color: var(--ui-as-ink); }
.ui-as__menu-who-mail { overflow: hidden; white-space: nowrap; text-overflow: ellipsis; font-size: 12px; line-height: 16px; color: var(--ui-as-muted); }
.ui-as__menu--account { width: 320px; }

/* ---------- Search palette ---------- */
.ui-as__palette {
  width: min(600px, calc(100vw - 32px));
  max-width: none;
  max-height: none;
  margin: 12vh auto auto;
  padding: 0;
  border: 0;
  border-radius: 14px;
  background: var(--ui-as-overlay);
  box-shadow: var(--ui-as-shadow-pop);
  color: var(--ui-as-ink);
  font-family: var(--ui-as-font);
  font-size: 13px;
  line-height: 20px;
  overflow: hidden;
  -webkit-font-smoothing: antialiased;
}
.ui-as__palette[open] { animation: ui-as-pop-in 220ms var(--ui-as-ease) both; }
.ui-as__palette::backdrop { background: var(--ui-as-scrim); animation: ui-as-fade 200ms ease both; }
.ui-as__palette-box { display: flex; flex-direction: column; max-height: min(460px, 70vh); }
.ui-as__palette-field { display: flex; align-items: center; gap: 10px; flex: none; height: 48px; padding: 0 14px; border-bottom: 1px solid var(--ui-as-line); color: var(--ui-as-muted); }
.ui-as__palette-field input { flex: 1; min-width: 0; height: 100%; border: 0; outline: none; background: transparent; font-size: 14px; color: var(--ui-as-ink); }
.ui-as__palette-field input::placeholder { color: var(--ui-as-faint); }
.ui-as__palette-list { flex: 1; min-height: 0; padding: 4px 6px 6px; overflow-y: auto; overscroll-behavior: contain; }
.ui-as__palette-group { display: block; padding: 10px 8px 4px; font-size: 11px; line-height: 14px; font-weight: 500; letter-spacing: 0.04em; text-transform: uppercase; color: var(--ui-as-faint); }
.ui-as__palette-item { display: flex; align-items: center; gap: 10px; height: 36px; padding: 0 10px; border-radius: 8px; color: var(--ui-as-text); cursor: pointer; }
.ui-as__palette-item[aria-selected="true"] { background: var(--ui-as-hover); color: var(--ui-as-ink); }
.ui-as__palette-item > svg:first-child { color: var(--ui-as-muted); }
.ui-as__palette-label { flex: 1; min-width: 0; overflow: hidden; white-space: nowrap; text-overflow: ellipsis; }
.ui-as__palette-hint { flex: none; font-size: 12px; color: var(--ui-as-faint); }
.ui-as__palette-go { color: var(--ui-as-muted); }
.ui-as__palette-none { padding: 28px 12px; text-align: center; color: var(--ui-as-muted); }
.ui-as__palette-foot { display: flex; gap: 16px; flex: none; padding: 8px 14px; border-top: 1px solid var(--ui-as-line); font-size: 12px; color: var(--ui-as-muted); }
.ui-as__palette-foot span { display: inline-flex; align-items: center; gap: 4px; }

/* ---------- WorkspacePanel (a New tab) ---------- */
.ui-as-wp { display: grid; gap: 0; font-family: var(--ui-as-font); font-size: 13px; line-height: 20px; color: var(--ui-as-ink); }
.ui-as-wp__field {
  display: flex;
  align-items: center;
  gap: 8px;
  height: 34px;
  margin: 0 2px;
  padding: 0 12px;
  border-radius: 10px;
  background: var(--ui-as-raised);
  box-shadow: var(--ui-as-shadow-field);
  color: var(--ui-as-faint);
  transition: box-shadow 140ms ease;
}
.ui-as-wp__field:focus-within { box-shadow: inset 0 0 0 1px var(--ui-as-line-strong), 0 0 0 3px var(--ui-as-accent-wash); }
.ui-as-wp__field input { flex: 1; min-width: 0; height: 100%; border: 0; outline: none; background: transparent; font-size: 13px; color: var(--ui-as-ink); }
.ui-as-wp__field input::placeholder { color: var(--ui-as-faint); }
.ui-as-wp__section { display: grid; margin-top: 22px; animation: ui-as-rise 300ms var(--ui-as-ease) both; }
.ui-as-wp__section + .ui-as-wp__section { animation-delay: 50ms; }
.ui-as-wp__head { margin: 0 0 8px; padding: 0 4px; font-size: 12px; line-height: 16px; font-weight: 500; color: var(--ui-as-muted); }
.ui-as-wp__card { display: grid; margin: 0 2px; padding: 4px; border-radius: var(--ui-as-radius-panel); background: var(--ui-as-raised); box-shadow: var(--ui-as-shadow-field); }
.ui-as-wp__row { position: relative; display: flex; align-items: center; min-height: 40px; border-radius: 8px; transition: background-color 120ms ease; }
.ui-as-wp__row + .ui-as-wp__row::before { content: ""; position: absolute; top: 0; left: 44px; right: 8px; height: 1px; background: var(--ui-as-line); transition: opacity 120ms ease; }
.ui-as-wp__row:hover, .ui-as-wp__row[data-menu] { background: var(--ui-as-hover); }
.ui-as-wp__row:hover::before, .ui-as-wp__row:hover + .ui-as-wp__row::before, .ui-as-wp__row[data-menu]::before, .ui-as-wp__row[data-menu] + .ui-as-wp__row::before { opacity: 0; }
.ui-as-wp__main { display: flex; align-items: center; gap: 10px; flex: 1; min-width: 0; height: 40px; padding: 0 8px; border-radius: 8px; }
.ui-as-wp__tile { display: grid; place-items: center; flex: none; width: 26px; height: 26px; border-radius: 7px; background: var(--ui-as-chip); color: var(--ui-as-text); }
.ui-as-wp__mark { font-size: 11.5px; font-weight: 500; color: var(--ui-as-muted); }
.ui-as-wp__label { flex: 1; min-width: 0; overflow: hidden; white-space: nowrap; text-overflow: ellipsis; font-weight: 450; color: var(--ui-as-ink); }
.ui-as-wp__kbd { flex: none; height: 20px; padding: 0 6px; border-radius: 6px; background: var(--ui-as-chip); font-size: 11px; line-height: 20px; letter-spacing: 0.04em; color: var(--ui-as-muted); transition: opacity 120ms ease; }
.ui-as-wp__more { position: absolute; right: 6px; display: grid; place-items: center; width: 28px; height: 28px; border-radius: 7px; color: var(--ui-as-faint); opacity: 0; transition: opacity 120ms ease, background-color 120ms ease; }
.ui-as-wp__row:hover .ui-as-wp__more, .ui-as-wp__row:focus-within .ui-as-wp__more, .ui-as-wp__row[data-menu] .ui-as-wp__more { opacity: 1; }
.ui-as-wp__row:hover .ui-as-wp__kbd, .ui-as-wp__row:focus-within .ui-as-wp__kbd, .ui-as-wp__row[data-menu] .ui-as-wp__kbd { opacity: 0; }
.ui-as-wp__more:hover, .ui-as-wp__more[aria-expanded="true"] { background: var(--ui-as-selected); color: var(--ui-as-ink); }
.ui-as-wp__source { gap: 10px; min-height: 48px; padding: 0 8px; text-align: start; }
.ui-as-wp__text { display: grid; flex: 1; min-width: 0; }
.ui-as-wp__text .ui-as-wp__label { line-height: 18px; }
.ui-as-wp__sub { overflow: hidden; white-space: nowrap; text-overflow: ellipsis; font-size: 12px; line-height: 16px; color: var(--ui-as-muted); }
.ui-as-wp__go { display: grid; place-items: center; flex: none; width: 16px; color: var(--ui-as-faint); opacity: 0; transform: translate(-2px, 2px); transition: opacity 120ms ease, transform 200ms var(--ui-as-ease); }
.ui-as-wp__source:hover .ui-as-wp__go, .ui-as-wp__source:focus-visible .ui-as-wp__go { opacity: 1; transform: none; }
.ui-as-wp__none { margin: 18px 4px 0; font-size: 12.5px; color: var(--ui-as-muted); }

/* ---------- Artifacts ---------- */
.ui-as-glyph { --g-fill: #8f96a3; --g-fold: #c3c8d0; --g-ink: #ffffff; }
.ui-as-glyph[data-kind="doc"] { --g-fill: #3b82f6; --g-fold: #9cc3fb; }
.ui-as-glyph[data-kind="sheet"] { --g-fill: #16a34a; --g-fold: #86d9a3; }
.ui-as-glyph[data-kind="code"] { --g-fill: #7c3aed; --g-fold: #c4a8f7; }
.ui-as-glyph[data-kind="pdf"] { --g-fill: #e5484d; --g-fold: #f4a6a8; }
.ui-as-glyph[data-kind="image"] { --g-fill: #f59e0b; --g-ink: #ffffff; }
.ui-as-glyph[data-kind="folder"] { --g-fill: #8fb6e8; --g-ink: #2f6fbf; }
:where(.dark, [data-theme="dark"]) .ui-as-glyph[data-kind="folder"] { --g-fill: #4d7cb8; --g-ink: #c8dcf6; }

.ui-as-chips { display: flex; flex-wrap: wrap; gap: 6px; margin: 0; padding: 0; list-style: none; }
.ui-as-chip {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  max-width: 240px;
  height: 26px;
  padding: 0 9px 0 7px;
  border-radius: 7px;
  background: var(--ui-as-chip);
  font-size: 12.5px;
  color: var(--ui-as-ink);
  transition: background-color 120ms ease, transform 160ms var(--ui-as-ease);
}
.ui-as-chip:hover { background: var(--ui-as-selected); }
.ui-as-chip:active { transform: scale(0.97); }
.ui-as-chip__name { min-width: 0; overflow: hidden; white-space: nowrap; text-overflow: ellipsis; }

.ui-as__art { position: relative; display: flex; flex: 1; flex-direction: column; min-height: 0; animation: ui-as-fade 180ms ease both; }
.ui-as__art-head { display: grid; gap: 18px; flex: none; padding: 20px 18px 8px; border-bottom: 1px solid var(--ui-as-line); }
.ui-as__art-id { display: flex; align-items: center; gap: 10px; min-width: 0; }
.ui-as__art-tile { display: grid; place-items: center; flex: none; width: 28px; height: 28px; border-radius: 7px; background: var(--ui-as-chip); }
.ui-as__art-names { display: grid; min-width: 0; }
.ui-as__art-name { overflow: hidden; white-space: nowrap; text-overflow: ellipsis; font-size: 13px; line-height: 18px; font-weight: 500; color: var(--ui-as-ink); }
.ui-as__art-sub { overflow: hidden; white-space: nowrap; text-overflow: ellipsis; font-size: 12px; line-height: 16px; color: var(--ui-as-muted); }
.ui-as__art-scroll { position: relative; flex: 1; min-height: 0; overflow: auto; overscroll-behavior: contain; }
.ui-as__art-scroll:focus-visible { outline-offset: -2px; }
.ui-as__art-empty { display: grid; flex: 1; place-items: center; padding: 24px; }
.ui-as__art-preview { padding: 16px 18px; }
.ui-as__art-foot { display: flex; gap: 6px; flex: none; margin: 0; padding: 9px 18px; border-top: 1px solid var(--ui-as-line); font-size: 12px; line-height: 16px; color: var(--ui-as-faint); font-variant-numeric: tabular-nums; }

/* Toolbars: one row of quiet icon buttons */
.ui-as__toolbar { display: flex; align-items: center; gap: 2px; min-width: 0; margin: 0 -6px; overflow-x: auto; scrollbar-width: none; }
.ui-as__toolbar::-webkit-scrollbar { display: none; }
.ui-as__tool {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  gap: 1px;
  flex: none;
  min-width: 30px;
  height: 30px;
  padding: 0 6px;
  border-radius: 7px;
  color: var(--ui-as-text);
  transition: background-color 120ms ease, color 120ms ease;
}
.ui-as__tool > svg { width: 17px; height: 17px; }
.ui-as__tool[data-popup] { padding-right: 4px; }
.ui-as__tool:hover:not(:disabled), .ui-as__tool[aria-expanded="true"] { background: var(--ui-as-hover); color: var(--ui-as-ink); }
.ui-as__tool[aria-pressed="true"] { background: var(--ui-as-selected); color: var(--ui-as-ink); }
.ui-as__tool:disabled { color: var(--ui-as-faint); }
.ui-as__tool > .ui-as__tool-chev { width: 11px; height: 11px; margin-left: 1px; color: var(--ui-as-faint); }
.ui-as__tool-gap { flex: none; width: 8px; }
.ui-as__tool-text { min-width: 36px; font-size: 12px; font-variant-numeric: tabular-nums; text-align: center; }

/* The link field under the document's toolbar */
.ui-as__linkbar { display: flex; align-items: center; gap: 8px; margin: -10px 0 2px; padding: 4px 4px 4px 10px; border-radius: 9px; background: var(--ui-as-raised); box-shadow: var(--ui-as-shadow-field); color: var(--ui-as-faint); animation: ui-as-rise 200ms var(--ui-as-ease) both; }
.ui-as__linkbar input { flex: 1; min-width: 0; height: 26px; border: 0; outline: none; background: transparent; font-size: 13px; color: var(--ui-as-ink); }
.ui-as__linkbar input::placeholder { color: var(--ui-as-faint); }
.ui-as__linkbar-btn { flex: none; height: 26px; padding: 0 10px; border-radius: 6px; font-size: 12.5px; font-weight: 500; color: var(--ui-as-text); }
.ui-as__linkbar-btn:hover { background: var(--ui-as-hover); color: var(--ui-as-ink); }
.ui-as__linkbar-btn[data-primary] { background: var(--ui-as-solid); color: var(--ui-as-on-solid); }

/* Document */
.ui-as__doc-scroll { display: flex; flex-direction: column; }
.ui-as__doc { flex: none; min-height: 120px; padding: 18px 18px 22px; outline: none; font-size: 14px; line-height: 20px; color: var(--ui-as-text); overflow-wrap: anywhere; caret-color: var(--ui-as-accent); }
.ui-as__doc:focus-visible { outline: none; }
.ui-as__doc > :first-child { margin-top: 0; }
.ui-as__doc h1 { margin: 0 0 12px; font-size: 18px; line-height: 26px; font-weight: 500; letter-spacing: -0.01em; color: var(--ui-as-ink); }
.ui-as__doc * + h1 { margin-top: 20px; }
.ui-as__doc h2 { margin: 18px 0 8px; font-size: 15px; line-height: 22px; font-weight: 600; color: var(--ui-as-ink); }
.ui-as__doc h3 { margin: 14px 0 6px; font-size: 14px; line-height: 20px; font-weight: 600; color: var(--ui-as-ink); }
.ui-as__doc p { margin: 0 0 10px; }
.ui-as__doc blockquote { margin: 0 0 10px; padding: 2px 0 2px 12px; box-shadow: inset 2px 0 0 var(--ui-as-line-strong); color: var(--ui-as-muted); }
.ui-as__doc ul, .ui-as__doc ol { margin: 0 0 10px; padding-left: 22px; }
.ui-as__doc li { padding: 1px 0; }
.ui-as__doc li::marker { color: var(--ui-as-faint); }
.ui-as__doc ul ul, .ui-as__doc ol ol, .ui-as__doc ul ol, .ui-as__doc ol ul { margin: 2px 0 0; }
.ui-as__doc strong { font-weight: 600; color: var(--ui-as-ink); }
.ui-as__doc a { color: var(--ui-as-accent); text-decoration: underline; text-decoration-color: color-mix(in srgb, var(--ui-as-accent) 35%, transparent); text-underline-offset: 2px; }
.ui-as__doc code { padding: 1px 4px; border-radius: 4px; background: var(--ui-as-chip); font-family: var(--ui-as-mono); font-size: 12px; color: var(--ui-as-ink); }
.ui-as__doc ul[data-checklist] { list-style: none; padding-left: 0; }
.ui-as__doc ul[data-checklist] ul[data-checklist] { padding-left: 22px; }
.ui-as__doc li[data-checked] { position: relative; padding-left: 24px; }
.ui-as__doc li[data-checked]::before {
  content: "";
  position: absolute;
  left: 0;
  top: 4px;
  width: 14px;
  height: 14px;
  border-radius: 4px;
  background: var(--ui-as-raised);
  box-shadow: inset 0 0 0 1px var(--ui-as-line-strong), 0 1px 1px rgba(0, 0, 0, 0.04);
  cursor: pointer;
  transition: background-color 140ms ease, box-shadow 140ms ease;
}
.ui-as__doc li[data-checked]:hover::before { box-shadow: inset 0 0 0 1px var(--ui-as-faint); }
.ui-as__doc li[data-checked="true"] { color: var(--ui-as-faint); text-decoration: line-through; text-decoration-color: var(--ui-as-faint); }
.ui-as__doc li[data-checked="true"]::before {
  background: var(--ui-as-solid) url("data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 16 16'%3E%3Cpath d='M4.5 8.2 7 10.6l4.6-5' fill='none' stroke='white' stroke-width='1.8' stroke-linecap='round' stroke-linejoin='round'/%3E%3C/svg%3E") center / 12px no-repeat;
  box-shadow: none;
  animation: ui-as-pop 220ms var(--ui-as-ease);
}
:where(.dark, [data-theme="dark"]) .ui-as__doc li[data-checked="true"]::before, .ui-as[data-theme="dark"] .ui-as__doc li[data-checked="true"]::before {
  background-image: url("data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 16 16'%3E%3Cpath d='M4.5 8.2 7 10.6l4.6-5' fill='none' stroke='%23161618' stroke-width='1.8' stroke-linecap='round' stroke-linejoin='round'/%3E%3C/svg%3E");
}
.ui-as__doc-scroll > .ui-as__art-foot { border-top: 1px solid var(--ui-as-line); }

/* Sheet: the cell reference, the contents and the grid */
.ui-as__fbar { display: flex; align-items: stretch; flex: none; height: 28px; margin: 10px 18px; border-radius: 7px; background: var(--ui-as-raised); box-shadow: var(--ui-as-shadow-field); overflow: hidden; }
.ui-as__fbar-ref { flex: none; width: 64px; border: 0; border-right: 1px solid var(--ui-as-line); outline: none; background: transparent; text-align: center; font-size: 12.5px; font-variant-numeric: tabular-nums; color: var(--ui-as-ink); }
.ui-as__fbar-fx { display: grid; place-items: center; flex: none; width: 26px; font-family: Georgia, "Times New Roman", serif; font-size: 12px; font-style: italic; color: var(--ui-as-faint); }
.ui-as__fbar-input { flex: 1; min-width: 0; padding: 0 8px 0 0; border: 0; outline: none; background: transparent; font-size: 13px; color: var(--ui-as-ink); }
.ui-as__fbar-ref:focus, .ui-as__fbar-input:focus { background: var(--ui-as-hover); }
.ui-as__sheet-scroll { border-top: 1px solid var(--ui-as-line); }
.ui-as__sheet-wrap { position: relative; width: max-content; min-width: 100%; }
.ui-as__sheet {
  table-layout: fixed;
  width: max-content;
  border-collapse: separate;
  border-spacing: 0;
  font-size: 13px;
  line-height: 20px;
  font-variant-numeric: tabular-nums;
  user-select: none;
  outline: none;
  cursor: cell;
}
.ui-as__sheet:focus-visible { outline: none; }
.ui-as__sheet th {
  position: sticky;
  top: 0;
  z-index: 2;
  height: 26px;
  padding: 0 4px;
  border-right: 1px solid var(--ui-as-line);
  border-bottom: 1px solid var(--ui-as-line);
  background: var(--ui-as-head);
  font-size: 11.5px;
  font-weight: 400;
  color: var(--ui-as-muted);
  text-align: center;
  cursor: pointer;
  transition: background-color 120ms ease, color 120ms ease;
}
.ui-as__sheet thead th { position: sticky; }
.ui-as__sheet tbody th { left: 0; z-index: 1; font-size: 11px; color: var(--ui-as-faint); }
.ui-as__sheet th[data-on] { background: color-mix(in srgb, var(--ui-as-accent) 11%, var(--ui-as-head)); color: var(--ui-as-ink); }
.ui-as__sheet-corner { left: 0; z-index: 3 !important; }
.ui-as__col-grip { position: absolute; top: 0; right: -4px; z-index: 1; width: 8px; height: 100%; cursor: col-resize; }
.ui-as__col-grip:hover { background: linear-gradient(90deg, transparent 3px, var(--ui-as-accent) 3px, var(--ui-as-accent) 5px, transparent 5px); }
.ui-as__sheet td {
  height: 26px;
  padding: 0 8px;
  overflow: hidden;
  border-right: 1px solid var(--ui-as-line);
  border-bottom: 1px solid var(--ui-as-line);
  color: var(--ui-as-ink);
  white-space: nowrap;
  text-overflow: clip;
}
.ui-as__sheet td[data-num] { text-align: right; }
.ui-as__sheet td[data-bold] { font-weight: 600; }
.ui-as__sheet td[data-error] { color: var(--ui-as-danger); }
.ui-as__sheet td[data-sel] { background: color-mix(in srgb, var(--ui-as-accent) 8%, transparent); }
.ui-as__sel-range { position: absolute; z-index: 1; box-shadow: inset 0 0 0 1px color-mix(in srgb, var(--ui-as-accent) 70%, transparent); pointer-events: none; }
.ui-as__sel-active {
  position: absolute;
  z-index: 1;
  margin: -1px 0 0 -1px;
  padding: 1px 0 0 1px;
  box-sizing: content-box;
  border-radius: 1px;
  box-shadow: inset 0 0 0 2px color-mix(in srgb, var(--ui-as-ink) 62%, transparent);
  pointer-events: none;
  transition: left 90ms var(--ui-as-ease), top 90ms var(--ui-as-ease), width 90ms var(--ui-as-ease), height 90ms var(--ui-as-ease);
}
.ui-as__sheet:focus-visible ~ .ui-as__sel-active { box-shadow: inset 0 0 0 2px var(--ui-as-accent); }
.ui-as__sel-active[data-editing] { box-shadow: inset 0 0 0 2px var(--ui-as-accent); }
.ui-as__sel-handle { position: absolute; right: -3px; bottom: -3px; width: 6px; height: 6px; border: 1px solid var(--ui-as-surface); background: color-mix(in srgb, var(--ui-as-ink) 62%, transparent); }
.ui-as__sheet:focus-visible ~ .ui-as__sel-active .ui-as__sel-handle { background: var(--ui-as-accent); }
.ui-as__cell-input {
  position: absolute;
  z-index: 2;
  box-sizing: border-box;
  padding: 0 8px;
  border: 0;
  outline: none;
  border-radius: 1px;
  background: var(--ui-as-surface);
  box-shadow: inset 0 0 0 2px var(--ui-as-accent), 0 4px 12px -4px rgba(0, 0, 0, 0.18);
  font-size: 13px;
  line-height: 20px;
  font-variant-numeric: tabular-nums;
  color: var(--ui-as-ink);
}
.ui-as__cell-input[data-num] { text-align: right; }
.ui-as__cell-input[data-bold] { font-weight: 600; }

/* Folder */
.ui-as__fpath { display: flex; align-items: center; gap: 8px; flex: none; min-height: 40px; padding: 6px 18px; border-bottom: 1px solid var(--ui-as-line); }
.ui-as__crumbs { display: flex; align-items: center; gap: 2px; flex: 1; min-width: 0; overflow: hidden; }
.ui-as__crumb { flex: none; max-width: 160px; height: 24px; padding: 0 6px; border-radius: 6px; overflow: hidden; white-space: nowrap; text-overflow: ellipsis; font-size: 12.5px; line-height: 24px; color: var(--ui-as-muted); }
button.ui-as__crumb:hover { background: var(--ui-as-hover); color: var(--ui-as-ink); }
.ui-as__crumb[aria-current] { color: var(--ui-as-ink); font-weight: 500; }
.ui-as__crumb-sep { color: var(--ui-as-faint); }
.ui-as__fsearch { display: flex; align-items: center; gap: 6px; flex: 0 1 180px; min-width: 110px; height: 26px; padding: 0 8px; border-radius: 7px; background: var(--ui-as-raised); box-shadow: var(--ui-as-shadow-field); color: var(--ui-as-faint); animation: ui-as-rise 180ms var(--ui-as-ease) both; }
.ui-as__fsearch input { flex: 1; min-width: 0; border: 0; outline: none; background: transparent; font-size: 12.5px; color: var(--ui-as-ink); }
.ui-as__fhead, .ui-as__flist[data-view="list"] .ui-as__fitem { display: grid; grid-template-columns: minmax(0, 1fr) 84px 64px; align-items: center; gap: 10px; }
.ui-as__fhead { flex: none; height: 28px; padding: 0 18px 0 16px; border-bottom: 1px solid var(--ui-as-line); }
.ui-as__fhead-btn { display: inline-flex; align-items: center; gap: 4px; min-width: 0; font-size: 11.5px; color: var(--ui-as-faint); }
.ui-as__fhead-btn:hover, .ui-as__fhead-btn[data-on] { color: var(--ui-as-text); }
.ui-as__flist { min-height: 100%; padding: 6px 10px 10px 8px; outline: none; }
.ui-as__flist[data-view="icons"] { display: grid; grid-template-columns: repeat(auto-fill, minmax(92px, 1fr)); align-content: start; gap: 6px; padding: 10px; }
.ui-as__fitem { position: relative; min-width: 0; border-radius: 7px; color: var(--ui-as-ink); cursor: default; user-select: none; }
.ui-as__flist[data-view="list"] .ui-as__fitem { grid-template-columns: 16px minmax(0, 1fr) 84px 64px; height: 30px; padding: 0 8px; }
.ui-as__flist[data-view="list"] .ui-as__fitem:nth-child(even) { background: color-mix(in srgb, var(--ui-as-hover) 55%, transparent); }
.ui-as__flist[data-view="icons"] .ui-as__fitem { display: grid; justify-items: center; align-content: start; gap: 6px; padding: 10px 6px 8px; text-align: center; }
.ui-as__fitem-icon { display: grid; place-items: center; }
.ui-as__fitem-name { min-width: 0; overflow: hidden; white-space: nowrap; text-overflow: ellipsis; }
.ui-as__flist[data-view="icons"] .ui-as__fitem-name { max-width: 100%; padding: 0 4px; border-radius: 4px; font-size: 12px; line-height: 16px; white-space: normal; display: -webkit-box; -webkit-line-clamp: 2; -webkit-box-orient: vertical; overflow-wrap: anywhere; }
.ui-as__fitem-meta { overflow: hidden; white-space: nowrap; text-overflow: ellipsis; font-size: 12px; color: var(--ui-as-muted); }
.ui-as__fitem:hover { background: var(--ui-as-hover); }
.ui-as__fitem[aria-selected="true"], .ui-as__flist[data-view="list"] .ui-as__fitem[aria-selected="true"] { background: color-mix(in srgb, var(--ui-as-accent) 12%, transparent); }
.ui-as__flist[data-view="icons"] .ui-as__fitem[aria-selected="true"] { background: var(--ui-as-selected); }
.ui-as__flist[data-view="icons"] .ui-as__fitem[aria-selected="true"] .ui-as__fitem-name { background: var(--ui-as-accent); color: #fff; }
.ui-as__flist:focus-visible { outline: none; }
.ui-as__flist:focus-visible .ui-as__fitem[data-focus] { box-shadow: inset 0 0 0 2px var(--ui-as-focus); }
.ui-as__ql:focus-visible { outline: none; }
.ui-as__fitem-rename { width: 100%; min-width: 0; height: 22px; padding: 0 4px; border: 0; border-radius: 4px; outline: none; background: var(--ui-as-surface); box-shadow: 0 0 0 2px var(--ui-as-accent); font-size: 13px; color: var(--ui-as-ink); }
.ui-as__flist[data-view="icons"] .ui-as__fitem-rename { font-size: 12px; text-align: center; }
.ui-as__fempty { grid-column: 1 / -1; padding: 24px 0; }

/* Quick Look */
.ui-as__ql-scrim { position: absolute; inset: 0; z-index: 5; display: grid; place-items: center; padding: 16px; background: color-mix(in srgb, var(--ui-as-surface) 55%, transparent); backdrop-filter: blur(2px); animation: ui-as-fade 160ms ease both; }
.ui-as__ql { display: flex; flex-direction: column; width: min(100%, 420px); max-height: min(100%, 460px); border-radius: 14px; background: var(--ui-as-overlay); box-shadow: var(--ui-as-shadow-pop); overflow: hidden; outline: none; animation: ui-as-pop-in 220ms var(--ui-as-ease) both; }
.ui-as__ql-head { display: flex; align-items: center; gap: 8px; flex: none; height: 44px; padding: 0 6px 0 14px; border-bottom: 1px solid var(--ui-as-line); }
.ui-as__ql-name { min-width: 0; overflow: hidden; white-space: nowrap; text-overflow: ellipsis; font-weight: 500; color: var(--ui-as-ink); }
.ui-as__ql-meta { flex: 1; min-width: 0; overflow: hidden; white-space: nowrap; text-overflow: ellipsis; font-size: 12px; color: var(--ui-as-muted); }
.ui-as__ql-body { flex: 1; min-height: 0; overflow: auto; padding: 16px; }
.ui-as__ql-doc { display: grid; gap: 8px; font-size: 13px; color: var(--ui-as-text); }
.ui-as__ql-doc strong { font-size: 15px; font-weight: 500; color: var(--ui-as-ink); }
.ui-as__ql-doc p, .ui-as__ql-doc ul { margin: 0; }
.ui-as__ql-doc ul { padding-left: 18px; }
.ui-as__ql-table { border-collapse: collapse; font-size: 12px; font-variant-numeric: tabular-nums; }
.ui-as__ql-table td { padding: 3px 10px 3px 0; border-bottom: 1px solid var(--ui-as-line); color: var(--ui-as-ink); white-space: nowrap; }
.ui-as__ql-table tr:first-child td { font-weight: 500; }
.ui-as__ql-table td[data-num] { text-align: right; }
.ui-as__ql-code { margin: 0; font-family: var(--ui-as-mono); font-size: 11.5px; line-height: 18px; color: var(--ui-as-ink); white-space: pre; }
.ui-as__ql-file { display: grid; justify-items: center; gap: 10px; padding: 28px 0; font-size: 12.5px; color: var(--ui-as-muted); }

/* Code */
.ui-as__code { background: var(--ui-as-surface); }
.ui-as__code pre { margin: 0; padding: 12px 0 20px; font-family: var(--ui-as-mono); font-size: 12px; line-height: 19px; color: var(--ui-as-ink); tab-size: 2; width: max-content; min-width: 100%; }
.ui-as__code[data-wrap] pre { width: auto; }
.ui-as__code-line { display: flex; padding-right: 18px; }
.ui-as__code-num { position: sticky; left: 0; flex: none; width: 42px; padding-right: 14px; background: var(--ui-as-surface); text-align: right; color: var(--ui-as-faint); user-select: none; }
.ui-as__code-text { white-space: pre; }
.ui-as__code[data-wrap] .ui-as__code-text { white-space: pre-wrap; overflow-wrap: anywhere; }

/* Image */
.ui-as__image { display: grid; place-items: center; padding: 20px 18px; background: repeating-conic-gradient(var(--ui-as-chip) 0% 25%, transparent 0% 50%) 50% / 16px 16px; }
.ui-as__image[data-fit] .ui-as__img-frame { width: 100%; max-width: 560px; }
.ui-as__img-frame { flex: none; transition: width 220ms var(--ui-as-ease); }
.ui-as__img { display: block; width: 100%; height: auto; border-radius: 6px; background: var(--ui-as-surface); box-shadow: var(--ui-as-shadow-card); }
.ui-as__img-bg { fill: var(--ui-as-surface); }
.ui-as__img rect[data-shade="1"] { fill: rgba(127, 127, 127, 0.12); }
.ui-as__img rect[data-shade="2"] { fill: rgba(127, 127, 127, 0.24); }
.ui-as__img rect[data-shade="3"] { fill: rgba(127, 127, 127, 0.4); }

/* ---------- Loading and empty states ---------- */
.ui-as-spinner { display: inline-grid; place-items: center; flex: none; color: inherit; vertical-align: middle; }
.ui-as-spinner > svg { animation: ui-as-spin 0.8s linear infinite; }
.ui-as-skel {
  display: block;
  flex: none;
  max-width: 100%;
  background-color: var(--ui-as-skel);
  background-image: linear-gradient(90deg, transparent 0%, var(--ui-as-sheen) 50%, transparent 100%);
  background-size: 50vw 100%;
  background-repeat: no-repeat;
  background-attachment: fixed;
  animation: ui-as-sheen 1.6s ease-in-out infinite;
}
.ui-as-loading { animation: ui-as-fade 240ms ease 150ms both; }
.ui-as-empty {
  display: grid;
  justify-items: center;
  align-content: center;
  gap: 0;
  min-height: 200px;
  padding: 32px 24px;
  border-radius: var(--ui-as-radius-panel);
  box-shadow: inset 0 0 0 1px var(--ui-as-line);
  text-align: center;
  font-family: var(--ui-as-font);
  animation: ui-as-rise 360ms var(--ui-as-ease) both;
}
.ui-as-empty[data-tall] { min-height: 340px; }
.ui-as-empty[data-bare] { box-shadow: none; background: none; }
.ui-as-empty__tile { display: grid; place-items: center; width: 42px; height: 42px; margin-bottom: 16px; border-radius: 10px; background: var(--ui-as-chip); color: var(--ui-as-muted); }
.ui-as-empty__title { margin: 0; font-size: 13px; line-height: 20px; font-weight: 500; color: var(--ui-as-ink); }
.ui-as-empty__text { max-width: 430px; margin: 4px 0 0; font-size: 13px; line-height: 20px; color: var(--ui-as-muted); text-wrap: balance; }
.ui-as-empty__btn, .ui-as-empty__action { margin-top: 16px; }
.ui-as-empty__btn {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  height: 30px;
  padding: 0 12px;
  border-radius: var(--ui-as-radius);
  background: var(--ui-as-raised);
  box-shadow: var(--ui-as-shadow-card);
  font-size: 13px;
  font-weight: 500;
  color: var(--ui-as-ink);
  transition: box-shadow 140ms ease, transform 160ms var(--ui-as-ease);
}
.ui-as-empty__btn:hover { box-shadow: 0 0 0 0.5px var(--ui-as-line-strong), 0 1px 3px rgba(0, 0, 0, 0.08); }
.ui-as-empty__btn:active { transform: scale(0.97); }

/* ---------- BarTitle ---------- */
.ui-as-bartitle {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  min-width: 0;
  max-width: 100%;
  height: 30px;
  margin: 0 0 0 -6px;
  padding: 0 6px;
  border-radius: var(--ui-as-radius);
  font-family: var(--ui-as-font);
  font-size: 13px;
  line-height: 20px;
  font-weight: 500;
  color: var(--ui-as-ink);
  transition: background-color 120ms ease;
}
.ui-as-bartitle[data-button]:hover, .ui-as-bartitle[aria-expanded="true"] { background: var(--ui-as-hover); }
.ui-as-bartitle__icon { color: var(--ui-as-muted); }
.ui-as-bartitle__prefix { flex: none; color: var(--ui-as-muted); font-weight: 400; }
.ui-as-bartitle__text { min-width: 0; overflow: hidden; white-space: nowrap; text-overflow: ellipsis; }
.ui-as-bartitle__chev { color: var(--ui-as-faint); }

/* ---------- Motion ---------- */
@keyframes ui-as-fade { from { opacity: 0; } }
@keyframes ui-as-rise { from { opacity: 0; transform: translateY(4px); } }
@keyframes ui-as-pop { from { transform: scale(0.6); } }
@keyframes ui-as-pop-in { from { opacity: 0; transform: scale(0.97) translateY(-6px); } }
@keyframes ui-as-menu-in { from { opacity: 0; transform: scale(0.96) translateY(-4px); } }
@keyframes ui-as-menu-up { from { opacity: 0; transform: scale(0.96) translateY(4px); } }
@keyframes ui-as-tab-in { from { opacity: 0; transform: translateY(3px); } }
@keyframes ui-as-spin { to { transform: rotate(360deg); } }
@keyframes ui-as-sheen { from { background-position: -50vw 0; } to { background-position: 150vw 0; } }

/* Touch screens: bigger targets */
@media (pointer: coarse) {
  .ui-as__item, .ui-as__chat, .ui-as__search, .ui-as__ws { min-height: 36px; height: 36px; }
  .ui-as__icon-btn { width: 36px; height: 36px; }
  .ui-as__menu-item { min-height: 40px; }
  .ui-as__chat-acts { opacity: 1; width: auto; }
  .ui-as__tab { height: 34px; }
  .ui-as__tab-x { opacity: 1; width: 24px; height: 24px; }
  .ui-as-wp__more { opacity: 1; }
  .ui-as-wp__kbd { display: none; }
  .ui-as__edge { width: 20px; }
}

@media (prefers-reduced-motion: reduce) {
  .ui-as, .ui-as *, .ui-as-solo, .ui-as-solo *, .ui-as__menu, .ui-as__palette { animation-duration: 1ms !important; animation-delay: 0ms !important; transition-duration: 1ms !important; }
  .ui-as-spinner > svg { animation-duration: 1.6s !important; }
  .ui-as-skel { animation: none !important; }
}
`;
