#if os(macOS)
import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionPhoneUI

@MainActor @Observable private final class A4436Session {
    var mac = "first"
    var chat = "one"
    var steps = [PhoneStep(id: "call", kind: .read, label: "Read", preview: "file",
                           input: "raw input", output: "raw output", status: .running)]
    var status = "running"

    var values: ChatValues {
        var values = ChatValues.sample
        values.recordID = mac
        values.chatID = chat
        values.blocks = [
            PhoneChatEntry(id: "group", block: .tool(title: mac + " " + chat, status: status, steps: steps))
        ]
        return values
    }
}

private struct A4436Screen: View {
    let session: A4436Session
    var body: some View { ChatScreen(values: session.values, actions: .none) }
}

@MainActor @Test func a4436_manualFoldsSurviveStreamingButDoNotCrossHostsOrChats() async throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(true, forKey: PhoneStepGroup.openKey)
    let session = A4436Session()
    let screen = A4436Screen(session: session).defaultAppStorage(defaults)
    let (window, root) = PhoneSnapshot.laidOutView(of: screen, dynamicTypeSize: .large)
    defer { window.orderOut(nil) }
    func node(_ id: String) -> A3012Node? {
        root.layoutSubtreeIfNeeded()
        return a3012Nodes(root).first { $0.id == id }
    }
    func title() -> String? { node("chat.steps")?.object.accessibilityLabel?() ?? nil }
    await phoneEventually("A live tool group opens without showing its input or output") {
        title() == "first one, running" && node("chat.step.call") != nil
    }
    #expect(node("chat.step.call.input") == nil && node("chat.step.call.output") == nil)
    let pill = try #require(node("chat.steps"))
    #expect(pill.press())
    await phoneEventually("Explicitly folded") { node("chat.step.call") == nil }
    session.steps[0].status = .failed
    session.status = "failed"
    await phoneEventually("A failure stays visible on the folded pill") { title() == "first one, failed" }
    #expect(node("chat.step.call") == nil)
    session.chat = "two"
    await phoneEventually("The same group ID is fresh in a new chat") {
        title() == "first two, failed" && node("chat.step.call") != nil
    }
    let tool = try #require(node("chat.step.call"))
    #expect(tool.press())
    await phoneEventually("Details require a separate tap") { node("chat.step.call.output") != nil }
    session.mac = "second"
    await phoneEventually("Matching IDs on another host cannot inherit disclosed details") {
        title() == "second two, failed" && node("chat.step.call") != nil && node("chat.step.call.output") == nil
    }
    #expect(node("chat.step.call.input") == nil)
}

@MainActor @Test func a4436_thoughtsAreNeverOpenedByThePreference() async throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(true, forKey: PhoneStepGroup.openKey)
    let session = A4436Session()
    let screen = A4436Screen(session: session).defaultAppStorage(defaults)
    let (window, root) = PhoneSnapshot.laidOutView(of: screen, dynamicTypeSize: .large)
    defer { window.orderOut(nil) }
    func node(_ id: String) -> A3012Node? {
        root.layoutSubtreeIfNeeded()
        return a3012Nodes(root).first { $0.id == id }
    }
    await phoneEventually("Tools alone open") { node("chat.step.call") != nil }
    session.steps.append(PhoneStep(id: "reason", kind: .thought, label: "Thought", preview: "thought preview",
                                   text: "private thought"))
    await phoneEventually("A thought joining an automatically opened group folds it") {
        node("chat.steps") != nil && node("chat.step.call") == nil
    }
    #expect(node("chat.step.reason") == nil)
    session.chat = "two"
    await phoneEventually("A fresh mixed group starts folded") {
        node("chat.steps")?.object.accessibilityLabel?() == "first two, running"
    }
    #expect(node("chat.step.reason") == nil && node("chat.step.call") == nil)
    let pill = try #require(node("chat.steps"))
    #expect(pill.press())
    await phoneEventually("The owner can still open the group") { node("chat.step.reason") != nil }
    session.steps[0].status = .waiting
    await phoneEventually("Explicit opening survives a step changing to pending") {
        node("chat.step.call")?.object.accessibilityLabel?() == "Read, file, waiting"
    }
    #expect(node("chat.step.call.input") == nil)
    #expect(!a3012Nodes(root).contains { $0.object.accessibilityLabel?()?.contains("private thought") == true })
}

@MainActor @Test func a4436_initialDefaultIsOffAndSamplesKeepTheirOwnDisclosure() throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let session = A4436Session()
    let live = A4436Screen(session: session).defaultAppStorage(defaults)
    let (window, root) = PhoneSnapshot.laidOutView(of: live, dynamicTypeSize: .large)
    defer { window.orderOut(nil) }
    #expect(a3012Nodes(root).contains { $0.id == "chat.steps" })
    #expect(!a3012Nodes(root).contains { $0.id == "chat.step.call" })
    #expect(defaults.object(forKey: PhoneStepGroup.openKey) == nil)
    defaults.set(true, forKey: PhoneStepGroup.openKey)
    let sample = ChatScreen(blocks: session.values.blocks).defaultAppStorage(defaults)
    let (picture, view) = PhoneSnapshot.laidOutView(of: sample, dynamicTypeSize: .large)
    defer { picture.orderOut(nil) }
    #expect(a3012Nodes(view).contains { $0.id == "chat.steps" })
    #expect(!a3012Nodes(view).contains { $0.id == "chat.step.call" })
}
#endif
