import Foundation

//  The account of a chat: the choices of the picker and the
// costs of a change. Pure. CONTRACTS-6.md 9.1, ARCHITECTURE.md section 8.
// The words of a chat that waits at a limit are in `LimitWait.swift`
// (card A36b).

public enum ChatAccounts {
    /// The accounts that a chat of the agent `claude` can run under, for
    /// the picker: the `name` of each account of the organization whose
    /// `agent` is "claude", in the order of the organization, each name
    /// once (the first counts). With none: ["a"], the default account
    /// (CONTRACTS-3.md 3.2).
    public static func names(of accounts: [BNAgentAccount]) -> [String] {
        var names: [String] = []
        for account in accounts where account.agent == "claude" {
            if !names.contains(account.name) {
                names.append(account.name)
            }
        }
        return names.isEmpty ? ["a"] : names
    }

    /// What the picker and the buttons write for an account: "Account
    /// <name>", for example "Account b".
    public static func label(_ name: String) -> String {
        "Account \(name)"
    }

    /// The costs of a change of account, as the confirmation lists them
    /// (ARCHITECTURE.md section 8, "Known costs of a switch"). The text is
    /// the contract: card A36a does not change it.
    public static let costs: [String] = [
        "The first request on the new account reads the whole chat again, with no cache.",
        "Thinking blocks of some models are bound to their account. The new account does not see them.",
        "A model can be missing on the plan of the other account.",
    ]

    /// The first line of the confirmation: "Continue this chat on account
    /// <to>? It leaves account <from> at the end of the turn that runs, or
    /// now when none runs."
    public static func confirmText(from: String, to: String) -> String {
        "Continue this chat on account \(to)? It leaves account \(from) at the end of the turn that runs, or now when none runs."
    }
}
