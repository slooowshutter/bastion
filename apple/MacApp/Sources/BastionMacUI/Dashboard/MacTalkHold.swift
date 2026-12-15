import AppKit
import Carbon.HIToolbox
import IOKit.hidsystem
import SwiftUI

struct MacTalkHold: NSViewRepresentable {
    let enabled: Bool
    let holding: Bool
    let focus: Bool
    let press: @MainActor () -> Void
    let release: @MainActor () -> Void
    let cancel: @MainActor () -> Void

    func makeNSView(context: Context) -> Button { Self.makeButton() }

    static func makeButton() -> Button {
        let button = Button()
        button.title = "Hold right ⌥ to talk"
        button.identifier = NSUserInterfaceItemIdentifier("talk.hold")
        button.setAccessibilityLabel(button.title)
        button.setAccessibilityHelp("Select to focus. Then hold the right Option key to talk.")
        button.focusRingType = .exterior
        button.bezelStyle = .push
        button.imagePosition = .imageLeading
        button.target = button
        button.action = #selector(Button.selectControl)
        return button
    }

    func updateNSView(_ view: Button, context: Context) {
        view.apply(self)
    }

    static func dismantleNSView(_ view: Button, coordinator: ()) {
        view.apply(nil)
    }

    // flagsChanged reports both edges, including when another Option is held.
    // Keep the callbacks of the original press through any intervening redraw.
    @MainActor final class Keys {
        private var held: MacTalkHold?
        private var rightDown = false
        private var typing = Set<UInt16>()

        func changed(_ code: UInt16, flags: NSEvent.ModifierFlags, focused: MacTalkHold?) {
            let wasDown = rightDown
            rightDown = flags.rawValue & UInt(NX_DEVICERALTKEYMASK) != 0
            let modifiers = flags.intersection(.deviceIndependentFlagsMask)
            guard let focused, focused.enabled else { interrupt(); return }
            if code == UInt16(kVK_RightOption), !rightDown, modifiers.isEmpty {
                let previous = held
                held = nil
                previous?.release()
                return
            }
            guard code == UInt16(kVK_RightOption), rightDown, modifiers == .option,
                  flags.rawValue & UInt(NX_DEVICELALTKEYMASK) == 0, typing.isEmpty else {
                interrupt()
                return
            }
            guard !wasDown else { return }
            held = focused
            focused.press()
        }

        func keyDown(_ code: UInt16) {
            typing.insert(code)
            interrupt()
        }

        func keyUp(_ code: UInt16) {
            typing.remove(code)
        }

        func clear() {
            typing.removeAll()
            rightDown = false
            interrupt()
        }

        private func interrupt() {
            let previous = held
            held = nil
            previous?.cancel()
        }
    }

    final class Button: NSButton {
        private var control: MacTalkHold?
        private let keys = Keys()
        private var pendingFocus = false

        private var eligible: Bool {
            guard isEnabled, control?.enabled == true, let window, window.isVisible, window.isKeyWindow,
                  window.attachedSheet == nil, NSApp?.isActive == true else { return false }
            return !isHiddenOrHasHiddenAncestor && !visibleRect.isEmpty
        }

        override var acceptsFirstResponder: Bool { eligible }

        func apply(_ value: MacTalkHold?) {
            let requested = value?.focus == true && value?.enabled == true
            pendingFocus = requested && (pendingFocus || control?.focus != true || !isEnabled)
            control = value
            isEnabled = value?.enabled == true
            if !eligible || window?.firstResponder !== self {
                keys.clear()
                bezelColor = nil
            }
            let symbol = value?.holding == true ? "waveform" : "mic"
            image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            setAccessibilityValue(value?.holding == true ? "Holding right Option" : nil)
            if pendingFocus { Task { @MainActor [weak self] in self?.requestFocus() } }
        }

        @objc fileprivate func selectControl() {
            guard eligible else { return }
            pendingFocus = false
            window?.makeFirstResponder(self)
        }

        private func requestFocus() {
            if pendingFocus { selectControl() }
        }

        override func becomeFirstResponder() -> Bool {
            guard eligible, super.becomeFirstResponder() else { return false }
            bezelColor = .controlAccentColor
            return true
        }

        override func resignFirstResponder() -> Bool {
            guard super.resignFirstResponder() else { return false }
            keys.clear()
            bezelColor = nil
            return true
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            keys.clear()
            if let window {
                let center = NotificationCenter.default
                center.removeObserver(self, name: NSWindow.didResignKeyNotification, object: window)
                center.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: window)
            }
            super.viewWillMove(toWindow: newWindow)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            let center = NotificationCenter.default
            center.addObserver(self, selector: #selector(lostKey), name: NSWindow.didResignKeyNotification, object: window)
            center.addObserver(self, selector: #selector(gainedKey), name: NSWindow.didBecomeKeyNotification, object: window)
            requestFocus()
        }

        @objc private func lostKey(_ note: Notification) {
            keys.clear()
            bezelColor = nil
        }

        @objc private func gainedKey(_ note: Notification) {
            requestFocus()
            if eligible && window?.firstResponder === self { bezelColor = .controlAccentColor }
        }

        override func viewDidHide() {
            keys.clear()
            super.viewDidHide()
        }

        override func flagsChanged(with event: NSEvent) {
            let focused = eligible && window?.firstResponder === self && event.window === window
            keys.changed(event.keyCode, flags: event.modifierFlags, focused: focused ? control : nil)
            super.flagsChanged(with: event)
        }

        override func keyDown(with event: NSEvent) {
            keys.keyDown(event.keyCode)
            super.keyDown(with: event)
        }

        override func keyUp(with event: NSEvent) {
            keys.keyUp(event.keyCode)
            super.keyUp(with: event)
        }
    }
}
