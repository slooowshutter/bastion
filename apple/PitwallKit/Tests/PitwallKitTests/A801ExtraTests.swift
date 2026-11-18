import Foundation
import Testing

@testable import PitwallKit

private let a801xDevice = "6f1c2d3e-4b5a-4c6d-8e7f-90a1b2c3d4e5"
private let a801xToken = String(repeating: "ab", count: 32)

private func a801xCredential(url: String = "ws://100.64.0.7:7433/v1/socket", token: String = a801xToken) -> String {
    #"{"kind":"credential","name":"b","url":""# + url + #"","device_id":""# + a801xDevice + #"","token":""# + token + #""}"#
}

@Test func a801_crlfLineEnd() {
    let line = #"{"kind":"end","ready":true,"os":"linux","arch":"arm64","host_name":"b","address":"100.64.0.7","engine":""}"# + "\r\n"
    #expect(MachineLines.parse(line) == .end(MachineEnd(ready: true, os: "linux", arch: "arm64", hostName: "b", address: "100.64.0.7", engine: "")))
}

@Test func a801_wrongJSONTypes() {
    let lines = [
        #"{"kind":"check","name":5,"ok":true,"required":true}"#,
        #"{"kind":"check","name":"git","ok":1,"required":true}"#,
        #"{"kind":"check","name":"git","ok":true,"required":"true"}"#,
        #"{"kind":"check","name":"git","ok":true,"required":true,"text":null}"#,
        #"{"kind":"end","ready":1,"os":"linux"}"#,
        #"{"kind":"end","ready":true,"os":7}"#,
        #"{"kind":"step","name":"copy","state":3,"text":"","command":""}"#,
        #"{"kind":"step","name":"copy","state":"ok","text":false,"command":""}"#,
        #"{"kind":7}"#,
        #"{"kind":["check"]}"#,
    ]
    for line in lines { #expect(MachineLines.parse(line) == nil, "\(line)") }
}

@Test func a801_notAnObject() {
    for line in ["3", #""check""#, "true", "null", "[]", #"[{"kind":"end"}]"#] {
        #expect(MachineLines.parse(line) == nil, "\(line)")
    }
}

@Test func a801_credentialUrlRules() {
    #expect(MachineLines.parse(a801xCredential()) != nil)
    for url in [
        "ws://user@100.64.0.7:7433/v1/socket", "ws://user:pw@100.64.0.7:7433/v1/socket", "ws://100.64.0.7:7433/v1/socket?x=1",
        "ws://100.64.0.7:7433/v1/socket#f", "ws://100.64.0.7:7433/v1/other", "ws://100.64.0.7:7433/", "wss://100.64.0.7:7433/v1/socket", "",
    ] {
        #expect(MachineLines.parse(a801xCredential(url: url)) == nil, "\(url)")
    }
}

@Test func a801_tokenWithOneUpperCaseLetter() {
    let token = "A" + String(repeating: "b", count: 63)
    #expect(token.count == 64)
    #expect(MachineLines.parse(a801xCredential(token: token)) == nil)
    #expect(MachineLines.parse(a801xCredential(token: String(repeating: "b", count: 63) + "F")) == nil)
}

@Test func a801_textKeptAsWritten() {
    let text = "say \"hi\" \\ back\\slash 🚀 é  trailing "
    let data = try? JSONSerialization.data(withJSONObject: ["kind": "step", "name": "copy", "state": "ok", "text": text, "command": ""])
    let line = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
    #expect(MachineLines.parse(line) == .step(MachineStep(name: "copy", state: .ok, text: text, command: "")))
}

@Test func a801_emptyCommand() {
    let line = #"{"kind":"check","name":"git","ok":true,"required":false,"value":"v","text":"t","command":""}"#
    #expect(MachineLines.parse(line) == .check(MachineCheck(name: "git", ok: true, required: false, value: "v", text: "t", command: "")))
}

@Test func a801_credentialWrongTypesAndPorts() {
    let bad = [
        #"{"kind":"credential","name":5,"url":"ws://100.64.0.7:7433/v1/socket","device_id":""# + a801xDevice + #"","token":""# + a801xToken + #""}"#,
        #"{"kind":"credential","name":"b","url":"ws://100.64.0.7:7433/v1/socket","device_id":null,"token":""# + a801xToken + #""}"#,
        #"{"kind":"credential","name":"b","url":"ws://100.64.0.7:7433/v1/socket","device_id":""# + a801xDevice + #"","token":12}"#,
        a801xCredential(url: "ws://100.64.0.7:0/v1/socket"),
        a801xCredential(url: "ws://100.64.0.7:65536/v1/socket"),
    ]
    for line in bad { #expect(MachineLines.parse(line) == nil, "\(line.count) bytes") }
    #expect(MachineLines.parse(a801xCredential(url: "ws://100.64.0.7:65535/v1/socket")) != nil)
}

@Test func a801_credentialHiddenFromDump() throws {
    let url = try #require(URL(string: "ws://100.64.0.7:7433/v1/socket"))
    let credential = MachineCredential(name: "b", url: url, deviceID: a801xDevice, token: a801xToken)
    var out = ""
    dump(credential, to: &out)
    dump(MachineLine.credential(credential), to: &out)
    out += String(reflecting: credential) + String(reflecting: MachineLine.credential(credential))
    #expect(!out.contains(a801xToken))
    #expect(!out.contains(String(a801xToken.prefix(16))))
}
