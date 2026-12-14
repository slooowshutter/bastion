import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias K = PhoneTheme.Chat

/// The host records a decision separately from the result of the command.
/// Neither the tap nor the exit status tells us who made that decision.
struct PhoneApprovalOutcome: View {
    let result: ChatCommandApproval
    let command: String

    static func label(_ outcome: BNApprovalOutcome, by: BNApprovalBy) -> String {
        ChatCommandApproval.label(outcome, by: by)
    }

    private var symbol: (name: String, color: Color) {
        switch result.outcome {
        case .allowOnce, .allowSession, .allowAlways: ("checkmark.circle", C.add)
        case .deny, .denyAndStop: ("xmark.circle", C.del)
        case .cancelled: ("minus.circle", C.soft)
        case .expired: ("clock", C.soft)
        default: ("questionmark.circle", C.soft)
        }
    }

    var body: some View {
        let label = Self.label(result.outcome, by: result.by)
        let text = ChatRows.mark(command)
        HStack(alignment: .firstTextBaseline, spacing: K.toolGap) {
            Image(systemName: symbol.name).foregroundStyle(symbol.color)
            Text(verbatim: label).phoneFont(K.toolSize, .medium).layoutPriority(1)
            Text(verbatim: text).phoneFont(K.codeSize, mono: true).lineLimit(1)
                .foregroundStyle(C.text)
                .padding(.horizontal, K.codeSide)
                .padding(.vertical, K.codeVertical)
                .background(C.codeWash, in: RoundedRectangle(cornerRadius: K.codeRadius))
        }
        .foregroundStyle(C.soft)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: label + ", " + text))
    }
}
