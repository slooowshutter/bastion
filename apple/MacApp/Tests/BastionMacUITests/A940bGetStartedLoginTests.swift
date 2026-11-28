import AppKit
import Foundation
import BastionKit
import Testing

@testable import BastionMacUI

// Tests of card A940b: Get started's "Log in" logs in the account that its
// step checked, and checks that same account again when the login terminal
// closes; its turning arc follows the owner's Motion (card A941). The app
// runs on a host in memory that the test scripts (`A940bHost`), as the
// tests `a926_` join one; no window comes on the screen.

/// The organization whose first Claude account is "b", not "a".
private let a940bAccount = "b"

/// A host in memory: a snapshot with that organization, the agent `claude`
/// and a GitHub login that works; answers to `check_agent` (Claude logged
/// in only for the accounts in `loggedIn`, Codex not installed) and to
/// `open_agent_login`; and the events of the `host` stream that the test sends.
private actor A940bHost {
    private struct Link {
        var queue: [Data?] = []
        var waiter: CheckedContinuation<Data?, Never>?
        var open = true
    }

    private var links: [Int: Link] = [:]
    private var newest = 0
    private var hostHandle: UInt32 = 0
    private var hostSeq: UInt64 = 0
    private let snapshot: BNHostSnapshot
    /// The accounts of `claude` that are logged in.
    private var loggedIn: Set<String> = []
    private(set) var commands: [BNCommand] = []

    init() {
        var account = BNAgentAccount()
        account.accountID = "acc-b"
        account.agent = "claude"
        account.name = a940bAccount
        var organization = BNOrganization()
        organization.organizationID = "org-1"
        organization.name = "Personal"
        organization.accounts = [account]
        var claude = BNAgent()
        claude.agentID = "claude"
        claude.kind = .claude
        claude.name = "Claude Code"
        claude.builtIn = true
        var login = BNGitLogin()
        login.gitLoginID = "l1"
        login.name = "GitHub"
        login.state = .loggedIn
        login.account = "octo"
        var snapshot = BNHostSnapshot()
        snapshot.organizations = [organization]
        snapshot.agents = [claude]
        snapshot.gitLogins = [login]
        self.snapshot = snapshot
    }

    func logIn(_ account: String) { loggedIn.insert(account) }

    func accept() -> Int {
        newest += 1
        links[newest] = Link()
        return newest
    }

    func next(_ link: Int) async -> Data? {
        if links[link]?.queue.isEmpty == false { return links[link]?.queue.removeFirst() ?? nil }
        guard links[link]?.open == true else { return nil }
        return await withCheckedContinuation { links[link]?.waiter = $0 }
    }

    private func push(_ link: Int, _ frame: Data?) {
        if let waiter = links[link]?.waiter {
            links[link]?.waiter = nil
            waiter.resume(returning: frame)
        } else {
            links[link]?.queue.append(frame)
        }
    }

    func cut(_ link: Int) {
        guard links[link]?.open == true else { return }
        links[link]?.open = false
        push(link, nil)
    }

    /// An event of the `host` stream, with the next number.
    func sendHost(_ event: BNHostEvent.OneOf_Event) {
        hostSeq += 1
        var message = BNHostMessage()
        message.hostEvent.handle = hostHandle
        message.hostEvent.seq = hostSeq
        message.hostEvent.event = event
        if let frame = try? FrameCodec.encode(message) { push(newest, frame) }
    }

    func received(_ link: Int, _ frame: Data) throws {
        guard links[link]?.open == true else { throw TransportError.notConnected("cut") }
        guard case .message(let message)? = try? FrameCodec.decodeFromClient(frame) else { return }
        var reply = BNHostMessage()
        switch message.body {
        case .hello:
            reply.welcome.protocol = 2
            reply.welcome.hostID = "host-local"
            reply.welcome.features = ["terminals", "workspaces"]
        case .ping(let ping):
            reply.pong.nonce = ping.nonce
        case .subscribe(let subscribe):
            guard subscribe.stream == "host" else { return }
            hostHandle = subscribe.handle
            hostSeq = 0
            reply.resumeReset.handle = subscribe.handle
            reply.resumeReset.reason = .snapshotOnly
            reply.resumeReset.host.seq = 0
            reply.resumeReset.host.snapshot = snapshot
        case .command(let command):
            commands.append(command)
            reply.commandResult.commandID = command.commandID
            switch command.body {
            case .checkAgent(let check)?:
                var status = BNAgentStatus()
                status.agentID = check.agentID
                status.account = check.account
                status.found = check.agentID == "claude"
                status.version = status.found ? "2.1.322" : ""
                status.login = loggedIn.contains(check.account) ? .loggedIn : .loggedOut
                reply.commandResult.result = .agentStatus(status)
            case .openAgentLogin(let open)?:
                var terminal = BNTerminalInfo()
                terminal.terminalID = "term-login-\(open.account)"
                terminal.title = "\(open.agentID) login"
                reply.commandResult.result = .terminal(terminal)
            default:
                reply.commandResult.result = .done(BNDone())
            }
        default:
            return
        }
        if let frame = try? FrameCodec.encode(reply) { push(link, frame) }
    }
}

private struct A940bDialer: TransportDialer {
    let host: A940bHost
    func dial() async throws -> any Transport { A940bTransport(host: host, link: await host.accept()) }
}

private struct A940bTransport: Transport {
    let host: A940bHost
    let link: Int
    func send(_ frame: Data) async throws { try await host.received(link, frame) }
    func receive() async throws -> Data? { await host.next(link) }
    func close() async { await host.cut(link) }
}

private struct A940bTokens: TokenStore {
    func token(forHost hostID: String) throws -> String? { "token" }
    func setToken(_ token: String?, forHost hostID: String) throws {}
}

/// Posts no notification.
private final class A940bQuietPoster: NotificationPoster {
    var onOpen: (@MainActor (_ chatID: String, _ workspaceID: String) -> Void)?
    func requestPermission() {}
    func post(id: String, notification: ChatNotification) {}
}

/// The accounts of the `check_agent` of `claude` that the host got, in order.
private func a940bClaudeChecks(_ host: A940bHost) async -> [String] {
    await host.commands.compactMap { command -> String? in
        guard case .checkAgent(let check)? = command.body, check.agentID == "claude" else { return nil }
        return check.account
    }
}

@MainActor
@Suite(.serialized)
struct A940bGetStartedLoginTests {
    @Test func a940b_logInLogsInTheAccountTheStepChecked_andChecksItAgainWhenItsTerminalCloses() async throws {
        let host = A940bHost()
        let suite = "bastion.test.a940b.\(UUID().uuidString)"
        let root = URL(fileURLWithPath: "/tmp/pw-a940b-\(UUID().uuidString.prefix(8))")
        defer {
            UserDefaults.standard.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let dock = dockHost()
        let app = AppModel(
            config: AppConfig(
                enginePath: root.appendingPathComponent("bastiond"), toolPath: root.appendingPathComponent("bastion"),
                hostsFile: root.appendingPathComponent("hosts.json"), localRoot: root),
            tokens: A940bTokens(), defaults: try #require(UserDefaults(suiteName: suite)), dock: dock)
        app.notifier = Notifier(bundleIdentifier: nil, makePoster: { A940bQuietPoster() })
        app.appIsActive = { false }
        app.dialer = { _ in A940bDialer(host: host) }
        let record = HostRecord(
            id: "rec-local", name: "This Mac", shortName: "Mac", colorHex: "#34d399", endpoint: .local(socketPath: root.appendingPathComponent("s").path),
            deviceID: "device-mac")
        do {
            try await app.addHost(record)
            let started = app.getStarted
            try await a35Until("This Mac is ready, with its organization") {
                started.model.isDone(.machine) && app.work.hosts().first?.work.organizations.isEmpty == false
            }
            // The step checks the account that a new chat would get: the organization's first Claude account, "b".
            try await a35Until("Claude Code was checked") { started.model.facts.tools[.claude] == .signedOut }
            #expect(await a940bClaudeChecks(host) == [a940bAccount])
            #expect(started.model.facts.tools[.gh]?.isReady == true && !started.model.isDone(.tools), "not until Claude Code logs in")

            // "Log in" opens the login terminal of that same account, with its line, as the agent menu does.
            started.send(.next)
            started.send(.next)
            started.send(.logIn(.claude))
            try await a35Until("the login terminal shows") { app.chat.isAgentTerminal("term-login-\(a940bAccount)") }
            let opens = await host.commands.compactMap { command -> String? in
                guard case .openAgentLogin(let open)? = command.body else { return nil }
                return "\(open.agentID)/\(open.account)"
            }
            #expect(opens == ["claude/\(a940bAccount)"], "the login of the account that was checked, not of \"a\"")
            #expect(app.chat.loginLine(ofTerminal: "term-login-\(a940bAccount)") != nil, "the line above the terminal of a login")
            #expect(started.model.facts.tools[.claude] == .inTerminal)

            // The terminal is listed, the owner logs in there, and it closes: "b" is checked again, and the step ticks.
            var terminal = BNTerminalInfo()
            terminal.terminalID = "term-login-\(a940bAccount)"
            terminal.title = "claude login"
            await host.sendHost(.terminalUpserted(terminal))
            try await a35Until("the host listed the terminal") { app.chat.part5.logins["term-login-\(a940bAccount)"]?.listed == true }
            await host.logIn(a940bAccount)
            var removed = BNTerminalRemoved()
            removed.terminalID = terminal.terminalID
            await host.sendHost(.terminalRemoved(removed))
            try await a35Until("Agent tools ticks") { started.model.isDone(.tools) }
            let checks = await a940bClaudeChecks(host)
            #expect(checks.count >= 2 && checks.allSatisfy { $0 == a940bAccount }, "every check of Claude Code was for \"b\": \(checks)")
            #expect(started.model.facts.tools[.claude] == .ready(detail: "Logged in"))
        } catch {
            await app.stop()
            throw error
        }
        await app.stop()
    }

    @Test func a940b_theArcStandsStillWithMotionLess() throws {
        let suite = "bastion.test.a940b.motion.\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let settings = AppearanceSettings(defaults: try #require(UserDefaults(suiteName: suite)))
        let app = AppearanceSettings.current
        let system = Motion.systemReduces
        AppearanceSettings.current = settings
        defer {
            AppearanceSettings.current = app
            Motion.systemReduces = system
        }
        func turns(_ spinner: GSSpinner) -> Bool {
            (spinner.layer?.sublayers ?? []).contains { $0.animation(forKey: "turn") != nil }
        }
        for (choice, reduces, moves) in [(Motion.Choice.less, false, false), (.system, true, false), (.system, false, true), (.full, true, true)] {
            settings.motion = choice
            Motion.systemReduces = { reduces }
            #expect(turns(GSSpinner(size: 12)) == moves, "Motion \(choice) with the Mac's Reduce motion \(reduces)")
        }
    }
}
