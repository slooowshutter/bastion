import BastionKit
import Testing
@testable import BastionMacUI

@Test func a3578_historyMasksEscapedLabelsAndHonorsHostCutsBeforeInspectingDetails() {
    let unsafe = #"{"file":"\u002eenv"}"#
    var line = ToolLine(id: "step", verb: "Ran", name: unsafe, isPath: false, status: .done, command: "",
                        output: unsafe, outputCut: false, inputJSON: unsafe)
    let call = AgentsToolCall(line: line, when: 0, inputCut: false)
    #expect(!call.brief.contains(unsafe))
    #expect(call.input == "Sensitive content hidden." && call.output == "Sensitive content hidden.")
    line.outputCut = true
    line.inputJSON = #"{"cut":true}"#
    let cut = AgentsToolCall(line: line, when: 0, inputCut: false)
    #expect(cut.input == "Input was cut by the host.")
    #expect(cut.output == "Output was cut by the host.")
    #expect(AgentsRequest.mostShown == Limits.toolCallMostShown)
}
