import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a4516_editorRefusesEmbeddedCredentialsAndCanRecover() throws {
    let draft = McpHeaderKeyDraft()
    let other = BastionID.make()
    let fresh = BastionID.make()
    let list = BNMcpHeaderList.with {
        $0.revision = BastionID.make()
        $0.target.headerName = "Authorization"
        $0.keys = [.with { $0.keyID = "primary"; $0.name = "Original" },
                   .with { $0.keyID = BastionID.make(); $0.name = "Old \(other.uppercased()) key" }]
    }
    var sent = 0
    let submit: McpHeaderKeyDraft.Submit = { _, _ in sent += 1 }
    let fixed = "Use a different public label and header value."
    draft.present(list)
    draft.begin(.add, visit: draft.visit)
    let add = try #require(draft.form)
    let label = draft.field(add, secure: false)
    let value = draft.field(add, secure: true)
    for (name, secret) in [("New \(fresh) key", fresh.uppercased()),
                           ("New \(fresh) key", "App+Login   " + fresh),
                           ("Office", "Bearer " + other)] {
        label.wrappedValue = name
        value.wrappedValue = secret
        let safe = draft.problem(add) == fixed
        draft.save(add, submit: submit)
        #expect(safe && sent == 0)
    }
    label.wrappedValue = "Office"
    value.wrappedValue = fresh
    draft.save(add, submit: submit)
    #expect(sent == 1 && draft.form == nil)
    let cleared = label.wrappedValue.isEmpty && value.wrappedValue.isEmpty
    #expect(cleared)

    draft.present(list)
    draft.begin(.replace, keyID: "primary", visit: draft.visit)
    let replace = try #require(draft.form)
    let replacement = draft.field(replace, secure: true)
    for candidate in [other, "Token  " + other] {
        replacement.wrappedValue = candidate
        let safe = draft.problem(replace) == fixed
        draft.save(replace, submit: submit)
        #expect(safe && sent == 1)
    }
    replacement.wrappedValue = fresh
    draft.save(replace, submit: submit)
    let secureCleared = replacement.wrappedValue.isEmpty
    #expect(sent == 2 && draft.form == nil && secureCleared)
}
