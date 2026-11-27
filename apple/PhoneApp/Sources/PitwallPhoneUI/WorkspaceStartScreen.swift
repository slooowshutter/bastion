import SwiftUI

// The screen of a workspace that has no chat yet (owner, 21 Nov 2026): a
// workspace just made from the phone or the Mac. It says where the setup is,
// and offers "New chat" once the workspace is ready. A workspace made from
// the phone starts its first chat by itself, so the owner lands in a chat.

private typealias C = PhoneTheme.Color
private typealias S = PhoneTheme.Start

/// What the screen of a workspace with no chat shows (`PhoneRoot.startValues`).
struct WorkspaceStartValues: Equatable, Sendable {
    enum Phase: Equatable, Sendable {
        /// `CREATING`: the line of its step ("Making the worktree").
        case settingUp(String)
        /// `READY`: a chat can start.
        case ready
        /// `FAILED`: the step and the host's reason.
        case failed(String)
        /// Moving, moved or archiving: no chat can start; the word of the state.
        case unavailable(String)
    }

    var workspace: PhoneWorkspace
    var phase: Phase
    /// The row of 5.3 that the host shows now, or nil (section 10).
    var hostRow: PairedHostRow?
    /// The host is not current: "New chat" is off.
    var waiting: Bool
}

struct WorkspaceStartScreen: View {
    var values: WorkspaceStartValues
    var back: @MainActor @Sendable () -> Void
    var openTerminal: @MainActor @Sendable () -> Void
    var hostActions: WorkspacesActions
    /// `create_chat`; throws a `PhoneCreateError`.
    var newChat: @MainActor @Sendable () async throws -> Void
    /// The phone made this workspace: its first chat starts once it is ready.
    var startsChat: Bool

    @State private var making = false
    @State private var failure: String?
    /// The chat that starts by itself was asked once already.
    @State private var startedByItself = false

    var body: some View {
        VStack(spacing: 0) {
            ChatHead(workspace: values.workspace, onBack: { back() }, onTerminal: { openTerminal() })
            if let row = values.hostRow { PairedHostRowView(row: row, actions: hostActions) }
            PhoneHairline()
            ScrollView {
                content
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, PhoneTheme.Metric.side)
                    .padding(.top, S.top)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(C.bg.ignoresSafeArea())
        .phoneKeepsSwipeBack()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.start")
        .onChange(of: values.phase == .ready && !values.waiting, initial: true) { _, ready in
            guard ready, startsChat, !startedByItself else { return }
            startedByItself = true
            start()
        }
    }

    @ViewBuilder private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch values.phase {
            case .settingUp(let step):
                HStack(spacing: S.spinnerGap) {
                    ProgressView().controlSize(.small).tint(C.soft)
                    title("Setting up")
                }
                line(step + "…", color: C.soft)
                line(startsChat ? "A chat starts here as soon as it is ready." : "You can start a chat as soon as it is ready.")
            case .ready where making || (startsChat && failure == nil):
                HStack(spacing: S.spinnerGap) {
                    ProgressView().controlSize(.small).tint(C.soft)
                    title("Starting a chat")
                }
            case .ready:
                title("No chat yet")
                line("Start one to ask for a change in \(values.workspace.name).")
                newChatButton
            case .failed(let reason):
                title("Setup failed")
                line(reason, color: C.del)
                line("Open the terminal to see what happened, or try again on \(ChatScreen.hostName(values.workspace.machine.name)).")
            case .unavailable(let state):
                title(state)
                line("A chat can start here once the workspace is back.")
            }
            if let failure {
                line(ChatScreen.newChatFailedLine(failure), color: C.del)
                    .accessibilityIdentifier("start.error")
            }
        }
    }

    private var newChatButton: some View {
        Button(action: start) {
            HStack(spacing: S.buttonGap) {
                Image(systemName: "plus").phoneFont(S.buttonIcon, .semibold)
                Text("New chat").phoneFont(S.buttonSize, .semibold)
            }
            .foregroundStyle(C.bg)
            .padding(.horizontal, S.buttonSide)
            .phoneMinHeight(S.buttonHeight, text: S.buttonSize)
            .background(Capsule().fill(values.waiting ? C.soft : C.text))
            .contentShape(Capsule())
        }
        .buttonStyle(PhonePlainStyle())
        .disabled(values.waiting || making)
        .padding(.top, S.buttonTop)
        .accessibilityIdentifier("start.newChat")
    }

    private func start() {
        guard !making, !values.waiting, values.phase == .ready else { return }
        making = true
        failure = nil
        Task {
            do {
                try await newChat()
            } catch {
                failure = PhoneCreateError.of(error).message
            }
            making = false
        }
    }

    private func title(_ text: String) -> some View {
        Text(text)
            .phoneFont(S.titleSize, .semibold)
            .foregroundStyle(C.text)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    private func line(_ text: String, color: Color = C.mute) -> some View {
        Text(text)
            .phoneFont(S.lineSize, lineHeight: S.lineHeight)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, S.lineGap)
    }
}
