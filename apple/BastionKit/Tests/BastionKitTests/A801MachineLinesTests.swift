import Foundation
import Testing

@testable import BastionKit

// Acceptance tests of card A801: the lines of the tool `bastion machine`
// (CONTRACTS-8.md 4.5). Each test first calls a function of A801, so before
// the card it stops at `notBuilt("A801")`.

private let a801Device = "6f1c2d3e-4b5a-4c6d-8e7f-90a1b2c3d4e5"
private let a801Token = String(repeating: "ab", count: 32)

@Test func a801_parsesChecks() throws {
    let failing = #"{"kind":"check","name":"tailscale","ok":false,"required":true,"value":"missing","text":"Tailscale is not installed on build-box.","command":"sudo tailscale up"}"#
    #expect(
        MachineLines.parse(failing)
            == .check(
                MachineCheck(
                    name: "tailscale", ok: false, required: true, value: "missing", text: "Tailscale is not installed on build-box.",
                    command: "sudo tailscale up")))
    // A line end at the end is part of a line as the pipe gives it.
    let passing = #"{"kind":"check","name":"git","ok":true,"required":true,"value":"git version 2.43.0","text":"","command":""}"# + "\n"
    #expect(MachineLines.parse(passing) == .check(MachineCheck(name: "git", ok: true, required: true, value: "git version 2.43.0", text: "", command: "")))
    // A check that is not required: shown, not needed.
    let optional = #"{"kind":"check","name":"codex","ok":false,"required":false,"value":"","text":"codex is not on the PATH of the engine on build-box. Install it there to use it.","command":""}"#
    guard case .check(let codex)? = MachineLines.parse(optional) else {
        Issue.record("not a check")
        return
    }
    #expect(!codex.required && !codex.ok && codex.name == "codex")
    // A field that this app does not know is ignored; a field that the line does not name is empty.
    let more = #"{"kind":"check","name":"disk","ok":true,"required":true,"value":"52 GB","later":7}"#
    #expect(MachineLines.parse(more) == .check(MachineCheck(name: "disk", ok: true, required: true, value: "52 GB", text: "", command: "")))
}

@Test func a801_parsesEnd() {
    let line = #"{"kind":"end","ready":true,"os":"linux","arch":"arm64","host_name":"build-box","address":"100.64.0.7","engine":""}"#
    #expect(
        MachineLines.parse(line) == .end(MachineEnd(ready: true, os: "linux", arch: "arm64", hostName: "build-box", address: "100.64.0.7", engine: "")))
    let notReady = #"{"kind":"end","ready":false,"os":"macos","arch":"arm64","host_name":"machine","address":"","engine":"0.8.1"}"#
    guard case .end(let end)? = MachineLines.parse(notReady) else {
        Issue.record("not an end")
        return
    }
    #expect(!end.ready && end.engine == "0.8.1" && end.hostName == "machine")
}

@Test func a801_parsesSteps() {
    for (state, want) in [("run", MachineStepState.run), ("ok", .ok), ("fail", .fail)] {
        let line = #"{"kind":"step","name":"copy","state":""# + state + #"","text":"The copy to build-box failed.","command":""}"#
        #expect(MachineLines.parse(line) == .step(MachineStep(name: "copy", state: want, text: "The copy to build-box failed.", command: "")), "\(state)")
    }
    let withCommand = #"{"kind":"step","name":"root","state":"fail","text":"/opt/bastion is missing, and sudo needs a password.","command":"sudo mkdir -p /opt/bastion && sudo chown $USER /opt/bastion"}"#
    guard case .step(let root)? = MachineLines.parse(withCommand) else {
        Issue.record("not a step")
        return
    }
    #expect(root.command == "sudo mkdir -p /opt/bastion && sudo chown $USER /opt/bastion")
    // A state that is not one of the three is not a step.
    #expect(MachineLines.parse(#"{"kind":"step","name":"copy","state":"done","text":"","command":""}"#) == nil)
}

@Test func a801_parsesCredential() throws {
    let line = #"{"kind":"credential","name":"build-box","url":"ws://100.64.0.7:7433/v1/socket","device_id":""# + a801Device + #"","token":""#
        + a801Token + #""}"#
    let url = try #require(URL(string: "ws://100.64.0.7:7433/v1/socket"))
    #expect(MachineLines.parse(line) == .credential(MachineCredential(name: "build-box", url: url, deviceID: a801Device, token: a801Token)))
}

@Test func a801_brokenCredentialIgnored() {
    func credential(name: String = "build-box", url: String = "ws://100.64.0.7:7433/v1/socket", device: String = a801Device, token: String = a801Token) -> String {
        #"{"kind":"credential","name":""# + name + #"","url":""# + url + #"","device_id":""# + device + #"","token":""# + token + #""}"#
    }
    #expect(MachineLines.parse(credential()) != nil, "the good one")
    let broken = [
        credential(name: ""),
        credential(url: "http://100.64.0.7:7433/v1/socket"),
        credential(url: "ws://100.64.0.7/v1/socket"),
        credential(url: "ws://100.64.0.7:7433/other"),
        credential(device: "not-an-id"),
        credential(token: String(repeating: "ab", count: 31)),
        credential(token: String(repeating: "AB", count: 32)),
        credential(token: String(repeating: "ab", count: 32) + "a"),
        credential(token: String(repeating: "zz", count: 32)),
    ]
    for line in broken {
        #expect(MachineLines.parse(line) == nil, "\(line.count) bytes")
    }
}

@Test func a801_unknownLineIgnored() {
    let lines = [
        "",
        "not json",
        "[1, 2]",
        #"{"kind":"later","name":"x"}"#,
        #"{"name":"git","ok":true}"#,
        #"{"kind":"check","name":"git","ok":"yes","required":true,"value":"","text":"","command":""}"#,
        #"{"kind":"end","ready":"true","os":"linux","arch":"arm64","host_name":"b","address":"100.64.0.7","engine":""}"#,
        #"{"kind":"check","name":"git","ok":true"#,
    ]
    for line in lines {
        #expect(MachineLines.parse(line) == nil, "\(line)")
    }
}

@Test func a801_credentialNeverPrinted() throws {
    let url = try #require(URL(string: "ws://100.64.0.7:7433/v1/socket"))
    let credential = MachineCredential(name: "build-box", url: url, deviceID: a801Device, token: a801Token)
    for shown in [credential.description, credential.debugDescription, String(describing: credential), String(reflecting: credential), "\(credential)"] {
        #expect(!shown.contains(a801Token), "the token is never printed")
        #expect(!shown.contains(String(a801Token.prefix(16))), "nor a part of it")
    }
    #expect(credential.description.contains("build-box") && credential.description.contains(a801Device))
    let line = MachineLine.credential(credential)
    #expect(!String(describing: line).contains(a801Token))
}
