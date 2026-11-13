import Foundation
import Testing

@testable import PitwallKit

// Acceptance tests of card A403, PitwallKit part: `CommandSplit`. The rules
// are in the doc comment of `Tools/CommandSplit.swift`. Nothing here runs a
// shell.

@Test func a403_splitSpaces() throws {
    #expect(try CommandSplit.split("npx -y @modelcontextprotocol/server-filesystem /tmp") == [
        "npx", "-y", "@modelcontextprotocol/server-filesystem", "/tmp",
    ])
    #expect(try CommandSplit.split("  uvx\t\tmcp-server-git   --repository  . ") == ["uvx", "mcp-server-git", "--repository", "."])
    #expect(try CommandSplit.split("") == [])
    #expect(try CommandSplit.split("   \t ") == [])
    // Nothing is expanded: no variable, no home folder, no glob.
    #expect(try CommandSplit.split("echo $HOME ~ *.md") == ["echo", "$HOME", "~", "*.md"])
}

@Test func a403_splitQuotes() throws {
    #expect(try CommandSplit.split(#"node "/Users/marc/My Servers/index.js" --name 'a b'"#) == [
        "node", "/Users/marc/My Servers/index.js", "--name", "a b",
    ])
    // Quoted parts join the characters next to them.
    #expect(try CommandSplit.split(#"a"b c"d 'e'f"#) == ["ab cd", "ef"])
    // An empty quoted text is one empty text.
    #expect(try CommandSplit.split(#"run "" x"#) == ["run", "", "x"])
    #expect(try CommandSplit.split("''") == [""])
    // Inside single quotes a backslash and a double quote are as they are.
    #expect(try CommandSplit.split(#"'a\b"c'"#) == [#"a\b"c"#])
    // Inside double quotes \" and \\ are escapes; any other backslash stays.
    #expect(try CommandSplit.split(#""say \"hi\" \\ \n""#) == [#"say "hi" \ \n"#])
}

@Test func a403_splitBackslash() throws {
    #expect(try CommandSplit.split(#"my\ server --flag"#) == ["my server", "--flag"])
    #expect(try CommandSplit.split(#"a\"b c\'d"#) == [#"a"b"#, "c'd"])
    #expect(try CommandSplit.split(#"x\\y"#) == [#"x\y"#])
}

@Test func a403_unclosedQuoteIsAnError() {
    for line in [#"node "index.js"#, "echo 'a b", #"a "b' c"#, #"end\"#] {
        #expect(throws: CommandSplitError.self, "\(line)") { try CommandSplit.split(line) }
    }
    do {
        _ = try CommandSplit.split("echo 'open")
        Issue.record("no error")
    } catch let error as CommandSplitError {
        #expect(error.message == "A quote is not closed.")
    } catch {
        Issue.record("another error: \(error)")
    }
    do {
        _ = try CommandSplit.split(#"echo end\"#)
        Issue.record("no error")
    } catch let error as CommandSplitError {
        #expect(error.message == "The line ends with a backslash.")
    } catch {
        Issue.record("another error: \(error)")
    }
}
