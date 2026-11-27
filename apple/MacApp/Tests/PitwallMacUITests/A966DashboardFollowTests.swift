import PitwallKit
import Testing

@testable import PitwallMacUI

@MainActor @Test func a966_dashboardPagesReadBackgroundApprovalsAndWaitForTheCurrentStream() async throws {
    let link = try await A929Host()
    do {
        let chat = ChatController(shell: dockHost(), defaults: nil)
        let chip = try #require(try Fixture.shellModel().hosts.first)
        let project = PWProject.with { $0.projectID = "project" }
        let workspace = PWWorkspace.with {
            $0.projectID = project.projectID
            $0.workspaceID = "workspace"
            $0.state = .ready
        }
        let record = PWChat.with {
            $0.chatID = "waiting"
            $0.workspaceID = workspace.workspaceID
            $0.pendingApprovals = 1
            $0.state = .requiresAction
        }
        var work = WorkState()
        work.projects = [project]
        work.workspaces = [workspace]
        work.chats = [record]
        let host = WorkHost(chip: chip, work: work)
        chat.hosts = { [host] }
        chat.sampleState = { _ in nil }
        chat.connection = { _ in link.connection }
        chat.changed = {}
        chat.syncFollows()
        #expect(chat.slots.isEmpty)
        #expect(chat.followedChats.map(\.chatID) == [record.chatID])

        let request = PWApprovalRequested.with {
            $0.requestID = "approval"
            $0.toolName = "Bash"
            $0.inputJson = #"{"command":"pwd"}"#
            $0.options = [.allowOnce, .deny]
        }
        let reset = PWSessionReset.with {
            $0.chat = record
            $0.pendingApprovals = [PWAgentEvent.with {
                $0.itemID = "item"
                $0.body = .approvalRequested(request)
            }]
        }
        chat.receive(.reset(chatID: record.chatID, reset), from: chip.id)

        let agents = AgentsLink()
        agents.chat = chat
        func read() throws -> (NeedsYouItem, AgentsRequest) {
            let state = DashboardController.read(work: nil, chat: chat)
            let item = try #require(state.asks.first)
            let agent = try #require(state.all.first)
            let detail = agents.detail(of: agent, timeZone: .gmt, locale: .current)
            return try (item, #require(detail.request))
        }
        let (held, detail) = try read()
        #expect(detail.requestID == request.requestID)
        guard case .asks(let rows) = held.kind else {
            Issue.record("Needs you lost the held approval")
            await link.stop()
            return
        }
        #expect(rows.map(\.requestID) == [request.requestID])

        let deny = NeedsYouAction.approval(requestID: request.requestID, .decision(.deny))
        chat.receive(.catchingUp(chatID: record.chatID, true), from: chip.id)
        let (stale, staleDetail) = try read()
        #expect(stale.offReason != nil)
        #expect(staleDetail.buttons.isEmpty)
        var refusal: String?
        DashboardController.send(deny, for: held, chat: chat) { refusal = $0 }
        #expect(refusal != nil)
        #expect(await link.requests().isEmpty)

        chat.receive(.catchingUp(chatID: record.chatID, false), from: chip.id)
        let (current, currentDetail) = try read()
        #expect(current.offReason == nil && !currentDetail.buttons.isEmpty)
        let error: String? = await withCheckedContinuation { reply in
            DashboardController.send(deny, for: current, chat: chat) { reply.resume(returning: $0) }
        }
        #expect(error == nil)
        #expect(await link.requests() == [request.requestID])
    } catch {
        await link.stop()
        throw error
    }
    await link.stop()
}
