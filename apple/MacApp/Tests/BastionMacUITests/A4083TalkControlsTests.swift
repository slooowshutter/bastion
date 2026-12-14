import AppKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor
private func a4083Find(_ id: String, in view: NSView) -> AnyObject? {
    view.layoutSubtreeIfNeeded()
    var pending: [AnyObject] = [view]
    var seen = Set<ObjectIdentifier>()
    while let next = pending.popLast() {
        guard seen.insert(ObjectIdentifier(next)).inserted else { continue }
        if next.accessibilityIdentifier?() == id { return next }
        pending += ((next.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nil
}

@MainActor @Test
func a4083_mountAndAnimationNeverStartOrStopAudio() async throws {
    let application: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let selector = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = application.perform(selector, with: NSNumber(value: true), with: key)
    defer { _ = application.perform(selector, with: NSNumber(value: before), with: key) }

    let phases: [(MacTalkSession.Phase, String)] = [
        (.idle, "Ready"), (.connecting, "Connecting…"), (.listening, "Listening…"), (.waiting, "Mic off"),
    ]
    for (phase, expected) in phases {
        for reduced in [true, false] {
            var actions: [String] = []
            let control = MacTalkControls(phase: phase, reduceMotion: reduced,
                                          start: { actions.append("start") }, stop: { actions.append("stop") })
            #expect(control.status == expected)
            let view = NSHostingView(rootView: control.padding())
            let size = NSSize(width: 440, height: 88)
            let window = host(view, size: size)
            defer { window.close() }
            let id = phase == .idle ? "talk.start" : "talk.stop"
            try await a35Until("the explicit Talk control and status") {
                a4083Find(id, in: view) != nil && a4083Find("talk.status", in: view) != nil
            }
            #expect(a4083Find(phase == .idle ? "talk.stop" : "talk.start", in: view) == nil)
            if reduced {
                Attachment.record(try Snapshotter.png(of: view, size: size, scale: 1), named: "a4083-\(phase).png")
            }
            #expect(actions.isEmpty)
            try #require(a4083Find(id, in: view)?.accessibilityPerformPress?() == true)
            #expect(actions == [phase == .idle ? "start" : "stop"])
        }
    }
}
