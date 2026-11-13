// Default Dark Modern, the VS Code theme that Cursor uses here (workbench.colorTheme).
// Keys are VS Code's own color names, so any value can be checked against
// /Applications/Cursor.app/Contents/Resources/app/extensions/theme-defaults/themes/dark_modern.json.
// Dark Modern leaves some keys unset; those take VS Code's built-in dark default (marked "default").
// To try another theme, replace the values here. The syntax colors are separate: see shared/highlight.ts.

export const vs = {
    // Text
    foreground: "#CCCCCC",
    descriptionForeground: "#9D9D9D",
    disabledForeground: "#CCCCCC80", // default
    errorForeground: "#F85149",
    "icon.foreground": "#CCCCCC",
    focusBorder: "#0078D4",
    "textLink.foreground": "#4daafc",
    "textPreformat.foreground": "#D0D0D0",
    "textPreformat.background": "#3C3C3C",
    "textCodeBlock.background": "#2B2B2B",
    "textBlockQuote.background": "#2B2B2B",

    // Surfaces and borders
    "editor.background": "#1F1F1F",
    "editor.foreground": "#CCCCCC",
    "editorWidget.background": "#202020",
    "editorWidget.border": "#454545", // default
    "widget.border": "#313131",
    "widget.shadow": "#0000005C", // default
    "sideBar.background": "#181818",
    "sideBar.border": "#2B2B2B",
    "sideBarSectionHeader.foreground": "#CCCCCC",
    "panel.background": "#181818",
    "panel.border": "#2B2B2B",
    "panelTitle.activeBorder": "#0078D4",
    "panelTitle.activeForeground": "#CCCCCC",
    "panelTitle.inactiveForeground": "#9D9D9D",
    "titleBar.activeBackground": "#181818",
    "titleBar.border": "#2B2B2B",
    "statusBar.background": "#181818",
    "statusBar.border": "#2B2B2B",
    "statusBar.foreground": "#CCCCCC",
    "statusBarItem.hoverBackground": "#FFFFFF1F", // default
    "statusBarItem.remoteBackground": "#0078D4",
    "statusBarItem.remoteForeground": "#FFFFFF",

    // Tabs
    "editorGroupHeader.tabsBackground": "#181818",
    "editorGroupHeader.tabsBorder": "#2B2B2B",
    "tab.activeBackground": "#1F1F1F",
    "tab.activeBorderTop": "#0078D4",
    "tab.activeForeground": "#FFFFFF",
    "tab.inactiveBackground": "#181818",
    "tab.inactiveForeground": "#9D9D9D",
    "tab.hoverBackground": "#1F1F1F",
    "tab.border": "#2B2B2B",

    // Lists and trees
    "list.hoverBackground": "#2A2D2E", // default
    "list.activeSelectionBackground": "#04395E", // default
    "list.inactiveSelectionBackground": "#37373D", // default
    "tree.indentGuidesStroke": "#585858", // default
    "toolbar.hoverBackground": "#5A5D5E50", // default

    // Controls
    "button.background": "#0078D4",
    "button.foreground": "#FFFFFF",
    "button.hoverBackground": "#026EC1",
    "button.border": "#FFFFFF12",
    "button.secondaryBackground": "#313131",
    "button.secondaryForeground": "#CCCCCC",
    "button.secondaryHoverBackground": "#3C3C3C",
    "input.background": "#313131",
    "input.border": "#3C3C3C",
    "input.foreground": "#CCCCCC",
    "input.placeholderForeground": "#989898",
    "badge.background": "#616161",
    "badge.foreground": "#F8F8F8",
    "menu.background": "#1F1F1F",
    "menu.border": "#454545",
    "menu.selectionBackground": "#0078d4",
    "menu.selectionForeground": "#FFFFFF", // default
    "keybindingLabel.background": "#8080802B", // default
    "keybindingLabel.border": "#33333399", // default
    "keybindingLabel.bottomBorder": "#44444499", // default
    "keybindingLabel.foreground": "#CCCCCC",
    "progressBar.background": "#0078D4",

    // Editor
    "editorLineNumber.foreground": "#6E7681",
    "editorLineNumber.activeForeground": "#CCCCCC",
    "editor.lineHighlightBorder": "#282828", // default
    "editorIndentGuide.background1": "#404040",
    "editor.findMatchHighlightBackground": "#EA5C0055", // default
    "editorGutter.addedBackground": "#2EA043",
    "editorGutter.deletedBackground": "#F85149",
    "editorGutter.modifiedBackground": "#0078D4",
    "diffEditor.insertedLineBackground": "#9BB95533", // default
    "diffEditor.removedLineBackground": "#FF000033", // default

    // Git, tests, charts
    "gitDecoration.modifiedResourceForeground": "#E2C08D", // default
    "gitDecoration.addedResourceForeground": "#81B88B", // default
    "testing.iconPassed": "#73C991", // default
    "testing.iconFailed": "#F14C4C", // default
    "testing.iconQueued": "#CCA700", // default
    "testing.iconSkipped": "#848484", // default
    "charts.yellow": "#CCA700", // default
    "charts.orange": "#D18616", // default
    "charts.blue": "#3794FF", // default
    "charts.green": "#89D185", // default

    // Terminal (VS Code's default ANSI colors; the terminal sits on panel.background)
    "terminal.foreground": "#CCCCCC",
    "terminal.ansiGreen": "#0DBC79",
    "terminal.ansiBrightRed": "#F14C4C",
    "terminal.ansiBrightBlack": "#666666",
    "terminal.ansiBrightWhite": "#E5E5E5",

    // Pitwall's own, not VS Code. Color is a signal, so the interface is grey and only these speak.
    "pitwall.attention": "#E5A550", // an agent waits for you: the one accent
    "pitwall.primaryBackground": "#E6E6E6", // the main button is light grey, not blue
    "pitwall.primaryHoverBackground": "#FFFFFF",
    "pitwall.primaryForeground": "#181818",
    "pitwall.focusBorder": "#5A5A5A", // focus is a lighter line, not a blue one
    "pitwall.diffInserted": "#2EA04326",
    "pitwall.diffRemoved": "#F8514926",
} as const;
