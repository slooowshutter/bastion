import BastionKit
import SwiftUI

private typealias A = PhoneTheme.Approval
private typealias C = PhoneTheme.Color

/// Only a pending host request can move out of the list. When it leaves the
/// transcript, the next request takes its place without local answer state.
struct PhoneApprovalDock: View {
    let entryID: String
    let key: PhoneApprovalKey
    let approval: PhoneApproval
    let buttons: ApprovalButtons

    init?(_ live: ChatLive) {
        let values = live.values
        guard Self.currentChat(values) else { return nil }
        for entry in values.blocks {
            guard case .approval(let approval) = entry.block, let request = approval.request,
                !request.requestID.isEmpty, request.server.isEmpty,
                request.toolName == "Bash" || request.toolName == "shell",
                !approval.command.allSatisfy(\.isWhitespace)
            else { continue }
            self.entryID = entry.id
            self.key = PhoneApprovalKey(chatID: values.chatID, requestID: request.requestID)
            self.approval = approval
            self.buttons = ApprovalButtons(
                chatID: values.chatID, request: request, catchingUp: Self.locked(values),
                answering: approval.answering, answerFailed: approval.answerFailed, answer: live.actions.answer)
            return
        }
        return nil
    }

    private static func currentChat(_ values: ChatValues) -> Bool {
        !values.chatID.isEmpty && values.tabs.first(where: \.selected)?.id == values.chatID
    }

    static func locked(_ values: ChatValues) -> Bool {
        !values.connected || ChatScreen.isWaiting(values) || !currentChat(values)
    }

    static var marker: some View {
        HStack(spacing: A.titleGap) {
            PhoneDot(color: C.amber, size: A.dot)
            Text("Waiting for your answer below")
                .phoneFont(A.detailSize, .medium)
                .foregroundStyle(C.soft)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("approval.waiting")
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: PhoneTheme.Composer.radius, style: .continuous)
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }
                .scrollDismissesKeyboard(.interactively)
        }
        .background(shape.fill(C.surface))
        .clipShape(shape)
        .overlay(shape.strokeBorder(C.line, lineWidth: PhoneTheme.Metric.hairline))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("approval.dock")
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: A.buttonGap) {
            HStack(alignment: .top, spacing: A.titleGap) {
                Image(systemName: "apple.terminal")
                    .phoneFont(A.icon)
                    .foregroundStyle(C.accent)
                    .padding(A.dotGap)
                    .background(C.accentSoft, in: RoundedRectangle(cornerRadius: A.boxRadius))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: A.detailTop) {
                    HStack(spacing: A.dotGap) {
                        Text("Run on")
                            .phoneFont(A.titleSize, .semibold)
                            .foregroundStyle(C.text)
                            .fixedSize()
                        PhoneMachineName(
                            machine: approval.machine, size: A.titleSize, dot: A.dot, gap: A.dotGap,
                            weight: .semibold, color: C.text)
                    }
                    Text(verbatim: approval.detail)
                        .phoneFont(A.detailSize)
                        .foregroundStyle(C.soft)
                }
            }
            Text(verbatim: approval.command)
                .phoneFont(A.commandSize, mono: true)
                .foregroundStyle(C.text)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, A.boxInside)
                .padding(.vertical, A.buttonGap)
                .background(C.sunk, in: RoundedRectangle(cornerRadius: A.boxRadius))
                .accessibilityIdentifier("approval.command")
            buttons
        }
        .padding(A.boxInside)
        .fixedSize(horizontal: false, vertical: true)
    }
}
