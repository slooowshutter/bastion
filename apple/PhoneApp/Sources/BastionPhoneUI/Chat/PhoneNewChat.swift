import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias S = PhoneTheme.ChatsSheet

enum PhoneChatStarter: String, CaseIterable {
    case review = "Review the changes on this branch"
    case tests = "Run the tests and fix what fails"
    case description = "Write the PR description"

    static func choices(_ values: ChatValues) -> [Self] {
        values.workspace.branch.isEmpty ? [.tests] : allCases
    }

    private static func matches(_ values: ChatValues, _ route: PhoneAttachmentTarget.Route?) -> Bool {
        guard let route, route.chatID == values.chatID, route.workspaceID == values.workspace.id else { return false }
        return values.recordID == nil || values.recordID == route.recordID
    }

    @MainActor static func canSend(_ values: ChatValues, route: PhoneAttachmentTarget.Route?, composer: ChatComposer, hasFiles: Bool) -> Bool {
        matches(values, route) && !hasFiles && !composer.isSending(chat: values.chatID)
            && composer.text(of: values.chatID).isEmpty && shows(values)
    }

    @MainActor func send(values: ChatValues, actions: ChatActions) async throws -> Bool {
        // A second tap can still have the old view after the Mac accepted the first prompt.
        guard Self.matches(values, actions.attachmentTarget?.route), Self.shows(values),
            actions.canStartPrompt(self) else { return false }
        return try await ChatScreen.send(rawValue, values: values, actions: actions)
    }

    @MainActor static func shows(_ values: ChatValues) -> Bool {
        guard values.emptyForQuickStart, !values.thread, !values.chatID.isEmpty, !values.workspace.id.isEmpty,
            !values.running, values.connected, !ChatScreen.isWaiting(values),
            values.blocks.isEmpty, !values.hasOlder, !values.loadingOlder, values.retry == nil,
            let tab = values.tabs.first(where: { $0.selected }), tab.id == values.chatID
        else { return false }
        return tab.state == .idle
    }
}

struct PhoneNewChat: View {
    let values: ChatValues
    let available: Bool
    var draft: ((ChatDraftStarter) -> Void)?
    let send: (PhoneChatStarter) -> Void

    var machineName: String? {
        let name = values.workspace.machine.name
        guard PhoneChatStarter.shows(values), !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !name.unicodeScalars.contains(where: { $0.properties.isBidiControl || $0.properties.generalCategory == .control })
        else { return nil }
        return name
    }

    var body: some View {
        ScrollView {
            VStack(spacing: S.gap) {
                if !values.projectID.isEmpty {
                    PhoneProjectBadge(face: values.workspace.projectFace, size: PhoneTheme.Metric.tap)
                }
                Text(verbatim: "What next for \(values.workspace.name)?")
                    .phoneFont(S.sheetTitleSize, .semibold)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(C.text)
                    .accessibilityAddTraits(.isHeader)
                if let machineName {
                    Text(verbatim: "On \(machineName)")
                        .phoneFont(S.subSize)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(C.soft)
                        .accessibilityIdentifier("chat.empty.machine")
                }
                if !values.workspace.branch.isEmpty {
                    Label {
                        Text(verbatim: values.workspace.branch)
                    } icon: {
                        Image(systemName: "arrow.triangle.branch")
                    }
                    .phoneFont(S.branchSize, mono: true)
                    .foregroundStyle(C.soft)
                }
                ForEach(PhoneChatStarter.choices(values), id: \.self) { choice in
                    Button { send(choice) } label: {
                        HStack(spacing: S.gap) {
                            Text(choice.rawValue)
                                .phoneFont(S.actionSize)
                                .foregroundStyle(C.body)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                            Image(systemName: "arrow.up.circle").foregroundStyle(C.accent)
                        }
                        .padding(S.gap)
                        .frame(minHeight: S.actionHeight)
                        .background(C.surface, in: RoundedRectangle(cornerRadius: S.actionRadius))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PhonePlainStyle())
                    .disabled(!available)
                    .accessibilityLabel(choice.rawValue)
                    .accessibilityHint("Sends this prompt to the selected chat")
                }
                if let draft, !values.draftStarters.isEmpty {
                    Menu {
                        ForEach(values.draftStarters, id: \.self) { choice in
                            Button { draft(choice) } label: { Label(choice.label, systemImage: choice.symbol) }
                                .accessibilityIdentifier("chat.draft.\(choice.rawValue)")
                        }
                    } label: {
                        Label("Draft a prompt", systemImage: "square.and.pencil")
                            .phoneFont(S.actionSize)
                            .frame(minHeight: PhoneTheme.Metric.tap)
                    }
                    .disabled(!available)
                    .accessibilityHint("Fills the composer for you to edit")
                    .accessibilityIdentifier("chat.draft")
                }
                if values.recordID != nil, !values.thread {
                    Text("Type / for commands")
                        .phoneFont(S.subSize)
                        .foregroundStyle(C.soft)
                        .accessibilityLabel("Type slash for commands")
                }
            }
            .padding(PhoneTheme.Metric.side)
        }
        .scrollDismissesKeyboard(.interactively)
        .accessibilityIdentifier("chat.welcome")
    }
}
