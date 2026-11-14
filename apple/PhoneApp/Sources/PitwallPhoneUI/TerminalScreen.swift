import SwiftUI

// Screen 3 (card A701): a terminal, the Terminal drawer of design 15 as a
// full screen. The keys change only their own look; typed text goes nowhere.

private typealias C = PhoneTheme.Color
private typealias T = PhoneTheme.Terminal
private typealias H = PhoneTheme.Head

struct TerminalScreen: View {
    var workspace: PhoneWorkspace = PhoneSample.chatWorkspace
    var tabs = PhoneTerminalSample.tabs
    /// What the terminal shows: the bytes of the session, or why there are none.
    var bytes: Result<Data, any Error> = PhoneTerminalSample.bytes
    var onBack: () -> Void = {}

    /// The key that is lit until the next key.
    @State private var ctrlLit = false
    @State private var sink = ""
    @FocusState private var keyboardUp: Bool

    var body: some View {
        VStack(spacing: 0) {
            head
            tabRow
            terminal
            keyBar
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(C.bg.ignoresSafeArea())
        .background(keyboardSink)
        .phoneKeepsSwipeBack()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.terminal")
    }

    // MARK: Head and tabs

    var head: TerminalHead { TerminalHead(folder: workspace.folder, onBack: onBack) }

    private var tabRow: some View {
        PhoneTabsRow(minHeight: T.tabsHeight, vertical: T.tabsVertical) {
            HStack(spacing: T.tabsGap) {
                ForEach(tabs) { tab in
                    HStack(spacing: T.tabGap) {
                        PhoneDot(color: tab.machine.color, size: T.tabDot)
                        Text(tab.title)
                            .phoneFont(T.tabTitleSize, mono: true)
                            .foregroundStyle(tab.selected ? C.text : C.mute)
                            .lineLimit(1)
                        Text(tab.machine.name)
                            .phoneFont(T.tabMachineSize)
                            .foregroundStyle(tab.machine.color)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, T.tabSide)
                    .phoneMinHeight(T.tabHeight, text: T.tabTitleSize, mono: true)
                    .background(RoundedRectangle(cornerRadius: T.tabRadius, style: .continuous).fill(tab.selected ? C.hover : .clear))
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(tab.selected ? .isSelected : [])
                }
            }
            .padding(.leading, T.tabsLeft)
        }
    }

    // MARK: The terminal

    @ViewBuilder private var terminal: some View {
        switch bytes {
        case .success(let data):
            PhoneTerminalView(bytes: data)
                .padding(.horizontal, T.viewSide)
                .padding(.top, T.viewTop)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failure(let error):
            Text("The sample terminal could not be read: \(error.localizedDescription)")
                .phoneFont(T.tabTitleSize, mono: true)
                .foregroundStyle(C.del)
                .padding(PhoneTheme.Metric.side)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    // MARK: Key bar

    private var keyBar: some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: T.keyGap) {
                    ForEach(PhoneKey.allCases, id: \.self) { key in
                        keyButton(key)
                    }
                }
                .padding(.leading, T.keyBarLeft)
                .frame(minHeight: T.keyBarHeight)
            }
            Button { keyboardUp.toggle() } label: {
                Image(systemName: keyboardUp ? "keyboard.chevron.compact.down" : "keyboard")
                    .phoneFont(T.keyboardIcon, .medium)
                    .foregroundStyle(C.soft)
                    .frame(width: T.keyboardKeyWidth)
                    .phoneMinHeight(T.keyHeight, text: T.keyboardIcon)
                    .background(RoundedRectangle(cornerRadius: T.keyRadius, style: .continuous).fill(C.raised))
                    .tapTarget(width: T.keyboardKeyWidth, height: T.keyHeight)
            }
            .buttonStyle(PhonePlainStyle())
            .accessibilityLabel(keyboardUp ? "Hide the keyboard" : "Show the keyboard")
            .accessibilityIdentifier("key.keyboard")
            .padding(.leading, T.keyGap)
            .padding(.trailing, T.keyBarRight)
        }
        .background(C.surface.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { PhoneHairline() }
    }

    private func keyButton(_ key: PhoneKey) -> some View {
        let lit = key == .ctrl && ctrlLit
        return Button {
            // Ctrl stays lit until the next key.
            ctrlLit = key == .ctrl ? !ctrlLit : false
        } label: {
            Text(key.rawValue)
                .phoneFont(T.keySize, .medium, mono: key.isWord)
                .foregroundStyle(lit ? C.text : C.soft)
                .padding(.horizontal, T.keySide)
                .frame(minWidth: T.keyMinWidth)
                .phoneMinHeight(T.keyHeight, text: T.keySize, mono: key.isWord)
                .background(RoundedRectangle(cornerRadius: T.keyRadius, style: .continuous).fill(lit ? C.hover : C.raised))
                .tapTarget(height: T.keyHeight)
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityLabel(key.accessibilityLabel)
        .accessibilityIdentifier(key.identifier)
        .accessibilityAddTraits(lit ? .isSelected : [])
    }

    /// A field that nobody sees: it takes the focus, and so the keyboard
    /// comes up. What is typed into it is dropped.
    private var keyboardSink: some View {
        TextField("", text: $sink)
            .focused($keyboardUp)
            .frame(width: PhoneTheme.Metric.unseen, height: PhoneTheme.Metric.unseen)
            .opacity(0)
            .phoneRawTextInput()
            .onChange(of: sink) { sink = "" }
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }
}

/// The head of the terminal: the title, and the name of the folder of the
/// workspace under it.
struct TerminalHead: View {
    var folder: String
    var onBack: () -> Void = {}

    var body: some View {
        HStack(spacing: 0) {
            PhoneBackButton(action: onBack)
            VStack(alignment: .leading, spacing: 0) {
                Text("Terminal")
                    .phoneFont(T.titleSize, .semibold)
                    .foregroundStyle(C.text)
                    .lineLimit(1)
                Text(folder)
                    .phoneFont(T.nameSize, mono: true)
                    .foregroundStyle(C.mute)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: H.height)
    }
}
