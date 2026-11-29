// Card A29. "Behind <base> by <n>" and the prompt of the "Rebase" button.
// CONTRACTS-6.md section 6. Nothing in the engine knows this prompt: the
// app sends it as any prompt, so a checkpoint comes first.

public enum Rebase {
    /// The prompt of the button, with "<base>" where the base goes. This
    /// text is the contract (CONTRACTS-6.md section 6): card A29 does not
    /// change a character of it.
    public static let promptTemplate =
        "Rebase this branch on <base>. Fetch first. Resolve every conflict so that the work of both sides stays, then run the tests and tell me what changed. Do not push."

    /// `promptTemplate` with every "<base>" replaced by `base`, for
    /// example "origin/main".
    public static func prompt(base: String) -> String {
        promptTemplate.replacingOccurrences(of: "<base>", with: base)
    }

    /// The text of the header: "Behind <base> by <n>", for example
    /// "Behind origin/main by 3". With `behind` 0: empty (nothing shows).
    public static func behindText(base: String, behind: UInt32) -> String {
        guard behind > 0 else { return "" }
        return "Behind \(base) by \(behind)"
    }
}
