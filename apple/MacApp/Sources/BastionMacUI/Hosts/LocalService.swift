import Foundation

// Card E32 (lead). The Local engine as its own background service: a
// LaunchAgent for the engine and one for its Keeper, so that the terminals of
// "This Mac" live through a quit and an update of the app
// (IMPLEMENTATION.md section 11, P2.7. CONTRACTS-2.md section 8.1).

/// The two launchd jobs of the Local engine.
public struct LocalService: Sendable, Equatable {
    public var engineLabel: String
    public var keeperLabel: String
    /// Where the LaunchAgent files go.
    public var agentsFolder: URL

    public init(engineLabel: String, keeperLabel: String, agentsFolder: URL) {
        self.engineLabel = engineLabel
        self.keeperLabel = keeperLabel
        self.agentsFolder = agentsFolder
    }

    /// The service of the app that people run.
    public static var standard: LocalService {
        LocalService(
            engineLabel: "com.marclamy.bastion.local",
            keeperLabel: "com.marclamy.bastion.local.keeper",
            agentsFolder: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents"))
    }

    /// The root of the Local engine of the app that people run
    /// (CONTRACTS.md section 9.1). An engine on this root is a service. An
    /// engine on any other root (`--root`, a test) is a child of the app, so
    /// that a try leaves nothing behind.
    public static var standardRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Bastion/local")
    }

    public func enginePlist() -> URL { agentsFolder.appendingPathComponent("\(engineLabel).plist") }
    public func keeperPlist() -> URL { agentsFolder.appendingPathComponent("\(keeperLabel).plist") }

    /// The text of a LaunchAgent file. The engine starts again only after a
    /// failure, so a planned stop stays a stop. The Keeper always starts
    /// again: it must be there before the engine.
    public static func plistText(label: String, program: String, arguments: [String], alwaysAlive: Bool, logFolder: String) -> String {
        func escape(_ text: String) -> String {
            text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        }
        let words = ([program] + arguments).map { "        <string>\(escape($0))</string>" }.joined(separator: "\n")
        let keepAlive = alwaysAlive ? "    <true/>" : "    <dict>\n        <key>SuccessfulExit</key>\n        <false/>\n    </dict>"
        return """
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
            <plist version="1.0">
            <dict>
                <key>Label</key>
                <string>\(escape(label))</string>
                <key>ProgramArguments</key>
                <array>
            \(words)
                </array>
                <key>RunAtLoad</key>
                <true/>
                <key>KeepAlive</key>
            \(keepAlive)
                <key>ThrottleInterval</key>
                <integer>1</integer>
                <key>ProcessType</key>
                <string>Interactive</string>
                <key>LimitLoadToSessionType</key>
                <string>Aqua</string>
                <key>AbandonProcessGroup</key>
                <true/>
                <key>SoftResourceLimits</key>
                <dict>
                    <key>NumberOfFiles</key>
                    <integer>65536</integer>
                </dict>
                <key>EnvironmentVariables</key>
                <dict>
                    <key>PATH</key>
                    <string>\(escape(NSHomeDirectory()))/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>
                    <key>LANG</key>
                    <string>en_US.UTF-8</string>
                </dict>
                <key>StandardOutPath</key>
                <string>\(escape(logFolder))/\(escape(label)).out.log</string>
                <key>StandardErrorPath</key>
                <string>\(escape(logFolder))/\(escape(label)).err.log</string>
            </dict>
            </plist>

            """
    }

    // MARK: - launchctl

    /// "gui/<uid>": the desktop session of this user.
    static var domain: String { "gui/\(getuid())" }

    /// Runs `launchctl` and returns its status and what it wrote on stderr.
    static func launchctl(_ arguments: [String]) -> (status: Int32, error: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardError = pipe
        do {
            try process.run()
        } catch {
            return (-1, "\(error)")
        }
        let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return (process.terminationStatus, text)
    }

    /// True while launchd has a job with this label.
    static func isLoaded(_ label: String) -> Bool {
        launchctl(["print", "\(domain)/\(label)"]).status == 0
    }

    /// Stops a job and waits until launchd forgot it: a `bootstrap` of a
    /// label that is still there fails (found by the checker of wave 3).
    /// Card A976d: on the caller's actor (the Local engine's own queue), not
    /// on a thread of Swift's pool, which `launchctl` would hold while it runs.
    static func remove(_ label: String, isolation: isolated (any Actor)? = #isolation) async {
        guard isLoaded(label) else { return }
        _ = launchctl(["bootout", "\(domain)/\(label)"])
        for _ in 0..<400 where isLoaded(label) {
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    /// Writes the LaunchAgent file when its text changed. Returns true when
    /// it was written.
    @discardableResult
    static func write(_ text: String, to url: URL) throws -> Bool {
        if let old = try? String(contentsOf: url, encoding: .utf8), old == text { return false }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url, options: .atomic)
        return true
    }
}
