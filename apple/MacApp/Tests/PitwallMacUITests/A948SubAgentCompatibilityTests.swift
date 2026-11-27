import PitwallKit
import SwiftUI
import Testing

@testable import PitwallMacUI

@MainActor @Test func a948_subAgentFormShowsAnErrorThatArrivesWhileTyping() async throws {
    var model = SubAgentsModel(organizationID: "organization")
    model.form = SubAgentForm(organizationID: model.organizationID)
    let state = SubAgentsState(model: model) { _ in }
    state.change {
        $0.name = "helper"
        $0.description = "Reviews a change."
        $0.prompt = "Review the diff."
    }
    let editor = NSHostingView(rootView: SubAgentFormView(state: state, tokens: .of("graphite")).frame(width: 640))
    let window = host(editor, size: NSSize(width: 640, height: 900))
    defer { window.close() }
    let initialHeight = editor.fittingSize.height
    #expect(state.problems.isEmpty)

    model.error = "The host could not save the sub-agent."
    state.take(model)
    try await waitUntil("the form shows the host error", seconds: 5) { editor.fittingSize.height > initialHeight }
    #expect(state.model.error == model.error)
    #expect(state.form?.name == "helper")

    model.error = ""
    state.take(model)
    try await waitUntil("the form clears the host error", seconds: 5) { editor.fittingSize.height == initialHeight }
    #expect(state.form?.name == "helper")
}
