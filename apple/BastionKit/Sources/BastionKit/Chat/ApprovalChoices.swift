import Foundation

// Card A38. The buttons of an approval card of part 5: one for each choice
// that an ACP agent offers, "Deny and stop" of Codex, and the one "Deny" of
// a request with no usable choice. Pure. CONTRACTS-5.md 9.1 rule 5, 9.2,
// 9.3 and 18.3. The card itself is drawn by `ChatBlockViews`.

/// The look of a button of an approval card.
public enum ApprovalButtonStyle: Equatable, Sendable {
    /// The look of "Allow" of part 3.
    case allow
    /// The look of "Deny" of part 3.
    case deny
}

/// What a button answers, for `answer_approval`.
public enum ApprovalAnswer: Equatable, Sendable {
    /// `decision` alone, with no `choice_id` (part 3, and Codex).
    case decision(BNApprovalOption)
    /// `choice_id` = `id`, and `decision` = `kind`, the kind of the choice.
    case choice(id: String, kind: BNApprovalOption)
}

/// One button of an approval card.
public struct ApprovalButton: Equatable, Sendable, Identifiable {
    /// For the identifier of the view: the `id` of the choice, or
    /// "allowOnce", "deny", "denyAndStop" for a decision.
    public var id: String
    public var title: String
    public var style: ApprovalButtonStyle
    public var answer: ApprovalAnswer

    public init(id: String, title: String, style: ApprovalButtonStyle, answer: ApprovalAnswer) {
        self.id = id
        self.title = title
        self.style = style
        self.answer = answer
    }
}

public enum ApprovalChoices {
    /// True for a request that the card of part 3 shows as it is ("Allow"
    /// and "Deny", the hint of the keys): no `choices`, no `DENY_AND_STOP`
    /// in `options`, and `options` is not `DENY` alone. `ChatRows` gives
    /// such a request no `buttons`.
    public static func isPartThree(_ request: BNApprovalRequested) -> Bool {
        request.choices.isEmpty && !request.options.contains(.denyAndStop) && request.options != [.deny]
    }

    /// The buttons of a request of part 5, from the left, in the order that
    /// the card shows them:
    ///
    /// - **With `choices`**: one button for each choice, in its order. The
    ///   title is the `label` of the choice (as the agent wrote it; an empty
    ///   label reads as the `id`), the `id` is the `id` of the choice, the
    ///   answer `.choice(id:kind:)`. The style is `.allow` for the kinds
    ///   `ALLOW_ONCE` and `ALLOW_SESSION`, `.deny` for every other kind.
    /// - **Else**, one button for each of these that `options` holds, in
    ///   this order: "Allow" (`id` "allowOnce", `.allow`,
    ///   `.decision(.allowOnce)`), "Deny" ("deny", `.deny`,
    ///   `.decision(.deny)`), "Deny and stop" ("denyAndStop", `.deny`,
    ///   `.decision(.denyAndStop)`). `ALLOW_SESSION` and every other option
    ///   give no button (no recording holds them, decision 12). So a
    ///   request whose `options` is `DENY` alone has the one button "Deny".
    /// - A request that would get no button at all gets the one button
    ///   "Deny" all the same: no card is ever without a button (decision 31).
    public static func make(_ request: BNApprovalRequested) -> [ApprovalButton] {
        if !request.choices.isEmpty {
            return request.choices.map { choice in
                let allows = choice.kind == .allowOnce || choice.kind == .allowSession
                return ApprovalButton(
                    id: choice.id,
                    title: choice.label.isEmpty ? choice.id : choice.label,
                    style: allows ? .allow : .deny,
                    answer: .choice(id: choice.id, kind: choice.kind))
            }
        }
        var buttons: [ApprovalButton] = []
        if request.options.contains(.allowOnce) {
            buttons.append(ApprovalButton(id: "allowOnce", title: "Allow", style: .allow, answer: .decision(.allowOnce)))
        }
        if request.options.contains(.deny) {
            buttons.append(ApprovalButton(id: "deny", title: "Deny", style: .deny, answer: .decision(.deny)))
        }
        if request.options.contains(.denyAndStop) {
            buttons.append(ApprovalButton(id: "denyAndStop", title: "Deny and stop", style: .deny, answer: .decision(.denyAndStop)))
        }
        // Decision 31: a card is never without a button.
        if buttons.isEmpty {
            buttons.append(ApprovalButton(id: "deny", title: "Deny", style: .deny, answer: .decision(.deny)))
        }
        return buttons
    }

    /// Card A725. True when a value of `options` or the `kind` of a choice is
    /// one that this build does not know (CONTRACTS-7.md 2.6): a newer host
    /// offers an answer that this app cannot show.
    public static func needsNewerApp(_ request: BNApprovalRequested) -> Bool {
        (request.options + request.choices.map(\.kind)).contains {
            if case .UNRECOGNIZED = $0 { true } else { false }
        }
    }

    /// The small line under the buttons of the card of an ACP agent: "This
    /// agent ends its turn after a deny." (CONTRACTS-5.md 8.4 and 18.3).
    /// The request is of an ACP agent when it has `choices`, or when its
    /// `options` is `DENY` alone (9.3: no other kind sends either). Else `nil`.
    public static func denyNote(_ request: BNApprovalRequested) -> String? {
        request.choices.isEmpty && request.options != [.deny] ? nil : "This agent ends its turn after a deny."
    }
}
