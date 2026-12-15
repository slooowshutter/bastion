import AppKit
import Carbon.HIToolbox
import IOKit.hidsystem
import Testing
@testable import BastionMacUI

private let right73 = UInt16(kVK_RightOption)
private let left73 = UInt16(kVK_Option)
private let rightFlags73 = NSEvent.ModifierFlags.option.union(.init(rawValue: UInt(NX_DEVICERALTKEYMASK)))
private let leftFlags73 = NSEvent.ModifierFlags.option.union(.init(rawValue: UInt(NX_DEVICELALTKEYMASK)))

@MainActor private final class Log73 {
    var calls: [String] = []

    func control(enabled: Bool = true, holding: Bool = false) -> MacTalkHold {
        MacTalkHold(enabled: enabled, holding: holding, focus: true,
                    press: { self.calls.append("press") },
                    release: { self.calls.append("release") },
                    cancel: { self.calls.append("cancel") })
    }
}

@MainActor @Test
func a4073_rightAlonePairsEachPressWithItsOriginalRelease() {
    let first = Log73()
    let later = Log73()
    let keys = MacTalkHold.Keys()
    keys.changed(left73, flags: leftFlags73, focused: first.control())
    keys.changed(left73, flags: [], focused: first.control())
    keys.changed(right73, flags: [], focused: first.control())
    #expect(first.calls.isEmpty)
    keys.changed(right73, flags: rightFlags73, focused: first.control())
    keys.changed(right73, flags: rightFlags73, focused: later.control(holding: true))
    keys.changed(right73, flags: [], focused: later.control())
    keys.changed(right73, flags: [], focused: later.control())
    #expect(first.calls == ["press", "release"])
    #expect(later.calls.isEmpty)
    keys.changed(right73, flags: rightFlags73, focused: later.control())
    keys.changed(right73, flags: [], focused: later.control())
    #expect(later.calls == ["press", "release"])
}

@MainActor @Test
func a4073_bothOptionsOtherModifiersAndTypingNeverArmAChord() {
    let log = Log73()
    let control = log.control()
    let keys = MacTalkHold.Keys()
    let both = leftFlags73.union(rightFlags73)
    for flags in [both, rightFlags73.union(.shift), rightFlags73.union(.command),
                  rightFlags73.union(.control), rightFlags73.union(.function)] {
        keys.changed(right73, flags: flags, focused: control)
        keys.changed(left73, flags: rightFlags73, focused: control)
        keys.changed(right73, flags: rightFlags73, focused: control)
        keys.changed(right73, flags: [], focused: control)
    }
    let letter = UInt16(kVK_ANSI_A)
    keys.keyDown(letter)
    keys.changed(right73, flags: rightFlags73, focused: control)
    keys.keyUp(letter)
    keys.changed(right73, flags: [], focused: control)
    #expect(log.calls.isEmpty)
    keys.changed(right73, flags: rightFlags73, focused: control)
    keys.changed(left73, flags: both, focused: control)
    keys.changed(right73, flags: leftFlags73, focused: control)
    keys.changed(left73, flags: [], focused: control)
    keys.changed(right73, flags: rightFlags73, focused: control)
    keys.keyDown(letter)
    keys.keyUp(letter)
    keys.changed(right73, flags: [], focused: control)
    #expect(log.calls == ["press", "cancel", "press", "cancel"])
}

@MainActor @Test
func a4073_invalidationAndDelayedReleaseCancelOnlyOnce() {
    let log = Log73()
    let keys = MacTalkHold.Keys()
    for unavailable in [nil, log.control(enabled: false)] {
        keys.changed(right73, flags: rightFlags73, focused: unavailable)
        keys.changed(right73, flags: [], focused: log.control())
        #expect(log.calls.isEmpty)
        keys.changed(right73, flags: rightFlags73, focused: log.control())
        keys.changed(right73, flags: [], focused: unavailable)
        keys.clear()
        keys.changed(right73, flags: [], focused: log.control())
        #expect(log.calls == ["press", "cancel"])
        log.calls.removeAll()
    }
    keys.changed(right73, flags: rightFlags73, focused: log.control())
    keys.clear()
    keys.clear()
    keys.changed(right73, flags: [], focused: log.control())
    #expect(log.calls == ["press", "cancel"])
}

@MainActor @Test
func a4073_unshownAndDisabledControlNeverTakesFocusOrStartsInput() async {
    let log = Log73()
    let button = MacTalkHold.makeButton()
    #expect(button.title == "Hold right ⌥ to talk")
    #expect(button.accessibilityLabel() == button.title)
    button.apply(log.control())
    await Task.yield()
    #expect(button.window == nil && button.isEnabled && !button.acceptsFirstResponder)
    #expect(!button.becomeFirstResponder())
    button.apply(log.control(enabled: false))
    #expect(!button.isEnabled && !button.acceptsFirstResponder)
    button.apply(log.control())
    MacTalkHold.dismantleNSView(button, coordinator: ())
    await Task.yield()
    #expect(button.window == nil && !button.isEnabled && !button.acceptsFirstResponder)
    #expect(log.calls.isEmpty)
}
