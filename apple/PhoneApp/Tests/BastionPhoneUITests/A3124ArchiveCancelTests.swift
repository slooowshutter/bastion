import Foundation
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test
func a3124_cancelDuringTheFinalPreviewNeverArchivesAfterReconnect() async throws {
    var host = NeedsYouChiefSample.host
    host.work.chief = ChiefState()
    host.work.projects = [.with { $0.projectID = "project"; $0.kind = .git }]
    host.work.workspaces = [.with { $0.workspaceID = "ws"; $0.projectID = "project"; $0.state = .ready }]
    let target = try #require(PhoneArchiveTarget(host.work.workspaces[0], on: host))
    let flow = PhoneArchiveFlow()
    let started = AsyncStream<Void>.makeStream()
    let resume = AsyncStream<Void>.makeStream()
    let actions = PhoneArchiveActions(hosts: { [host] }) { _ in
        let checking = flow.step == .checking
        return PhoneArchiveConnection(id: ObjectIdentifier(flow), preview: {
            if checking {
                started.continuation.finish()
                for await _ in resume.stream {}
            }
            return BNArchivePreview()
        }, archive: { _ in
            Issue.record("An archive was sent after cancel")
            throw CancellationError()
        }, restore: { throw CancellationError() })
    }
    await flow.preview(target, actions: actions)
    guard case .review(let review) = flow.step else { Issue.record("Missing preview"); return }
    let task = Task { await flow.confirm(review, actions: actions) }
    for await _ in started.stream {}
    #expect(flow.step == .checking && !flow.busy)
    flow.cancel()
    task.cancel()
    resume.continuation.finish()
    await task.value
    #expect(flow.step == .cancelled && flow.message == nil)
}
