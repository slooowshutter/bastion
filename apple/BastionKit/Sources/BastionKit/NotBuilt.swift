/// Marks a function of Step 0 that has a signature and no body yet. The card
/// that owns the file replaces every call. `scripts/check-card.sh` refuses a
/// card that leaves one in its own files.
public func notBuilt(_ card: String, file: StaticString = #fileID, line: UInt = #line) -> Never {
    fatalError("not built yet: card \(card)", file: file, line: line)
}
