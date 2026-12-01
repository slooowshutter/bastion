import Foundation

// Card A2502 (CONTRACTS-25.md section 6). The swap of the Local engine at a
// start of the app waits for the turns of This Mac.

/// The rules of the swap, apart from the programs and launchd that it runs.
enum LocalSwap {
    /// What a start does with the engine of this app.
    enum Decision: Equatable, Sendable {
        /// The installed engine is the build of this app: nothing changes.
        case keep
        /// A chat of This Mac runs a turn: the engine that runs stays, and
        /// the swap is tried again later.
        case wait
        /// The programs of this app replace the installed ones.
        case swap
    }

    /// The chats that run a turn now, in the lines of `bastion chat list`:
    /// the second word is the state, `running` or `starting`. The Swift twin
    /// of `running_turns` in `engine/cli/src/update.rs` (CONTRACTS-24.md 4.3).
    static func runningTurns(_ list: String) -> Int {
        list.split(separator: "\n").filter { line in
            let words = line.split(whereSeparator: \.isWhitespace)
            return words.count > 1 && (words[1] == "running" || words[1] == "starting")
        }.count
    }

    /// `installed`: what `bastiond --build` of the installed engine prints,
    /// empty when there is none. `bundled`: the same for this app's engine.
    /// `turns`: the turns of This Mac, nil when the list could not be read.
    /// A list that cannot be read does not hold the swap back (6.1).
    static func decide(installed: String, bundled: String, turns: Int?) -> Decision {
        if installed == bundled { return .keep }
        if let turns, turns > 0 { return .wait }
        return .swap
    }
}
